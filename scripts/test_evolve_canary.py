#!/usr/bin/env python3
"""Deterministic offline unit tests for scripts/evolve_canary.py."""

import random
import subprocess
import tempfile
import unittest
from pathlib import Path
from unittest import mock

import evolve_canary as ec
import evolve_loop as el


def git(cwd: Path, *args: str) -> str:
    res = subprocess.run(
        ["git", *args],
        cwd=str(cwd),
        text=True,
        capture_output=True,
        check=True,
    )
    return res.stdout.strip()


class TestEvolveCanary(unittest.TestCase):
    def setUp(self):
        self.policy = {
            "integration_branch": "evolve/auto",
            "canary": {
                "enabled": True,
                "risk_threshold": 60,
                "jitter_ratio": 0.2,
                "risk_weights": {
                    "core_prefixes": ["kernel/", "host-go/ehabi/", "host-go/httpapi/"],
                    "core_score": 35,
                    "default_score": 10,
                    "hotspot_bonus": 15,
                },
                "daily_max_runs": 2,
                "max_cost_usd": 0.35,
                "runs": 1,
                "auto_revert": True,
            },
            "env": {},
            "extra_path_prefixes": [],
        }

    def test_compute_commit_risk_tiers_and_hotspots(self):
        self.assertEqual(ec.compute_commit_risk(["docs/README.md", "EVOLUTION.md"], self.policy), 0)
        self.assertEqual(ec.compute_commit_risk(["host-go/ehabi/compact_test.go"], self.policy), 0)
        self.assertEqual(ec.compute_commit_risk(["host-go/executil/exec.go"], self.policy), 10)
        self.assertEqual(ec.compute_commit_risk(["kernel/runtime.blood"], self.policy), 35)
        self.assertEqual(
            ec.compute_commit_risk(["host-go/ehabi/compact.go"], self.policy, hotspots={"host-go/ehabi/compact.go"}),
            50,
        )

    def test_should_trigger_canary_respects_caps_jitter_and_force(self):
        rng = random.Random(42)
        state = {"risk_score": 100, "canary_daily_runs": 0}
        ok, reason = ec.should_trigger_canary(state, self.policy, has_unverified_commits=False, rng=rng)
        self.assertFalse(ok)
        self.assertEqual(reason, "no_unverified_commits")

        ok, reason = ec.should_trigger_canary({"risk_score": 100, "canary_daily_runs": 2}, self.policy, True, rng=rng)
        self.assertFalse(ok)
        self.assertIn("daily_cap_reached", reason)

        ok, reason = ec.should_trigger_canary({"risk_score": 20, "canary_daily_runs": 0}, self.policy, True, rng=rng)
        self.assertFalse(ok)
        self.assertIn("below_risk_threshold", reason)

        ok, reason = ec.should_trigger_canary({"risk_score": 80, "canary_daily_runs": 0}, self.policy, True, rng=rng)
        self.assertTrue(ok)
        self.assertIn("risk_triggered", reason)

        ok, reason = ec.should_trigger_canary({"risk_score": 0, "canary_daily_runs": 99}, self.policy, False, force=True)
        self.assertTrue(ok)
        self.assertEqual(reason, "forced")

    def test_select_canary_tasks_weights_relevance_and_rotation(self):
        tasks = [
            {"id": "rr-kernel-compact", "title": "Kernel compaction", "protectedPaths": ["kernel/projection_tests.blood"]},
            {"id": "rr-executil-pgkill", "title": "Executil kill", "protectedPaths": ["host-go/executil/exec_test.go"]},
            {"id": "rr-adapter-wire", "title": "Adapter wire", "protectedPaths": ["host-go/adapter/adapter_test.go"]},
        ]
        state = {
            "canary_total_runs": 5,
            "canary_task_stats": {
                "rr-executil-pgkill": {"fails": 0, "last_run": 5},
                "rr-adapter-wire": {"fails": 0, "last_run": 5},
            },
        }
        hits = 0
        rng = random.Random(7)
        for _ in range(40):
            picked = ec.select_canary_tasks(tasks, 1, ["kernel/projection.blood"], state, rng=rng)
            if picked[0]["id"] == "rr-kernel-compact":
                hits += 1
        self.assertGreater(hits, 28)

        two = ec.select_canary_tasks(tasks, 2, [], state, rng=random.Random(1))
        self.assertEqual(len(two), 2)
        self.assertNotEqual(two[0]["id"], two[1]["id"])

    def test_bisect_culprit_finds_exact_first_bad_commit(self):
        commits = ["c1", "c2", "c3", "c4", "c5", "c6"]
        self.assertEqual(ec.bisect_culprit(commits, lambda s: s in {"c1", "c2", "c3"}), "c4")
        self.assertEqual(ec.bisect_culprit(commits, lambda s: False), "c1")
        self.assertEqual(ec.bisect_culprit(["only"], lambda s: False), "only")

    def test_revert_commit_on_branch_preserves_good_commits_and_main(self):
        repo = Path(tempfile.mkdtemp(prefix="canary-revert-test-"))
        git(repo, "init", "-b", "main")
        git(repo, "config", "user.name", "Test")
        git(repo, "config", "user.email", "test@example.com")
        (repo / "base.txt").write_text("base\n", encoding="utf-8")
        git(repo, "add", "base.txt")
        git(repo, "commit", "-m", "chore: base")
        main_sha = git(repo, "rev-parse", "main")

        git(repo, "branch", "evolve/auto", "main")
        git(repo, "checkout", "evolve/auto")
        (repo / "bad.txt").write_text("bug\n", encoding="utf-8")
        git(repo, "add", "bad.txt")
        git(repo, "commit", "-m", "feat: bad change")
        bad_sha = git(repo, "rev-parse", "HEAD")

        (repo / "good.txt").write_text("ok\n", encoding="utf-8")
        git(repo, "add", "good.txt")
        git(repo, "commit", "-m", "feat: good change")
        git(repo, "checkout", "main")

        with mock.patch.object(ec, "ROOT", repo):
            reverted_sha = ec.revert_commit_on_branch("evolve/auto", bad_sha, self.policy)

        self.assertIsNotNone(reverted_sha)
        self.assertEqual(git(repo, "rev-parse", "main"), main_sha)
        tree_files = git(repo, "ls-tree", "--name-only", "evolve/auto").splitlines()
        self.assertIn("good.txt", tree_files)
        self.assertNotIn("bad.txt", tree_files)

    def test_resolve_agent_cmd_and_timeout_by_mode(self):
        pol = {
            "agent_cmd_template": ["/bin/strong", "-p", "{prompt_text}"],
            "agent_cmd_by_mode": {"shrink": ["/bin/fast", "-p", "{prompt_text}"]},
            "round_timeout_sec": 600,
            "round_timeout_by_mode": {"shrink": 300},
        }
        self.assertEqual(el.resolve_agent_cmd_and_timeout(pol, "evolve"), (["/bin/strong", "-p", "{prompt_text}"], 600))
        self.assertEqual(el.resolve_agent_cmd_and_timeout(pol, "shrink"), (["/bin/fast", "-p", "{prompt_text}"], 300))


if __name__ == "__main__":
    unittest.main()
