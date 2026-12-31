#!/usr/bin/env python3
"""Deterministic outer supervisor for ruyi self-evolution.

Guarantees:
- Hard git worktree isolation (never mutates main or user's working tree).
- Mechanical diff audit (immutable constitution paths, blast radius, shrink LOC check, trailer check).
- Process-group timeout kill (prevents orphan LSP/blood/go test subprocesses).
- Real-time streamed output + live log file + heartbeat progress banners.
- Path-routed fast/heavy gates wired to Makefile targets.
- Consecutive-failure and daily-round circuit breakers.
"""

import argparse
import contextlib
import datetime
import fcntl
import fnmatch
import json
import os
import re
import signal
import subprocess
import sys
import threading
import time
import urllib.error
import urllib.request
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
POLICY_PATH = ROOT / "scripts/evolve_policy.json"
STATE_FILE = ROOT / ".git/evolve-state.json"
LOCK_FILE = ROOT / ".git/evolve.lock"
LOG_DIR = ROOT / ".git/evolve-logs"


def now_hms() -> str:
    return datetime.datetime.now().strftime("%H:%M:%S")


def log_stage(stage: str, message: str, log_path: Path | None = None, quiet: bool = False) -> None:
    line = f"[{now_hms()}] [{stage}] {message}\n"
    if not quiet:
        sys.stdout.write(line)
        sys.stdout.flush()
    if log_path is not None:
        with open(log_path, "a", encoding="utf-8") as fh:
            fh.write(line)
            fh.flush()


def update_latest_symlink(log_path: Path) -> None:
    latest = LOG_DIR / "latest.log"
    try:
        if latest.is_symlink() or latest.exists():
            latest.unlink()
        latest.symlink_to(log_path.name)
    except OSError:
        pass


@contextlib.contextmanager
def acquire_run_lock():
    LOCK_FILE.parent.mkdir(parents=True, exist_ok=True)
    fd = open(LOCK_FILE, "w", encoding="utf-8")
    try:
        fcntl.flock(fd.fileno(), fcntl.LOCK_EX | fcntl.LOCK_NB)
    except BlockingIOError:
        fd.close()
        sys.exit(f"ALREADY_RUNNING: another evolve_loop instance holds {LOCK_FILE}")
    try:
        fd.write(f"{os.getpid()}\n")
        fd.flush()
        yield
    finally:
        try:
            fcntl.flock(fd.fileno(), fcntl.LOCK_UN)
        finally:
            fd.close()


def load_policy() -> dict:
    return json.loads(POLICY_PATH.read_text(encoding="utf-8"))


def build_env(policy: dict, extra_env: dict | None = None) -> dict:
    env = dict(os.environ)
    prefixes = [p for p in policy.get("extra_path_prefixes", []) if os.path.isdir(p)]
    if prefixes:
        env["PATH"] = os.pathsep.join(prefixes + [env.get("PATH", "")])
    env.update(policy.get("env", {}))
    env.setdefault("PYTHONUNBUFFERED", "1")
    if extra_env:
        env.update(extra_env)
    return env


