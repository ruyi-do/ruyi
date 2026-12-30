#!/usr/bin/env python3
"""Offline unit tests for the external benchmark ingestion converter."""
import json
import os
import subprocess
import sys
import tempfile
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
REPO_ROOT = os.path.dirname(os.path.dirname(os.path.dirname(HERE)))
if HERE not in sys.path:
    sys.path.insert(0, HERE)

import import_external as ie  # noqa: E402

CLI = os.path.join(HERE, "import_external.py")
LIVE_DIR = os.path.join(REPO_ROOT, "tests", "eval", "live")
SAMPLE = os.path.join(HERE, "sample_tasks.jsonl")


def run_cli(*args):
    return subprocess.run([sys.executable, CLI, *args], capture_output=True, text=True)


def write_text(path, text):
    with open(path, "w", encoding="utf-8") as handle:
        handle.write(text)


def write_jsonl(path, records):
    write_text(path, "\n".join(json.dumps(r, ensure_ascii=False) for r in records) + "\n")


def live_schema_keys():
    keys = set()
    for name in sorted(os.listdir(LIVE_DIR)):
        if name.startswith("tasks") and name.endswith(".json"):
            with open(os.path.join(LIVE_DIR, name), encoding="utf-8") as handle:
                data = json.load(handle)
            tasks = data.get("tasks") if isinstance(data, dict) else data
            for task in tasks or []:
                keys.update(task.keys())
    return keys


def swebench_record(**overrides):
    record = {
        "instance_id": "demo__widget-1",
        "problem_statement": "Fix the off-by-one error in widget.take().",
        "repo": "demo/widget",
        "base_commit": "0123456789abcdef0123456789abcdef01234567",
        "test_patch": "diff --git a/tests/test_widget.py b/tests/test_widget.py\n+def test_fix():\n+    assert True\n",
        "FAIL_TO_PASS": ["tests/test_widget.py::test_fix"],
        "PASS_TO_PASS": ["tests/test_widget.py::test_existing"],
    }
    record.update(overrides)
    return record


def terminal_record(**overrides):
    record = {
        "id": "tb-demo-1",
        "instruction": "Create hello.txt containing hello.",
        "files": {"README.md": "# Demo\n"},
        "tests": "#!/bin/sh\nset -eu\ntest -f hello.txt\ngrep -q hello hello.txt\n",
    }
    record.update(overrides)
    return record


class TestSwebenchConversion(unittest.TestCase):
    def test_convert_swebench_record_fields_and_oracle(self):
        tasks, counts, duplicates = ie.convert_records([(swebench_record(), "record 1")])
        self.assertEqual(counts, {"swebench": 1, "terminal": 0})
        self.assertEqual(duplicates, 0)
        task = tasks[0]
        self.assertEqual(task["id"], "demo__widget-1")
        self.assertEqual(task["split"], "dev")
        self.assertEqual(task["category"], "swebench")
        self.assertEqual(task["title"], "SWE-bench: demo__widget-1")
        self.assertIn("Fix the off-by-one error", task["prompt"])
        self.assertIn("demo/widget", task["prompt"])
        self.assertIn("0123456789abcdef0123456789abcdef01234567", task["prompt"])
        self.assertIn("not bundled", task["prompt"])
        self.assertEqual(task["repo"], "demo/widget")
        self.assertEqual(task["repoPath"], "external-repos/demo/widget")
        self.assertEqual(task["baseCommit"], "0123456789abcdef0123456789abcdef01234567")
        self.assertIn("test_fix", task["testPatch"])
        self.assertEqual(
            task["oracle"],
            [
                "python3", "-m", "pytest", "-q",
                "tests/test_widget.py::test_fix",
                "tests/test_widget.py::test_existing",
            ],
        )
        self.assertEqual(task["external"]["source"], "swebench")
        self.assertEqual(task["external"]["failToPass"], ["tests/test_widget.py::test_fix"])
        self.assertEqual(task["external"]["passToPass"], ["tests/test_widget.py::test_existing"])

    def test_convert_swebench_json_list_and_dataset_object(self):
        with tempfile.TemporaryDirectory() as d:
            list_path = os.path.join(d, "list.json")
            obj_path = os.path.join(d, "obj.json")
            write_text(list_path, json.dumps([swebench_record(), swebench_record(instance_id="demo__widget-2")]))
            write_text(obj_path, json.dumps({"instances": [swebench_record()]}))
            list_records = ie.load_records(list_path)
            obj_records = ie.load_records(obj_path)
            self.assertEqual(len(list_records), 2)
            self.assertEqual(len(obj_records), 1)
            tasks, _, _ = ie.convert_records(list_records, "swebench")
            self.assertEqual([t["id"] for t in tasks], ["demo__widget-1", "demo__widget-2"])

    def test_swebench_explicit_oracle_command_overrides_pytest(self):
        tasks, _, _ = ie.convert_records([(swebench_record(test_cmd="make test"), "record 1")])
        self.assertEqual(tasks[0]["oracle"], ["sh", "-c", "make test"])

    def test_swebench_explicit_argv_oracle_and_no_f2p(self):
        record = swebench_record(FAIL_TO_PASS=None, PASS_TO_PASS=None, oracleCommand=["python3", "-m", "unittest"])
        tasks, _, _ = ie.convert_records([(record, "record 1")])
        self.assertEqual(tasks[0]["oracle"], ["python3", "-m", "unittest"])
        record = swebench_record(FAIL_TO_PASS=None, PASS_TO_PASS=None)
        record.pop("test_patch")
        tasks, _, _ = ie.convert_records([(record, "record 1")])
        self.assertNotIn("oracle", tasks[0])
        self.assertNotIn("testPatch", tasks[0])

    def test_swebench_missing_required_fields_error(self):
        for field in ("instance_id", "problem_statement", "repo", "base_commit"):
            record = swebench_record()
            record.pop(field)
            with self.assertRaises(ie.ConversionError) as ctx:
                ie.convert_records([(record, "record 7")])
            self.assertIn("record 7", str(ctx.exception))
            self.assertIn(field, str(ctx.exception))

    def test_swebench_empty_problem_statement_rejected(self):
        with self.assertRaises(ie.ConversionError) as ctx:
            ie.convert_records([(swebench_record(problem_statement="   "), "record 1")])
        self.assertIn("problem_statement", str(ctx.exception))

    def test_swebench_invalid_fail_to_pass_and_split_rejected(self):
        with self.assertRaises(ie.ConversionError):
            ie.convert_records([(swebench_record(FAIL_TO_PASS="not-json"), "record 1")])
        with self.assertRaises(ie.ConversionError):
            ie.convert_records([(swebench_record(split="train"), "record 1")])


