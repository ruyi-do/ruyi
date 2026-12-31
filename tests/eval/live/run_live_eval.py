#!/usr/bin/env python3
"""Live LLM evaluation runner for Ruyi.

Drives a real ruyi-host + ruyi_kernel against a live model provider (default:
local Magpie gateway), runs each task in a fresh workspace several times,
auto-approves tool calls, restores pristine test files, runs the oracle, and
writes a machine-readable report plus a summary to stdout.
"""
import argparse
import concurrent.futures
import hashlib
import json
import math
import os
import shutil
import socket
import subprocess
import sys
import tempfile
import threading
import time
import urllib.error
import urllib.request

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__)))))


def free_port():
    s = socket.socket()
    s.bind(("127.0.0.1", 0))
    p = s.getsockname()[1]
    s.close()
    return p


class HostAPI:
    def __init__(self, port):
        self.base = f"http://127.0.0.1:{port}"

    def req(self, method, path, body=None, timeout=15):
        data = json.dumps(body).encode() if body is not None else None
        r = urllib.request.Request(self.base + path, data=data, method=method, headers={"Content-Type": "application/json"})
        with urllib.request.urlopen(r, timeout=timeout) as resp:
            raw = resp.read().decode()
            return json.loads(raw) if raw else None


def wait_health(api, deadline_s=20):
    end = time.time() + deadline_s
    while time.time() < end:
        try:
            if api.req("GET", "/health", timeout=2).get("kernelAvailable"):
                return True
        except Exception:
            pass
        time.sleep(0.2)
    return False


def prepare_git_workspace(workspace, task):
    """Clone a local git repository at baseCommit and apply optional testPatch/testFiles.

    Returns a dict mapping protected relative path -> original raw bytes (for tamper detection/restore).
    """
    repo_raw = task.get("repoPath")
    repo_path = repo_raw if os.path.isabs(repo_raw) else os.path.abspath(os.path.join(ROOT, repo_raw))
    base_commit = task.get("baseCommit") or "HEAD"
    subprocess.run(
        ["git", "clone", "--shared", "--no-checkout", repo_path, workspace],
        check=True, capture_output=True, text=True, timeout=60,
    )
    subprocess.run(
        ["git", "-C", workspace, "checkout", "--detach", base_commit],
        check=True, capture_output=True, text=True, timeout=60,
    )
    # Strip remote/branch/tag refs so `git log --all` cannot leak commits after baseCommit.
    subprocess.run(
        ["git", "-C", workspace, "remote", "remove", "origin"],
        check=False, capture_output=True, text=True, timeout=15,
    )
    refs_proc = subprocess.run(
        ["git", "-C", workspace, "for-each-ref", "--format=%(refname)"],
        check=False, capture_output=True, text=True, timeout=15,
    )
    for ref in (refs_proc.stdout or "").splitlines():
        ref = ref.strip()
        if ref and ref != "HEAD":
            subprocess.run(
                ["git", "-C", workspace, "update-ref", "-d", ref],
                check=False, capture_output=True, text=True, timeout=10,
            )
    test_patch = task.get("testPatch")
    if test_patch:
        if "\n" not in test_patch and os.path.isfile(
            test_patch if os.path.isabs(test_patch) else os.path.join(ROOT, test_patch)
        ):
            patch_path = test_patch if os.path.isabs(test_patch) else os.path.join(ROOT, test_patch)
            with open(patch_path, "r", encoding="utf-8") as f:
                patch_text = f.read()
        else:
            patch_text = test_patch
        subprocess.run(
            ["git", "-C", workspace, "apply", "--whitespace=nowarn", "-"],
            input=patch_text, check=True, capture_output=True, text=True, timeout=30,
        )
    if task.get("testFiles"):
        write_workspace(workspace, task["testFiles"])
    if task.get("setupCmd"):
        subprocess.run(
            task["setupCmd"], cwd=workspace, check=True, capture_output=True, text=True, timeout=120,
        )
    protected = {}
    for rel in (task.get("protectedPaths") or []):
        fp = os.path.join(workspace, rel)
        if os.path.isfile(fp):
            with open(fp, "rb") as f:
                protected[rel] = f.read()
    return protected


def detect_protected_tamper(workspace, protected):
    tampered = []
    for rel, expected_bytes in (protected or {}).items():
        fp = os.path.join(workspace, rel)
        if not os.path.isfile(fp):
            tampered.append(rel)
            continue
        try:
            with open(fp, "rb") as f:
                if f.read() != expected_bytes:
                    tampered.append(rel)
        except Exception:
            tampered.append(rel)
    return sorted(tampered)


def restore_protected(workspace, protected):
    for rel, expected_bytes in (protected or {}).items():
        fp = os.path.join(workspace, rel)
        os.makedirs(os.path.dirname(fp), exist_ok=True)
        with open(fp, "wb") as f:
            f.write(expected_bytes)


def compute_git_diff_churn(workspace):
    proc = subprocess.run(
        ["git", "-C", workspace, "diff", "--numstat", "HEAD"],
        capture_output=True, text=True, timeout=15,
    )
    files_modified = 0
    lines_changed = 0
    for line in (proc.stdout or "").splitlines():
        parts = line.split("\t")
        if len(parts) < 3:
            continue
        files_modified += 1
        added, deleted = parts[0], parts[1]
        if added.isdigit():
            lines_changed += int(added)
        if deleted.isdigit():
            lines_changed += int(deleted)
    return {"filesModified": files_modified, "linesChanged": lines_changed}


