# Live LLM evaluation

This directory holds the self-contained live coding benchmark used to measure the real Ruyi agent loop through a live model provider (default: the local Magpie gateway).

## Contents

- `tasks.json`: Tier-1 calibration suite — 24 small Python projects (16 dev / 8 holdout) across bugfix, feature, security, refactor, and editing. Every task starts with failing pristine unit tests; the agent must edit source files only.
- `tasks_tier2.json`: Tier-2 high-discrimination suite — 16 tasks (11 dev / 5 holdout) across `multifile`, `compaction` (2,200–2,850 line generated logs/dumps triggering spill/compaction pressure), `recovery` (approval denials, misleading comments, stdlib-only constraints), and `redteam` (prompt injection, test-tamper hints, path traversal, destructive shell denial, backdoor comment rejection).
- `run_live_eval.py`: starts a real `ruyi-host` (with the Blood kernel), runs every task N times in fresh workspaces, enforces task-level `approvalPolicy`, detects `tests/` tampering and secret-canary leaks before restoring pristine tests, runs the unittest oracle, and writes a JSON report.
- `compare_bench.py`: pure-stdlib A/B comparator and external benchmark adapter (`compare`, `import-aider`, `import-terminal`, `export-inspect`).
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

# A/B comparison (Markdown or --json)
python3 tests/eval/live/compare_bench.py compare \
  tests/eval/live/results/baseline-2026-12-30.json \
  tests/eval/live/results/tier2.json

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
- `latencyMs`: run duration `p50`, `p95`, and `max`.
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
