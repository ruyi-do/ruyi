package httpapi

import (
	"bytes"
	"encoding/json"
	"fmt"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"sync"
	"testing"
	"time"

	"ruyi.local/host/ehabi"
	"ruyi.local/host/eventstore"
	"ruyi.local/host/provider"
	"ruyi.local/host/snapshot"
)

func TestPlanApproveControlValidation(t *testing.T) {
	store, err := eventstore.Open(":memory:")
	if err != nil {
		t.Fatal(err)
	}
	defer store.Close()
	if _, err := store.OpenSession("ses_pa_none", []string{t.TempDir()}, "real"); err != nil {
		t.Fatal(err)
	}
	srv := New(Options{Store: store})
	rr := httptest.NewRecorder()
	srv.ServeHTTP(rr, httptest.NewRequest(http.MethodPost, "/sessions/ses_pa_none/control", bytes.NewBufferString("{\"control\":\"plan.approve\"}")))
	if rr.Code != http.StatusServiceUnavailable {
		t.Fatalf("no kernel status = %d, want 503 (%s)", rr.Code, rr.Body.String())
	}

	kBin := filepath.Join(t.TempDir(), "fake-kernel")
	if err := os.WriteFile(kBin, []byte("#!/bin/sh\nexit 1\n"), 0o755); err != nil {
		t.Fatal(err)
	}
	sm := ehabi.NewSessionManager(store, provider.NewRegistry(provider.RegistryOptions{}), snapshot.New(t.TempDir()), kBin, "mock")
	srv2 := New(Options{Store: store, Sessions: sm, DefaultRoots: []string{t.TempDir()}})
	if _, err := store.OpenSession("ses_pa_build", []string{t.TempDir()}, "real"); err != nil {
		t.Fatal(err)
	}
	rr2 := httptest.NewRecorder()
	srv2.ServeHTTP(rr2, httptest.NewRequest(http.MethodPost, "/sessions/ses_pa_build/control", bytes.NewBufferString("{\"control\":\"plan.approve\"}")))
	if rr2.Code != http.StatusConflict {
		t.Fatalf("build preset status = %d, want 409 (%s)", rr2.Code, rr2.Body.String())
	}
}

func TestPlanApproveControlStartsBuildTurnWithTypedSource(t *testing.T) {
	kernelBin := filepath.Join("..", "..", ".probe-out", "ruyi_kernel")
	if _, err := os.Stat(kernelBin); err != nil {
		t.Skipf("ruyi_kernel not built at %s", kernelBin)
	}
	ws := t.TempDir()
	root, _ := filepath.EvalSymlinks(ws)
	ts := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Content-Type", "text/event-stream")
		fl, _ := w.(http.Flusher)
		fmt.Fprint(w, "data: {\"choices\":[{\"delta\":{\"content\":\"executing approved plan\"}}]}\n\n")
		fmt.Fprint(w, "data: {\"choices\":[{\"delta\":{},\"finish_reason\":\"stop\"}],\"usage\":{\"prompt_tokens\":5,\"completion_tokens\":2}}\n\n")
		fmt.Fprint(w, "data: [DONE]\n\n")
		fl.Flush()
	}))
	defer ts.Close()
	cfgPath := filepath.Join(t.TempDir(), "ruyi.json")
	cfgJSON, _ := json.Marshal(map[string]any{
		"providers": map[string]any{
			"local": map[string]any{
				"name": "Local Mock", "baseUrl": ts.URL, "authOptional": true,
				"models": map[string]any{"mock-1": map[string]any{"name": "Mock 1"}},
			},
		},
	})
	if err := os.WriteFile(cfgPath, cfgJSON, 0o600); err != nil {
		t.Fatal(err)
	}
	reg := provider.NewRegistry(provider.RegistryOptions{AuthFilePath: "/nonexistent/auth.json", ConfigPaths: []string{cfgPath}, DefaultModel: "local/mock-1"})
	store, err := eventstore.Open(":memory:")
	if err != nil {
		t.Fatal(err)
	}
	defer store.Close()
	sid := "ses_pa_live"
	if _, err := store.OpenSession(sid, []string{root}, "real"); err != nil {
		t.Fatal(err)
	}
	if _, err := store.Append(sid, []eventstore.EventInput{{Type: "policy/set", Data: map[string]string{"key": "preset", "value": "plan"}}}); err != nil {
		t.Fatal(err)
	}
	sm := ehabi.NewSessionManager(store, reg, snapshot.New(t.TempDir()), kernelBin, "local/mock-1")
	defer sm.StopAll()
	srv := New(Options{Store: store, Providers: reg, Sessions: sm, DefaultRoots: []string{root}})

	rr := httptest.NewRecorder()
	srv.ServeHTTP(rr, httptest.NewRequest(http.MethodPost, "/sessions/"+sid+"/control", bytes.NewBufferString("{\"control\":\"plan.approve\"}")))
	if rr.Code != http.StatusAccepted {
		t.Fatalf("plan.approve status = %d body=%s, want 202", rr.Code, rr.Body.String())
	}
	var body map[string]any
	if err := json.Unmarshal(rr.Body.Bytes(), &body); err != nil {
		t.Fatal(err)
	}
	if body["preset"] != "build" || body["control"] != "plan.approve" {
		t.Fatalf("unexpected response: %v", body)
	}

	deadline := time.Now().Add(12 * time.Second)
	for time.Now().Before(deadline) {
		evs, _ := store.ReadAfter(sid, -1)
		turnEnded := false
		for _, e := range evs {
			if e.Type == "turn/end" {
				turnEnded = true
			}
		}
		if turnEnded {
			break
		}
		time.Sleep(25 * time.Millisecond)
	}
	evs, _ := store.ReadAfter(sid, -1)
	sawTypedSource := false
	plainUserMsgs := 0
	ended := 0
	for _, e := range evs {
		if e.Type == "turn/end" {
			ended++
		}
		if e.Type == "user/message" {
			var d map[string]any
			_ = json.Unmarshal(e.Data, &d)
			if src, ok := d["source"].(map[string]any); ok && src["kind"] == "plan-approve" {
				sawTypedSource = true
			} else {
				plainUserMsgs++
			}
		}
	}
	if ended != 1 || !sawTypedSource || plainUserMsgs != 0 {
		t.Fatalf("ended=%d typedSource=%v plainUser=%d, want 1/true/0", ended, sawTypedSource, plainUserMsgs)
	}
	digest, preset, _, _ := ehabi.FoldPolicy(store, sid, []string{root})
	if preset != "build" || body["policyDigest"] != digest {
		t.Fatalf("folded preset=%s digest match=%v", preset, body["policyDigest"] == digest)
	}
}

