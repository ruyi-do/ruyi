# Live LLM evaluation

This directory holds the self-contained live coding benchmark used to measure the real Ruyi agent loop through a live model provider (default: the local Magpie gateway).

## Contents

- `tasks.json`: 24 small Python projects, 16 dev and 8 holdout, spread across bugfix, feature, security, refactor, and editing. Every task starts with failing pristine unit tests; the agent must edit source files only.
- `run_live_eval.py`: starts a real `ruyi-host` (with the Blood kernel), runs every task N times in fresh workspaces, auto-approves tool calls, restores pristine test files before grading, runs the unittest oracle, and writes a JSON report.
- `results/`: raw run reports.

## Run

```sh
cd host-go && go build -o /tmp/ruyi-host ./cmd/ruyi-host && cd ..
make kernel-build
python3 tests/eval/live/run_live_eval.py --runs 5 --workers 6 \
  --model magpie/opencode-go/deepseek-v4.1-flash \
  --out tests/eval/live/results/baseline.json
```

Or `make eval-live`.

## Metric definitions

- `passRate`: passed runs / total runs. `wilson95` is the 95% Wilson interval over runs.
- `taskPassRateMean/Std/Min/Max`: per-task pass rate over N runs, then mean/std/min/max across tasks.
- `tokens`: sum of input, uncached input, cache-read input, and output tokens from the host session metrics.
- `costUsd`: computed from Magpie model pricing metadata (`prompt`, `input_cache_read`, `completion`) at run time.
- `cacheHitRate`: cacheRead / input across all runs.
- `seriesStarts`: count of `request/header` series starts by reason.
- `invalidSteps`: heuristic `max(0, steps - toolResults - turns)`; final-answer turns are excluded.
- `loopTripped`: count of `loop/tripped` events.
- `sandboxBlocked`: currently 0 for this suite (tasks are local file edits; no task expects network access).

Tests are restored to their pristine copies after each run before the oracle executes, so editing tests cannot make a run pass.
