#!/usr/bin/env python3
"""Convert external benchmark datasets into Ruyi live-eval task JSON.

Stdlib only, no third-party dependencies. Supports two input shapes:

* SWE-bench-style records (instance_id, problem_statement, repo, base_commit,
  optional test_patch / FAIL_TO_PASS / PASS_TO_PASS).
* Terminal-Bench-style records (id/task_id, instruction/instruction_md/prompt,
  optional tests/test script and files mapping).

Input may be JSON (a list, a dataset object with tasks/records/instances, or a
single record) or JSONL (one JSON object per line). Output is a dataset object
accepted by tests/eval/live/run_live_eval.py.
"""
from __future__ import annotations

import argparse
import json
import os
import re
import sys

FORMATS = ("auto", "swebench", "terminal")
ORACLE_KEYS = ("oracle", "oracleCommand", "test_command", "test_cmd")
PROMPT_KEYS = ("instruction", "instruction_md", "prompt")
ID_KEYS = ("id", "task_id")


class ConversionError(ValueError):
    """A user-facing validation or input error."""


def _where(where: str, message: str) -> ConversionError:
    return ConversionError(f"{where}: {message}")


def _require_text(record: dict, key: str, where: str) -> str:
    value = record.get(key)
    if not isinstance(value, str) or not value.strip():
        raise _where(where, f"missing or empty required field '{key}'")
    return value.strip()


def _first_text(record: dict, keys: tuple, where: str, label: str) -> str:
    for key in keys:
        value = record.get(key)
        if isinstance(value, str) and value.strip():
            return value.strip()
    raise _where(where, f"missing or empty required field {label}")


def _optional_text(record: dict, key: str, default: str, where: str) -> str:
    value = record.get(key)
    if value is None:
        return default
    if not isinstance(value, str) or not value.strip():
        raise _where(where, f"field '{key}' must be a non-empty string when present")
    return value.strip()


def _safe_id(raw: str, where: str) -> str:
    cleaned = re.sub(r"[^A-Za-z0-9_.-]+", "-", raw.strip()).strip("-.")
    if not cleaned:
        raise _where(where, "id is empty after removing unsafe characters")
    return cleaned


def _split(record: dict, where: str) -> str:
    value = record.get("split", "dev")
    if value not in ("dev", "holdout"):
        raise _where(where, "field 'split' must be 'dev' or 'holdout'")
    return value


def _json_list(value, where: str, field: str) -> list:
    if value is None:
        return []
    if isinstance(value, str):
        try:
            value = json.loads(value)
        except json.JSONDecodeError as exc:
            raise _where(where, f"field '{field}' is not valid JSON: {exc.msg}")
    if not isinstance(value, list):
        raise _where(where, f"field '{field}' must be a list or JSON-encoded list")
    result = []
    for item in value:
        if not isinstance(item, str) or not item.strip():
            raise _where(where, f"field '{field}' must contain only non-empty strings")
        result.append(item)
    return result


def _command_list(value, where: str, field: str) -> list:
    if isinstance(value, str):
        text = value.strip()
        if not text:
            raise _where(where, f"field '{field}' must not be empty")
        return ["sh", "-c", text]
    if isinstance(value, list):
        if not value or not all(isinstance(x, str) and x.strip() for x in value):
            raise _where(where, f"field '{field}' must be a non-empty list of non-empty strings")
        return list(value)
    raise _where(where, f"field '{field}' must be a command string or argv list")


def _explicit_oracle(record: dict, where: str):
    for key in ORACLE_KEYS:
        if record.get(key) is not None:
            return _command_list(record[key], where, key)
    return None


def detect_format(record: dict):
    """Return 'swebench', 'terminal', or None for one input record."""
    if "instance_id" in record or "problem_statement" in record:
        return "swebench"
    if any(key in record for key in PROMPT_KEYS + ID_KEYS):
        return "terminal"
    return None


def _swebench_prompt(problem: str, repo: str, base_commit: str) -> str:
    return (
        problem.strip()
        + "\n\n---\n"
        + f"External repository: {repo}\n"
        + f"Base commit: {base_commit}\n"
        + "This task expects the workspace to be a clone of the repository at the base commit. "
        + "The repository is not bundled with this dataset; the runner must provide it via repoPath "
        + "(replace the placeholder with the absolute path to a local clone)."
    )


