#!/usr/bin/env python3
"""Async risk-weighted canary verifier for ruyi self-evolution.

Design goals (10x speed & cost optimization without losing regression detection):
- Batch-amortized verification on evolve/auto (never blocks L0 fast-merge rounds).
- Risk-budget trigger with randomized jitter + hard daily dollar/run cap.
- Stratified dynamic-weight task selection (relevance + historical fragility + staleness).
- Paired A/B baseline diff against main on failure to eliminate model-flake false positives.
- Automated git bisect + surgical git revert + Trace-to-Replay failure distillation dump.
"""

import argparse
import datetime
import json
import random
import subprocess
import sys
import tempfile
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import evolve_loop as el

ROOT = el.ROOT
FAILURES_DIR = ROOT / "tests/eval/live/results/canary-failures"


def compute_commit_risk(changed: list[str], policy: dict, hotspots: set[str] | None = None) -> int:
    """Compute incremental risk points for a commit based on paths and churn hotspots."""
    canary = policy.get("canary", {})
    weights = canary.get("risk_weights", {})
    core_prefixes = weights.get("core_prefixes", ["kernel/", "host-go/ehabi/", "host-go/httpapi/"])
    core_score = int(weights.get("core_score", 35))
    default_score = int(weights.get("default_score", 10))
    hotspot_bonus = int(weights.get("hotspot_bonus", 15))

    code_files = [
        f for f in changed
        if f != "EVOLUTION.md"
        and not f.startswith("docs/")
        and not f.endswith(".md")
        and not el._is_test_file(f)
    ]
    if not code_files:
        return 0

    touches_core = any(f.startswith(prefix) for f in code_files for prefix in core_prefixes)
    score = core_score if touches_core else default_score
    if hotspots and any(f in hotspots for f in code_files):
        score += hotspot_bonus
    return score


def should_trigger_canary(
    state: dict,
    policy: dict,
    has_unverified_commits: bool,
    force: bool = False,
    rng: random.Random | None = None,
) -> tuple[bool, str]:
    canary = policy.get("canary", {})
    if not has_unverified_commits and not force:
        return False, "no_unverified_commits"
    if force:
        return True, "forced"
    if not canary.get("enabled", True):
        return False, "disabled"

    daily_max = int(canary.get("daily_max_runs", 2))
    daily_runs = int(state.get("canary_daily_runs", 0))
    if daily_max > 0 and daily_runs >= daily_max:
        return False, f"daily_cap_reached({daily_runs}/{daily_max})"

    risk_score = int(state.get("risk_score", 0))
    base_threshold = int(canary.get("risk_threshold", 60))
    jitter = float(canary.get("jitter_ratio", 0.2))
    r = rng or random.Random()
    low = max(1, int(base_threshold * (1.0 - jitter)))
    high = max(low, int(base_threshold * (1.0 + jitter)))
    effective_threshold = r.randint(low, high)
    if risk_score < effective_threshold:
        return False, f"below_risk_threshold({risk_score}<{effective_threshold})"
    return True, f"risk_triggered({risk_score}>={effective_threshold})"


def _task_relevance(task: dict, changed_files: list[str]) -> float:
    if not changed_files:
        return 0.0
    changed_tokens = set()
    for path in changed_files:
        for part in Path(path).parts:
            stem = part.split(".")[0].lower()
            if len(stem) >= 3 and stem not in {"host-go", "tests", "docs", "cmd", "lib"}:
                changed_tokens.add(stem)

    task_blob = " ".join([
        str(task.get("id", "")),
        str(task.get("title", "")),
        str(task.get("category", "")),
        " ".join(task.get("protectedPaths", [])),
    ]).lower()

    hits = sum(1 for tok in changed_tokens if tok in task_blob)
    return min(4.0, float(hits) * 1.5)


