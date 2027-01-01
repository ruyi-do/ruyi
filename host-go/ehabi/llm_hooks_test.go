package ehabi

import (
	"context"
	"encoding/json"
	"fmt"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"sync/atomic"
	"testing"

	"ruyi.local/host/provider"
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

func TestCompactSummarizeRunsLLMHooks(t *testing.T) {
	ruyiHome := t.TempDir()
	t.Setenv("RUYI_HOME", ruyiHome)
	var modelCalls atomic.Int32
	providerSrv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, _ *http.Request) {
		modelCalls.Add(1)
		w.Header().Set("Content-Type", "text/event-stream")
		fmt.Fprint(w, "data: {\"choices\":[{\"delta\":{\"content\":\"model summary\"},\"finish_reason\":\"stop\"}],\"usage\":{\"prompt_tokens\":9,\"completion_tokens\":3}}\n\ndata: [DONE]\n\n")
	}))
	defer providerSrv.Close()

	cfgPath := filepath.Join(t.TempDir(), "ruyi.json")
	cfgJSON, _ := json.Marshal(map[string]any{
		"providers": map[string]any{
			"p1": map[string]any{
				"name":         "Primary",
				"baseUrl":      providerSrv.URL,
				"authOptional": true,
				"models":       map[string]any{"m1": map[string]any{"name": "M1"}},
			},
		},
	})
	if err := os.WriteFile(cfgPath, cfgJSON, 0o600); err != nil {
		t.Fatal(err)
	}
	reg := provider.NewRegistry(provider.RegistryOptions{
		AuthFilePath: "/nonexistent/auth.json",
		ConfigPaths:  []string{cfgPath},
	})
	root := t.TempDir()
	srv := NewServer(Options{Providers: reg, WorkspaceRoots: []string{root}})
	initResp := srv.Handle(context.Background(), []byte(`{"jsonrpc":"2.0","id":1,"method":"ehabi.initialize","params":{"protocolVersion":"1","sessionId":"ses_compact_hooks"}}`))
	if initResp == nil || initResp.Error != nil {
		t.Fatalf("initialize failed: %+v", initResp)
	}
	req := []byte(`{"jsonrpc":"2.0","id":2,"method":"compact.summarize","params":{"texts":["alpha"],"model":"p1/m1"}}`)

	writeLLMHooks(t, ruyiHome, `{"hooks":[{"event":"preLLM","command":"cat >> pre-compact.jsonl; printf '\n' >> pre-compact.jsonl; printf 'blocked-compact' >&2; exit 1"}]}`)
	resp := srv.Handle(context.Background(), req)
	res := resp.Result.(map[string]any)
	if res["strategy"] != "mechanical" || !strings.Contains(fmt.Sprint(res["fallbackReason"]), "HOOK_BLOCKED") {
		t.Fatalf("blocked compact.summarize should fall back to mechanical summary: %+v", res)
	}
	if modelCalls.Load() != 0 {
		t.Fatalf("blocked preLLM must not call provider, calls=%d", modelCalls.Load())
	}
	raw, err := os.ReadFile(filepath.Join(root, "pre-compact.jsonl"))
	if err != nil {
		t.Fatalf("read preLLM payload: %v", err)
	}
	var prePayload hookPayload
	if err := json.Unmarshal([]byte(strings.TrimSpace(string(raw))), &prePayload); err != nil {
		t.Fatalf("decode preLLM payload: %v", err)
	}
	if prePayload.Event != "preLLM" || prePayload.Model != "p1/m1" || prePayload.SessionID != "ses_compact_hooks" ||
		prePayload.MessageCount != 1 || !strings.HasPrefix(prePayload.EffectID, "compact.summarize:") {
		t.Fatalf("compact preLLM payload = %+v", prePayload)
	}

	writeLLMHooks(t, ruyiHome, `{"hooks":[{"event":"preLLM","command":"exit 0"},{"event":"postLLM","command":"cat >> post-compact.jsonl; printf '\n' >> post-compact.jsonl"}]}`)
	resp = srv.Handle(context.Background(), req)
	res = resp.Result.(map[string]any)
	if res["strategy"] != "model" || res["summary"] != "model summary" {
		t.Fatalf("expected model summary with passing hooks, got %+v", res)
	}
	if modelCalls.Load() != 1 {
		t.Fatalf("provider calls=%d, want 1", modelCalls.Load())
	}
	raw, err = os.ReadFile(filepath.Join(root, "post-compact.jsonl"))
	if err != nil {
		t.Fatalf("read postLLM payload: %v", err)
	}
	var postPayload hookPayload
	if err := json.Unmarshal([]byte(strings.TrimSpace(string(raw))), &postPayload); err != nil {
		t.Fatalf("decode postLLM payload: %v", err)
	}
	if postPayload.Event != "postLLM" || postPayload.Model != "p1/m1" || postPayload.UsedModel != "p1/m1" ||
		postPayload.OK == nil || !*postPayload.OK || postPayload.InputTokens != 9 ||
		!strings.HasPrefix(postPayload.EffectID, "compact.summarize:") {
		t.Fatalf("compact postLLM payload = %+v", postPayload)
	}
}