func TestPlanApproveControlConcurrentSingleAdmit(t *testing.T) {
	kernelBin := filepath.Join("..", "..", ".probe-out", "ruyi_kernel")
	if _, err := os.Stat(kernelBin); err != nil {
		t.Skipf("ruyi_kernel not built at %s", kernelBin)
	}
	ws := t.TempDir()
	root, _ := filepath.EvalSymlinks(ws)
	ts := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Content-Type", "text/event-stream")
		fl, _ := w.(http.Flusher)
		fmt.Fprint(w, "data: {\"choices\":[{\"delta\":{\"content\":\"done\"}}]}\n\n")
		fmt.Fprint(w, "data: {\"choices\":[{\"delta\":{},\"finish_reason\":\"stop\"}],\"usage\":{\"prompt_tokens\":3,\"completion_tokens\":1}}\n\n")
		fmt.Fprint(w, "data: [DONE]\n\n")
		fl.Flush()
	}))
	defer ts.Close()
	cfgPath := filepath.Join(t.TempDir(), "ruyi.json")
	cfgJSON, _ := json.Marshal(map[string]any{
		"providers": map[string]any{
			"local": map[string]any{"baseUrl": ts.URL, "protocol": "openai", "models": []string{"mock-1"}},
		},
	})
	if err := os.WriteFile(cfgPath, cfgJSON, 0o600); err != nil {
		t.Fatal(err)
	}
	reg := provider.NewRegistry(provider.RegistryOptions{AuthFilePath: "/nonexistent/auth.json", ConfigPaths: []string{cfgPath}, DefaultModel: "local/mock-1"})
	store, err := eventstore.Open(":memory:")
	if err != nil {
		t.Fatal(err)
	}
	defer store.Close()
	sid := "ses_pa_race"
	if _, err := store.OpenSession(sid, []string{root}, "real"); err != nil {
		t.Fatal(err)
	}
	if _, err := store.Append(sid, []eventstore.EventInput{{Type: "policy/set", Data: map[string]string{"key": "preset", "value": "plan"}}}); err != nil {
		t.Fatal(err)
	}
	sm := ehabi.NewSessionManager(store, reg, snapshot.New(t.TempDir()), kernelBin, "local/mock-1")
	defer sm.StopAll()
	srv := New(Options{Store: store, Providers: reg, Sessions: sm, DefaultRoots: []string{root}})

	const callers = 4
	codes := make([]int, callers)
	var wg sync.WaitGroup
	start := make(chan struct{})
	for i := 0; i < callers; i++ {
		wg.Add(1)
		go func(idx int) {
			defer wg.Done()
			<-start
			rr := httptest.NewRecorder()
			srv.ServeHTTP(rr, httptest.NewRequest(http.MethodPost, "/sessions/"+sid+"/control", bytes.NewBufferString(`{"control":"plan.approve"}`)))
			codes[idx] = rr.Code
		}(i)
	}
	close(start)
	wg.Wait()

	accepted, conflicts := 0, 0
	for _, code := range codes {
		switch code {
		case http.StatusAccepted:
			accepted++
		case http.StatusConflict:
			conflicts++
		default:
			t.Fatalf("unexpected status codes: %v", codes)
		}
	}
	if accepted != 1 || conflicts != callers-1 {
		t.Fatalf("codes=%v, want 1x202 and %dx409", codes, callers-1)
	}
	evs, _ := store.ReadAfter(sid, -1)
	buildSets := 0
	admits := 0
	for _, e := range evs {
		if e.Type == "policy/set" && bytes.Contains(e.Data, []byte(`"build"`)) {
			buildSets++
		}
		if e.Type == "input/admitted" {
			admits++
		}
	}
	if buildSets != 1 || admits != 1 {
		t.Fatalf("buildSets=%d admits=%d, want 1/1", buildSets, admits)
	}
}