def select_canary_tasks(
    suite_tasks: list[dict],
    pick: int,
    changed_files: list[str],
    state: dict,
    rng: random.Random | None = None,
) -> list[dict]:
    """Select `pick` tasks using relevance + historical fragility + staleness weighting."""
    if pick <= 0 or not suite_tasks:
        return []
    r = rng or random.Random()
    stats = state.get("canary_task_stats", {})
    current_epoch = int(state.get("canary_total_runs", 0))

    pool = list(suite_tasks)
    chosen: list[dict] = []
    for _ in range(min(pick, len(pool))):
        weights = []
        for task in pool:
            tid = str(task.get("id", ""))
            st = stats.get(tid, {})
            fails = int(st.get("fails", 0))
            last_run = int(st.get("last_run", -999))
            never_run = last_run < 0
            staleness = 3.0 if never_run else min(3.0, max(0.0, float(current_epoch - last_run) * 0.75))
            fragility = min(4.0, float(fails) * 2.0)
            relevance = _task_relevance(task, changed_files)
            w = 1.0 + relevance + fragility + staleness
            weights.append(w)
        selected = r.choices(pool, weights=weights, k=1)[0]
        chosen.append(selected)
        pool.remove(selected)
    return chosen


def _load_suite_tasks(repo_root: Path, rel_path: str) -> list[dict]:
    path = repo_root / rel_path
    if not path.exists():
        return []
    data = json.loads(path.read_text(encoding="utf-8"))
    return list(data.get("tasks", []))


def _build_binaries(wt: Path, policy: dict, host_bin: Path, log_path: Path | None, quiet: bool) -> None:
    el.run(
        ["go", "build", "-o", str(host_bin), "./cmd/ruyi-host"],
        wt / "host-go",
        policy,
        timeout=300,
        stream=True,
        log_path=log_path,
        label="go build ruyi-host",
        quiet=quiet,
    )
    el.run(
        ["make", "kernel-build"],
        wt,
        policy,
        timeout=300,
        stream=True,
        log_path=log_path,
        label="make kernel-build",
        quiet=quiet,
    )


def _eval_single_task(
    wt: Path,
    policy: dict,
    host_bin: Path,
    tasks_file: str,
    task_id: str,
    out_json: Path,
    log_path: Path | None,
    quiet: bool,
) -> tuple[bool, dict]:
    canary = policy.get("canary", {})
    cmd = [
        sys.executable,
        "tests/eval/live/run_live_eval.py",
        "--tasks", tasks_file,
        "--tasks-filter", task_id,
        "--host-bin", str(host_bin),
        "--kernel", str(wt / ".probe-out/ruyi_kernel"),
        "--model", str(canary.get("model", "magpie/opencode-go/deepseek-v4.1-flash")),
        "--runs", str(int(canary.get("runs", 1))),
        "--workers", "1",
        "--timeout", str(int(canary.get("timeout_sec", 240))),
        "--save-traces", "fail",
        "--max-cost-usd", str(float(canary.get("max_cost_usd", 0.35))),
        "--out", str(out_json),
    ]
    rc, _ = el.run(
        cmd,
        wt,
        policy,
        timeout=int(canary.get("timeout_sec", 240)) + 120,
        check=False,
        stream=True,
        log_path=log_path,
        label=f"canary:{task_id}",
        quiet=quiet,
    )
    report = {}
    if out_json.exists():
        try:
            report = json.loads(out_json.read_text(encoding="utf-8"))
        except json.JSONDecodeError:
            report = {}
    passed = rc == 0 and int(report.get("failed", 0) or 0) == 0
    return passed, report


def _run_task_on_ref(
    ref: str,
    policy: dict,
    tasks_file: str,
    task_id: str,
    log_path: Path | None,
    quiet: bool,
) -> tuple[bool, dict]:
    ts = datetime.datetime.now().strftime("%Y%m%d-%H%M%S-%f")
    wt = Path(tempfile.mkdtemp(prefix=f"ruyi-canary-{ts}-"))
    wt.rmdir()
    host_bin = Path(f"/tmp/ruyi-host-canary-{ts}")
    out_json = Path(f"/tmp/ruyi-canary-out-{ts}.json")
    el.run(["git", "worktree", "add", "--detach", str(wt), ref], ROOT, policy)
    try:
        _build_binaries(wt, policy, host_bin, log_path, quiet)
        return _eval_single_task(wt, policy, host_bin, tasks_file, task_id, out_json, log_path, quiet)
    finally:
        el.run(["git", "worktree", "remove", "--force", str(wt)], ROOT, policy, check=False)
        for p in (host_bin, out_json):
            if p.exists():
                p.unlink()


