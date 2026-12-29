package main

import (
	"encoding/json"
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
	"regexp"
	"strconv"
	"strings"
	"time"
)

type options struct {
	full, fast, json, skipDesktop, skipKernel, requireAll bool
}

type check struct {
	Subsystem   string         `json:"subsystem"`
	ID          string         `json:"id"`
	Description string         `json:"description"`
	Status      string         `json:"status"`
	DurationMs  int64          `json:"durationMs"`
	Metrics     map[string]any `json:"metrics,omitempty"`
	Reason      string         `json:"reason,omitempty"`
	Error       string         `json:"error,omitempty"`
}

type summaryOut struct {
	Mode           string         `json:"mode"`
	OK             bool           `json:"ok"`
	Counts         map[string]int `json:"counts"`
	TotalDuration  int64          `json:"totalDurationMs"`
	Metadata       map[string]any `json:"metadata"`
	Checks         []check        `json:"checks"`
}

func usage() {
	fmt.Print(`Usage: go run ./cmd/ruyi-goals [options]   (or: make goals)

Options:
  --full          Include 24-task eval oracles and Blood <-> Go live integration
  --fast          Skip -race and Flutter tests (run static + fast unit checks)
  --json          Print machine-readable JSON scorecard
  --skip-desktop  Skip Flutter desktop checks
  --skip-kernel   Skip Blood kernel checks
  --require-all   Fail if any optional toolchain (blood, flutter, go) is missing or skipped
`)
}