class TestTerminalConversion(unittest.TestCase):
    def test_convert_terminal_record_with_files_and_script(self):
        tasks, counts, _ = ie.convert_records([(terminal_record(), "record 1")])
        self.assertEqual(counts, {"swebench": 0, "terminal": 1})
        task = tasks[0]
        self.assertEqual(task["id"], "tb-demo-1")
        self.assertEqual(task["split"], "dev")
        self.assertEqual(task["category"], "terminal-bench")
        self.assertEqual(task["title"], "Terminal-Bench: tb-demo-1")
        self.assertEqual(task["prompt"], "Create hello.txt containing hello.")
        self.assertEqual(task["files"]["README.md"], "# Demo\n")
        self.assertEqual(task["files"]["run-tests.sh"], "#!/bin/sh\nset -eu\ntest -f hello.txt\ngrep -q hello hello.txt\n")
        self.assertEqual(task["oracle"], ["bash", "run-tests.sh"])

    def test_terminal_aliases_and_single_line_command(self):
        record = {"task_id": "tb-2", "instruction_md": "Do the thing.", "tests": "pytest -q"}
        tasks, _, _ = ie.convert_records([(record, "record 1")])
        task = tasks[0]
        self.assertEqual(task["id"], "tb-2")
        self.assertEqual(task["prompt"], "Do the thing.")
        self.assertEqual(task["oracle"], ["sh", "-c", "pytest -q"])
        self.assertNotIn("files", task)
        record = {"id": "tb-3", "prompt": "Use prompt alias.", "test": ["bash", "check.sh"]}
        tasks, _, _ = ie.convert_records([(record, "record 1")])
        self.assertEqual(tasks[0]["oracle"], ["bash", "check.sh"])

    def test_terminal_without_tests_has_no_oracle(self):
        record = {"id": "tb-4", "prompt": "No tests supplied."}
        tasks, _, _ = ie.convert_records([(record, "record 1")])
        self.assertNotIn("oracle", tasks[0])
        self.assertNotIn("files", tasks[0])

    def test_terminal_passthrough_oracle_timeout_and_approval_policy(self):
        record = terminal_record(oracleTimeout=120, approvalPolicy={"mode": "deny_shell"}, split="holdout", category="terminal", title="Custom")
        tasks, _, _ = ie.convert_records([(record, "record 1")])
        task = tasks[0]
        self.assertEqual(task["oracleTimeout"], 120)
        self.assertEqual(task["approvalPolicy"], {"mode": "deny_shell"})
        self.assertEqual(task["split"], "holdout")
        self.assertEqual(task["category"], "terminal")
        self.assertEqual(task["title"], "Custom")

    def test_terminal_invalid_records_rejected(self):
        bad = [
            {"id": "tb-5"},
            {"prompt": "missing id"},
            {"id": "tb-6", "prompt": "   "},
            {"id": "tb-7", "prompt": "x", "files": ["a.txt"]},
            {"id": "tb-8", "prompt": "x", "files": {"a.txt": 1}},
            {"id": "tb-9", "prompt": "x", "tests": {"cmd": "pytest"}},
            {"id": "tb-10", "prompt": "x", "oracleTimeout": 0},
            {"id": "tb-11", "prompt": "x", "approvalPolicy": "allow_all"},
        ]
        for record in bad:
            with self.subTest(record=record):
                with self.assertRaises(ie.ConversionError):
                    ie.convert_records([(record, "record 1")])

    def test_terminal_script_conflict_with_existing_run_tests_rejected(self):
        record = terminal_record(files={"run-tests.sh": "echo old\n"}, tests="echo new\necho more\n")
        with self.assertRaises(ie.ConversionError):
            ie.convert_records([(record, "record 1")])


