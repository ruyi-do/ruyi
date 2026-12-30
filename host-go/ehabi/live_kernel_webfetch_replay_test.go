package ehabi

import (
	"context"
	"encoding/json"
	"fmt"
	"net"
	"net/url"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"

	"ruyi.local/host/eventstore"
	"ruyi.local/host/provider"
	"ruyi.local/host/snapshot"
)

func replayTestRegistry(t *testing.T, baseURL string) *provider.Registry {
	t.Helper()
	cfgPath := filepath.Join(t.TempDir(), "ruyi.json")
	cfgJSON, _ := json.Marshal(map[string]any{
		"providers": map[string]any{
			"local": map[string]any{
				"name":         "Local Mock",
				"baseUrl":      baseURL,
				"authOptional": true,
				"models":       map[string]any{"mock-1": map[string]any{"name": "Mock 1"}},
			},
		},
	})
	if err := os.WriteFile(cfgPath, cfgJSON, 0o600); err != nil {
		t.Fatal(err)
	}
	return provider.NewRegistry(provider.RegistryOptions{AuthFilePath: "/nonexistent/auth.json", ConfigPaths: []string{cfgPath}, DefaultModel: "local/mock-1"})
}

func summarizeReplayEvents(evs []eventstore.Event) (approvals, netFetch, webCalls int, resultText string) {
	for _, ev := range evs {
		var data map[string]any
		_ = json.Unmarshal(ev.Data, &data)
		switch ev.Type {
		case "approval/asked":
			approvals++
		case "effect/intent":
			if data["kind"] == "NetFetch" {
				netFetch++
			}
		case "tool/call":
			if data["name"] == "webfetch" {
				webCalls++
			}
		case "tool/result":
			if msg, ok := data["message"].(map[string]any); ok {
				if cts, ok := msg["content"].([]any); ok {
					for _, ct := range cts {
						if m, ok := ct.(map[string]any); ok && m["type"] == "text" {
							resultText += fmt.Sprint(m["text"])
						}
					}
				}
			}
		}
	}
	return
}

// TestRealBloodKernelWebFetchRecordReplay pins full-session fixture replay:
// a Real session records all effect fixtures (including webfetch), then a fresh
// Replay session in a new store with the same workspace/session/idempotency key
// reproduces the same tool result without approvals or network calls.
func TestRealBloodKernelWebFetchRecordReplay(t *testing.T) {
	kernelBin := filepath.Join("..", "..", ".probe-out", "ruyi_kernel")
	if _, err := os.Stat(kernelBin); err != nil {
		t.Skipf("ruyi_kernel not built at %s; skipping live replay test", kernelBin)
	}
	isolateSkillEnv(t)
	ws := t.TempDir()
	root, _ := filepath.EvalSymlinks(ws)
	fetchSrv, hits := liveWebFetchServer(t)
	fetchURL, _ := url.Parse(fetchSrv.URL)
	base := "http://public.test:" + fetchURL.Port()
	llm := fakeLLMServer(t, [][][3]string{
		{{"c1", "webfetch", fmt.Sprintf(`{"url":"%s/one"}`, base)}},
	})
	sessionID := "ses_webfetch_record_replay"

	// 1) Real session with fake LLM and test transport; approve once.
	storeLive, err := eventstore.Open(":memory:")
	if err != nil {
		t.Fatal(err)
	}
	defer storeLive.Close()
	if _, err := storeLive.OpenSession(sessionID, []string{root}, ModeReal); err != nil {
		t.Fatal(err)
	}
	smLive := NewSessionManager(storeLive, replayTestRegistry(t, llm.URL), snapshot.New(t.TempDir()), kernelBin, "local/mock-1")
	smLive.WebfetchEnabled = true
	smLive.webFetchResolver = publicFetchResolver()
	smLive.webFetchDial = func(ctx context.Context, network, _ string) (net.Conn, error) {
		return (&net.Dialer{Timeout: 2 * time.Second}).DialContext(ctx, network, fetchURL.Host)
	}
	if err := smLive.StartSession(context.Background(), sessionID, []string{root}, "local/mock-1"); err != nil {
		t.Fatal(err)
	}
	if _, _, err := storeLive.AdmitInput(sessionID, "steer", "prompt", "replay-key-1", map[string]string{"text": "fetch one page"}); err != nil {
		t.Fatal(err)
	}
	realEvents := waitForTurnEndOrApproval(t, storeLive, smLive, sessionID, func(p PendingApprovalInfo) {
		if _, err := smLive.GetServer(sessionID).RespondApproval(p.ApprovalID, "allow", nil); err != nil {
			t.Errorf("RespondApproval: %v", err)
		}
	})
	smLive.StopAll()
	fixtures := smLive.Fixtures.Export()
	realApprovals, realNet, realCalls, realText := summarizeReplayEvents(realEvents)
	if realApprovals != 1 || realNet != 1 || realCalls != 1 || !strings.Contains(realText, "hello one") {
		t.Fatalf("unexpected real events: approvals=%d net=%d calls=%d text=%q", realApprovals, realNet, realCalls, realText)
	}

	// 2) Replay session: fresh store, same workspace/session/key, imported fixtures,
	// dead provider URL. No approval callback and no network should be needed.
	storeReplay, err := eventstore.Open(":memory:")
	if err != nil {
		t.Fatal(err)
	}
	defer storeReplay.Close()
	if _, err := storeReplay.OpenSession(sessionID, []string{root}, ModeReplay); err != nil {
		t.Fatal(err)
	}
	smReplay := NewSessionManager(storeReplay, replayTestRegistry(t, "http://127.0.0.1:1/v1"), snapshot.New(t.TempDir()), kernelBin, "local/mock-1")
	smReplay.WebfetchEnabled = true
	if n := smReplay.Fixtures.Import(fixtures); n != len(fixtures) {
		t.Fatalf("imported %d fixtures, want %d", n, len(fixtures))
	}
	if err := smReplay.StartSession(context.Background(), sessionID, []string{root}, "local/mock-1"); err != nil {
		t.Fatal(err)
	}
	if _, _, err := storeReplay.AdmitInput(sessionID, "steer", "prompt", "replay-key-1", map[string]string{"text": "fetch one page"}); err != nil {
		t.Fatal(err)
	}
	replayEvents := waitForTurnEndOrApproval(t, storeReplay, smReplay, sessionID, nil)
	smReplay.StopAll()
	replayApprovals, replayNet, replayCalls, replayText := summarizeReplayEvents(replayEvents)
	if replayApprovals != 0 || replayNet != 1 || replayCalls != 1 {
		t.Fatalf("unexpected replay events: approvals=%d net=%d calls=%d", replayApprovals, replayNet, replayCalls)
	}
	if replayText != realText {
		t.Fatalf("replay tool result differs from real:\nreal:   %q\nreplay: %q", realText, replayText)
	}
	if hits["/one"] != 1 {
		t.Fatalf("replay reached the fetch server: hits=%+v", hits)
	}
}