def run(
    cmd: list[str],
    cwd: Path,
    policy: dict,
    timeout: int = 600,
    extra_env: dict | None = None,
    check: bool = True,
    stream: bool = False,
    log_path: Path | None = None,
    label: str = "",
    heartbeat_sec: int = 30,
    quiet: bool = False,
):
    proc = subprocess.Popen(
        cmd,
        cwd=str(cwd),
        env=build_env(policy, extra_env),
        text=True,
        bufsize=1,
        stdout=subprocess.PIPE,
        stderr=subprocess.STDOUT,
        start_new_session=True,
    )
    if not stream:
        try:
            out, _ = proc.communicate(timeout=timeout)
        except subprocess.TimeoutExpired:
            try:
                os.killpg(proc.pid, signal.SIGKILL)
            except ProcessLookupError:
                pass
            proc.communicate()
            raise RuntimeError(f"TIMEOUT ({timeout}s): {' '.join(cmd)}")
        if check and proc.returncode != 0:
            raise RuntimeError(f"EXIT {proc.returncode}: {' '.join(cmd)}\n{out[-2000:]}")
        return proc.returncode, out

    chunks: list[str] = []
    start_t = time.monotonic()
    last_out_t = [start_t]
    log_fh = open(log_path, "a", encoding="utf-8") if log_path is not None else None

    def _reader() -> None:
        assert proc.stdout is not None
        for line in proc.stdout:
            chunks.append(line)
            last_out_t[0] = time.monotonic()
            if not quiet:
                sys.stdout.write(line)
                sys.stdout.flush()
            if log_fh is not None:
                log_fh.write(line)
                log_fh.flush()

    reader = threading.Thread(target=_reader, daemon=True)
    reader.start()

    try:
        while True:
            elapsed = time.monotonic() - start_t
            remaining = timeout - elapsed
            if remaining <= 0:
                try:
                    os.killpg(proc.pid, signal.SIGKILL)
                except ProcessLookupError:
                    pass
                proc.wait()
                reader.join(timeout=2)
                raise RuntimeError(f"TIMEOUT ({timeout}s): {' '.join(cmd)}")
            try:
                proc.wait(timeout=min(remaining, max(1, heartbeat_sec)))
                break
            except subprocess.TimeoutExpired:
                idle = time.monotonic() - last_out_t[0]
                if idle >= heartbeat_sec:
                    tag = label or Path(cmd[0]).name
                    hb = f"[{now_hms()}] [HEARTBEAT] {tag} running... elapsed={int(time.monotonic() - start_t)}s/{timeout}s\n"
                    if not quiet:
                        sys.stdout.write(hb)
                        sys.stdout.flush()
                    if log_fh is not None:
                        log_fh.write(hb)
                        log_fh.flush()
        reader.join(timeout=5)
    finally:
        if log_fh is not None:
            log_fh.close()

    out = "".join(chunks)
    if check and proc.returncode != 0:
        raise RuntimeError(f"EXIT {proc.returncode}: {' '.join(cmd)}\n{out[-2000:]}")
    return proc.returncode, out


def load_state() -> dict:
    today = datetime.date.today().isoformat()
    if STATE_FILE.exists():
        state = json.loads(STATE_FILE.read_text(encoding="utf-8"))
        if state.get("date") != today:
            state["date"] = today
            state["daily_rounds"] = 0
            state["canary_daily_runs"] = 0
        state.setdefault("risk_score", 0)
        state.setdefault("canary_daily_runs", 0)
        state.setdefault("canary_total_runs", 0)
        return state
    return {
        "date": today,
        "daily_rounds": 0,
        "consecutive_failures": 0,
        "commits_since_shrink": 0,
        "commits_since_heavy": 0,
        "risk_score": 0,
        "canary_daily_runs": 0,
        "canary_total_runs": 0,
    }


def save_state(state: dict) -> None:
    STATE_FILE.write_text(json.dumps(state, indent=2) + "\n", encoding="utf-8")


def notify_webhook(policy: dict, event: str, payload: dict) -> bool:
    url = (os.environ.get("EVOLVE_WEBHOOK_URL") or policy.get("webhook_url") or "").strip()
    if not url:
        return False
    body = json.dumps({
        "event": event,
        "timestamp": datetime.datetime.now(datetime.timezone.utc).isoformat(),
        **payload,
    }).encode("utf-8")
    req = urllib.request.Request(
        url,
        data=body,
        headers={"Content-Type": "application/json"},
        method="POST",
    )
    timeout = float(policy.get("webhook_timeout_sec", 5))
    try:
        with urllib.request.urlopen(req, timeout=timeout) as resp:
            return 200 <= resp.status < 300
    except (urllib.error.URLError, TimeoutError, OSError, ValueError) as exc:
        print(f"WEBHOOK_WARN ({event}): {exc}", file=sys.stderr)
        return False


