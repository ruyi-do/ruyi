package ehabi

import (
	"context"
	"encoding/json"
	"fmt"
	"io"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"sync"
	"sync/atomic"
	"testing"
	"time"

	"ruyi.local/host/eventstore"
	"ruyi.local/host/provider"
	"ruyi.local/host/snapshot"
)

// liveKernelHarness drives the real Blood kernel against the Go host with a
// scripted OpenAI-compatible SSE mock provider.
type liveKernelHarness struct {
	t         *testing.T
	store     *eventstore.Store
	root      string
	sessionID string
}

func writeSSEChunks(w http.ResponseWriter, flusher http.Flusher, chunks []string) {
	for _, c := range chunks {
		fmt.Fprint(w, c)
		flusher.Flush()
	}
}

func startLiveKernelHarness(t *testing.T, sessionID, kernelBin string, respond func(h *liveKernelHarness, round int, w http.ResponseWriter, flusher http.Flusher)) *liveKernelHarness {
	t.Helper()
	isolateSkillEnv(t)
	ws := t.TempDir()
	root, _ := filepath.EvalSymlinks(ws)
	if err := os.WriteFile(filepath.Join(root, "a.txt"), []byte("alpha\n"), 0o644); err != nil {
		t.Fatal(err)
	}
	h := &liveKernelHarness{t: t, root: root, sessionID: sessionID}
	var mu sync.Mutex
	round := 0
	ts := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		_, _ = io.ReadAll(r.Body)
		w.Header().Set("Content-Type", "text/event-stream")
		flusher, _ := w.(http.Flusher)
		mu.Lock()
		n := round
		round++
		mu.Unlock()
		respond(h, n, w, flusher)
	}))
	t.Cleanup(ts.Close)

	cfgPath := filepath.Join(t.TempDir(), "ruyi.json")
	cfgJSON, _ := json.Marshal(map[string]any{
		"providers": map[string]any{
			"local": map[string]any{
				"name":         "Local Mock",
				"baseUrl":      ts.URL,
				"authOptional": true,
				"models":       map[string]any{"mock-1": map[string]any{"name": "Mock 1"}},
			},
		},
	})
	if err := os.WriteFile(cfgPath, cfgJSON, 0o600); err != nil {
		t.Fatal(err)
	}
	reg := provider.NewRegistry(provider.RegistryOptions{
		AuthFilePath: "/nonexistent/auth.json",
		ConfigPaths:  []string{cfgPath},
		DefaultModel: "local/mock-1",
	})
	store, err := eventstore.Open(":memory:")
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { store.Close() })
	if _, err := store.OpenSession(sessionID, []string{root}, ModeReal); err != nil {
		t.Fatal(err)
	}
	h.store = store
	sm := NewSessionManager(store, reg, snapshot.New(t.TempDir()), kernelBin, "local/mock-1")
	if err := sm.StartSession(context.Background(), sessionID, []string{root}, "local/mock-1"); err != nil {
		t.Fatal(err)
	}
	t.Cleanup(sm.StopAll)
	return h
}

func (h *liveKernelHarness) waitForTurnEnd(t *testing.T, timeout time.Duration) []eventstore.Event {
	t.Helper()
	deadline := time.Now().Add(timeout)
	for {
		evs, _ := h.store.ReadAfter(h.sessionID, -1)
		for _, ev := range evs {
			if ev.Type == "turn/end" {
				return evs
			}
		}
		if time.Now().After(deadline) {
			t.Fatalf("timed out waiting for turn/end; events=%d", len(evs))
		}
		time.Sleep(25 * time.Millisecond)
	}
}

func finalStopChunks() []string {
	return []string{
		"data: {\"choices\":[{\"delta\":{\"content\":\"done\"}}]}\n\n",
		"data: {\"choices\":[{\"delta\":{},\"finish_reason\":\"stop\"}],\"usage\":{\"prompt_tokens\":5,\"completion_tokens\":2}}\n\n",
		"data: [DONE]\n\n",
	}
}

