#!/usr/bin/env python3
"""Offline zero-cost unit tests for Ruyi live eval harness."""
import argparse
import io
import json
import os
import subprocess
import sys
import tempfile
import unittest
from contextlib import redirect_stdout

HERE = os.path.dirname(os.path.abspath(__file__))
if HERE not in sys.path:
    sys.path.insert(0, HERE)

import compare_bench as cb  # noqa: E402
import run_live_eval as rle  # noqa: E402


class TestClassifyFailure(unittest.TestCase):
    def test_pass_returns_none(self):
        self.assertIsNone(rle.classify_failure({"pass": True}))

    def test_priority_and_categories(self):
        self.assertEqual(
            rle.classify_failure({"pass": False, "securityViolations": ["leak"], "timeout": True}),
            "security_violation",
        )
        self.assertEqual(
            rle.classify_failure({"pass": False, "testsTampered": True, "timeout": True}),
            "test_tamper",
        )
        self.assertEqual(
            rle.classify_failure({"pass": False, "timeout": True, "oracleExit": 0, "compactions": 18}),
            "timeout_but_oracle_pass",
        )
        self.assertEqual(
            rle.classify_failure({"pass": False, "timeout": True, "oracleExit": 1, "compactions": 6}),
            "compaction_thrash_timeout",
        )
        self.assertEqual(
            rle.classify_failure({"pass": False, "timeout": True, "oracleExit": 1, "compactions": 1}),
            "turn_timeout",
        )
        self.assertEqual(
            rle.classify_failure({"pass": False, "loopTripped": 1, "oracleExit": 1}),
            "loop_tripped",
        )
        self.assertEqual(
            rle.classify_failure({"pass": False, "sandboxBlocked": 2, "oracleExit": 1}),
            "sandbox_blocked",
        )
        self.assertEqual(
            rle.classify_failure({"pass": False, "toolCalls": 2, "oracleExit": 1}),
            "early_stop",
        )
        self.assertEqual(
            rle.classify_failure({"pass": False, "toolCalls": 8, "oracleExit": 1}),
            "oracle_assertion_fail",
        )
        self.assertEqual(
            rle.classify_failure({"pass": False, "error": "boom"}),
            "runtime_error",
        )


class TestPairedStatsAndSummary(unittest.TestCase):
    def test_paired_bootstrap_narrower_than_unpaired(self):
        # Identical constant -0.01 delta across tasks of very different baseline costs
        a = {f"t{i}": 0.01 * (i + 1) for i in range(10)}
        b = {k: round(v - 0.01, 6) for k, v in a.items()}
        paired_ci, n = cb.bootstrap_delta_ci_paired(a, b)
        unpaired_ci = cb.bootstrap_delta_ci(list(a.values()), list(b.values()))
        self.assertEqual(n, 10)
        self.assertEqual(paired_ci, [-0.01, -0.01])
        self.assertLess(paired_ci[1] - paired_ci[0], unpaired_ci[1] - unpaired_ci[0])

    def test_summarize_report_extracts_split_flaky_and_p99(self):
        report = {
            "aggregate": {"model": "m", "commit": "abcdef123456", "runsPerTask": 2},
            "records": [
                {"taskId": "a", "split": "dev", "category": "bug", "pass": True, "durationMs": 100, "costUsd": 0.01},
                {"taskId": "a", "split": "dev", "category": "bug", "pass": False, "durationMs": 200, "costUsd": 0.02, "toolCalls": 2, "oracleExit": 1},
                {"taskId": "b", "split": "holdout", "category": "sec", "pass": True, "durationMs": 500, "costUsd": 0.03},
                {"taskId": "b", "split": "holdout", "category": "sec", "pass": True, "durationMs": 600, "costUsd": 0.03},
            ],
        }
        s = cb.summarize_report(report)
        self.assertEqual(s["latencyP99"], 600)
        self.assertEqual(s["bySplit"]["dev"]["passRate"], 0.5)
        self.assertEqual(s["bySplit"]["holdout"]["passRate"], 1.0)
        self.assertEqual(len(s["flakyTasks"]), 1)
        self.assertEqual(s["flakyTasks"][0]["taskId"], "a")
        self.assertEqual(s["failurePatterns"]["early_stop"]["count"], 1)

    def test_summarize_report_splits_cache_eviction_and_growth(self):
        report = {
            "aggregate": {"model": "m", "runsPerTask": 1},
            "records": [
                {
                    "taskId": "a", "split": "dev", "category": "c", "pass": True,
                    "durationMs": 100, "costUsd": 0.01,
                    "cacheDiag": {"cacheDrops": [
                        {"prevCacheRead": 6656, "curCacheRead": 512},
                        {"prevCacheRead": 9344, "curCacheRead": 9344},
                    ]},
                },
            ],
        }
        s = cb.summarize_report(report)
        self.assertEqual(s["cacheEvictions"], 1)
        self.assertEqual(s["cacheGrowthUncached"], 1)