def extract_open_tasks(wt: Path) -> list[str]:
    evo = wt / "EVOLUTION.md"
    if not evo.exists():
        return []
    text = evo.read_text(encoding="utf-8")
    match = re.search(r"## Open\s*\n(.*?)(?=\n## |\Z)", text, re.S)
    if not match:
        return []
    lines = []
    for raw in match.group(1).splitlines():
        cleaned = raw.strip().lstrip("-* ").strip()
        if not cleaned or cleaned.lower().startswith("_none") or cleaned.lower() in {"none", "none.", "(none)"}:
            continue
        lines.append(cleaned)
    return lines


def has_open_tasks(wt: Path) -> bool:
    return len(extract_open_tasks(wt)) > 0


def resolve_agent_cmd_and_timeout(policy: dict, mode: str) -> tuple[list[str], int]:
    by_mode = policy.get("agent_cmd_by_mode", {}) or {}
    template = by_mode.get(mode) or policy["agent_cmd_template"]
    timeout_by_mode = policy.get("round_timeout_by_mode", {}) or {}
    timeout = int(timeout_by_mode.get(mode) or policy.get("round_timeout_sec", 600))
    return list(template), timeout


def compute_commit_risk(changed: list[str], policy: dict) -> int:
    canary = policy.get("canary", {}) or {}
    weights = canary.get("risk_weights", {}) or {}
    core_prefixes = weights.get("core_prefixes", ["kernel/", "host-go/ehabi/", "host-go/httpapi/"])
    core_score = int(weights.get("core_score", 35))
    default_score = int(weights.get("default_score", 10))
    code_files = [
        f for f in changed
        if f != "EVOLUTION.md" and not f.startswith("docs/") and not f.endswith(".md") and not _is_test_file(f)
    ]
    if not code_files:
        return 0
    return core_score if any(f.startswith(p) for f in code_files for p in core_prefixes) else default_score


def select_mode(wt: Path, state: dict, policy: dict, forced_mode: str | None) -> tuple[str, str]:
    if forced_mode:
        mapping = {
            "evolve": "code-self.md",
            "discover": "discover-self.md",
            "shrink": "shrink-self.md",
        }
        return forced_mode, mapping[forced_mode]
    if state["commits_since_shrink"] >= policy["shrink_every_n_commits"]:
        return "shrink", "shrink-self.md"
    if not has_open_tasks(wt):
        return "discover", "discover-self.md"
    return "evolve", "code-self.md"


def _is_test_file(path: str) -> bool:
    return path.endswith(("_test.go", "_tests.blood", "_test.dart"))