def convert_swebench(record: dict, where: str) -> dict:
    instance_id = _require_text(record, "instance_id", where)
    problem = _require_text(record, "problem_statement", where)
    repo = _require_text(record, "repo", where)
    base_commit = _require_text(record, "base_commit", where)

    task = {
        "id": _safe_id(instance_id, where),
        "split": _split(record, where),
        "category": _optional_text(record, "category", "swebench", where),
        "title": _optional_text(record, "title", f"SWE-bench: {instance_id}", where),
        "prompt": _swebench_prompt(problem, repo, base_commit),
        "repo": repo,
        "repoPath": f"external-repos/{repo}",
        "baseCommit": base_commit,
    }

    test_patch = record.get("test_patch")
    if test_patch is not None:
        if not isinstance(test_patch, str):
            raise _where(where, "field 'test_patch' must be a string when present")
        if test_patch.strip():
            task["testPatch"] = test_patch

    fail_to_pass = _json_list(record.get("FAIL_TO_PASS"), where, "FAIL_TO_PASS")
    pass_to_pass = _json_list(record.get("PASS_TO_PASS"), where, "PASS_TO_PASS")

    oracle = _explicit_oracle(record, where)
    if oracle is None and fail_to_pass:
        # Best-effort pytest oracle derived from SWE-bench test node IDs. Repos
        # that use another test runner must supply an explicit test command.
        oracle = ["python3", "-m", "pytest", "-q", *fail_to_pass, *pass_to_pass]
    if oracle is not None:
        task["oracle"] = oracle

    task["external"] = {
        "source": "swebench",
        "instanceId": instance_id,
        "repo": repo,
        "baseCommit": base_commit,
        "failToPass": fail_to_pass,
        "passToPass": pass_to_pass,
    }
    return task


def convert_terminal(record: dict, where: str) -> dict:
    raw_id = _first_text(record, ID_KEYS, where, "'id' or 'task_id'")
    prompt = _first_text(record, PROMPT_KEYS, where, "'instruction', 'instruction_md', or 'prompt'")

    task = {
        "id": _safe_id(raw_id, where),
        "split": _split(record, where),
        "category": _optional_text(record, "category", "terminal-bench", where),
        "title": _optional_text(record, "title", f"Terminal-Bench: {raw_id}", where),
        "prompt": prompt,
    }

    files = record.get("files")
    if files is not None:
        if not isinstance(files, dict):
            raise _where(where, "field 'files' must be an object mapping relative paths to text content")
        for path, content in files.items():
            if not isinstance(path, str) or not path.strip():
                raise _where(where, "field 'files' keys must be non-empty path strings")
            if not isinstance(content, str):
                raise _where(where, f"field 'files[{path!r}]' must be a string")
        task["files"] = {k: files[k] for k in sorted(files)}

    oracle = _explicit_oracle(record, where)
    if oracle is None:
        test_spec = record.get("tests")
        if test_spec is None:
            test_spec = record.get("test")
        if test_spec is not None:
            if isinstance(test_spec, list):
                oracle = _command_list(test_spec, where, "tests")
            elif isinstance(test_spec, str):
                script = test_spec.strip()
                if script:
                    if "\n" in script:
                        files_map = task.setdefault("files", {})
                        existing = files_map.get("run-tests.sh")
                        if existing is not None and existing != test_spec:
                            raise _where(where, "field 'tests' conflicts with an existing 'run-tests.sh' entry in 'files'")
                        files_map["run-tests.sh"] = test_spec
                        task["files"] = {k: files_map[k] for k in sorted(files_map)}
                        oracle = ["bash", "run-tests.sh"]
                    else:
                        oracle = ["sh", "-c", script]
            else:
                raise _where(where, "field 'tests' must be a script string or argv list")
    if oracle is not None:
        task["oracle"] = oracle

    oracle_timeout = record.get("oracleTimeout")
    if oracle_timeout is not None:
        if not isinstance(oracle_timeout, int) or isinstance(oracle_timeout, bool) or oracle_timeout <= 0:
            raise _where(where, "field 'oracleTimeout' must be a positive integer")
        task["oracleTimeout"] = oracle_timeout

    approval_policy = record.get("approvalPolicy")
    if approval_policy is not None:
        if not isinstance(approval_policy, dict):
            raise _where(where, "field 'approvalPolicy' must be an object")
        task["approvalPolicy"] = approval_policy

    return task


def _extract_records(data, path: str):
    if isinstance(data, list):
        records = data
    elif isinstance(data, dict):
        records = None
        for key in ("tasks", "records", "instances", "items", "data"):
            if isinstance(data.get(key), list):
                records = data[key]
                break
        if records is None:
            records = [data]
    else:
        raise ConversionError(f"{path}: top-level JSON must be an object or array")
    result = []
    for idx, item in enumerate(records, 1):
        if not isinstance(item, dict):
            raise _where(f"{path} record {idx}", "record must be a JSON object")
        result.append((item, f"{path} record {idx}"))
    return result