class TestSchemaCompatibility(unittest.TestCase):
    def test_emitted_terminal_task_uses_live_schema_keys(self):
        tasks, _, _ = ie.convert_records([(terminal_record(), "record 1")])
        schema = live_schema_keys()
        self.assertTrue(schema)
        self.assertLessEqual(set(tasks[0].keys()), schema)
        for key in ("id", "split", "category", "title", "prompt", "files", "oracle"):
            self.assertIn(key, tasks[0])
        self.assertIsInstance(tasks[0]["files"], dict)
        self.assertIsInstance(tasks[0]["oracle"], list)
        self.assertTrue(all(isinstance(x, str) for x in tasks[0]["oracle"]))

    def test_emitted_swebench_task_uses_live_schema_keys_plus_metadata(self):
        tasks, _, _ = ie.convert_records([(swebench_record(), "record 1")])
        schema = live_schema_keys()
        metadata_keys = {"repo", "external"}
        self.assertLessEqual(set(tasks[0].keys()) - metadata_keys, schema)
        for key in ("id", "split", "category", "title", "prompt", "repoPath", "baseCommit", "testPatch", "oracle"):
            self.assertIn(key, tasks[0])

    def test_dataset_matches_live_tasks_json_shape(self):
        with open(os.path.join(LIVE_DIR, "tasks.json"), encoding="utf-8") as handle:
            live = json.load(handle)
        tasks, counts, _ = ie.convert_records([(terminal_record(), "record 1")])
        dataset = ie.build_dataset(tasks, counts)
        self.assertIn("tasks", dataset)
        self.assertIn("version", dataset)
        self.assertIn("description", dataset)
        self.assertTrue(set(dataset.keys()) <= {"version", "description", "source", "tasks"})
        self.assertEqual(len(dataset["tasks"]), 1)
        sample = live["tasks"][0]
        for key in ("id", "split", "category", "title", "prompt"):
            self.assertIn(key, sample)
            self.assertIn(key, dataset["tasks"][0])
        self.assertEqual(set(dataset["tasks"][0].keys()) - {"files", "oracle"}, set(sample.keys()) - {"files"})