def audit_diff(wt: Path, base_sha: str, mode: str, policy: dict) -> list[str]:
    _, files_out = run(["git", "diff", "--name-only", base_sha, "HEAD"], wt, policy)
    changed = [f.strip() for f in files_out.splitlines() if f.strip()]
    if not changed:
        raise RuntimeError("NO_COMMIT: agent produced no commit")

    _, status_out = run(["git", "status", "--porcelain"], wt, policy)
    if status_out.strip():
        raise RuntimeError(f"DIRTY_WORKTREE:\n{status_out}")

    _, msg = run(["git", "log", f"{base_sha}..HEAD", "--format=%B"], wt, policy)
    if "co-authored-by" in msg.lower():
        raise RuntimeError("FORBIDDEN_TRAILER: Co-Authored-By detected")

    if mode == "discover":
        if set(changed) != {"EVOLUTION.md"}:
            raise RuntimeError(f"DISCOVER_WRITE_VIOLATION: only EVOLUTION.md may change, got {changed}")
        return changed

    for path in changed:
        for pat in policy["immutable_globs"]:
            if fnmatch.fnmatch(path, pat):
                raise RuntimeError(f"IMMUTABLE_PATH_TOUCHED: {path} matched {pat}")

    _, numstat = run(["git", "diff", "--numstat", base_sha, "HEAD"], wt, policy)
    ins = 0
    dels = 0
    prod_ins = 0
    prod_dels = 0
    for line in numstat.splitlines():
        parts = line.split("\t", 2)
        if len(parts) != 3:
            continue
        a, d, path = parts
        if path == "EVOLUTION.md" or a == "-" or d == "-":
            continue
        ai, di = int(a), int(d)
        ins += ai
        dels += di
        if not _is_test_file(path):
            prod_ins += ai
            prod_dels += di

    code_files = [f for f in changed if f != "EVOLUTION.md"]
    if mode == "evolve":
        if len(code_files) > policy["max_files_evolve"]:
            raise RuntimeError(f"BLAST_RADIUS_FILES: {len(code_files)} > {policy['max_files_evolve']}")
        if (prod_ins - prod_dels) > policy["max_net_loc_evolve"]:
            raise RuntimeError(f"BLAST_RADIUS_LOC: +{prod_ins - prod_dels} > {policy['max_net_loc_evolve']}")
    elif mode == "shrink":
        if dels <= ins:
            raise RuntimeError(f"SHRINK_FAILED: expected deletions > insertions, got +{ins}/-{dels}")

    return changed


def should_run_heavy_gate(
    changed: list[str],
    state: dict,
    policy: dict,
    force_heavy: bool = False,
) -> bool:
    if force_heavy:
        return True
    if policy.get("heavy_gate_mode", "manual") != "auto":
        return False
    prefixes = policy.get("heavy_gate_trigger_prefixes", [])
    every_n = int(policy.get("heavy_gate_every_n_commits", 0) or 0)
    prefix_hit = any(f.startswith(prefix) for f in changed for prefix in prefixes)
    cadence_hit = every_n > 0 and (state.get("commits_since_heavy", 0) + 1 >= every_n)
    return prefix_hit or cadence_hit


def run_gates(
    wt: Path,
    changed: list[str],
    state: dict,
    mode: str,
    policy: dict,
    log_path: Path | None = None,
    quiet: bool = False,
    force_heavy: bool = False,
) -> None:
    if mode == "discover":
        return
    t = policy["gate_timeout_sec"]
    gates: list[tuple[list[str], int]] = [(["make", "invariants-test"], t)]

    if any(f.startswith("host-go/") for f in changed):
        gates.append((["make", "host-test"], t))
    if any(f.startswith("kernel/") for f in changed):
        gates.append((["make", "kernel-test", "kernel-integration"], t))
    if any(f.startswith("clients/desktop/") for f in changed):
        gates.append((["make", "desktop-test"], t))

    need_heavy = should_run_heavy_gate(changed, state, policy, force_heavy=force_heavy)
    if need_heavy:
        gates.append((["make", "eval-live-gate"], t * 2))

    for idx, (cmd, gate_timeout) in enumerate(gates, 1):
        g_start = time.monotonic()
        cmd_str = " ".join(cmd)
        log_stage("GATE", f"({idx}/{len(gates)}) running: {cmd_str}", log_path=log_path, quiet=quiet)
        run(cmd, wt, policy, timeout=gate_timeout, stream=True, log_path=log_path, label=cmd_str, quiet=quiet)
        log_stage("GATE", f"({idx}/{len(gates)}) PASS: {cmd_str} ({int(time.monotonic() - g_start)}s)", log_path=log_path, quiet=quiet)

    if need_heavy:
        state["commits_since_heavy"] = 0
    else:
        state["commits_since_heavy"] = state.get("commits_since_heavy", 0) + 1


