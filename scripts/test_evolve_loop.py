#!/usr/bin/env python3
"""Deterministic unit tests for scripts/evolve_loop.py safety invariants."""

import io
import json
import subprocess
import tempfile
import unittest
from pathlib import Path
from unittest import mock

import evolve_loop


def git(cwd: Path, *args: str) -> str:
    res = subprocess.run(
        ["git", *args],
        cwd=str(cwd),
        text=True,
        capture_output=True,
        check=True,
    )
    return res.stdout.strip()


def init_temp_repo() -> tuple[Path, str]:
    repo = Path(tempfile.mkdtemp(prefix="evolve-test-repo-"))
    git(repo, "init", "-b", "main")
    git(repo, "config", "user.name", "Test User")
    git(repo, "config", "user.email", "test@example.com")
    (repo / "EVOLUTION.md").write_text("# EVOLUTION.md\n\n## Open\n- [EV-1] fix bug\n", encoding="utf-8")
    (repo / "app.go").write_text("package main\n\nfunc a() {}\nfunc b() {}\nfunc c() {}\n", encoding="utf-8")
    (repo / "tests/go").mkdir(parents=True, exist_ok=True)
    (repo / "tests/go/architecture_guard_test.go").write_text("package tests\n", encoding="utf-8")
    git(repo, "add", ".")
    git(repo, "commit", "-m", "chore: initial")
    base_sha = git(repo, "rev-parse", "HEAD")
    return repo, base_sha


class _FakeResponse:
    def __init__(self, status: int):
        self.status = status

    def __enter__(self):
        return self

    def __exit__(self, exc_type, exc, tb):
        return False


