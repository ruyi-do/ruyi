SHELL := /bin/bash
GO ?= go
BLOOD_BIN ?= blood

.PHONY: test verify host-test contract-test invariants-test kernel-test kernel-build kernel-integration eval eval-live eval-live-dev eval-live-gate eval-live-check goals goals-full desktop-test bench p0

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

eval-live-check:
	@shopt -s nullglob; files=(tests/eval/live/results/*.json); if [ $${#files[@]} -eq 0 ]; then echo "No eval reports found under tests/eval/live/results/"; exit 1; fi; python3 tests/eval/live/compare_bench.py matrix --fail-on-violation "$${files[@]}"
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

test: host-test contract-test kernel-test

verify: host-test contract-test kernel-test eval
