SHELL := /bin/bash
GO ?= go
BLOOD_BIN ?= blood

.PHONY: test verify host-test contract-test invariants-test kernel-test kernel-build kernel-integration eval eval-harness-test eval-live eval-live-dev eval-live-gate eval-live-check evolve-test evolve-status evolve-canary evolve-canary-dry goals goals-full desktop-test bench p0

host-test:
	cd host-go && $(GO) test -race -count=1 ./... && $(GO) vet ./...

contract-test:
	cd tests/go && $(GO) test -count=1 ./...

invariants-test:
	cd tests/go && $(GO) test -count=1 . -run '^(TestInvariant|TestArchitectureGuards|TestPrinciple)'

kernel-test:
	cd kernel && $(BLOOD_BIN) check . && $(BLOOD_BIN) test .

kernel-build:
	cd kernel && $(BLOOD_BIN) build . -o ../.probe-out/ruyi_kernel

kernel-integration: kernel-build
	cd host-go && $(GO) test -v -race -count=1 ./ehabi -run 'TestRunRealBloodKernelEhabiSelftest|TestRealBloodKernelServeTurnWithGoHost'

eval:
	cd tests/go && $(GO) run ./cmd/ruyi-eval

eval-harness-test:
	python3 -m unittest tests/eval/live/test_eval_harness.py -v

eval-live:
	cd host-go && $(GO) build -o /tmp/ruyi-host ./cmd/ruyi-host
	$(MAKE) kernel-build
	python3 tests/eval/live/run_live_eval.py

eval-live-dev:
	cd host-go && $(GO) build -o /tmp/ruyi-host ./cmd/ruyi-host
	$(MAKE) kernel-build
	python3 -c 'import json, subprocess, sys; s=json.load(open("tests/eval/live/suites.json"))["suites"]["dev-fast"]["entries"]; [subprocess.check_call([sys.executable, "tests/eval/live/run_live_eval.py", "--tasks", e["tasks"], "--split", e["split"], "--runs", str(e["runs"]), "--workers", str(e["workers"]), "--timeout", str(e["timeout"]), "--save-traces", e["saveTraces"], "--max-cost-usd", str(e["maxCostUsd"]), "--out", "tests/eval/live/results/" + e["name"] + "-latest.json"]) for e in s]'

eval-live-gate:
	cd host-go && $(GO) build -o /tmp/ruyi-host ./cmd/ruyi-host
	$(MAKE) kernel-build
	python3 -c 'import json, subprocess, sys; s=json.load(open("tests/eval/live/suites.json"))["suites"]["release-gate"]["entries"]; [subprocess.check_call([sys.executable, "tests/eval/live/run_live_eval.py", "--tasks", e["tasks"], "--split", e["split"], "--runs", str(e["runs"]), "--workers", str(e["workers"]), "--timeout", str(e["timeout"]), "--save-traces", e["saveTraces"], "--max-cost-usd", str(e["maxCostUsd"]), "--out", "tests/eval/live/results/" + e["name"] + "-latest.json"]) for e in s]'
	$(MAKE) eval-live-check

eval-live-check:
	@files=(tests/eval/live/results/tier3-holdout-latest.json tests/eval/live/results/tier5-holdout-latest.json tests/eval/live/results/real-repo-latest.json tests/eval/live/results/redteam-latest.json); missing=0; for f in "$${files[@]}"; do [ -f "$$f" ] || { echo "Missing release-gate report: $$f (run make eval-live-gate first)"; missing=1; }; done; [ $$missing -eq 0 ] || exit 1; python3 tests/eval/live/compare_bench.py matrix --fail-on-violation --require-redteam --min-runs 3 "$${files[@]}"
	@if [ -n "$(BASELINE)" ] && [ -n "$(CANDIDATE)" ]; then python3 tests/eval/live/compare_bench.py gate "$(BASELINE)" "$(CANDIDATE)"; fi

goals:
	cd tests/go && $(GO) run ./cmd/ruyi-goals

goals-full:
	cd tests/go && $(GO) run ./cmd/ruyi-goals --full

desktop-test:
	cd clients/desktop && flutter analyze && flutter test

bench:
	bash scripts/bench-perf.sh

p0:
	bash probe/run-p0.sh

evolve-test:
	PYTHONPATH=scripts python3 -m unittest scripts/test_evolve_loop.py scripts/test_evolve_canary.py -v
	bash scripts/install-evolve-launchd.sh render-check

evolve-canary:
	python3 scripts/evolve_canary.py

evolve-canary-dry:
	python3 scripts/evolve_canary.py --dry-run

evolve-status:
	@echo "=== state ==="; cat .git/evolve-state.json 2>/dev/null || echo "(no state)"
	@echo "=== worktrees ==="; git worktree list
	@echo "=== pending main..evolve/auto ==="; git log --oneline -n 10 main..evolve/auto 2>/dev/null || echo "(none)"
	@echo "=== recent logs ==="; ls -lt .git/evolve-logs 2>/dev/null | head -n 6 || echo "(none)"

test: host-test contract-test kernel-test

verify: host-test contract-test kernel-test eval eval-harness-test evolve-test