def bisect_culprit(
    commits: list[str],
    tester,
) -> str | None:
    """Binary-search oldest-to-newest `commits` for the first commit where `tester(sha)` returns False."""
    if not commits:
        return None
    if len(commits) == 1:
        return commits[0]
    lo, hi = 0, len(commits) - 1
    culprit = commits[-1]
    while lo <= hi:
        mid = (lo + hi) // 2
        ok = tester(commits[mid])
        if ok:
            lo = mid + 1
        else:
            culprit = commits[mid]
            hi = mid - 1
    return culprit


def write_failure_distillation(
    task_id: str,
    tasks_file: str,
    branch: str,
    head_sha: str,
    culprit_sha: str | None,
    report: dict,
    reverted: bool,
) -> Path:
    FAILURES_DIR.mkdir(parents=True, exist_ok=True)
    ts = datetime.datetime.now().strftime("%Y%m%d-%H%M%S")
    out = FAILURES_DIR / f"{ts}-{task_id}.json"
    payload = {
        "timestamp": datetime.datetime.now(datetime.timezone.utc).isoformat(),
        "task_id": task_id,
        "tasks_file": tasks_file,
        "branch": branch,
        "head_sha": head_sha,
        "culprit_sha": culprit_sha,
        "auto_reverted": reverted,
        "distillation_hint": "Fix root cause AND add a deterministic $0 offline unit/replay test so this regression never requires live LLM tokens again.",
        "report_summary": {
            "passed": report.get("passed"),
            "failed": report.get("failed"),
            "costUsd": report.get("costUsd"),
        },
    }
    out.write_text(json.dumps(payload, indent=2) + "\n", encoding="utf-8")
    return out


def revert_commit_on_branch(branch: str, culprit_sha: str, policy: dict) -> str | None:
    """Surgically revert culprit_sha on `branch` inside an isolated worktree without touching main."""
    ts = datetime.datetime.now().strftime("%Y%m%d-%H%M%S")
    wt = Path(f"/tmp/ruyi-revert-{ts}")
    tmp_branch = f"evolve/revert-{ts}"
    el.run(["git", "worktree", "add", "-b", tmp_branch, str(wt), branch], ROOT, policy)
    try:
        _, base_sha = el.run(["git", "rev-parse", "HEAD"], wt, policy)
        rc, _ = el.run(["git", "revert", "--no-edit", culprit_sha], wt, policy, check=False)
        if rc != 0:
            el.run(["git", "revert", "--abort"], wt, policy, check=False)
            return None
        _, new_sha = el.run(["git", "rev-parse", "HEAD"], wt, policy)
        el.run(["git", "update-ref", f"refs/heads/{branch}", new_sha.strip(), base_sha.strip()], ROOT, policy)
        return new_sha.strip()
    finally:
        el.run(["git", "worktree", "remove", "--force", str(wt)], ROOT, policy, check=False)
        el.run(["git", "branch", "-D", tmp_branch], ROOT, policy, check=False)


