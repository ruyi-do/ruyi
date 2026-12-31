package ehabi

import (
	"context"
	"encoding/json"
	"fmt"
	"net/http"
	"os"
	"path/filepath"
	"strings"
	"sync/atomic"
	"testing"
)

func writeLLMHooks(t *testing.T, ruyiHome, hooks string) {
	t.Helper()
	if err := os.MkdirAll(ruyiHome, 0o700); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(ruyiHome, "hooks.json"), []byte(hooks), 0o600); err != nil {
		t.Fatal(err)
	}
}

func TestPreAndPostLLMHooksBlockAndObserve(t *testing.T) {
	ruyiHome := t.TempDir()
	t.Setenv("RUYI_HOME", ruyiHome)
	var calls atomic.Int32
	srv := newRoutingTestServer(t, func(w http.ResponseWriter, _ *http.Request) {
		calls.Add(1)
		w.Header().Set("Content-Type", "text/event-stream")
		fmt.Fprint(w, "data: {\"choices\":[{\"delta\":{\"content\":\"ok\"}}]}\n\ndata: {\"choices\":[{\"delta\":{},\"finish_reason\":\"stop\"}],\"usage\":{\"prompt_tokens\":7,\"completion_tokens\":2}}\n\ndata: [DONE]\n\n")
	}, func(w http.ResponseWriter, _ *http.Request) {
		t.Error("backup must not be called")
		w.WriteHeader(http.StatusInternalServerError)
	}, nil)
	root := srv.roots[0]

	writeLLMHooks(t, ruyiHome, `{"hooks":[{"event":"preLLM","command":"cat >> pre-llm.jsonl; printf '\n' >> pre-llm.jsonl; printf 'blocked-at-pre-llm' >&2; exit 1"}]}`)
	resp := srv.Handle(context.Background(), routingCallReq("eff_llm_hook_block", "primary/m1"))
	if resp == nil || resp.Error != nil {
		t.Fatalf("llm.call rpc error: %+v", resp)
	}
	res := resp.Result.(map[string]any)
	if res["finishReason"] != "error" {
		t.Fatalf("finishReason=%v, want error: %+v", res["finishReason"], res)
	}
	failure, _ := res["failure"].(map[string]string)
	if failure["code"] != "HOOK_BLOCKED" || !strings.Contains(failure["message"], "blocked-at-pre-llm") {
		t.Fatalf("preLLM failure = %+v", res["failure"])
	}
	if calls.Load() != 0 {
		t.Fatalf("blocked preLLM must not reach provider, calls=%d", calls.Load())
	}
	raw, err := os.ReadFile(filepath.Join(root, "pre-llm.jsonl"))
	if err != nil {
		t.Fatalf("read preLLM payload: %v", err)
	}
	var prePayload hookPayload
	if err := json.Unmarshal([]byte(strings.TrimSpace(string(raw))), &prePayload); err != nil {
		t.Fatalf("decode preLLM payload: %v (%s)", err, string(raw))
	}
	if prePayload.Event != "preLLM" || prePayload.Model != "primary/m1" || prePayload.SessionID != "ses_routing" || prePayload.MessageCount != 1 || prePayload.ToolCount != 0 {
		t.Fatalf("preLLM payload = %+v", prePayload)
	}

	writeLLMHooks(t, ruyiHome, `{"hooks":[{"event":"preLLM","command":"exit 0"},{"event":"postLLM","command":"cat >> post-llm.jsonl; printf '\n' >> post-llm.jsonl"}]}`)
	resp = srv.Handle(context.Background(), routingCallReq("eff_llm_hook_ok", "primary/m1"))
	res = resp.Result.(map[string]any)
	if resp.Error != nil || res["finishReason"] != "stop" {
		t.Fatalf("llm.call with passing hooks failed: %+v", res)
	}
	if calls.Load() != 1 {
		t.Fatalf("provider calls=%d, want 1", calls.Load())
	}
	raw, err = os.ReadFile(filepath.Join(root, "post-llm.jsonl"))
	if err != nil {
		t.Fatalf("read postLLM payload: %v", err)
	}
	var postPayload hookPayload
	if err := json.Unmarshal([]byte(strings.TrimSpace(string(raw))), &postPayload); err != nil {
		t.Fatalf("decode postLLM payload: %v (%s)", err, string(raw))
	}
	if postPayload.Event != "postLLM" || postPayload.Model != "primary/m1" || postPayload.UsedModel != "primary/m1" ||
		postPayload.FinishReason != "stop" || postPayload.OK == nil || !*postPayload.OK || postPayload.InputTokens != 7 {
		t.Fatalf("postLLM payload = %+v", postPayload)
	}
}