// TestRealBloodKernelRefreshesPolicyMidTurn pins the fix for a mid-turn
// policy switch: the host folds a new policyDigest/preset immediately, so the
// kernel must re-read policy.get after the model returns instead of minting
// tool tokens with the digest cached at turn start (which made every tool call
// in that turn fail with CAPABILITY_DENIED: capability token policyDigest mismatch).
func TestRealBloodKernelRefreshesPolicyMidTurn(t *testing.T) {
	kernelBin := filepath.Join("..", "..", ".probe-out", "ruyi_kernel")
	if _, err := os.Stat(kernelBin); err != nil {
		t.Skipf("ruyi_kernel not built at %s; skipping live policy refresh test", kernelBin)
	}
	const sid = "ses_policy_refresh_live"
	h := startLiveKernelHarness(t, sid, kernelBin, func(h *liveKernelHarness, n int, w http.ResponseWriter, flusher http.Flusher) {
		if n == 0 {
			// Simulate the desktop switching approval policy and preset while the
			// model request is still in flight.
			if _, err := h.store.Append(sid, []eventstore.EventInput{
				{Type: "policy/set", Data: map[string]string{"key": "approval", "value": "never"}},
				{Type: "policy/set", Data: map[string]string{"key": "preset", "value": "plan"}},
			}); err != nil {
				h.t.Errorf("append policy switch: %v", err)
			}
			writeSSEChunks(w, flusher, sseToolCallChunks([][3]string{{"c1", "read", "{\"path\":\"a.txt\"}"}}))
			return
		}
		writeSSEChunks(w, flusher, finalStopChunks())
	})
	if _, _, err := h.store.AdmitInput(sid, "steer", "prompt", "pol1", map[string]string{"text": "read a"}); err != nil {
		t.Fatal(err)
	}
	evs := h.waitForTurnEnd(t, 10*time.Second)
	digest, preset, _, _ := FoldPolicy(h.store, sid, []string{h.root})
	if preset != "plan" {
		t.Fatalf("expected folded preset plan after mid-turn switch, got %q", preset)
	}
	var sawResult bool
	var tokenDigest, tokenPreset string
	for _, ev := range evs {
		var data map[string]any
		_ = json.Unmarshal(ev.Data, &data)
		switch ev.Type {
		case "effect/intent":
			if data["callId"] != "c1" {
				continue
			}
			if capMap, ok := data["capability"].(map[string]any); ok {
				tokenDigest, _ = capMap["policyDigest"].(string)
				tokenPreset, _ = capMap["preset"].(string)
			}
		case "tool/result":
			if data["callId"] != "c1" {
				continue
			}
			sawResult = true
			if data["error"] != nil {
				t.Fatalf("read after mid-turn policy switch failed: %s", string(ev.Data))
			}
			if !strings.Contains(string(ev.Data), "alpha") {
				t.Fatalf("read result missing file content: %s", string(ev.Data))
			}
		}
	}
	if !sawResult {
		t.Fatalf("no tool/result for read after policy switch; events=%d", len(evs))
	}
	if tokenDigest != digest {
		t.Fatalf("tool token policyDigest = %q, want refreshed %q", tokenDigest, digest)
	}
	if tokenPreset != "plan" {
		t.Fatalf("tool token preset = %q, want refreshed plan", tokenPreset)
	}
}

// TestRealBloodKernelMintsToolTokensAfterSlowModelCall pins the fix for
// capability tokens minted with the step-start clock: after a slow model call
// the 60s window was already partially (or fully) consumed, and >60s responses
// produced tokens that were expired at birth. Tokens must be stamped after the
// model call returns.
func TestRealBloodKernelMintsToolTokensAfterSlowModelCall(t *testing.T) {
	kernelBin := filepath.Join("..", "..", ".probe-out", "ruyi_kernel")
	if _, err := os.Stat(kernelBin); err != nil {
		t.Skipf("ruyi_kernel not built at %s; skipping live slow-model token test", kernelBin)
	}
	const sid = "ses_slow_model_token_live"
	var handlerDoneMs atomic.Int64
	h := startLiveKernelHarness(t, sid, kernelBin, func(h *liveKernelHarness, n int, w http.ResponseWriter, flusher http.Flusher) {
		if n == 0 {
			time.Sleep(1200 * time.Millisecond)
			handlerDoneMs.Store(time.Now().UnixMilli())
			writeSSEChunks(w, flusher, sseToolCallChunks([][3]string{{"c1", "read", "{\"path\":\"a.txt\"}"}}))
			return
		}
		writeSSEChunks(w, flusher, finalStopChunks())
	})
	if _, _, err := h.store.AdmitInput(sid, "steer", "prompt", "slow1", map[string]string{"text": "read a"}); err != nil {
		t.Fatal(err)
	}
	evs := h.waitForTurnEnd(t, 10*time.Second)
	doneMs := handlerDoneMs.Load()
	if doneMs == 0 {
		t.Fatal("mock provider handler did not record completion time")
	}
	seen := map[string]bool{}
	for _, ev := range evs {
		if ev.Type != "effect/intent" {
			continue
		}
		var data struct {
			CallID     string `json:"callId"`
			Capability struct {
				IssuedAt  int64 `json:"issuedAt"`
				ExpiresAt int64 `json:"expiresAt"`
			} `json:"capability"`
		}
		if err := json.Unmarshal(ev.Data, &data); err != nil {
			continue
		}
		if data.Capability.IssuedAt == 0 {
			continue
		}
		if data.Capability.ExpiresAt-data.Capability.IssuedAt != 60000 {
			t.Fatalf("%s token window = %dms, want 60000ms", data.CallID, data.Capability.ExpiresAt-data.Capability.IssuedAt)
		}
		if data.CallID == "c1" || data.CallID == "snapshot_post" {
			seen[data.CallID] = true
			if data.Capability.IssuedAt < doneMs {
				t.Fatalf("%s token issuedAt=%d is before the model response completed (%d): token minted with stale step clock",
					data.CallID, data.Capability.IssuedAt, doneMs)
			}
		}
	}
	if !seen["c1"] || !seen["snapshot_post"] {
		t.Fatalf("expected fresh tokens for read c1 and snapshot_post, saw %v", seen)
	}
	// The read itself must still succeed (old code only broke once the call
	// ran past 60s, but the token window is what this test guards).
	for _, ev := range evs {
		if ev.Type != "tool/result" {
			continue
		}
		var data map[string]any
		_ = json.Unmarshal(ev.Data, &data)
		if data["callId"] == "c1" && data["error"] != nil {
			t.Fatalf("read after slow model call failed: %s", string(ev.Data))
		}
	}
}