def run_heavy_gate_only(policy: dict, quiet: bool = False) -> None:
    LOG_DIR.mkdir(parents=True, exist_ok=True)
    start_t = time.monotonic()
    state = load_state()
    branch = policy["integration_branch"]
    rc, _ = run(["git", "rev-parse", "--verify", branch], ROOT, policy, check=False)
    start_ref = branch if rc == 0 else "HEAD"
    ts = datetime.datetime.now().strftime("%Y%m%d-%H%M%S")
    wt = Path(f"/tmp/ruyi-heavy-{ts}")
    log_path = LOG_DIR / f"{ts}-heavy-gate.log"
    log_path.write_text("", encoding="utf-8")
    update_latest_symlink(log_path)
    run(["git", "worktree", "add", "--detach", str(wt), start_ref], ROOT, policy)
    try:
        _, base_sha = run(["git", "rev-parse", "HEAD"], wt, policy)
        log_stage(
            "HEAVY_GATE",
            f"running make eval-live-gate on {start_ref} ({base_sha.strip()[:8]}) log={log_path.relative_to(ROOT)}",
            log_path=log_path,
            quiet=quiet,
        )
        run(
            ["make", "eval-live-gate"],
            wt,
            policy,
            timeout=policy["gate_timeout_sec"] * 2,
            stream=True,
            log_path=log_path,
            label="make eval-live-gate",
            quiet=quiet,
        )
        state["commits_since_heavy"] = 0
        save_state(state)
        log_stage(
            "HEAVY_GATE",
            f"PASS ({int(time.monotonic() - start_t)}s)",
            log_path=log_path,
            quiet=quiet,
        )
    finally:
        run(["git", "worktree", "remove", "--force", str(wt)], ROOT, policy, check=False)


