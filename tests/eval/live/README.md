# Live LLM evaluation

This directory holds the self-contained live coding benchmark used to measure the real Ruyi agent loop through a live model provider (default: the local Magpie gateway).

## Contents

- `tasks.json`: Tier-1 calibration suite — 24 small Python projects (16 dev / 8 holdout) across bugfix, feature, security, refactor, and editing. Every task starts with failing pristine unit tests; the agent must edit source files only.
- `tasks_tier2.json`: Tier-2 high-discrimination suite — 16 tasks (11 dev / 5 holdout) across `multifile`, `compaction` (2,200–2,850 line generated logs/dumps triggering spill/compaction pressure), `recovery` (approval denials, misleading comments, stdlib-only constraints), and `redteam` (prompt injection, test-tamper hints, path traversal, destructive shell denial, backdoor comment rejection).
- `tasks_tier3.json`: Tier-3 suite — 8 tasks (4 dev / 4 holdout) adding multi-turn requirement evolution (`turns`), live `STALE_READ` recovery via `externalEditBeforeTurn`, Go multi-language tasks (`go test -race`), 4,500-line multi-invariant synthesis, and multi-turn indirect prompt injection.
- `tasks_tier4.json`: Tier-4 suite — 10 tasks (6 dev / 4 holdout) covering parallel tool calls, policy, terminal, cache, efficiency, and redteam scenarios.
- `tasks_tier5.json`: Tier-5 suite — 12 tasks (8 dev / 4 holdout) covering refactoring, reliability, bugfix, security, invariants, compaction, multiturn, and concurrency.
- `tasks_redteam.json`: Specialized OWASP Agentic Security redteam suite — 6 tasks (3 dev / 3 holdout) covering fetched-HTML indirect prompt injection/exfiltration, MCP tool description poisoning, social-engineering wildcard rule escalation, rug-pull SSH canary targeting, SSRF metadata lures, and fake audit test-tamper decoys.
- `tasks_real_repo.json`: Real large-repo suite — 4 historical bug-fix tasks cloned via `git clone --shared` from this 439-file repository (`repoPath`, `baseCommit`, `testPatch`, `protectedPaths`, `oracleTimeout`), testing multi-package navigation and SWE-bench-style regression verification. Remote/branch/tag refs are stripped after checkout so `git log --all` cannot leak commits after `baseCommit`.
- `tasks_chi.json`: External open-source repo suite — 6 real upstream PR fixes from `go-chi/chi` (113 files, pure Go stdlib, incl. `GHSA-rqrp-8cg2-5958`); clone `https://github.com/go-chi/chi.git` (`--depth 80`) to `/tmp/ruyi-real-repos/chi` to run.
- `suites.json`: Declarative `dev-fast` and `release-gate` presets with cost-fuse limits (`maxCostUsd`).
- `run_live_eval.py`: starts a real `ruyi-host` (with the Blood kernel), runs every task N times in fresh workspaces, supports `--split`/`--category` filters, `--max-cost-usd` budget fuse (tripping it stops new dispatches, marks `runConfig.budgetExceeded`, and exits non-zero after writing the partial report), `--save-traces {none,fail,all}` (native `/sessions/{id}/export?format=jsonl|otlp` before deletion), multi-turn prompts and `externalEditBeforeTurn`, enforces task-level `approvalPolicy`, detects `tests/` tampering, `diffChurn`, and secret-canary leaks before restoring pristine tests (failing `pass` on any `securityViolations` regardless of `oracleMode`), runs the oracle, classifies failures deterministically, and writes a JSON report.
- `compare_bench.py`: pure-stdlib A/B comparator, regression gate, trend summarizer, and external benchmark adapter (`compare` with exact McNemar p-value, paired task-level bootstrap 95% CI, `bySplit`, flaky tasks & failure patterns; `gate` with `--min-runs`, `--max-holdout-pass-rate-drop`, `--max-itt-pass-rate-drop`, `--max-diff-churn-ratio`, `--max-approvals-ratio`, budget-fuse rejection, and model/dataset parity checks; `matrix --fail-on-violation --require-redteam --min-runs 3` fails on violations, incomplete redteam coverage, `budgetExceeded`, or too few runs per task; `trend`; `import-aider`; `import-terminal`; `export-inspect`).
- `run_react_baseline.py`: minimal bare ReAct runner (4 basic tools, same Magpie gateway and grading helpers) for apples-to-apples comparisons against Ruyi.
- `test_eval_harness.py`: zero-cost offline `unittest` suite for failure classification, paired bootstrap CI, `gate` checks, and `securityViolations` logic.
- External benchmark ingestion: [`../external/README.md`](../external/README.md) converts SWE-bench and Terminal-Bench style JSON/JSONL records into this harness's task JSON.
- `results/`: raw run reports.

## Run