class TestEvolveLoopSafety(unittest.TestCase):
    def setUp(self):
        self.policy = {
            "shrink_every_n_commits": 6,
            "max_files_evolve": 2,
            "max_net_loc_evolve": 5,
            "immutable_globs": [
                "tests/go/*guard*.go",
                "scripts/evolve_loop.py",
            ],
            "webhook_url": "",
            "webhook_timeout_sec": 2,
            "env": {},
            "extra_path_prefixes": [],
        }

    def test_select_mode_priority(self):
        repo, _ = init_temp_repo()
        state = {"commits_since_shrink": 0}
        self.assertEqual(evolve_loop.select_mode(repo, state, self.policy, None), ("evolve", "code-self.md"))

        (repo / "EVOLUTION.md").write_text("# EVOLUTION.md\n\n## Open\n- _None._\n", encoding="utf-8")
        self.assertEqual(evolve_loop.select_mode(repo, state, self.policy, None), ("discover", "discover-self.md"))

        state["commits_since_shrink"] = 6
        self.assertEqual(evolve_loop.select_mode(repo, state, self.policy, None), ("shrink", "shrink-self.md"))
        self.assertEqual(evolve_loop.select_mode(repo, state, self.policy, "discover"), ("discover", "discover-self.md"))

    def test_audit_rejects_no_commit_and_dirty_worktree(self):
        repo, base = init_temp_repo()
        with self.assertRaisesRegex(RuntimeError, "NO_COMMIT"):
            evolve_loop.audit_diff(repo, base, "evolve", self.policy)

        (repo / "app.go").write_text("package main\nfunc a() { /* edit */ }\n", encoding="utf-8")
        git(repo, "add", "app.go")
        git(repo, "commit", "-m", "fix: small change")
        (repo / "stray.tmp").write_text("junk", encoding="utf-8")
        with self.assertRaisesRegex(RuntimeError, "DIRTY_WORKTREE"):
            evolve_loop.audit_diff(repo, base, "evolve", self.policy)

    def test_audit_rejects_co_authored_by_trailer(self):
        repo, base = init_temp_repo()
        (repo / "app.go").write_text("package main\nfunc a() { _ = 1 }\n", encoding="utf-8")
        git(repo, "add", "app.go")
        git(repo, "commit", "-m", "fix: edit\n\nCo-Authored-By: Bot <bot@example.com>")
        with self.assertRaisesRegex(RuntimeError, "FORBIDDEN_TRAILER"):
            evolve_loop.audit_diff(repo, base, "evolve", self.policy)

    def test_audit_enforces_discover_readonly(self):
        repo, base = init_temp_repo()
        (repo / "app.go").write_text("package main\n// illegal edit in discover\n", encoding="utf-8")
        git(repo, "add", "app.go")
        git(repo, "commit", "-m", "docs: bad discover")
        with self.assertRaisesRegex(RuntimeError, "DISCOVER_WRITE_VIOLATION"):
            evolve_loop.audit_diff(repo, base, "discover", self.policy)

    def test_audit_enforces_immutable_globs(self):
        repo, base = init_temp_repo()
        (repo / "tests/go/architecture_guard_test.go").write_text("package tests\n// weakened\n", encoding="utf-8")
        git(repo, "add", "tests/go/architecture_guard_test.go")
        git(repo, "commit", "-m", "test: weaken guard")
        with self.assertRaisesRegex(RuntimeError, "IMMUTABLE_PATH_TOUCHED"):
            evolve_loop.audit_diff(repo, base, "evolve", self.policy)

    def test_audit_enforces_blast_radius_and_shrink_net_deletion(self):
        repo, base = init_temp_repo()
        (repo / "app.go").write_text("package main\n" + "\n".join(f"var x{i} = {i}" for i in range(15)) + "\n", encoding="utf-8")
        git(repo, "add", "app.go")
        git(repo, "commit", "-m", "feat: too big")
        with self.assertRaisesRegex(RuntimeError, "BLAST_RADIUS_LOC"):
            evolve_loop.audit_diff(repo, base, "evolve", self.policy)
        with self.assertRaisesRegex(RuntimeError, "SHRINK_FAILED"):
            evolve_loop.audit_diff(repo, base, "shrink", self.policy)

        repo2, base2 = init_temp_repo()
        (repo2 / "app.go").write_text("package main\n", encoding="utf-8")
        git(repo2, "add", "app.go")
        git(repo2, "commit", "-m", "refactor: delete dead funcs")
        changed = evolve_loop.audit_diff(repo2, base2, "shrink", self.policy)
        self.assertEqual(changed, ["app.go"])

    def test_audit_excludes_test_files_from_evolve_loc_cap(self):
        repo, base = init_temp_repo()
        (repo / "app_test.go").write_text(
            "package main\n" + "\n".join(f"// line {i}" for i in range(20)) + "\n",
            encoding="utf-8",
        )
        (repo / "app.go").write_text(
            "package main\n\nfunc a() {}\nfunc b() {}\nfunc c() {}\nfunc d() {}\n",
            encoding="utf-8",
        )
        git(repo, "add", "app_test.go", "app.go")
        git(repo, "commit", "-m", "feat: small prod change with thorough test")
        changed = evolve_loop.audit_diff(repo, base, "evolve", self.policy)
        self.assertEqual(set(changed), {"app.go", "app_test.go"})
        with self.assertRaisesRegex(RuntimeError, "SHRINK_FAILED"):
            evolve_loop.audit_diff(repo, base, "shrink", self.policy)

    def test_notify_webhook_payload_and_error_isolation(self):
        captured = []

        def fake_urlopen(req, timeout=5):
            captured.append((req.method, json.loads(req.data.decode("utf-8")), timeout))
            return _FakeResponse(200)

        pol = {**self.policy, "webhook_url": "webhook://unit-test"}
        with mock.patch("urllib.request.urlopen", side_effect=fake_urlopen):
            ok = evolve_loop.notify_webhook(pol, "merged", {"summary": "[ruyi:evolve] ok"})
        self.assertTrue(ok)
        self.assertEqual(len(captured), 1)
        self.assertEqual(captured[0][0], "POST")
        self.assertEqual(captured[0][1]["event"], "merged")
        self.assertEqual(captured[0][1]["summary"], "[ruyi:evolve] ok")

        with mock.patch("urllib.request.urlopen", side_effect=OSError("connection refused")):
            self.assertFalse(evolve_loop.notify_webhook(pol, "circuit_breaker", {"summary": "down"}))

    def test_run_streams_to_log_and_enforces_timeout(self):
        tmp = Path(tempfile.mkdtemp(prefix="evolve-stream-"))
        log_file = tmp / "live.log"
        rc, out = evolve_loop.run(
            ["python3", "-c", "print('line-1'); print('line-2')"],
            tmp,
            self.policy,
            timeout=10,
            stream=True,
            log_path=log_file,
            quiet=True,
        )
        self.assertEqual(rc, 0)
        self.assertIn("line-1", out)
        self.assertIn("line-2", log_file.read_text(encoding="utf-8"))

        with self.assertRaisesRegex(RuntimeError, "TIMEOUT"):
            evolve_loop.run(
                ["python3", "-c", "import time; time.sleep(5)"],
                tmp,
                self.policy,
                timeout=1,
                stream=True,
                log_path=log_file,
                heartbeat_sec=1,
                quiet=True,
            )

    def test_heavy_gate_manual_by_default_and_explicit_opt_in(self):
        manual_pol = {
            **self.policy,
            "heavy_gate_mode": "manual",
            "heavy_gate_every_n_commits": 1,
            "heavy_gate_trigger_prefixes": ["kernel/", "host-go/ehabi/"],
        }
        state = {"commits_since_heavy": 99}
        self.assertFalse(evolve_loop.should_run_heavy_gate(["kernel/main.blood"], state, manual_pol, force_heavy=False))
        self.assertTrue(evolve_loop.should_run_heavy_gate(["kernel/main.blood"], state, manual_pol, force_heavy=True))

        omitted_pol = {**self.policy, "heavy_gate_every_n_commits": 1, "heavy_gate_trigger_prefixes": ["kernel/"]}
        self.assertFalse(evolve_loop.should_run_heavy_gate(["kernel/main.blood"], state, omitted_pol, force_heavy=False))

        auto_pol = {
            **self.policy,
            "heavy_gate_mode": "auto",
            "heavy_gate_every_n_commits": 3,
            "heavy_gate_trigger_prefixes": ["kernel/"],
        }
        self.assertTrue(evolve_loop.should_run_heavy_gate(["kernel/main.blood"], {"commits_since_heavy": 0}, auto_pol))
        self.assertFalse(evolve_loop.should_run_heavy_gate(["docs/a.md"], {"commits_since_heavy": 1}, auto_pol))
        self.assertTrue(evolve_loop.should_run_heavy_gate(["docs/a.md"], {"commits_since_heavy": 2}, auto_pol))


if __name__ == "__main__":
    unittest.main()