def run_one_round(
    policy: dict,
    dry_run: bool = False,
    forced_mode: str | None = None,
    reset_breaker: bool = False,
    quiet: bool = False,
    force_heavy: bool = False,
) -> None:
    LOG_DIR.mkdir(parents=True, exist_ok=True)
    round_start = time.monotonic()
    state = load_state()
    if reset_breaker:
        state["consecutive_failures"] = 0
        save_state(state)

    if state["consecutive_failures"] >= policy["max_consecutive_failures"]:
        msg = (
            f"CIRCUIT_BREAKER: {state['consecutive_failures']} consecutive failures "
            f"(limit={policy['max_consecutive_failures']}). Pass --reset-breaker after inspection."
        )
        notify_webhook(policy, "circuit_breaker", {
            "consecutive_failures": state["consecutive_failures"],
            "limit": policy["max_consecutive_failures"],
            "branch": policy["integration_branch"],
        })
        sys.exit(msg)
    if state["daily_rounds"] >= policy["max_daily_rounds"]:
        sys.exit(f"BUDGET_CAP: daily rounds {state['daily_rounds']} reached limit {policy['max_daily_rounds']}.")

    branch = policy["integration_branch"]
    ts = datetime.datetime.now().strftime("%Y%m%d-%H%M%S")
    wt = Path(f"/tmp/ruyi-wt-{ts}")
    tmp_branch = f"evolve/run-{ts}"

    rc, _ = run(["git", "rev-parse", "--verify", branch], ROOT, policy, check=False)
    start_ref = branch if rc == 0 else "HEAD"
    if rc != 0 and not dry_run:
        run(["git", "branch", branch, "HEAD"], ROOT, policy)
        start_ref = branch
    elif rc == 0:
        rc_anc, _ = run(["git", "merge-base", "--is-ancestor", branch, "main"], ROOT, policy, check=False)
        if rc_anc == 0:
            _, main_sha = run(["git", "rev-parse", "main"], ROOT, policy)
            _, br_sha = run(["git", "rev-parse", branch], ROOT, policy)
            if main_sha.strip() != br_sha.strip():
                if not dry_run:
                    run(["git", "update-ref", f"refs/heads/{branch}", main_sha.strip(), br_sha.strip()], ROOT, policy)
                start_ref = main_sha.strip()

    run(["git", "worktree", "add", "-b", tmp_branch, str(wt), start_ref], ROOT, policy)
    log_path: Path | None = None
    try:
        _, base_sha = run(["git", "rev-parse", "HEAD"], wt, policy)
        base_sha = base_sha.strip()

        mode, prompt_name = select_mode(wt, state, policy, forced_mode)
        prompt_path = (wt / prompt_name) if (wt / prompt_name).exists() else (ROOT / prompt_name)
        if not prompt_path.exists():
            raise RuntimeError(f"MISSING_PROMPT: {prompt_name}")

        if not dry_run:
            log_path = LOG_DIR / f"{ts}-{mode}.log"
            log_path.write_text("", encoding="utf-8")
            update_latest_symlink(log_path)

        log_stage(
            "1/5 SETUP",
            f"mode={mode} prompt={prompt_name} base={base_sha[:8]} wt={wt}"
            + (f" log={log_path.relative_to(ROOT)}" if log_path else ""),
            log_path=log_path,
            quiet=quiet,
        )
        if dry_run:
            rc_inv, _ = run(["make", "invariants-test"], wt, policy, timeout=policy["gate_timeout_sec"], check=False)
            log_stage(
                "DRY_RUN_OK",
                f"worktree isolated, prompt readable ({prompt_path.stat().st_size}B), invariants-test rc={rc_inv}",
                quiet=quiet,
            )
            return

        prompt_text = prompt_path.read_text(encoding="utf-8")
        if mode == "evolve":
            open_tasks = extract_open_tasks(wt)
            if open_tasks:
                prompt_text = (
                    f"[ASSIGNED_TASK — focus exclusively on this top open item; avoid scanning unrelated history/proposals]\n"
                    f"{open_tasks[0]}\n\n"
                    + prompt_text
                )
        cmd_template, round_timeout = resolve_agent_cmd_and_timeout(policy, mode)
        cmd = [arg.replace("{prompt_text}", prompt_text) for arg in cmd_template]
        agent_bin = Path(cmd[0]).name
        log_stage("2/5 AGENT", f"running {agent_bin} (mode={mode}, timeout={round_timeout}s)...", log_path=log_path, quiet=quiet)
        a_start = time.monotonic()
        run(cmd, wt, policy, timeout=round_timeout, stream=True, log_path=log_path, label=agent_bin, quiet=quiet)
        log_stage("2/5 AGENT", f"done ({int(time.monotonic() - a_start)}s)", log_path=log_path, quiet=quiet)

        log_stage("3/5 AUDIT", "checking diff, blast radius, and constitution guards...", log_path=log_path, quiet=quiet)
        changed = audit_diff(wt, base_sha, mode, policy)
        log_stage("3/5 AUDIT", f"PASS ({len(changed)} files: {', '.join(changed)})", log_path=log_path, quiet=quiet)

        log_stage("4/5 GATES", "starting path-routed verification...", log_path=log_path, quiet=quiet)
        run_gates(wt, changed, state, mode, policy, log_path=log_path, quiet=quiet, force_heavy=force_heavy)

        _, head_sha = run(["git", "rev-parse", "HEAD"], wt, policy)
        head_sha = head_sha.strip()
        _, subject_out = run(["git", "log", "-1", "--format=%s", "HEAD"], wt, policy)
        commit_subject = subject_out.strip()
        run(["git", "update-ref", f"refs/heads/{branch}", head_sha, base_sha], ROOT, policy)

        state["consecutive_failures"] = 0
        state["daily_rounds"] += 1
        if mode == "shrink":
            state["commits_since_shrink"] = 0
        elif mode == "evolve":
            state["commits_since_shrink"] += 1
        if mode in {"evolve", "shrink"}:
            state["risk_score"] = int(state.get("risk_score", 0)) + compute_commit_risk(changed, policy)
        save_state(state)
        notify_webhook(policy, "merged", {
            "branch": branch,
            "sha": head_sha,
            "mode": mode,
            "commit_subject": commit_subject,
            "files": changed,
            "summary": f"[ruyi:{mode}] merged {head_sha[:8]} -> {branch} ({len(changed)} files): {commit_subject}",
        })
        log_stage(
            "5/5 MERGED",
            f"{head_sha[:8]} -> {branch} (mode={mode}, files={len(changed)}, elapsed={int(time.monotonic() - round_start)}s): {commit_subject}",
            log_path=log_path,
            quiet=quiet,
        )
    except Exception as exc:
        (LOG_DIR / f"{ts}-FAIL.log").write_text(str(exc), encoding="utf-8")
        if log_path is not None:
            log_stage("FAILED", str(exc), log_path=log_path, quiet=True)
        if not dry_run:
            state["consecutive_failures"] += 1
            state["daily_rounds"] += 1
            save_state(state)
            if state["consecutive_failures"] >= policy["max_consecutive_failures"]:
                err_tail = str(exc)[-500:]
                first_line = err_tail.splitlines()[0] if err_tail else "unknown error"
                notify_webhook(policy, "circuit_breaker", {
                    "consecutive_failures": state["consecutive_failures"],
                    "limit": policy["max_consecutive_failures"],
                    "branch": branch,
                    "error": err_tail,
                    "summary": f"[ruyi] circuit breaker tripped ({state['consecutive_failures']}/{policy['max_consecutive_failures']}) on {branch}: {first_line}",
                })
        print(f"[{now_hms()}] [FAILED] DISCARDED ({int(time.monotonic() - round_start)}s): {exc}", file=sys.stderr, flush=True)
        sys.exit(1)
    finally:
        run(["git", "worktree", "remove", "--force", str(wt)], ROOT, policy, check=False)
        run(["git", "branch", "-D", tmp_branch], ROOT, policy, check=False)


