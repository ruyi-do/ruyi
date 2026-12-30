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
	"regexp"
	"strings"
	"sync"
	"testing"
	"time"

	"ruyi.local/host/eventstore"
	"ruyi.local/host/jobs"
	"ruyi.local/host/provider"
	"ruyi.local/host/snapshot"
)

var liveJobIDRe = regexp.MustCompile("job_[0-9a-f]{16}")

// TestRealBloodKernelJobTools pins the model-facing job control tools end to
// end: the kernel starts a background shell job, then polls it with job_output
// and terminates it with job_kill, minting ShellExec capabilities bound to the
// jobId resource with the right write scope.
func TestRealBloodKernelJobTools(t *testing.T) {
	kernelBin := filepath.Join("..", "..", ".probe-out", "ruyi_kernel")
	if _, err := os.Stat(kernelBin); err != nil {
		t.Skipf("ruyi_kernel not built at %s; skipping live job-tool test", kernelBin)
	}
	ws := t.TempDir()
	root, _ := filepath.EvalSymlinks(ws)

	jm := jobs.NewManager()
	var mu sync.Mutex
	round := 0
	ts := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		body, _ := io.ReadAll(r.Body)
		mu.Lock()
		n := round
		round++
		mu.Unlock()
		w.Header().Set("Content-Type", "text/event-stream")
		flusher, _ := w.(http.Flusher)
		var chunks []string
		switch n {
		case 0:
			args, _ := json.Marshal(map[string]any{"command": "echo job-output-marker; sleep 30", "background": true})
			chunks = sseToolCallChunks([][3]string{{"c1", "shell", string(args)}})
		case 1:
			jobID := ""
			if m := liveJobIDRe.Find(body); len(m) > 0 {
				jobID = string(m)
			}
			if jobID == "" {
				t.Errorf("round 1 request missing started job id: %s", string(body))
			} else {
				deadline := time.Now().Add(3 * time.Second)
				for time.Now().Before(deadline) {
					if sl, ok := jm.PeekOutput(jobID, 0, 4096); ok && strings.Contains(sl.Content, "job-output-marker") {
						break
					}
					time.Sleep(10 * time.Millisecond)
				}
			}
			args, _ := json.Marshal(map[string]any{"jobId": jobID, "offset": 0, "limit": 1024})
			chunks = sseToolCallChunks([][3]string{{"c2", "job_output", string(args)}})
		case 2:
			jobID := ""
			if m := liveJobIDRe.Find(body); len(m) > 0 {
				jobID = string(m)
			}
			if jobID == "" {
				t.Errorf("round 2 request missing job id: %s", string(body))
			}
			args, _ := json.Marshal(map[string]any{"jobId": jobID})
			chunks = sseToolCallChunks([][3]string{{"c3", "job_kill", string(args)}})
		default:
			chunks = []string{
				"data: {\"choices\":[{\"delta\":{\"content\":\"done\"}}]}\n\n",
				"data: {\"choices\":[{\"delta\":{},\"finish_reason\":\"stop\"}],\"usage\":{\"prompt_tokens\":5,\"completion_tokens\":2}}\n\n",
				"data: [DONE]\n\n",
			}
		}
		for _, c := range chunks {
			fmt.Fprint(w, c)
			flusher.Flush()
		}
	}))
	defer ts.Close()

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
	reg := provider.NewRegistry(provider.RegistryOptions{AuthFilePath: "/nonexistent/auth.json", ConfigPaths: []string{cfgPath}, DefaultModel: "local/mock-1"})
	store, err := eventstore.Open(":memory:")
	if err != nil {
		t.Fatal(err)
	}
	defer store.Close()
	if _, err := store.OpenSession("ses_job_live", []string{root}, ModeReal); err != nil {
		t.Fatal(err)
	}
	if _, err := store.Append("ses_job_live", []eventstore.EventInput{{
		Type: "permission/rule-added",
		Data: map[string]any{"ruleId": "rule_job_live", "action": "shell", "resource": "echo job-output-marker; sleep 30"},
	}}); err != nil {
		t.Fatal(err)
	}
	sm := NewSessionManager(store, reg, snapshot.New(t.TempDir()), kernelBin, "local/mock-1")
	sm.Jobs = jm
	if err := sm.StartSession(context.Background(), "ses_job_live", []string{root}, "local/mock-1"); err != nil {
		t.Fatal(err)
	}
	defer sm.StopAll()

	if _, _, err := store.AdmitInput("ses_job_live", "steer", "prompt", "job1", map[string]string{"text": "run a background job and poll it"}); err != nil {
		t.Fatal(err)
	}
	deadline := time.Now().Add(15 * time.Second)
	for time.Now().Before(deadline) {
		evs, _ := store.ReadAfter("ses_job_live", -1)
		ended := 0
		for _, ev := range evs {
			if ev.Type == "turn/end" {
				ended++
			}
		}
		if ended >= 1 {
			break
		}
		time.Sleep(25 * time.Millisecond)
	}
	evs, _ := store.ReadAfter("ses_job_live", -1)

	var callNames []string
	resultText := map[string]string{}
	type capInfo struct {
		op       string
		resource string
		write    bool
	}
	caps := map[string]capInfo{}
	for _, ev := range evs {
		var data map[string]any
		_ = json.Unmarshal(ev.Data, &data)
		switch ev.Type {
		case "tool/call":
			if name, ok := data["name"].(string); ok {
				callNames = append(callNames, name)
			}
		case "tool/result":
			if cid, ok := data["callId"].(string); ok {
				if msg, ok := data["message"].(map[string]any); ok {
					if cts, ok := msg["content"].([]any); ok {
						for _, ct := range cts {
							if m, ok := ct.(map[string]any); ok && m["type"] == "text" {
								resultText[cid] += fmt.Sprint(m["text"])
							}
						}
					}
				}
			}
		case "effect/intent":
			if data["kind"] != "ShellExec" {
				continue
			}
			capMap, ok := data["capability"].(map[string]any)
			if !ok {
				continue
			}
			ops, _ := capMap["ops"].([]any)
			resources, _ := capMap["resources"].([]any)
			if len(ops) == 0 || len(resources) == 0 {
				continue
			}
			op, _ := ops[0].(string)
			res, _ := resources[0].(string)
			if op == "exec" {
				continue
			}
			write, _ := capMap["write"].(bool)
			caps[op] = capInfo{op: op, resource: res, write: write}
		}
	}
	wantCalls := []string{"shell", "job_output", "job_kill"}
	if len(callNames) != len(wantCalls) {
		t.Fatalf("tool/call names = %v, want %v", callNames, wantCalls)
	}
	for i, want := range wantCalls {
		if callNames[i] != want {
			t.Fatalf("tool/call names = %v, want %v", callNames, wantCalls)
		}
	}
	outText := resultText["c2"]
	if !strings.Contains(outText, "job-output-marker") || !strings.Contains(outText, "status=running") ||
		!strings.Contains(outText, "offset=0") || !strings.Contains(outText, "nextOffset=") {
		t.Fatalf("job_output result missing status/output/offsets: %q", outText)
	}
	killText := resultText["c3"]
	if !strings.Contains(killText, "status=killed") || !strings.Contains(killText, "killed=true") {
		t.Fatalf("job_kill result missing killed status: %q", killText)
	}
	outCap, ok := caps["job_output"]
	if !ok || outCap.write != false || !liveJobIDRe.MatchString(outCap.resource) {
		t.Fatalf("job_output capability mismatch: %+v (all=%+v)", outCap, caps)
	}
	killCap, ok := caps["job_kill"]
	if !ok || killCap.write != true || killCap.resource != outCap.resource {
		t.Fatalf("job_kill capability mismatch: %+v (out=%+v)", killCap, outCap)
	}
	if jm.ActiveCount("ses_job_live") != 0 {
		t.Fatalf("expected no active jobs after live job_kill, remaining=%d", jm.ActiveCount("ses_job_live"))
	}
}