func TestSubagentRunsLLMHooks(t *testing.T) {
	repo := initParallelSubagentRepo(t)
	ruyiHome := t.TempDir()
	t.Setenv("RUYI_HOME", ruyiHome)
	var modelCalls atomic.Int32
	srv, _, _, sess := newParallelSubagentTestServer(t, repo, func(w http.ResponseWriter, _ *http.Request) {
		modelCalls.Add(1)
		w.Header().Set("Content-Type", "text/event-stream")
		fmt.Fprint(w, "data: {\"choices\":[{\"delta\":{\"content\":\"done\"},\"finish_reason\":\"stop\"}],\"usage\":{\"prompt_tokens\":12,\"completion_tokens\":4}}\n\ndata: [DONE]\n\n")
	})
	req := ParallelSubagentsRequest{
		Model: "mock/m1",
		Tasks: []SubagentTask{{ID: "t1", Task: "summarize", Mode: "read"}},
	}

	writeLLMHooks(t, ruyiHome, `{"hooks":[{"event":"preLLM","command":"cat >> pre-sub.jsonl; printf '\n' >> pre-sub.jsonl; printf 'blocked-sub' >&2; exit 1"}]}`)
	res, err := srv.RunParallelSubagents(context.Background(), sess, req)
	if err != nil {
		t.Fatalf("RunParallelSubagents failed: %v", err)
	}
	if len(res.Results) != 1 || res.Results[0].OK || res.Results[0].Code != "HOOK_BLOCKED" {
		t.Fatalf("expected HOOK_BLOCKED subagent result, got %+v", res.Results)
	}
	if modelCalls.Load() != 0 {
		t.Fatalf("blocked preLLM must not call provider, calls=%d", modelCalls.Load())
	}
	raw, err := os.ReadFile(filepath.Join(repo, "pre-sub.jsonl"))
	if err != nil {
		t.Fatalf("read preLLM payload: %v", err)
	}
	var prePayload hookPayload
	if err := json.Unmarshal([]byte(strings.TrimSpace(string(raw))), &prePayload); err != nil {
		t.Fatalf("decode preLLM payload: %v", err)
	}
	if prePayload.Event != "preLLM" || prePayload.Model != "mock/m1" || prePayload.SessionID != sess ||
		prePayload.EffectID != "subagent-t1-step-1" || prePayload.MessageCount != 2 || prePayload.ToolCount == 0 {
		t.Fatalf("subagent preLLM payload = %+v", prePayload)
	}

	writeLLMHooks(t, ruyiHome, `{"hooks":[{"event":"preLLM","command":"exit 0"},{"event":"postLLM","command":"cat >> post-sub.jsonl; printf '\n' >> post-sub.jsonl"}]}`)
	res, err = srv.RunParallelSubagents(context.Background(), sess, req)
	if err != nil {
		t.Fatalf("RunParallelSubagents failed: %v", err)
	}
	if len(res.Results) != 1 || !res.Results[0].OK || res.Results[0].Text != "done" {
		t.Fatalf("expected successful subagent result, got %+v", res.Results)
	}
	if modelCalls.Load() != 1 {
		t.Fatalf("provider calls=%d, want 1", modelCalls.Load())
	}
	raw, err = os.ReadFile(filepath.Join(repo, "post-sub.jsonl"))
	if err != nil {
		t.Fatalf("read postLLM payload: %v", err)
	}
	var postPayload hookPayload
	if err := json.Unmarshal([]byte(strings.TrimSpace(string(raw))), &postPayload); err != nil {
		t.Fatalf("decode postLLM payload: %v", err)
	}
	if postPayload.Event != "postLLM" || postPayload.Model != "mock/m1" || postPayload.UsedModel != "mock/m1" ||
		postPayload.SessionID != sess || postPayload.EffectID != "subagent-t1-step-1" ||
		postPayload.OK == nil || !*postPayload.OK || postPayload.InputTokens != 12 {
		t.Fatalf("subagent postLLM payload = %+v", postPayload)
	}
}
