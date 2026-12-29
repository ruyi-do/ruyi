package main

import (
	"encoding/json"
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"time"
)

var oracleCommands = map[string]string{
	"dev-01": "cd host-go && go test -count=1 ./ehabi -run TestEhabiFsPatchCompactSummarizeAndLspQuery",
	"dev-02": "cd tests/go && go test -count=1 . -run '^TestContractsCatalogs$'",
	"dev-03": "cd host-go && go test -count=1 ./httpapi -run TestServerSessionsPromptAndSSEWithSQLite",
	"dev-04": "cd tests/go && go test -count=1 . -run '^TestContractsCatalogs$'",
	"dev-05": "cd tests/go && go test -count=1 . -run '^TestInvariant'",
	"dev-06": "cd host-go && go test -count=1 ./workspace -run TestResolvePathConfinementAndAtomicWrite",
	"dev-07": "cd host-go && go test -count=1 ./ehabi -run TestEhabiFsPatchCompactSummarizeAndLspQuery",
	"dev-08": "cd host-go && go test -count=1 ./ehabi -run TestEhabiSnapshotCreateAndRestore",
	"dev-09": "cd host-go && go test -count=1 ./ehabi -run TestRecoverSessionIsIdempotentAndReconcilesHashes",
	"dev-10": "cd host-go && go test -count=1 ./httpapi -run TestServerControlPlaneAndDeleteRestoreTrigger",
	"dev-11": "cd host-go && go test -count=1 ./ehabi -run TestEhabiFsPatchCompactSummarizeAndLspQuery",
	"dev-12": "cd host-go && go test -count=1 ./ehabi -run TestEhabiLlmCallStreamingToolCalls",
	"dev-13": "cd tests/go && go test -count=1 . -run '^TestInvariant'",
	"dev-14": "cd host-go && go test -count=1 ./ehabi -run TestEhabiPermissionAskBrokersAndPolicyDigest",
	"dev-15": "cd tests/go && go test -count=1 . -run '^TestPolicyFoldAndWildcardsContract$'",
	"dev-16": "cd host-go && go test -count=1 ./httpapi -run TestServerBrokerPolicyAndSnapshotEndpoints",
	"hold-01": "cd host-go && go test -count=1 ./ehabi -run TestEhabiShellExecBackgroundTimeoutAndNewFilePatch",
	"hold-02": "cd host-go && go test -count=1 ./capability -run TestVerifierRulesAndReplay",
	"hold-03": "cd host-go && go test -count=1 ./jobs -run TestJobManager",
	"hold-04": "cd host-go && go test -count=1 ./ehabi -run TestEhabiDryRunAndReplayModes",
	"hold-05": "cd host-go && go test -count=1 ./httpapi -run TestServerGCRevertAndControls",
	"hold-06": "cd host-go && go test -count=1 ./ehabi -run TestEhabiMcpListAndCall",
	"hold-07": "cd host-go && go test -count=1 ./lsp -run TestFrameDecoderByteSplitAndHeaderSpoofing",
	"hold-08": "cd host-go && go test -count=1 ./httpapi -run TestServerControlPlaneAndDeleteRestoreTrigger",
}

type task struct {
	ID       string `json:"id"`
	Split    string `json:"split"`
	Category string `json:"category"`
	Title    string `json:"title"`
	Oracle   string `json:"oracle"`
}

type taskFile struct {
	Tasks []task `json:"tasks"`
}

type result struct {
	ID         string  `json:"id"`
	Split      string  `json:"split"`
	Category   string  `json:"category"`
	Title      string  `json:"title"`
	Oracle     string  `json:"oracle"`
	Status     string  `json:"status"`
	DurationMs int64   `json:"durationMs"`
	Error      string  `json:"error,omitempty"`
}

type summary struct {
	Baseline      any      `json:"baseline"`
	Total         int      `json:"total"`
	Passed        int      `json:"passed"`
	Failed        int      `json:"failed"`
	PassRate      float64  `json:"passRate"`
	DevPassed     int      `json:"devPassed"`
	HoldoutPassed int      `json:"holdoutPassed"`
	Results       []result `json:"results"`
}

func findRoot() (string, error) {
	dir, err := os.Getwd()
	if err != nil {
		return "", err
	}
	for i := 0; i < 10; i++ {
		if _, err := os.Stat(filepath.Join(dir, "tests", "eval", "tasks.json")); err == nil {
			return dir, nil
		}
		parent := filepath.Dir(dir)
		if parent == dir {
			break
		}
		dir = parent
	}
	return "", fmt.Errorf("repository root not found")
}

func main() {
	root, err := findRoot()
	if err != nil {
		fmt.Fprintln(os.Stderr, err)
		os.Exit(1)
	}
	var dataset taskFile
	rawTasks, err := os.ReadFile(filepath.Join(root, "tests", "eval", "tasks.json"))
	if err != nil {
		fmt.Fprintln(os.Stderr, err)
		os.Exit(1)
	}
	if err := json.Unmarshal(rawTasks, &dataset); err != nil {
		fmt.Fprintln(os.Stderr, err)
		os.Exit(1)
	}
	var baseline any
	if rawLock, err := os.ReadFile(filepath.Join(root, "tests", "eval", "baseline.lock")); err == nil {
		_ = json.Unmarshal(rawLock, &baseline)
	}
	cache := map[string]struct {
		ok      bool
		cmdOut  string
		durMs   int64
	}{}
	results := make([]result, 0, len(dataset.Tasks))
	passed, failed, devPassed, holdoutPassed := 0, 0, 0, 0
	for _, item := range dataset.Tasks {
		cmdText, ok := oracleCommands[item.ID]
		if !ok {
			failed++
			results = append(results, result{ID: item.ID, Split: item.Split, Category: item.Category, Title: item.Title, Oracle: item.Oracle, Status: "fail", Error: "unmapped oracle"})
			continue
		}
		cached, seen := cache[cmdText]
		if !seen {
			start := time.Now()
			cmd := exec.Command("sh", "-c", cmdText)
			cmd.Dir = root
			out, err := cmd.CombinedOutput()
			outText := string(out)
			ok := err == nil && !strings.Contains(outText, "no tests to run") && !strings.Contains(outText, "no test files")
			cached = struct {
				ok     bool
				cmdOut string
				durMs  int64
			}{ok: ok, cmdOut: outText, durMs: time.Since(start).Milliseconds()}
			cache[cmdText] = cached
		}
		entry := result{ID: item.ID, Split: item.Split, Category: item.Category, Title: item.Title, Oracle: item.Oracle, DurationMs: cached.durMs}
		if cached.ok {
			entry.Status = "pass"
			passed++
			if item.Split == "dev" {
				devPassed++
			} else if item.Split == "holdout" {
				holdoutPassed++
			}
		} else {
			entry.Status = "fail"
			failed++
			out := cached.cmdOut
			if len(out) > 400 {
				out = out[:400]
			}
			entry.Error = out
		}
		results = append(results, entry)
	}
	total := len(dataset.Tasks)
	passRate := 0.0
	if total > 0 {
		passRate = float64(passed) / float64(total)
	}
	out := summary{Baseline: baseline, Total: total, Passed: passed, Failed: failed, PassRate: passRate, DevPassed: devPassed, HoldoutPassed: holdoutPassed, Results: results}
	encoded, _ := json.MarshalIndent(out, "", "  ")
	fmt.Println(string(encoded))
	if failed > 0 {
		os.Exit(1)
	}
}