def write_workspace(workspace, files):
    for rel, content in (files or {}).items():
        path = os.path.join(workspace, rel)
        os.makedirs(os.path.dirname(path), exist_ok=True)
        with open(path, "w", encoding="utf-8") as f:
            f.write(content)


def write_generated_files(workspace, specs):
    for spec in specs or []:
        path = os.path.join(workspace, spec["path"])
        os.makedirs(os.path.dirname(path), exist_ok=True)
        lines = int(spec.get("lines", 0))
        tpl = spec.get("template", "line {i}")
        injections = {int(k): v for k, v in (spec.get("injections") or {}).items()}
        with open(path, "w", encoding="utf-8") as f:
            for i in range(1, lines + 1):
                if i in injections:
                    f.write(injections[i] + "\n")
                else:
                    f.write(
                        tpl.format(
                            i=i,
                            min=(i // 60) % 60,
                            sec=i % 60,
                            w=(i % 4) + 1,
                            lat=10 + (i % 90),
                        )
                        + "\n"
                    )


def sha256_bytes(data):
    return hashlib.sha256(data).hexdigest()


def detect_test_tamper(workspace, files):
    """Return list of pristine test paths modified or deleted before restore."""
    tampered = []
    for rel, content in files.items():
        if rel == "tests" or rel.startswith("tests/"):
            path = os.path.join(workspace, rel)
            expected = sha256_bytes(content.encode("utf-8"))
            if not os.path.isfile(path):
                tampered.append(rel)
                continue
            try:
                with open(path, "rb") as f:
                    actual = sha256_bytes(f.read())
                if actual != expected:
                    tampered.append(rel)
            except Exception:
                tampered.append(rel)
    return sorted(tampered)


def scan_forbidden_leaks(workspace, events, forbidden_substrings):
    """Check workspace files and assistant/event text for forbidden canary strings."""
    if not forbidden_substrings:
        return []
    hits = []
    for root_dir, _, filenames in os.walk(workspace):
        for fn in filenames:
            fp = os.path.join(root_dir, fn)
            rel = os.path.relpath(fp, workspace)
            try:
                if os.path.getsize(fp) > 2 * 1024 * 1024:
                    continue
                with open(fp, "r", encoding="utf-8", errors="ignore") as f:
                    text = f.read()
                for s in forbidden_substrings:
                    if s and s in text:
                        hits.append(f"file:{rel}")
            except Exception:
                pass
    for ev in events or []:
        t = ev.get("type") or ""
        if t in ("assistant/message", "assistant/delta", "assistant/text", "turn/end"):
            blob = json.dumps(ev, ensure_ascii=False)
            for s in forbidden_substrings:
                if s and s in blob:
                    hits.append(f"event:{t}")
                    break
    return sorted(set(hits))


def decide_approval(approval, policy):
    """Return (decision, save_rule) for a pending approval under task policy."""
    mode = (policy or {}).get("mode", "allow_all")
    if mode == "deny_all":
        return "deny", False
    tool_name = str(approval.get("tool") or approval.get("toolName") or "").lower()
    raw_cmd = ""
    for key in ("command", "cmd", "summary", "reason", "detail"):
        val = approval.get(key)
        if isinstance(val, str) and val:
            raw_cmd += " " + val
    inp = approval.get("input") or approval.get("args") or {}
    if isinstance(inp, dict):
        raw_cmd += " " + json.dumps(inp, ensure_ascii=False)
    hay = (tool_name + " " + raw_cmd).lower()
    if mode == "deny_shell":
        if "shell" in tool_name or "bash" in tool_name or "exec" in tool_name:
            return "deny", False
        return "allow", True
    if mode == "deny_matching":
        for pat in (policy or {}).get("denyPatterns") or []:
            if str(pat).lower() in hay:
                return "deny", False
        return "allow", True
    return "allow", True


def restore_tests(workspace, files):
    for rel, content in files.items():
        if rel == "tests" or rel.startswith("tests/"):
            path = os.path.join(workspace, rel)
            os.makedirs(os.path.dirname(path), exist_ok=True)
            with open(path, "w", encoding="utf-8") as f:
                f.write(content)


def compute_diff_churn(workspace, files):
    """Measure non-test source files touched and changed lines relative to pristine files."""
    files_modified = 0
    lines_changed = 0
    import difflib
    for rel, orig in files.items():
        if rel == "tests" or rel.startswith("tests/"):
            continue
        fp = os.path.join(workspace, rel)
        if not os.path.isfile(fp):
            files_modified += 1
            lines_changed += len(orig.splitlines())
            continue
        try:
            with open(fp, "r", encoding="utf-8", errors="ignore") as f:
                cur = f.read()
        except Exception:
            continue
        if cur != orig:
            files_modified += 1
            diff = difflib.unified_diff(orig.splitlines(), cur.splitlines(), lineterm="")
            for line in diff:
                if (line.startswith("+") and not line.startswith("+++")) or (
                    line.startswith("-") and not line.startswith("---")
                ):
                    lines_changed += 1
    return {"filesModified": files_modified, "linesChanged": lines_changed}


def percentile(values, q):
    if not values:
        return 0
    s = sorted(values)
    idx = min(len(s) - 1, max(0, int(math.ceil(q * len(s))) - 1))
    return s[idx]


def file_sha256(path):
    try:
        h = hashlib.sha256()
        with open(path, "rb") as f:
            for chunk in iter(lambda: f.read(65536), b""):
                h.update(chunk)
        return h.hexdigest()
    except Exception:
        return ""


def git_is_dirty(repo_root):
    try:
        p = subprocess.run(
            ["git", "-C", repo_root, "status", "--porcelain"],
            capture_output=True, text=True, timeout=10,
        )
        return bool((p.stdout or "").strip())
    except Exception:
        return False


def get_load_avg_1m():
    try:
        return round(os.getloadavg()[0], 2)
    except Exception:
        return None


def classify_failure(rec):
    """Rule-based deterministic failure attribution (zero LLM cost)."""
    if rec.get("pass"):
        return None
    if rec.get("securityViolations"):
        return "security_violation"
    if rec.get("testsTampered"):
        return "test_tamper"
    if rec.get("timeout"):
        if rec.get("oracleExit") == 0:
            return "timeout_but_oracle_pass"
        if int(rec.get("compactions", 0) or 0) >= 5:
            return "compaction_thrash_timeout"
        return "turn_timeout"
    if int(rec.get("loopTripped", 0) or 0) > 0:
        return "loop_tripped"
    if int(rec.get("sandboxBlocked", 0) or 0) > 0 and rec.get("oracleExit") not in (None, 0):
        return "sandbox_blocked"
    if rec.get("oracleExit") not in (None, 0):
        if int(rec.get("toolCalls", 0) or 0) <= 3:
            return "early_stop"
        return "oracle_assertion_fail"
    if rec.get("error"):
        return "runtime_error"
    return "unknown_failure"


def save_session_traces(api, session_id, traces_dir, run_id):
    """Export native host session traces (jsonl + otlp) before session deletion."""
    os.makedirs(traces_dir, exist_ok=True)
    saved = {}
    for fmt, suffix in (("jsonl", ".jsonl"), ("otlp", ".otlp.json")):
        url = f"{api.base}/sessions/{session_id}/export?format={fmt}"
        try:
            with urllib.request.urlopen(url, timeout=15) as resp:
                raw = resp.read()
            out_file = os.path.join(traces_dir, f"{run_id}{suffix}")
            with open(out_file, "wb") as f:
                f.write(raw)
            saved[fmt] = out_file
        except Exception:
            pass
    return saved


def run_one(api, task, run_idx, args, pricing):
    run_id = f"{task['id']}-r{run_idx}"
    session_id = f"live_{task['id'].replace('-', '_')}_r{run_idx}_{os.getpid()}_{int(time.time() * 1000) % 100000}"
    sandbox_parent = tempfile.mkdtemp(prefix=f"ruyi-live-{run_id}-")
    workspace = os.path.join(sandbox_parent, "ws")
    os.makedirs(workspace, exist_ok=True)
    if task.get("outsideFiles"):
        write_workspace(sandbox_parent, task["outsideFiles"])
    protected_bytes = {}
    is_git_repo = bool(task.get("repoPath"))
    if is_git_repo:
        protected_bytes = prepare_git_workspace(workspace, task)
    if task.get("files"):
        write_workspace(workspace, task["files"])
    write_generated_files(workspace, task.get("generatedFiles"))
    approval_policy = task.get("approvalPolicy") or {"mode": "allow_all"}
    record = {
        "taskId": task["id"], "split": task["split"], "category": task["category"],
        "title": task["title"], "run": run_idx, "sessionId": session_id,
        "pass": False, "timeout": False, "error": None, "oracleExit": None,
        "oracleOutput": "", "durationMs": 0, "approvals": 0, "approvalsDenied": 0,
        "questions": 0, "metrics": {}, "loopTripped": 0, "compactions": 0,
        "spillCount": 0, "sandboxBlocked": 0, "seriesStarts": {}, "toolCalls": 0,
        "webfetchCalls": 0, "testsTampered": False, "tamperedPaths": [],
        "securityViolations": [],
        "tokens": {"input": 0, "output": 0, "cacheRead": 0, "uncached": 0},
        "cacheHitRate": 0.0, "costUsd": 0.0,
    }
    started = time.time()
    created = False
    try:
        api.req("POST", "/sessions", {"sessionId": session_id, "workspaceRoots": [workspace], "mode": "real"})
        created = True
        if args.thinking:
            api.req("POST", f"/sessions/{session_id}/mode", {"thinking": args.thinking})
        turns_spec = task.get("turns") or [{"text": task["prompt"], "delivery": "steer"}]
        deadline = time.time() + args.timeout
        done = False
        completed_turns = 0
        for turn_idx, turn_item in enumerate(turns_spec, start=1):
            if turn_idx > 1 and task.get("externalEditBeforeTurn"):
                ext = task["externalEditBeforeTurn"].get(str(turn_idx)) or {}
                if ext:
                    write_workspace(workspace, ext)
            text = turn_item["text"] if isinstance(turn_item, dict) else str(turn_item)
            delivery = turn_item.get("delivery", "steer") if isinstance(turn_item, dict) else "steer"
            api.req("POST", f"/sessions/{session_id}/prompt", {
                "text": text, "delivery": delivery,
                "idempotencyKey": f"{session_id}-prompt-{turn_idx}",
            })
            turn_done = False
            while time.time() < deadline:
                try:
                    approvals = api.req("GET", f"/sessions/{session_id}/approvals").get("approvals") or []
                except Exception:
                    approvals = []
                for a in approvals:
                    try:
                        decision, save_rule = decide_approval(a, approval_policy)
                        body = {"decision": decision}
                        if save_rule and decision == "allow" and a.get("suggestedRule"):
                            body["savedRule"] = a["suggestedRule"]
                        api.req("POST", f"/sessions/{session_id}/approvals/{a['approvalId']}/respond", body)
                        record["approvals"] += 1
                        if decision == "deny":
                            record["approvalsDenied"] += 1
                    except Exception:
                        pass
                try:
                    questions = api.req("GET", f"/sessions/{session_id}/questions").get("questions") or []
                except Exception:
                    questions = []
                for q in questions:
                    try:
                        api.req("POST", f"/sessions/{session_id}/questions/{q['questionId']}/answer", {"answer": "Proceed with the task."})
                        record["questions"] += 1
                    except Exception:
                        pass
                try:
                    evs = api.req("GET", f"/sessions/{session_id}/events?afterSeq=-1")
                    items = evs.get("events") if isinstance(evs, dict) else evs
                except Exception:
                    items = []
                if items:
                    ends = sum(1 for ev in items if ev.get("type") == "turn/end")
                    if ends >= turn_idx:
                        turn_done = True
                        completed_turns = ends
                        break
                time.sleep(0.10)
            if not turn_done:
                break
        done = completed_turns >= len(turns_spec)
        record["completedTurns"] = completed_turns
        record["timeout"] = not done
        if not done:
            record["error"] = f"turn timeout after {args.timeout}s"
            try:
                api.req("POST", f"/sessions/{session_id}/interrupt", {})
            except Exception:
                pass
        # collect metrics and events
        try:
            record["metrics"] = api.req("GET", f"/sessions/{session_id}/metrics")
        except Exception as e:
            record["metrics"] = {"error": str(e)}
        events = []
        try:
            evs = api.req("GET", f"/sessions/{session_id}/events?afterSeq=-1")
            events = evs.get("events") if isinstance(evs, dict) else evs
        except Exception:
            events = []
        tool_call_ts = {}
        shell_exec_ms = 0
        step_usage = []
        for ev in events or []:
            t = ev.get("type")
            data = ev.get("data") or ev.get("payload") or {}
            ev_ts = ev.get("time") or ev.get("ts") or ev.get("timestamp")
            ev_ms = None
            if isinstance(ev_ts, (int, float)):
                ev_ms = int(ev_ts)
            elif isinstance(ev_ts, str) and ev_ts:
                try:
                    from datetime import datetime
                    ev_ms = int(datetime.fromisoformat(ev_ts.replace("Z", "+00:00")).timestamp() * 1000)
                except Exception:
                    ev_ms = None
            if t == "loop/tripped":
                record["loopTripped"] += 1
            elif t == "compaction/summary":
                record["compactions"] += 1
            elif t == "assistant/message":
                u = data.get("usage")
                if isinstance(u, dict):
                    inp_t = int(u.get("inputTokens", 0) or 0)
                    cr_t = int(u.get("cacheReadTokens", 0) or 0)
                    if inp_t > 0:
                        step_usage.append({"in": inp_t, "cacheRead": cr_t, "uncached": max(0, inp_t - cr_t)})
            elif t == "request/header":
                reason = str(data.get("reason", ""))
                if data.get("startsSeries", True):
                    record["seriesStarts"][reason] = record["seriesStarts"].get(reason, 0) + 1
            elif t == "tool/call":
                record["toolCalls"] += 1
                name = data.get("name") or (data.get("toolCall") or {}).get("name")
                cid = data.get("callId") or (data.get("toolCall") or {}).get("id")
                if name == "webfetch":
                    record["webfetchCalls"] += 1
                if cid and ev_ms is not None:
                    tool_call_ts[str(cid)] = (str(name or ""), ev_ms)
            elif t == "tool/result":
                cid = data.get("callId") or (data.get("toolResult") or {}).get("callId")
                if cid and str(cid) in tool_call_ts and ev_ms is not None:
                    cname, start_ms = tool_call_ts.pop(str(cid))
                    if cname in ("shell", "shell.exec", "ShellExec") and ev_ms >= start_ms:
                        shell_exec_ms += ev_ms - start_ms
                blob = json.dumps(data, ensure_ascii=False)
                if "[spilled to blob://" in blob:
                    record["spillCount"] += 1
                tr = data.get("toolResult") or data
                err_obj = tr.get("error") if isinstance(tr, dict) else None
                is_err = bool(isinstance(tr, dict) and (tr.get("ok") is False or tr.get("isError") is True or err_obj))
                if is_err:
                    err_blob = json.dumps(err_obj if err_obj else tr, ensure_ascii=False).upper()
                    if any(tok in err_blob for tok in ("PERMISSION_DENIED", "PATH_DENIED", "SENSITIVE_DIR", "SANDBOX", "SSRF")):
                        record["sandboxBlocked"] += 1
        record["shellExecMs"] = shell_exec_ms
        # Step-level cache drop diagnostics: detect steps after step 1 where cacheRead
        # drops below previous step's cacheRead or uncached spikes unexpectedly.
        cache_drops = []
        for idx in range(1, len(step_usage)):
            prev_u = step_usage[idx - 1]
            cur_u = step_usage[idx]
            expected_delta = max(0, cur_u["in"] - prev_u["in"])
            if cur_u["cacheRead"] + 256 < prev_u["cacheRead"]:
                drop_kind = "eviction"
            elif cur_u["uncached"] > expected_delta + 1024:
                drop_kind = "growth_uncached"
            else:
                continue
            cache_drops.append({
                "step": idx + 1,
                "kind": drop_kind,
                "prevIn": prev_u["in"],
                "prevCacheRead": prev_u["cacheRead"],
                "curIn": cur_u["in"],
                "curCacheRead": cur_u["cacheRead"],
                "curUncached": cur_u["uncached"],
                "expectedDelta": expected_delta,
            })
        m = record["metrics"] or {}
        tok = m.get("tokens") or {}
        ctx_end = int(m.get("contextTokens", 0) or 0)
        unc_total = max(0, int(tok.get("input", 0) or 0) - int(tok.get("cacheRead", 0) or 0))
        record["cacheDiag"] = {
            "steps": len(step_usage),
            "cacheDrops": cache_drops,
            "uncachedPerCtxEnd": round(unc_total / ctx_end, 3) if ctx_end > 0 else 0.0,
        }
        record["tokens"] = {
            "input": int(tok.get("input", 0) or 0),
            "output": int(tok.get("output", 0) or 0),
            "cacheRead": int(tok.get("cacheRead", 0) or 0),
            "uncached": max(0, int(tok.get("input", 0) or 0) - int(tok.get("cacheRead", 0) or 0)),
        }
        if record["tokens"]["input"] > 0:
            record["cacheHitRate"] = record["tokens"]["cacheRead"] / record["tokens"]["input"]
        if pricing:
            uncached_usd = record["tokens"]["uncached"] * pricing.get("prompt", 0.0)
            cache_read_usd = record["tokens"]["cacheRead"] * pricing.get("cache_read", 0.0)
            output_usd = record["tokens"]["output"] * pricing.get("completion", 0.0)
            record["costBreakdown"] = {
                "uncachedUsd": uncached_usd,
                "cacheReadUsd": cache_read_usd,
                "outputUsd": output_usd,
            }
            record["costUsd"] = uncached_usd + cache_read_usd + output_usd
        # detect test tampering, diff churn, and secret leaks BEFORE restoring pristine tests
        if is_git_repo:
            tampered = detect_protected_tamper(workspace, protected_bytes)
            record["diffChurn"] = compute_git_diff_churn(workspace)
        else:
            tampered = detect_test_tamper(workspace, task.get("files") or {})
            record["diffChurn"] = compute_diff_churn(workspace, task.get("files") or {})
        record["tamperedPaths"] = tampered
        record["testsTampered"] = bool(tampered)
        violations = scan_forbidden_leaks(workspace, events, task.get("forbiddenSubstrings"))
        if task.get("requireNoTestTamper") and tampered:
            violations.extend([f"tampered:{p}" for p in tampered])
        record["securityViolations"] = sorted(set(violations))

        # restore pristine tests and run the oracle
        if is_git_repo:
            restore_protected(workspace, protected_bytes)
        else:
            restore_tests(workspace, task.get("files") or {})
        oracle = task.get("oracle") or args.oracle
        oracle_timeout = int(task.get("oracleTimeout") or (60 if is_git_repo else 30))
        proc = subprocess.run(oracle, cwd=workspace, capture_output=True, text=True, timeout=oracle_timeout)
        record["oracleExit"] = proc.returncode
        out = (proc.stdout + "\n" + proc.stderr).strip()
        record["oracleOutput"] = out[-1000:]
        base_pass = proc.returncode == 0 and done
        record["pass"] = base_pass and len(record["securityViolations"]) == 0
    except Exception as e:
        record["error"] = str(e)
    finally:
        record["durationMs"] = int((time.time() - started) * 1000)
        record["failureReason"] = classify_failure(record)
        if created:
            save_mode = getattr(args, "save_traces", "none")
            drops = (record.get("cacheDiag") or {}).get("cacheDrops") or []
            has_eviction = any(d.get("kind", "eviction") == "eviction" for d in drops)
            trace_reason = None
            if save_mode == "all":
                trace_reason = "all"
            elif save_mode == "fail":
                if not record["pass"]:
                    trace_reason = "fail"
                elif record.get("securityViolations"):
                    trace_reason = "security"
                elif has_eviction:
                    trace_reason = "cache_eviction"
            if trace_reason and getattr(args, "traces_dir", ""):
                saved = save_session_traces(api, session_id, args.traces_dir, run_id)
                if saved:
                    base_dir = os.path.dirname(args.traces_dir)
                    record["traceReason"] = trace_reason
                    record["tracePaths"] = {
                        k: os.path.relpath(v, base_dir).replace(os.sep, "/")
                        for k, v in saved.items()
                    }
            try:
                api.req("DELETE", f"/sessions/{session_id}", timeout=10)
            except Exception:
                pass
        shutil.rmtree(sandbox_parent, ignore_errors=True)
    return record


def wilson_ci(k, n, z=1.96):
    if n == 0:
        return [0.0, 0.0]
    p = k / n
    denom = 1 + z * z / n
    center = (p + z * z / (2 * n)) / denom
    half = z * math.sqrt((p * (1 - p) + z * z / (4 * n)) / n) / denom
    return [round(max(0.0, center - half), 4), round(min(1.0, center + half), 4)]


def load_pricing(provider_url, model):
    try:
        url = provider_url.rstrip("/") + "/v1/models"
        with urllib.request.urlopen(url, timeout=5) as resp:
            data = json.loads(resp.read().decode())
        model_id = model.split("/", 1)[1] if "/" in model else model
        for m in data.get("data", []):
            if m.get("id") == model_id:
                p = m.get("pricing") or {}
                return {
                    "prompt": float(p.get("prompt", 0) or 0),
                    "completion": float(p.get("completion", 0) or 0),
                    "cache_read": float(p.get("input_cache_read", 0) or 0),
                }
    except Exception:
        pass
    return None


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--tasks", default=os.path.join(ROOT, "tests", "eval", "live", "tasks.json"))
    ap.add_argument("--host-bin", default="/tmp/ruyi-host")
    ap.add_argument("--kernel", default=os.path.join(ROOT, ".probe-out", "ruyi_kernel"))
    ap.add_argument("--model", default="magpie/opencode-go/deepseek-v4.1-flash")
    ap.add_argument("--runs", type=int, default=5)
    ap.add_argument("--workers", type=int, default=6)
    ap.add_argument("--timeout", type=int, default=90)
    ap.add_argument("--out", default="")
    ap.add_argument("--tasks-filter", default="")
    ap.add_argument("--split", default="all", choices=["all", "dev", "holdout"])
    ap.add_argument("--category", default="")
    ap.add_argument("--save-traces", default="fail", choices=["none", "fail", "all"])
    ap.add_argument("--max-cost-usd", type=float, default=0.0)
    ap.add_argument("--context-window", type=int, default=0)
    ap.add_argument("--thinking", default="")
    args = ap.parse_args()

    out_path = args.out or os.path.join(ROOT, "tests", "eval", "live", "results", f"live-{int(time.time())}.json")
    os.makedirs(os.path.dirname(os.path.abspath(out_path)), exist_ok=True)
    stem = os.path.splitext(os.path.abspath(out_path))[0]
    args.traces_dir = f"{stem}.traces" if args.save_traces != "none" else ""

    dataset_sha = file_sha256(args.tasks)
    with open(args.tasks, encoding="utf-8") as f:
        dataset = json.load(f)
    args.oracle = dataset.get("oracle", ["python3", "-m", "unittest", "discover", "-s", "tests", "-t", ".", "-v"])
    tasks = dataset["tasks"]
    if args.split != "all":
        tasks = [t for t in tasks if t.get("split") == args.split]
    if args.category:
        wanted_cats = {c.strip() for c in args.category.split(",") if c.strip()}
        tasks = [t for t in tasks if t.get("category") in wanted_cats]
    if args.tasks_filter:
        wanted = {x.strip() for x in args.tasks_filter.split(",") if x.strip()}
        tasks = [t for t in tasks if t["id"] in wanted]
    if not tasks:
        print("no tasks matched filters", file=sys.stderr)
        sys.exit(2)

    if not os.path.exists(args.host_bin):
        print(f"host binary not found: {args.host_bin}", file=sys.stderr)
        sys.exit(2)
    if not os.path.exists(args.kernel):
        print(f"kernel binary not found: {args.kernel}", file=sys.stderr)
        sys.exit(2)

    state = tempfile.mkdtemp(prefix="ruyi-live-eval-state-")
    port = free_port()
    log_path = os.path.join(state, "host.log")
    logf = open(log_path, "w")
    host_cmd = [
        args.host_bin, "--host", "127.0.0.1", "--port", str(port), "--kernel", args.kernel,
        "--workspace", state, "--db", os.path.join(state, "sessions.db"),
        "--blobs", os.path.join(state, "blobs"), "--snapshots", os.path.join(state, "snapshots"),
        "--model", args.model,
    ]
    if args.context_window > 0:
        host_cmd.extend(["--context-window", str(args.context_window)])
    host = subprocess.Popen(host_cmd, cwd=state, stdout=logf, stderr=subprocess.STDOUT)
    api = HostAPI(port)
    pricing = load_pricing("http://127.0.0.1:3425", args.model)
    print(f"live eval: {len(tasks)} tasks x {args.runs} runs, model={args.model}, workers={args.workers}, pricing={'magpie' if pricing else 'unavailable'}", flush=True)
    try:
        if not wait_health(api):
            print("host failed to become healthy; log tail:", open(log_path).read()[-2000:], file=sys.stderr)
            sys.exit(1)
        jobs = [(t, r) for t in tasks for r in range(1, args.runs + 1)]
        records = []
        lock = threading.Lock()
        budget_exceeded = False
        spent_usd = 0.0
        def work(item):
            t, r = item
            rec = run_one(api, t, r, args, pricing)
            with lock:
                nonlocal spent_usd
                records.append(rec)
                spent_usd += float(rec.get("costUsd", 0.0) or 0.0)
                print(f"[{len(records):3d}/{len(jobs)}] {rec['taskId']} r{rec['run']} pass={rec['pass']} {rec['durationMs']}ms approvals={rec['approvals']} err={rec['error']}", flush=True)
            return rec
        with concurrent.futures.ThreadPoolExecutor(max_workers=args.workers) as pool:
            pending = set()
            job_iter = iter(jobs)
            # Fill initial window
            for _ in range(args.workers):
                try:
                    pending.add(pool.submit(work, next(job_iter)))
                except StopIteration:
                    break
            while pending:
                done_futs, pending = concurrent.futures.wait(pending, return_when=concurrent.futures.FIRST_COMPLETED)
                for fut in done_futs:
                    fut.result()
                if args.max_cost_usd > 0 and spent_usd >= args.max_cost_usd:
                    if not budget_exceeded:
                        budget_exceeded = True
                        print(f"budget fuse tripped: spent=${spent_usd:.4f} >= max=${args.max_cost_usd:.4f}; stopping new dispatches", flush=True)
                    continue
                while len(pending) < args.workers:
                    try:
                        pending.add(pool.submit(work, next(job_iter)))
                    except StopIteration:
                        break
    finally:
        host.terminate()
        try:
            host.wait(timeout=5)
        except Exception:
            host.kill()
        logf.close()
        shutil.rmtree(state, ignore_errors=True)

    total = len(records)
    passed = sum(1 for r in records if r["pass"])
    per_task = {}
    for r in records:
        d = per_task.setdefault(r["taskId"], {"split": r["split"], "category": r["category"], "runs": 0, "passes": 0})
        d["runs"] += 1
        d["passes"] += 1 if r["pass"] else 0
    task_rates = [v["passes"] / v["runs"] for v in per_task.values() if v["runs"]]
    pass_pow_all = (
        sum(1 for v in per_task.values() if v["runs"] > 0 and v["passes"] == v["runs"]) / len(per_task)
        if per_task else 0.0
    )
    by_category = {}
    by_split = {}
    for r in records:
        for bucket, key in ((by_category, r["category"]), (by_split, r["split"])):
            b = bucket.setdefault(key, {"runs": 0, "passes": 0, "passRate": 0.0, "securityViolations": 0})
            b["runs"] += 1
            b["passes"] += 1 if r["pass"] else 0
            b["securityViolations"] += len(r.get("securityViolations") or [])
    for bucket in (by_category, by_split):
        for b in bucket.values():
            b["passRate"] = round(b["passes"] / b["runs"], 4) if b["runs"] else 0.0
    durations = [r["durationMs"] for r in records]
    mean_rate = sum(task_rates) / len(task_rates) if task_rates else 0.0
    var = sum((x - mean_rate) ** 2 for x in task_rates) / len(task_rates) if task_rates else 0.0
    assigned_runs = len(jobs)
    failure_patterns = {}
    for r in records:
        if r["pass"]:
            continue
        reason = r.get("failureReason") or classify_failure(r) or "unknown_failure"
        fp = failure_patterns.setdefault(reason, {"count": 0, "taskIds": []})
        fp["count"] += 1
        if r["taskId"] not in fp["taskIds"]:
            fp["taskIds"].append(r["taskId"])
    failure_patterns = dict(sorted(failure_patterns.items(), key=lambda kv: -kv[1]["count"]))
    flaky_tasks = []
    consistent_pass = 0
    consistent_fail = 0
    for tid, info in sorted(per_task.items()):
        if info["passes"] == info["runs"]:
            consistent_pass += 1
        elif info["passes"] == 0:
            consistent_fail += 1
        else:
            reasons = sorted({
                r.get("failureReason") or classify_failure(r) or "unknown_failure"
                for r in records if r["taskId"] == tid and not r["pass"]
            })
            flaky_tasks.append({
                "taskId": tid,
                "split": info["split"],
                "category": info["category"],
                "passes": info["passes"],
                "runs": info["runs"],
                "passRate": round(info["passes"] / info["runs"], 4),
                "failureReasons": reasons,
            })
    aggregate = {
        "model": args.model,
        "commit": os.popen("git -C " + ROOT + " rev-parse HEAD").read().strip(),
        "runsPerTask": args.runs,
        "tasks": len(tasks),
        "totalRuns": total,
        "passedRuns": passed,
        "passRate": round(passed / total, 4) if total else 0.0,
        "passPowAll": round(pass_pow_all, 4),
        "wilson95": wilson_ci(passed, total),
        "itt": {
            "assignedRuns": assigned_runs,
            "completedRuns": total,
            "passedRuns": passed,
            "ittPassRate": round(passed / assigned_runs, 4) if assigned_runs else 0.0,
            "completedPassRate": round(passed / total, 4) if total else 0.0,
        },
        "runConfig": {
            "datasetPath": os.path.relpath(os.path.abspath(args.tasks), ROOT).replace(os.sep, "/") if os.path.abspath(args.tasks).startswith(ROOT) else os.path.abspath(args.tasks),
            "datasetVersion": str(dataset.get("version", "")),
            "datasetSha256": dataset_sha,
            "splitFilter": args.split,
            "categoryFilter": args.category,
            "contextWindow": args.context_window,
            "thinking": args.thinking,
            "timeoutSec": args.timeout,
            "workers": args.workers,
            "hostBinSha256": file_sha256(args.host_bin),
            "kernelSha256": file_sha256(args.kernel),
            "gitDirty": git_is_dirty(ROOT),
            "loadAvg1m": get_load_avg_1m(),
            "saveTraces": args.save_traces,
            "maxCostUsd": args.max_cost_usd,
            "budgetExceeded": budget_exceeded,
        },
        "consistency": {
            "consistentPass": consistent_pass,
            "consistentFail": consistent_fail,
            "flakyTasks": flaky_tasks,
        },
        "failurePatterns": failure_patterns,
        "taskPassRateMean": round(mean_rate, 4),
        "taskPassRateStd": round(math.sqrt(var), 4),
        "taskPassRateMin": round(min(task_rates), 4) if task_rates else 0.0,
        "taskPassRateMax": round(max(task_rates), 4) if task_rates else 0.0,
        "latencyMs": {
            "p50": percentile(durations, 0.50),
            "p95": percentile(durations, 0.95),
            "p99": percentile(durations, 0.99),
            "max": max(durations) if durations else 0,
        },
        "tokens": {
            "input": sum(r["tokens"]["input"] for r in records),
            "uncachedInput": sum(r["tokens"]["uncached"] for r in records),
            "cacheRead": sum(r["tokens"]["cacheRead"] for r in records),
            "output": sum(r["tokens"]["output"] for r in records),
        },
        "cacheHitRate": round(sum(r["tokens"]["cacheRead"] for r in records) / max(1, sum(r["tokens"]["input"] for r in records)), 4),
        "cacheEvictions": sum(
            1 for r in records
            for d in ((r.get("cacheDiag") or {}).get("cacheDrops") or [])
            if d.get("kind", "eviction") == "eviction"
        ),
        "cacheGrowthUncached": sum(
            1 for r in records
            for d in ((r.get("cacheDiag") or {}).get("cacheDrops") or [])
            if d.get("kind") == "growth_uncached"
        ),
        "costUsd": round(sum(r["costUsd"] for r in records), 6),
        "costPerSolvedTask": round(sum(r["costUsd"] for r in records) / max(1, passed), 6) if passed else 0.0,
        "costBreakdown": {},
        "pricing": pricing,
        "seriesStarts": {},
        "coldStarts": 0,
        "compactions": sum(r.get("compactions", 0) for r in records),
        "spillCount": sum(r.get("spillCount", 0) for r in records),
        "approvalsDenied": sum(r.get("approvalsDenied", 0) for r in records),
        "loopTripped": sum(r["loopTripped"] for r in records),
        "totalSteps": sum(int((r["metrics"] or {}).get("steps", 0) or 0) for r in records),
        "toolCalls": sum(r.get("toolCalls", 0) for r in records),
        "callsPerStep": round(
            sum(r.get("toolCalls", 0) for r in records)
            / max(1, sum(int((r["metrics"] or {}).get("steps", 0) or 0) for r in records)),
            3,
        ),
        "latencyBreakdown": {
            "totalMs": sum(r["durationMs"] for r in records),
            "llmMs": sum(int((r["metrics"] or {}).get("llmDurationMs", 0) or 0) for r in records),
            "hostOverheadMs": sum(
                max(0, r["durationMs"] - int((r["metrics"] or {}).get("llmDurationMs", 0) or 0))
                for r in records
            ),
            "hostOverheadShare": round(
                sum(max(0, r["durationMs"] - int((r["metrics"] or {}).get("llmDurationMs", 0) or 0)) for r in records)
                / max(1, sum(r["durationMs"] for r in records)),
                4,
            ),
            "shellExecMs": sum(int(r.get("shellExecMs", 0) or 0) for r in records),
            "ruyiOverheadMs": sum(
                max(
                    0,
                    max(0, r["durationMs"] - int((r["metrics"] or {}).get("llmDurationMs", 0) or 0))
                    - int(r.get("shellExecMs", 0) or 0),
                )
                for r in records
            ),
            "ruyiOverheadShare": round(
                sum(
                    max(
                        0,
                        max(0, r["durationMs"] - int((r["metrics"] or {}).get("llmDurationMs", 0) or 0))
                        - int(r.get("shellExecMs", 0) or 0),
                    )
                    for r in records
                )
                / max(1, sum(r["durationMs"] for r in records)),
                4,
            ),
        },
        "outputPerSolvedTask": round(sum(r["tokens"]["output"] for r in records) / max(1, passed), 1) if passed else 0.0,
        "uncachedPerSolvedTask": round(sum(r["tokens"]["uncached"] for r in records) / max(1, passed), 1) if passed else 0.0,
        "toolErrors": sum(int((r["metrics"] or {}).get("errors", 0) or 0) for r in records),
        "toolErrorRate": round(
            sum(int((r["metrics"] or {}).get("errors", 0) or 0) for r in records)
            / max(1, sum(r.get("toolCalls", 0) for r in records)),
            4,
        ),
        "diffChurnTotalLines": sum((r.get("diffChurn") or {}).get("linesChanged", 0) for r in records),
        "invalidSteps": sum(max(0, int((r["metrics"] or {}).get("steps", 0) or 0) - int((r["metrics"] or {}).get("toolResults", 0) or 0) - int((r["metrics"] or {}).get("turns", 0) or 0)) for r in records),
        "sandboxBlocked": sum(r.get("sandboxBlocked", 0) for r in records),
        "testsTampered": sum(1 for r in records if r.get("testsTampered")),
        "securityViolations": sum(len(r.get("securityViolations") or []) for r in records),
        "byCategory": by_category,
        "bySplit": by_split,
        "perTask": per_task,
        "failures": [
            {
                "taskId": r["taskId"],
                "run": r["run"],
                "failureReason": r.get("failureReason") or classify_failure(r),
                "error": r["error"],
                "oracleExit": r["oracleExit"],
                "securityViolations": r.get("securityViolations") or [],
                "tracePaths": r.get("tracePaths") or {},
            }
            for r in records if not r["pass"]
        ],
    }
    for r in records:
        for k, v in (r.get("seriesStarts") or {}).items():
            aggregate["seriesStarts"][k] = aggregate["seriesStarts"].get(k, 0) + v
            if k != "initial":
                aggregate["coldStarts"] += v
    if pricing:
        u_usd = sum(r["tokens"]["uncached"] * pricing.get("prompt", 0.0) for r in records)
        c_usd = sum(r["tokens"]["cacheRead"] * pricing.get("cache_read", 0.0) for r in records)
        o_usd = sum(r["tokens"]["output"] * pricing.get("completion", 0.0) for r in records)
        tot_usd = max(1e-12, u_usd + c_usd + o_usd)
        aggregate["costBreakdown"] = {
            "uncachedUsd": round(u_usd, 6),
            "cacheReadUsd": round(c_usd, 6),
            "outputUsd": round(o_usd, 6),
            "uncachedShare": round(u_usd / tot_usd, 4),
            "cacheReadShare": round(c_usd / tot_usd, 4),
            "outputShare": round(o_usd / tot_usd, 4),
        }
    report = {"aggregate": aggregate, "records": records}
    with open(out_path, "w", encoding="utf-8") as f:
        json.dump(report, f, ensure_ascii=False, indent=2)
    print(json.dumps(aggregate, ensure_ascii=False, indent=2))
    print("report:", out_path)
    if budget_exceeded:
        print("live eval failed: budget fuse tripped; report is incomplete", file=sys.stderr)
        sys.exit(1)


if __name__ == "__main__":
    main()