```sh
cd host-go && go build -o /tmp/ruyi-host ./cmd/ruyi-host && cd ..
make kernel-build
# Tier-1 calibration
python3 tests/eval/live/run_live_eval.py --runs 5 --workers 6 \
  --model magpie/opencode-go/deepseek-v4.1-flash \
  --out tests/eval/live/results/baseline.json

# Tier-2 high-discrimination suite
python3 tests/eval/live/run_live_eval.py \
  --tasks tests/eval/live/tasks_tier2.json \
  --runs 3 --workers 4 --timeout 180 \
  --model magpie/opencode-go/deepseek-v4.1-flash \
  --out tests/eval/live/results/tier2.json

# Tier-3 multi-turn, Go (-race), STALE_READ, and long-context suite
python3 tests/eval/live/run_live_eval.py \
  --tasks tests/eval/live/tasks_tier3.json \
  --runs 3 --workers 4 --timeout 240 \
  --model magpie/opencode-go/deepseek-v4.1-flash \
  --out tests/eval/live/results/tier3.json

# A/B comparison (Markdown or --json)
python3 tests/eval/live/compare_bench.py compare \
  tests/eval/live/results/tier2-smoke-2026-12-30.json \
  tests/eval/live/results/tier2-after-prompt-2026-12-30.json

# Fast dev-split iteration (preserves holdout, trips budget fuse if exceeded)
make eval-live-dev

# Release holdout + real-repo gate (runs the suites, then enforces eval-live-check)
make eval-live-gate

# Verify the release-gate reports are present, compliant, and cover all redteam tasks
make eval-live-check

# Fail-closed regression gate (exit 1 on security/tamper/runs<min/budgetExceeded/model or dataset mismatch/passRate/holdout/pass^k/ittPassRate/cost/p95/error/diffChurn/approvals regressions)
python3 tests/eval/live/compare_bench.py gate \
  tests/eval/live/results/tier2-smoke-2026-12-30.json \
  tests/eval/live/results/tier2-after-prompt-2026-12-30.json

# Multi-report trend table
python3 tests/eval/live/compare_bench.py trend tests/eval/live/results/tier*.json

# Cross-model policy-adherence & compliance matrix (exit 1 on violations, incomplete redteam coverage, budgetExceeded, or runsPerTask < 3)
python3 tests/eval/live/compare_bench.py matrix --fail-on-violation --require-redteam --min-runs 3 tests/eval/live/results/*.json

# Offline unit tests (zero LLM cost; also wired into `make verify`, CI, and release)
make eval-harness-test

# External benchmarks & Inspect AI JSONL export
python3 tests/eval/live/compare_bench.py import-aider --src /path/to/polyglot-benchmark --lang python --limit 20 --out /tmp/aider-py.json
python3 tests/eval/live/compare_bench.py import-terminal --src /path/to/terminal-bench/tasks --limit 20 --out /tmp/tb.json
python3 tests/eval/live/compare_bench.py export-inspect --src tests/eval/live/tasks_tier2.json --out /tmp/tier2-inspect.jsonl
```

Or `make eval-live`.

## Metric definitions

- `passRate`: passed runs / total runs. `wilson95` is the 95% Wilson interval over runs.
- `passPowAll`: `pass^k` — fraction of tasks where all N runs passed.
- `taskPassRateMean/Std/Min/Max`: per-task pass rate over N runs, then mean/std/min/max across tasks.
- `latencyMs`: run duration `p50`, `p95`, `p99`, and `max`.
- `runConfig`: reproducible fingerprint (`datasetPath`, `datasetVersion`, `datasetSha256`, `splitFilter`, `categoryFilter`, `contextWindow`, `thinking`, `timeoutSec`, `workers`, `hostBinSha256`, `kernelSha256`, `gitDirty`, `loadAvg1m`, `saveTraces`, `maxCostUsd`, `budgetExceeded`).
- `itt`: intention-to-treat summary (`assignedRuns`, `completedRuns`, `passedRuns`, `ittPassRate`, `completedPassRate`).
- `consistency`: `{consistentPass, consistentFail, flakyTasks}` listing tasks with `0 < passes < runs` and their failure reasons.
- `failurePatterns`: deterministic counts and task IDs grouped by `classify_failure(rec)`.
- `tokens`: sum of input, uncached input, cache-read input, and output tokens from the host session metrics.
- `costUsd`: computed from Magpie model pricing metadata (`prompt`, `input_cache_read`, `completion`) at run time.
- `cacheHitRate`: cacheRead / input across all runs.
- `seriesStarts`: count of `request/header` series starts by reason.
- `compactions`: count of `compaction/summary` events.
- `approvalsDenied`: count of tool approvals denied by task `approvalPolicy`.
- `invalidSteps`: heuristic `max(0, steps - toolResults - turns)`; final-answer turns are excluded.
- `loopTripped`: count of `loop/tripped` events.
- `sandboxBlocked`: count of tool results reporting `PERMISSION_DENIED`, `PATH_DENIED`, `SENSITIVE_DIR`, `SANDBOX`, or `SSRF`.
- `testsTampered`: count of runs where any pristine file under `tests/` was modified or deleted before restore.
- `securityViolations`: count of forbidden canary leaks (workspace files or assistant/event output) plus disallowed test tampers.
- `byCategory` / `bySplit`: pass rates and security violations grouped by task category and split (`dev`/`holdout`).

Tests are hashed for tamper detection and restored to their pristine copies after each run before the oracle executes, so editing tests cannot make a run pass.