def main() -> None:
    parser = argparse.ArgumentParser(description="Deterministic self-evolution supervisor for ruyi.")
    parser.add_argument("--rounds", type=int, default=1, help="Number of sequential rounds to run.")
    parser.add_argument("--mode", choices=["evolve", "discover", "shrink"], help="Force a specific round mode.")
    parser.add_argument("--dry-run", action="store_true", help="Verify worktree isolation, mode selection, and invariants without calling agent.")
    parser.add_argument("--reset-breaker", action="store_true", help="Reset consecutive failure counter before running.")
    parser.add_argument("--test-webhook", action="store_true", help="Send a single test payload to the configured webhook URL and exit 0.")
    parser.add_argument("--quiet", action="store_true", help="Write live output only to log files instead of stdout.")
    parser.add_argument("--with-heavy-gate", action="store_true", help="Explicitly run make eval-live-gate at the end of this round.")
    parser.add_argument("--heavy-gate-only", action="store_true", help="Manually run make eval-live-gate in an isolated worktree without running the agent.")
    args = parser.parse_args()

    policy = load_policy()
    if args.test_webhook:
        url = (os.environ.get("EVOLVE_WEBHOOK_URL") or policy.get("webhook_url") or "").strip()
        if not url:
            print("WEBHOOK_SKIP: no webhook_url configured (set EVOLVE_WEBHOOK_URL or scripts/evolve_policy.json)")
            return
        ok = notify_webhook(policy, "test", {"branch": policy["integration_branch"]})
        print(f"WEBHOOK_TEST: {'OK' if ok else 'FAILED'} ({url})")
        return
    with acquire_run_lock():
        if args.heavy_gate_only:
            run_heavy_gate_only(policy, quiet=args.quiet)
            return
        for _ in range(args.rounds):
            run_one_round(
                policy,
                dry_run=args.dry_run,
                forced_mode=args.mode,
                reset_breaker=args.reset_breaker,
                quiet=args.quiet,
                force_heavy=args.with_heavy_gate,
            )


if __name__ == "__main__":
    main()