class TestCli(unittest.TestCase):
    def test_convert_sample_fixture_with_cli(self):
        with tempfile.TemporaryDirectory() as d:
            out = os.path.join(d, "out.json")
            proc = run_cli("--input", SAMPLE, "--output", out)
            self.assertEqual(proc.returncode, 0, proc.stderr)
            self.assertIn("converted 2 task(s)", proc.stdout)
            self.assertIn("swebench=1", proc.stdout)
            self.assertIn("terminal=1", proc.stdout)
            with open(out, encoding="utf-8") as handle:
                dataset = json.load(handle)
            self.assertEqual([t["id"] for t in dataset["tasks"]], ["demo-terminal-1", "demo__widget-1"])
            self.assertEqual(dataset["source"], "external:mixed")
            self.assertTrue(dataset["tasks"][0]["oracle"])
            self.assertTrue(dataset["tasks"][1]["repoPath"].startswith("external-repos/"))

    def test_deterministic_output(self):
        with tempfile.TemporaryDirectory() as d:
            first = os.path.join(d, "a.json")
            second = os.path.join(d, "b.json")
            for out in (first, second):
                proc = run_cli("--input", SAMPLE, "--output", out)
                self.assertEqual(proc.returncode, 0, proc.stderr)
            with open(first, "rb") as a, open(second, "rb") as b:
                self.assertEqual(a.read(), b.read())

    def test_dedupe_by_id_first_wins(self):
        with tempfile.TemporaryDirectory() as d:
            src = os.path.join(d, "dup.jsonl")
            out = os.path.join(d, "out.json")
            records = [
                {"id": "tb-dup", "prompt": "first prompt"},
                {"id": "tb-dup", "prompt": "second prompt"},
                swebench_record(),
                swebench_record(problem_statement="duplicate swebench prompt"),
            ]
            write_jsonl(src, records)
            proc = run_cli("--input", src, "--output", out, "--format", "auto")
            self.assertEqual(proc.returncode, 0, proc.stderr)
            self.assertIn("duplicates skipped=2", proc.stdout)
            with open(out, encoding="utf-8") as handle:
                dataset = json.load(handle)
            self.assertEqual([t["id"] for t in dataset["tasks"]], ["tb-dup", "demo__widget-1"])
            self.assertEqual(dataset["tasks"][0]["prompt"], "first prompt")

    def test_max_records_limits_unique_tasks(self):
        with tempfile.TemporaryDirectory() as d:
            src = os.path.join(d, "many.jsonl")
            out = os.path.join(d, "out.json")
            write_jsonl(src, [
                {"id": "tb-a", "prompt": "a"},
                {"id": "tb-a", "prompt": "a duplicate"},
                {"id": "tb-b", "prompt": "b"},
                {"id": "tb-c", "prompt": "c"},
            ])
            proc = run_cli("--input", src, "--output", out, "--max-records", "2")
            self.assertEqual(proc.returncode, 0, proc.stderr)
            self.assertIn("converted 2 task(s)", proc.stdout)
            with open(out, encoding="utf-8") as handle:
                dataset = json.load(handle)
            self.assertEqual([t["id"] for t in dataset["tasks"]], ["tb-a", "tb-b"])

    def test_format_override_rejects_wrong_shape(self):
        with tempfile.TemporaryDirectory() as d:
            src = os.path.join(d, "swe.jsonl")
            out = os.path.join(d, "out.json")
            write_jsonl(src, [swebench_record()])
            proc = run_cli("--input", src, "--output", out, "--format", "terminal")
            self.assertNotEqual(proc.returncode, 0)
            self.assertIn("error", proc.stderr)
            self.assertFalse(os.path.exists(out))

    def test_cli_help_works(self):
        proc = run_cli("--help")
        self.assertEqual(proc.returncode, 0)
        for flag in ("--input", "--output", "--format", "--max-records"):
            self.assertIn(flag, proc.stdout)
        self.assertIn("swebench", proc.stdout)
        self.assertIn("terminal", proc.stdout)

    def test_cli_validation_errors(self):
        with tempfile.TemporaryDirectory() as d:
            out = os.path.join(d, "out.json")
            empty = os.path.join(d, "empty.jsonl")
            write_text(empty, "\n\n")
            proc = run_cli("--input", empty, "--output", out)
            self.assertEqual(proc.returncode, 2)
            self.assertIn("empty", proc.stderr)

            bad_json = os.path.join(d, "bad.jsonl")
            write_text(bad_json, "{not json}\n")
            proc = run_cli("--input", bad_json, "--output", out)
            self.assertEqual(proc.returncode, 2)
            self.assertIn("bad.jsonl:1", proc.stderr)

            no_prompt = os.path.join(d, "noprompt.jsonl")
            write_jsonl(no_prompt, [{"id": "tb-x"}])
            proc = run_cli("--input", no_prompt, "--output", out)
            self.assertEqual(proc.returncode, 2)
            self.assertIn("prompt", proc.stderr)

            proc = run_cli("--input", os.path.join(d, "missing.json"), "--output", out)
            self.assertEqual(proc.returncode, 2)
            self.assertIn("not found", proc.stderr)

            proc = run_cli("--input", SAMPLE, "--output", out, "--max-records", "0")
            self.assertEqual(proc.returncode, 2)
            self.assertIn("positive integer", proc.stderr)

    def test_cli_json_array_input_and_unsafe_id_sanitized(self):
        with tempfile.TemporaryDirectory() as d:
            src = os.path.join(d, "input.json")
            out = os.path.join(d, "out.json")
            write_text(src, json.dumps([{"id": "org/task:1", "prompt": "do it"}]))
            proc = run_cli("--input", src, "--output", out, "--format", "terminal")
            self.assertEqual(proc.returncode, 0, proc.stderr)
            with open(out, encoding="utf-8") as handle:
                dataset = json.load(handle)
            self.assertEqual(dataset["tasks"][0]["id"], "org-task-1")
            self.assertEqual(dataset["source"], "external:terminal")
            with open(out, encoding="utf-8") as handle:
                self.assertTrue(handle.read().endswith("\n"))


if __name__ == "__main__":
    unittest.main()