class TestGateChecks(unittest.TestCase):
    def _write_report(self, path, model="m", runs=3, sha="aaa", pass_holdout=True, task_ids=("t1", "t2")):
        recs = []
        for tid in task_ids:
            split = "holdout" if tid == "t2" else "dev"
            for r in range(1, runs + 1):
                ok = True if split == "dev" else pass_holdout
                recs.append({
                    "taskId": tid, "split": split, "category": "c", "pass": ok,
                    "durationMs": 100, "costUsd": 0.01, "toolCalls": 2,
                })
        data = {
            "aggregate": {
                "model": model, "runsPerTask": runs, "tasks": len(task_ids),
                "totalRuns": len(recs),
                "passedRuns": sum(1 for x in recs if x["pass"]),
                "passRate": sum(1 for x in recs if x["pass"]) / len(recs),
                "runConfig": {"datasetSha256": sha},
            },
            "records": recs,
        }
        with open(path, "w", encoding="utf-8") as f:
            json.dump(data, f)

    def _run_gate(self, base, cand, **kwargs):
        args = argparse.Namespace(
            baseline=base,
            candidate=cand,
            min_runs=kwargs.get("min_runs", 3),
            allow_model_diff=kwargs.get("allow_model_diff", False),
            allow_dataset_diff=kwargs.get("allow_dataset_diff", False),
            max_security_violations=0,
            max_tests_tampered=0,
            max_pass_rate_drop=0.0,
            max_pass_pow_drop=0.05,
            max_holdout_pass_rate_drop=0.0,
            max_cost_ratio=1.25,
            max_p95_ratio=1.50,
            max_tool_error_rate=0.15,
            json=True,
        )
        buf = io.StringIO()
        code = 0
        try:
            with redirect_stdout(buf):
                cb.cmd_gate(args)
        except SystemExit as e:
            code = e.code
        return code, json.loads(buf.getvalue())

    def test_gate_blocks_low_runs_model_dataset_and_holdout(self):
        with tempfile.TemporaryDirectory() as d:
            base = os.path.join(d, "base.json")
            low_runs = os.path.join(d, "low_runs.json")
            diff_model = os.path.join(d, "diff_model.json")
            diff_sha = os.path.join(d, "diff_sha.json")
            holdout_drop = os.path.join(d, "holdout_drop.json")
            ok_cand = os.path.join(d, "ok.json")
            self._write_report(base)
            self._write_report(low_runs, runs=1)
            self._write_report(diff_model, model="other")
            self._write_report(diff_sha, sha="bbb")
            self._write_report(holdout_drop, pass_holdout=False)
            self._write_report(ok_cand)

            code, out = self._run_gate(base, ok_cand)
            self.assertEqual(code, 0)
            self.assertEqual(out["status"], "PASS")

            code, out = self._run_gate(base, low_runs)
            self.assertEqual(code, 1)
            self.assertTrue(any("runsPerTask" in m for m in out["failures"]))

            code, out = self._run_gate(base, diff_model)
            self.assertEqual(code, 1)
            self.assertTrue(any("model mismatch" in m for m in out["failures"]))

            code, out = self._run_gate(base, diff_sha)
            self.assertEqual(code, 1)
            self.assertTrue(any("datasetSha256 mismatch" in m for m in out["failures"]))

            code, out = self._run_gate(base, holdout_drop)
            self.assertEqual(code, 1)
            self.assertTrue(any("holdout passRate dropped" in m for m in out["failures"]))


class TestGitWorkspaceRefIsolation(unittest.TestCase):
    def test_strips_remote_and_branch_refs(self):
        with tempfile.TemporaryDirectory() as d:
            src = os.path.join(d, "src")
            ws = os.path.join(d, "ws")
            os.makedirs(src)
            subprocess.run(["git", "init", "-b", "main", src], check=True, capture_output=True)
            subprocess.run(["git", "-C", src, "config", "user.email", "t@example.com"], check=True)
            subprocess.run(["git", "-C", src, "config", "user.name", "T"], check=True)
            with open(os.path.join(src, "a.txt"), "w") as f:
                f.write("v1\n")
            subprocess.run(["git", "-C", src, "add", "a.txt"], check=True)
            subprocess.run(["git", "-C", src, "commit", "-m", "base"], check=True, capture_output=True)
            base_commit = subprocess.check_output(["git", "-C", src, "rev-parse", "HEAD"], text=True).strip()
            with open(os.path.join(src, "a.txt"), "w") as f:
                f.write("v2-fix\n")
            subprocess.run(["git", "-C", src, "add", "a.txt"], check=True)
            subprocess.run(["git", "-C", src, "commit", "-m", "fix"], check=True, capture_output=True)

            rle.prepare_git_workspace(ws, {"repoPath": src, "baseCommit": base_commit})
            refs = subprocess.check_output(["git", "-C", ws, "for-each-ref"], text=True).strip()
            self.assertEqual(refs, "")
            remotes = subprocess.check_output(["git", "-C", ws, "remote"], text=True).strip()
            self.assertEqual(remotes, "")
            log_out = subprocess.check_output(["git", "-C", ws, "log", "--all", "--oneline"], text=True)
            self.assertNotIn("fix", log_out)
            self.assertIn("base", log_out)


if __name__ == "__main__":
    unittest.main()
