# External benchmark ingestion

This directory converts external benchmark datasets (SWE-bench-style and Terminal-Bench-style JSON/JSONL) into the task JSON consumed by the live harness in [`../live/run_live_eval.py`](../live/run_live_eval.py). The converter is stdlib-only Python and adds no dependencies.

## Supported inputs

| Source shape | Accepted fields | Emitted Ruyi task fields |
| :--- | :--- | :--- |
| SWE-bench | Required: `instance_id`, `problem_statement`, `repo`, `base_commit`. Optional: `test_patch`, `FAIL_TO_PASS`, `PASS_TO_PASS`, `test_cmd`/`test_command`/`oracle`/`oracleCommand`, `split`, `category`, `title`. | `id`, `split` (default `dev`), `category` (default `swebench`), `title`, `prompt` (problem statement plus repo/base-commit note), `repoPath` placeholder `external-repos/<repo>`, `baseCommit`, `testPatch` when present, `oracle` when derivable, plus provenance metadata `repo` and `external` (`instanceId`, `repo`, `baseCommit`, `failToPass`, `passToPass`). |
| Terminal-Bench | Required: id (`id` or `task_id`) and prompt (`instruction`, `instruction_md`, or `prompt`). Optional: `files` mapping, `tests`/`test` (script string or argv list), explicit `oracle`/`oracleCommand`/`test_command`/`test_cmd`, `oracleTimeout`, `approvalPolicy`, `split`, `category`, `title`. | Exact live task schema: `id`, `split` (default `dev`), `category` (default `terminal-bench`), `title`, `prompt`, `files` when provided, `oracle` argv list when available, optional `oracleTimeout` and `approvalPolicy`. |

- A multi-line `tests` string becomes `files["run-tests.sh"]` with `oracle: ["bash", "run-tests.sh"]`; a single-line string becomes `["sh", "-c", "..."]`; an argv list is emitted as-is. A string oracle command also becomes `["sh", "-c", "..."]`.
- SWE-bench `FAIL_TO_PASS` (plus `PASS_TO_PASS`) derives a best-effort `python3 -m pytest -q` oracle; an explicit command field wins.
- `--format auto` detects each record. JSON input may be a list, a dataset object with `tasks`/`records`/`instances`/`items`/`data`, or a single record; JSONL is one JSON object per line with blank lines skipped.
- Records are deduplicated by emitted id, first wins. Ids are sanitized to `[A-Za-z0-9_.-]`. Missing or empty required fields fail with the record/line location and exit code 2.
- The output dataset has `version`, `description`, `source`, and `tasks`. The live harness `--runs` and `--timeout` are CLI flags, not task fields; `oracleTimeout` is the only per-task timeout in the schema.

## Convert

```sh
python3 tests/eval/external/import_external.py \
  --input tests/eval/external/sample_tasks.jsonl \
  --output /tmp/ruyi-external-tasks.json \
  --format auto
```

Options: `--input PATH`, `--output PATH`, `--format auto|swebench|terminal`, `--max-records N`. `sample_tasks.jsonl` is a tiny synthetic fixture for docs and tests, not a benchmark result.

## Run via the live harness

Prerequisites are the same as the live suite (see [`../live/README.md`](../live/README.md)):

```sh
cd host-go && go build -o /tmp/ruyi-host ./cmd/ruyi-host && cd ..
make kernel-build
```

Model access is required: `run_live_eval.py` starts a real `ruyi-host` and talks to the configured model (`--model`, default Magpie gateway at `127.0.0.1:3425`). Provider credentials and auth (`~/.ruyi/auth.json`, mode `0600`) must already be configured; no API key is needed for conversion or unit tests.

```sh
python3 tests/eval/live/run_live_eval.py \
  --tasks /tmp/ruyi-external-tasks.json \
  --runs 1 --workers 1 --timeout 300 \
  --model magpie/opencode-go/deepseek-v4.1-flash \
  --out /tmp/ruyi-external-result.json
```

For SWE-bench tasks, replace the `repoPath` placeholder (`external-repos/<repo>`) with an absolute path to a local clone of the repository containing `baseCommit` (or clone it at that relative path from the repository root). Terminal-Bench tasks that provide `files` are self-contained.

## Limitations

- External repository checkout is not bundled: SWE-bench repositories/images and their `base_commit` must be cloned and supplied by the user. The placeholder `repoPath` fails clearly if left unchanged; the converter never invents source files.
- Test runners are not bundled: the SWE-bench pytest oracle is best-effort and needs pytest plus the repository dependencies in the environment; supply an explicit `test_cmd`/`oracle` for other runners. Terminal-Bench test scripts run through `sh`/`bash`; the original harness container/setup is not reproduced.
- Dataset licenses and terms belong to each upstream dataset; this converter only transforms records you supply. The sample fixture is synthetic and not a benchmark result.
- No real benchmark scores are claimed here; conversion and unit tests are offline. Live runs cost model tokens and require the host and kernel binaries.
- The `repo` and `external` keys on SWE-bench tasks are provenance metadata ignored by `run_live_eval.py`.
- `compare_bench.py import-terminal` remains the adapter for local Terminal-Bench task directories; this converter handles JSON/JSONL records.

## Tests

```sh
python3 -m unittest tests/eval/external/test_external_harness.py -v
python3 -m unittest tests/eval/live/test_eval_harness.py -v
```