def run_canary(policy: dict, dry_run: bool = False, force: bool = False, no_revert: bool = False, quiet: bool = False) -> None:
    el.LOG_DIR.mkdir(parents=True, exist_ok=True)
    state = el.load_state()
    branch = policy["integration_branch"]
    rc, head_out = el.run(["git", "rev-parse", "--verify", branch], ROOT, policy, check=False)
    target_ref = branch if rc == 0 else "main"
    _, head_sha_out = el.run(["git", "rev-parse", target_ref], ROOT, policy)
    head_sha = head_sha_out.strip()

    last_verified = state.get("last_verified_sha")
    if not last_verified:
        _, main_sha = el.run(["git", "rev-parse", "main"], ROOT, policy)
        last_verified = main_sha.strip()

    _, commits_out = el.run(["git", "rev-list", "--reverse", f"{last_verified}..{head_sha}"], ROOT, policy, check=False)
    unverified_commits = [c.strip() for c in commits_out.splitlines() if c.strip()]

    should_run, reason = should_trigger_canary(
        state, policy, has_unverified_commits=len(unverified_commits) > 0, force=force
    )

    _, diff_files_out = el.run(["git", "diff", "--name-only", last_verified, head_sha], ROOT, policy, check=False)
    changed_files = [f.strip() for f in diff_files_out.splitlines() if f.strip()]

    canary_cfg = policy.get("canary", {})
    planned: list[tuple[str, dict]] = []
    for suite in canary_cfg.get("suites", []):
        tasks = _load_suite_tasks(ROOT, suite["tasks"])
        picked = select_canary_tasks(tasks, int(suite.get("pick", 1)), changed_files, state)
        for t in picked:
            planned.append((suite["tasks"], t))

    if dry_run:
        ids = [f"{t['id']} ({Path(tf).name})" for tf, t in planned]
        el.log_stage(
            "CANARY_DRY_RUN",
            f"ref={target_ref} ({head_sha[:8]}) unverified={len(unverified_commits)} "
            f"risk={state.get('risk_score', 0)} trigger={should_run} ({reason}) "
            f"selected={ids}",
            quiet=quiet,
        )
        return

    if not should_run:
        el.log_stage("CANARY_SKIP", f"ref={target_ref} ({head_sha[:8]}) reason={reason}", quiet=quiet)
        return

    ts = datetime.datetime.now().strftime("%Y%m%d-%H%M%S")
    log_path = el.LOG_DIR / f"{ts}-canary.log"
    log_path.write_text("", encoding="utf-8")
    el.update_latest_symlink(log_path)

    el.log_stage(
        "CANARY_START",
        f"ref={target_ref} ({head_sha[:8]}) batch={len(unverified_commits)} commits "
        f"reason={reason} tasks={[t['id'] for _, t in planned]}",
        log_path=log_path,
        quiet=quiet,
    )

    start_t = time.monotonic()
    wt = Path(f"/tmp/ruyi-canary-batch-{ts}")
    host_bin = Path(f"/tmp/ruyi-host-canary-{ts}")
    el.run(["git", "worktree", "add", "--detach", str(wt), head_sha], ROOT, policy)
    failures: list[tuple[str, str, dict]] = []
    stats = state.setdefault("canary_task_stats", {})
    total_runs = int(state.get("canary_total_runs", 0)) + 1

    try:
        _build_binaries(wt, policy, host_bin, log_path, quiet)
        for tasks_file, task in planned:
            tid = str(task["id"])
            out_json = Path(f"/tmp/ruyi-canary-{ts}-{tid}.json")
            passed, report = _eval_single_task(wt, policy, host_bin, tasks_file, tid, out_json, log_path, quiet)
            if out_json.exists():
                out_json.unlink()
            st = stats.setdefault(tid, {"fails": 0, "last_run": -1})
            st["last_run"] = total_runs
            if not passed:
                st["fails"] = int(st.get("fails", 0)) + 1
                failures.append((tasks_file, tid, report))
    finally:
        el.run(["git", "worktree", "remove", "--force", str(wt)], ROOT, policy, check=False)
        if host_bin.exists():
            host_bin.unlink()

    state["canary_daily_runs"] = int(state.get("canary_daily_runs", 0)) + 1
    state["canary_total_runs"] = total_runs

    if not failures:
        state["last_verified_sha"] = head_sha
        state["risk_score"] = 0
        el.save_state(state)
        el.log_stage(
            "CANARY_PASS",
            f"verified {head_sha[:8]} ({len(planned)} tasks, {int(time.monotonic() - start_t)}s)",
            log_path=log_path,
            quiet=quiet,
        )
        return

    # Paired A/B baseline diff against main to eliminate model-flake false positives.
    confirmed_regressions = []
    for tasks_file, tid, report in failures:
        el.log_stage("CANARY_AB", f"re-running failed task {tid} on main baseline for A/B diff...", log_path=log_path, quiet=quiet)
        main_ok, _ = _run_task_on_ref("main", policy, tasks_file, tid, log_path, quiet)
        if not main_ok:
            el.log_stage("CANARY_FLAKE", f"{tid} also failed on main -> env/model flake, not blaming {target_ref}", log_path=log_path, quiet=quiet)
            continue
        el.log_stage("CANARY_REGRESSION", f"{tid} PASSED on main but FAILED on {target_ref} -> confirmed regression!", log_path=log_path, quiet=quiet)
        confirmed_regressions.append((tasks_file, tid, report))

    if not confirmed_regressions:
        el.save_state(state)
        return

    tasks_file, tid, report = confirmed_regressions[0]
    culprit = bisect_culprit(
        unverified_commits,
        lambda sha: _run_task_on_ref(sha, policy, tasks_file, tid, log_path, quiet)[0],
    )
    reverted_sha = None
    if culprit and target_ref == branch and canary_cfg.get("auto_revert", True) and not no_revert:
        reverted_sha = revert_commit_on_branch(branch, culprit, policy)

    artifact = write_failure_distillation(
        task_id=tid,
        tasks_file=tasks_file,
        branch=target_ref,
        head_sha=head_sha,
        culprit_sha=culprit,
        report=report,
        reverted=reverted_sha is not None,
    )
    el.save_state(state)
    summary = (
        f"[ruyi:canary] confirmed regression on {tid} (culprit={culprit[:8] if culprit else 'unknown'}, "
        f"reverted={reverted_sha[:8] if reverted_sha else 'no'}) -> {artifact.relative_to(ROOT)}"
    )
    el.notify_webhook(policy, "canary_regression", {
        "task_id": tid,
        "culprit_sha": culprit,
        "reverted_sha": reverted_sha,
        "artifact": str(artifact.relative_to(ROOT)),
        "summary": summary,
    })
    el.log_stage("CANARY_ACTION", summary, log_path=log_path, quiet=quiet)
    sys.exit(1)


