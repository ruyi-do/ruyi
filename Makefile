SHELL := /bin/bash
GO ?= go
BLOOD_BIN ?= blood

.PHONY: test verify host-test contract-test invariants-test kernel-test kernel-build kernel-integration eval eval-live goals goals-full desktop-test bench p0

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