func main() {
	opts := options{}
	for _, arg := range os.Args[1:] {
		switch arg {
		case "--full":
			opts.full = true
		case "--fast":
			opts.fast = true
		case "--json":
			opts.json = true
		case "--skip-desktop":
			opts.skipDesktop = true
		case "--skip-kernel":
			opts.skipKernel = true
		case "--require-all":
			opts.requireAll = true
		case "--help", "-h":
			usage()
			return
		default:
			fmt.Fprintf(os.Stderr, "unknown option: %s\n", arg)
			os.Exit(2)
		}
	}
	if opts.full {
		opts.fast = false
	}
	root, err := findRoot()
	if err != nil {
		fmt.Fprintln(os.Stderr, err)
		os.Exit(1)
	}
	home, _ := os.UserHomeDir()
	bloodBin := resolveExecutable(os.Getenv("BLOOD_BIN"), []string{"blood"}, []string{filepath.Join(home, ".blood", "bin", "blood")})
	goBin := resolveExecutable(os.Getenv("GO_BIN"), []string{"go"}, nil)
	flutterBin := resolveExecutable(os.Getenv("FLUTTER_BIN"), []string{"flutter"}, []string{filepath.Join(home, "fvm", "default", "bin", "flutter")})

	checks := []check{}
	add := func(subsystem, id, description, status string, dur int64, metrics map[string]any, reason, errText string) {
		checks = append(checks, check{Subsystem: subsystem, ID: id, Description: description, Status: status, DurationMs: dur, Metrics: metrics, Reason: reason, Error: errText})
	}
	run := func(cmd string, cwd string, env []string) (bool, string, int64) {
		start := time.Now()
		c := exec.Command("sh", "-c", cmd)
		c.Dir = cwd
		c.Env = append(os.Environ(), env...)
		out, err := c.CombinedOutput()
		return err == nil, strings.TrimSpace(string(out)), time.Since(start).Milliseconds()
	}
	execCheck := func(subsystem, id, description, cmd string, cwd string, env []string, parse func(string) map[string]any) {
		ok, out, dur := run(cmd, cwd, env)
		status := "pass"
		errText := ""
		if !ok {
			status = "fail"
			lines := strings.Split(out, "\n")
			if len(lines) > 12 {
				lines = lines[len(lines)-12:]
			}
			errText = strings.Join(lines, "\n")
		}
		var metrics map[string]any
		if parse != nil && ok {
			metrics = parse(out)
		}
		add(subsystem, id, description, status, dur, metrics, "", errText)
	}
	skipCheck := func(subsystem, id, description, reason string) {
		status := "skip"
		errText := ""
		if opts.requireAll {
			status = "fail"
			errText = reason
		}
		add(subsystem, id, description, status, 0, nil, reason, errText)
	}
	goTestCommand := func(pattern string) string {
		if goBin == "" {
			return ""
		}
		if pattern == "" {
			return "cd tests/go && \"" + goBin + "\" test -count=1 ./..."
		}
		return "cd tests/go && \"" + goBin + "\" test -count=1 . -run '" + pattern + "'"
	}
	parseGoPackages := func(out string) map[string]any {
		passed := len(regexp.MustCompile(`(?m)^ok\s+\S+`).FindAllString(out, -1))
		failed := len(regexp.MustCompile(`(?m)^FAIL\s+\S+`).FindAllString(out, -1))
		if passed == 0 && failed == 0 {
			return nil
		}
		return map[string]any{"packagesPassed": passed, "packagesFailed": failed}
	}

	// 1. Shared contracts (language-neutral JSON + Go spec tests).
	if goBin == "" {
		skipCheck("protocol", "spec-vectors", "Go contract tests (catalog/policy revision/fold/revert/limits)", "go binary not found")
	} else {
		execCheck("protocol", "spec-vectors", "Go contract tests (catalog/policy revision/fold/revert/limits)",
			goTestCommand("TestContracts|TestPolicyRevision|TestPolicyFold|TestLimitsAndRevert"), root, nil, parseGoPackages)
	}

	// 2. Invariants & architecture guards (tests/go).
	if goBin == "" {
		skipCheck("invariants", "core-invariants", "Append-only SQLite, path confinement, policy revision, wildcards, recovery, blob, revert", "go binary not found")
		skipCheck("invariants", "architecture-guards", "A0-A7 guards (no host/, retired TS, Go DAG, 21/21 EHABI, 8 tables/2 triggers, MITNC-1.0, desktop-only)", "go binary not found")
		skipCheck("invariants", "principle-guards", "Durable design principles (dependencies, kernel isolation, modes, desktop statelessness)", "go binary not found")
	} else {
		execCheck("invariants", "core-invariants", "Append-only SQLite, path confinement, policy revision, wildcards, recovery, blob, revert", goTestCommand("^TestInvariant"), root, nil, parseGoPackages)
		execCheck("invariants", "architecture-guards", "A0-A7 guards (no host/, retired TS, Go DAG, 21/21 EHABI, 8 tables/2 triggers, MITNC-1.0, desktop-only)", goTestCommand("^TestArchitectureGuards$"), root, nil, parseGoPackages)
		execCheck("invariants", "principle-guards", "Durable design principles (dependencies, kernel isolation, modes, desktop statelessness)", goTestCommand("^TestPrinciple"), root, nil, parseGoPackages)
	}

	// 3. Production Go host.
	hostDir := filepath.Join(root, "host-go")
	if goBin == "" {
		skipCheck("host-go", "host-go-vet", "Go static vet", "go binary not found")
		skipCheck("host-go", "host-go-tests", "Go unit/race test suite", "go binary not found")
	} else {
		execCheck("host-go", "host-go-vet", "Go vet across all host packages", `"`+goBin+`" vet ./...`, hostDir, nil, nil)
		desc := "Go test suite with -race detector"
		cmd := `"` + goBin + `" test -race -count=1 ./...`
		if opts.fast {
			desc = "Go test suite (no -race in --fast)"
			cmd = `"` + goBin + `" test -count=1 ./...`
		}
		execCheck("host-go", "host-go-tests", desc, cmd, hostDir, nil, parseGoPackages)
	}

	// 4. Deterministic kernel.
	if opts.skipKernel {
		skipCheck("kernel", "kernel-unit", "Blood check & unit tests", "skipped via --skip-kernel")
	} else if bloodBin == "" {
		skipCheck("kernel", "kernel-unit", "Blood check & unit tests", "blood binary not found (set BLOOD_BIN or install to ~/.blood/bin/blood)")
	} else {
		parseBlood := func(out string) map[string]any {
			m := regexp.MustCompile(`picked=(\d+)\s+executed=\d+\s+passed=(\d+)\s+failed=(\d+)\s+skipped=(\d+)`).FindStringSubmatch(out)
			if m == nil {
				return nil
			}
			total, _ := strconv.Atoi(m[1])
			passed, _ := strconv.Atoi(m[2])
			failed, _ := strconv.Atoi(m[3])
			skipped, _ := strconv.Atoi(m[4])
			return map[string]any{"total": total, "passed": passed, "failed": failed, "skipped": skipped}
		}
		execCheck("kernel", "kernel-unit", "Blood typecheck and kernel unit tests",
			`"`+bloodBin+`" check . && "`+bloodBin+`" test .`, filepath.Join(root, "kernel"), nil, parseBlood)
		if opts.full {
			if goBin == "" {
				skipCheck("kernel", "kernel-integration", "Blood kernel <-> Go host EHABI selftest and live turn integration", "go binary not found")
			} else {
				cmd := `cd kernel && "` + bloodBin + `" build . -o ../.probe-out/ruyi_kernel && cd ../host-go && "` + goBin + `" test -v -race -count=1 ./ehabi -run 'TestRunRealBloodKernelEhabiSelftest|TestRealBloodKernelServeTurnWithGoHost'`
				execCheck("kernel", "kernel-integration", "Blood kernel <-> Go host EHABI selftest and live turn integration", cmd, root, nil, nil)
			}
		}
	}

	// 5. Desktop workbench.
	if opts.skipDesktop {
		skipCheck("desktop", "desktop-analyze", "Flutter static analysis", "skipped via --skip-desktop")
		if !opts.fast {
			skipCheck("desktop", "desktop-tests", "Flutter widget & API client tests", "skipped via --skip-desktop")
		}
	} else if flutterBin == "" {
		skipCheck("desktop", "desktop-analyze", "Flutter static analysis", "flutter binary not found")
		if !opts.fast {
			skipCheck("desktop", "desktop-tests", "Flutter widget & API client tests", "flutter binary not found")
		}
	} else {
		desktopDir := filepath.Join(root, "clients", "desktop")
		execCheck("desktop", "desktop-analyze", "Flutter static analyzer (clients/desktop)", `"`+flutterBin+`" analyze`, desktopDir, nil, nil)
		if !opts.fast {
			parseFlutter := func(out string) map[string]any {
				matches := regexp.MustCompile(`\+(\d+)(?:\s+-(\d+))?:`).FindAllStringSubmatch(out, -1)
				if len(matches) == 0 {
					return nil
				}
				last := matches[len(matches)-1]
				passed, _ := strconv.Atoi(last[1])
				failed := 0
				if last[2] != "" {
					failed, _ = strconv.Atoi(last[2])
				}
				return map[string]any{"passed": passed, "failed": failed}
			}
			execCheck("desktop", "desktop-tests", "Flutter unit & widget tests (clients/desktop)", `"`+flutterBin+`" test`, desktopDir, nil, parseFlutter)
		}
	}

	// 6. 24-task eval suite (full mode).
	if opts.full {
		if goBin == "" {
			skipCheck("eval", "eval-oracles", "24-task local oracle suite (16 dev / 8 holdout)", "go binary not found")
		} else {
			parseEval := func(out string) map[string]any {
				var data map[string]any
				if json.Unmarshal([]byte(out), &data) != nil {
					return nil
				}
				return map[string]any{"total": data["total"], "passed": data["passed"], "failed": data["failed"], "passRate": data["passRate"], "devPassed": data["devPassed"], "holdoutPassed": data["holdoutPassed"]}
			}
			execCheck("eval", "eval-oracles", "24-task local oracle suite (16 dev / 8 holdout)",
				`cd tests/go && "`+goBin+`" run ./cmd/ruyi-eval`, root, nil, parseEval)
		}
	}

	passed, failed, skipped := 0, 0, 0
	var totalDur int64
	subsystems := []string{}
	seenSub := map[string]bool{}
	for _, c := range checks {
		totalDur += c.DurationMs
		switch c.Status {
		case "pass":
			passed++
		case "fail":
			failed++
		case "skip":
			skipped++
		}
		if !seenSub[c.Subsystem] {
			seenSub[c.Subsystem] = true
			subsystems = append(subsystems, c.Subsystem)
		}
	}
	mode := "standard"
	if opts.full {
		mode = "full"
	} else if opts.fast {
		mode = "fast"
	}
	summary := summaryOut{
		Mode: mode, OK: failed == 0,
		Counts: map[string]int{"total": len(checks), "passed": passed, "failed": failed, "skipped": skipped},
		TotalDuration: totalDur,
		Metadata: map[string]any{
			"g1Probe": readG1(root), "baselineLock": readJSON(root, "tests/eval/baseline.lock"),
			"deliverablesAudit": readDeliverables(root),
		},
		Checks: checks,
	}
	if opts.json {
		raw, _ := json.MarshalIndent(summary, "", "  ")
		fmt.Println(string(raw))
	} else {
		fmt.Printf("\nruyi Project & Subsystem Goals Scorecard (%s)\n", summary.Mode)
		fmt.Println("======================================================")
		for _, sub := range subsystems {
			fmt.Printf("\n[%s]\n", sub)
			for _, c := range checks {
				if c.Subsystem != sub {
					continue
				}
				icon := "FAIL"
				if c.Status == "pass" {
					icon = "PASS"
				} else if c.Status == "skip" {
					icon = "SKIP"
				}
				metricStr := ""
				if len(c.Metrics) > 0 {
					parts := []string{}
					for k, v := range c.Metrics {
						parts = append(parts, fmt.Sprintf("%s=%v", k, v))
					}
					metricStr = " (" + strings.Join(parts, ", ") + ")"
				}
				reasonStr := ""
				if c.Reason != "" {
					reasonStr = " — " + c.Reason
				}
				fmt.Printf("  %-4s %-20s %.2fs%s%s\n", icon, c.ID, float64(c.DurationMs)/1000, metricStr, reasonStr)
				if c.Error != "" {
					fmt.Printf("       error: %s\n", strings.ReplaceAll(c.Error, "\n", "\n       "))
				}
			}
		}
		if g1, ok := summary.Metadata["g1Probe"].(map[string]string); ok && len(g1) > 0 {
			fmt.Printf("\n[Readiness Metadata]\n  G1 P0 Probe : %s (%s; %s)\n", g1["overall"], g1["platform"], g1["detail"])
		}
		if lock, ok := summary.Metadata["baselineLock"].(map[string]any); ok && len(lock) > 0 {
			fmt.Printf("  Eval Lock   : %v (model=%v, profile=%v)\n", lock["status"], lock["model"], lock["apiProfileVersion"])
		}
		if audit, ok := summary.Metadata["deliverablesAudit"].(map[string]int); ok {
			fmt.Printf("  Milestones  : %d done [x], %d partial [~], %d not-started [ ]\n", audit["done"], audit["partial"], audit["notStarted"])
		}
		fmt.Printf("\nSummary: %d/%d passed, %d failed, %d skipped (%.2fs)\n", passed, len(checks), failed, skipped, float64(totalDur)/1000)
	}
	if summary.OK {
		os.Exit(0)
	}
	os.Exit(1)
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

func resolveExecutable(explicit string, names []string, fallbacks []string) string {
	if explicit != "" {
		if info, err := os.Stat(explicit); err == nil && !info.IsDir() {
			return explicit
		}
	}
	for _, name := range names {
		if path, err := exec.LookPath(name); err == nil {
			return path
		}
	}
	for _, candidate := range fallbacks {
		if candidate == "" {
			continue
		}
		if info, err := os.Stat(candidate); err == nil && !info.IsDir() {
			return candidate
		}
	}
	return ""
}

func readJSON(root, rel string) any {
	raw, err := os.ReadFile(filepath.Join(root, rel))
	if err != nil {
		return nil
	}
	var v any
	if json.Unmarshal(raw, &v) != nil {
		return nil
	}
	return v
}

func readDeliverables(root string) map[string]int {
	raw, err := os.ReadFile(filepath.Join(root, "docs", "audit", "remaining-deliverables.md"))
	if err != nil {
		return nil
	}
	text := string(raw)
	return map[string]int{
		"done":       strings.Count(text, "\n- [x] ") + prefixCount(text, "- [x] "),
		"partial":    strings.Count(text, "\n- [~] ") + prefixCount(text, "- [~] "),
		"notStarted": strings.Count(text, "\n- [ ] ") + prefixCount(text, "- [ ] "),
	}
}

func prefixCount(text, prefix string) int {
	if strings.HasPrefix(text, prefix) {
		return 1
	}
	return 0
}

func readG1(root string) map[string]string {
	raw, err := os.ReadFile(filepath.Join(root, "docs", "gates", "G1.md"))
	if err != nil {
		return nil
	}
	text := string(raw)
	overall := regexp.MustCompile(`Overall:\s+\*\*([A-Z]+)\*\*\s+\(([^)]+)\)`).FindStringSubmatch(text)
	platform := regexp.MustCompile(`Platform:\s+(.+)`).FindStringSubmatch(text)
	if overall == nil || platform == nil {
		return nil
	}
	return map[string]string{"overall": overall[1], "platform": strings.TrimSpace(platform[1]), "detail": overall[2]}
}