CANARY_LOCK_FILE = ROOT / ".git/evolve-canary.lock"


def _acquire_canary_lock():
    import contextlib, fcntl, os

    @contextlib.contextmanager
    def _ctx():
        CANARY_LOCK_FILE.parent.mkdir(parents=True, exist_ok=True)
        fd = open(CANARY_LOCK_FILE, "w", encoding="utf-8")
        try:
            fcntl.flock(fd.fileno(), fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError:
            fd.close()
            sys.exit(f"ALREADY_RUNNING: another evolve_canary instance holds {CANARY_LOCK_FILE}")
        try:
            fd.write(f"{os.getpid()}\n")
            fd.flush()
            yield
        finally:
            try:
                fcntl.flock(fd.fileno(), fcntl.LOCK_UN)
            finally:
                fd.close()

    return _ctx()


def main() -> None:
    parser = argparse.ArgumentParser(description="Async risk-weighted canary verifier for ruyi.")
    parser.add_argument("--dry-run", action="store_true", help="Print risk score, trigger decision, and selected tasks without running evals.")
    parser.add_argument("--force", action="store_true", help="Run canary immediately regardless of risk threshold or daily cap.")
    parser.add_argument("--no-revert", action="store_true", help="Disable automatic git revert on confirmed regression.")
    parser.add_argument("--quiet", action="store_true", help="Write live output only to log files.")
    args = parser.parse_args()

    policy = el.load_policy()
    if args.dry_run:
        run_canary(policy, dry_run=True, force=args.force, no_revert=args.no_revert, quiet=args.quiet)
        return
    with _acquire_canary_lock():
        run_canary(policy, dry_run=False, force=args.force, no_revert=args.no_revert, quiet=args.quiet)


if __name__ == "__main__":
    main()