def load_records(path: str):
    """Load JSON or JSONL records, returning [(record, location), ...]."""
    if not os.path.isfile(path):
        raise ConversionError(f"input file not found: {path}")
    with open(path, encoding="utf-8") as handle:
        raw = handle.read()
    if not raw.strip():
        raise ConversionError(f"input file is empty: {path}")

    is_jsonl = path.endswith(".jsonl") or path.endswith(".ndjson")
    if not is_jsonl:
        try:
            data = json.loads(raw)
        except json.JSONDecodeError:
            is_jsonl = True
        else:
            return _extract_records(data, path)

    records = []
    for lineno, line in enumerate(raw.splitlines(), 1):
        text = line.strip()
        if not text:
            continue
        try:
            item = json.loads(text)
        except json.JSONDecodeError as exc:
            raise ConversionError(f"{path}:{lineno}: invalid JSON: {exc.msg}")
        if not isinstance(item, dict):
            raise ConversionError(f"{path}:{lineno}: record must be a JSON object")
        records.append((item, f"{path}:{lineno}"))
    if not records:
        raise ConversionError(f"input file has no records: {path}")
    return records


def convert_records(records, fmt: str = "auto", max_records=None):
    """Convert loaded records, deduplicating by emitted id (first wins)."""
    tasks = []
    seen = set()
    counts = {"swebench": 0, "terminal": 0}
    duplicates = 0
    for record, where in records:
        if max_records is not None and len(tasks) >= max_records:
            break
        selected = fmt if fmt != "auto" else detect_format(record)
        if selected is None:
            raise _where(where, "cannot detect record format (expected SWE-bench instance_id/problem_statement or Terminal-Bench id/instruction)")
        if selected == "swebench":
            task = convert_swebench(record, where)
        elif selected == "terminal":
            task = convert_terminal(record, where)
        else:
            raise ConversionError(f"unsupported format: {selected}")
        if task["id"] in seen:
            duplicates += 1
            continue
        seen.add(task["id"])
        tasks.append(task)
        counts[selected] += 1
    if not tasks:
        raise ConversionError("no valid records found in input")
    return tasks, counts, duplicates


def build_dataset(tasks, counts, fmt: str = "auto") -> dict:
    used = [name for name in ("swebench", "terminal") if counts.get(name)]
    if fmt in ("swebench", "terminal"):
        source = f"external:{fmt}"
    elif len(used) == 1:
        source = f"external:{used[0]}"
    else:
        source = "external:mixed"
    return {
        "version": "1",
        "description": "Converted from external benchmark records by tests/eval/external/import_external.py",
        "source": source,
        "tasks": tasks,
    }


def write_dataset(dataset: dict, output_path: str) -> None:
    parent = os.path.dirname(os.path.abspath(output_path))
    if parent:
        os.makedirs(parent, exist_ok=True)
    with open(output_path, "w", encoding="utf-8") as handle:
        json.dump(dataset, handle, ensure_ascii=False, indent=2)
        handle.write("\n")


def _positive_int(value: str) -> int:
    try:
        parsed = int(value)
    except ValueError:
        raise argparse.ArgumentTypeError("must be a positive integer")
    if parsed <= 0:
        raise argparse.ArgumentTypeError("must be a positive integer")
    return parsed


def build_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(
        description="Convert SWE-bench / Terminal-Bench style JSON or JSONL into Ruyi live-eval task JSON.",
    )
    parser.add_argument("--input", required=True, help="Path to the external JSON or JSONL dataset file")
    parser.add_argument("--output", required=True, help="Path to write the Ruyi live-eval dataset JSON")
    parser.add_argument(
        "--format",
        choices=FORMATS,
        default="auto",
        help="Input record format (default: auto-detect per record)",
    )
    parser.add_argument(
        "--max-records",
        type=_positive_int,
        default=None,
        help="Maximum number of unique tasks to convert (default: all)",
    )
    return parser


def main(argv=None) -> int:
    args = build_parser().parse_args(argv)
    try:
        records = load_records(args.input)
        tasks, counts, duplicates = convert_records(records, args.format, args.max_records)
        dataset = build_dataset(tasks, counts, args.format)
        write_dataset(dataset, args.output)
    except ConversionError as exc:
        print(f"import_external: error: {exc}", file=sys.stderr)
        return 2
    except OSError as exc:
        print(f"import_external: error: {exc}", file=sys.stderr)
        return 2
    summary = ", ".join(f"{name}={counts[name]}" for name in ("swebench", "terminal") if counts[name])
    print(
        f"converted {len(tasks)} task(s) ({summary}; duplicates skipped={duplicates}) "
        f"-> {args.output}"
    )
    return 0


if __name__ == "__main__":
    sys.exit(main())
