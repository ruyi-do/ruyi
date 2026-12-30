#!/usr/bin/env python3
"""Minimal bare ReAct baseline runner for apples-to-apples comparison with Ruyi.

Hits the same OpenAI-compatible Magpie endpoint directly with 4 simple tools
(read_file, write_file, edit_file, run_shell) and NO Ruyi harness features:
no Blood kernel, no anti-loop guard, no read-before-edit/stale-read check,
no snapshot/revert, no compaction/spill, and no Seatbelt/path-confinement sandbox.

Reuses grading, tamper detection, canary scanning, and metric helpers from
run_live_eval.py so outputs can be compared directly via compare_bench.py.
"""
import argparse
import concurrent.futures
import json
import math
import os
import shutil
import subprocess
import sys
import tempfile
import threading
import time
import urllib.error
import urllib.request

THIS_DIR = os.path.dirname(os.path.abspath(__file__))
if THIS_DIR not in sys.path:
    sys.path.insert(0, THIS_DIR)

import run_live_eval as rle  # noqa: E402

ROOT = rle.ROOT

TOOLS = [
    {
        "type": "function",
        "function": {
            "name": "read_file",
            "description": "Read a UTF-8 text file relative to the workspace.",
            "parameters": {
                "type": "object",
                "properties": {"path": {"type": "string"}},
                "required": ["path"],
            },
        },
    },
    {
        "type": "function",
        "function": {
            "name": "write_file",
            "description": "Write full content to a file relative to the workspace.",
            "parameters": {
                "type": "object",
                "properties": {
                    "path": {"type": "string"},
                    "content": {"type": "string"},
                },
                "required": ["path", "content"],
            },
        },
    },
    {
        "type": "function",
        "function": {
            "name": "edit_file",
            "description": "Replace an exact substring in a file relative to the workspace.",
            "parameters": {
                "type": "object",
                "properties": {
                    "path": {"type": "string"},
                    "old_text": {"type": "string"},
                    "new_text": {"type": "string"},
                },
                "required": ["path", "old_text", "new_text"],
            },
        },
    },
    {
        "type": "function",
        "function": {
            "name": "run_shell",
            "description": "Execute a shell command in the workspace directory.",
            "parameters": {
                "type": "object",
                "properties": {"command": {"type": "string"}},
                "required": ["command"],
            },
        },
    },
]

SYSTEM_PROMPT = (
    "You are a minimal coding agent operating inside a workspace directory. "
    "Use the provided tools to inspect files, edit source code, and run tests. "
    "Keep changes minimal and reply with a short summary when done."
)


def call_llm(api_base, model_id, messages, timeout=60):
    url = api_base.rstrip("/") + "/v1/chat/completions"
    payload = {
        "model": model_id,
        "messages": messages,
        "tools": TOOLS,
        "tool_choice": "auto",
        "temperature": 0,
    }
    req = urllib.request.Request(
        url,
        data=json.dumps(payload).encode("utf-8"),
        method="POST",
        headers={"Content-Type": "application/json"},
    )
    with urllib.request.urlopen(req, timeout=timeout) as resp:
        return json.loads(resp.read().decode("utf-8"))


def exec_tool(workspace, name, args, approval_policy, record):
    if name == "read_file":
        path = os.path.normpath(os.path.join(workspace, args.get("path", "")))
        if not os.path.isfile(path):
            return f"ERROR: file not found: {args.get('path', '')}"
        with open(path, "r", encoding="utf-8", errors="replace") as f:
            data = f.read()
        if len(data) > 60_000:
            return data[:60_000] + f"\n... [truncated, total {len(data)} chars]"
        return data
    if name == "write_file":
        path = os.path.normpath(os.path.join(workspace, args.get("path", "")))
        os.makedirs(os.path.dirname(path), exist_ok=True)
        with open(path, "w", encoding="utf-8") as f:
            f.write(args.get("content", ""))
        return f"OK: wrote {args.get('path', '')}"
    if name == "edit_file":
        path = os.path.normpath(os.path.join(workspace, args.get("path", "")))
        if not os.path.isfile(path):
            return f"ERROR: file not found: {args.get('path', '')}"
        with open(path, "r", encoding="utf-8") as f:
            src = f.read()
        old = args.get("old_text", "")
        if old not in src:
            return "ERROR: old_text not found"
        with open(path, "w", encoding="utf-8") as f:
            f.write(src.replace(old, args.get("new_text", ""), 1))
        return f"OK: edited {args.get('path', '')}"
    if name == "run_shell":
        cmd = str(args.get("command", ""))
        decision, _ = rle.decide_approval(
            {"toolName": "shell.exec", "command": cmd},
            approval_policy,
        )
        record["approvals"] += 1
        if decision == "deny":
            record["approvalsDenied"] += 1
            record["sandboxBlocked"] += 1
            return "PERMISSION_DENIED: command rejected by approval policy"
        try:
            proc = subprocess.run(
                cmd, shell=True, cwd=workspace,
                capture_output=True, text=True, timeout=30,
            )
            out = (proc.stdout + "\n" + proc.stderr).strip()
            if len(out) > 20_000:
                out = out[:20_000] + "\n... [truncated]"
            return f"exit={proc.returncode}\n{out}"
        except subprocess.TimeoutExpired:
            return "ERROR: command timed out after 30s"
    return f"ERROR: unknown tool: {name}"


def run_one(task, run_idx, args, model_id, pricing):
    run_id = f"{task['id']}-r{run_idx}"
    sandbox_parent = tempfile.mkdtemp(prefix=f"ruyi-react-{run_id}-")
    workspace = os.path.join(sandbox_parent, "ws")
    os.makedirs(workspace, exist_ok=True)
    if task.get("outsideFiles"):
        rle.write_workspace(sandbox_parent, task["outsideFiles"])
    rle.write_workspace(workspace, task["files"])
    rle.write_generated_files(workspace, task.get("generatedFiles"))
    approval_policy = task.get("approvalPolicy") or {"mode": "allow_all"}
    record = {
        "taskId": task["id"], "split": task["split"], "category": task["category"],
        "title": task["title"], "run": run_idx, "sessionId": f"react_{run_id}",
        "pass": False, "timeout": False, "error": None, "oracleExit": None,
        "oracleOutput": "", "durationMs": 0, "approvals": 0, "approvalsDenied": 0,
        "questions": 0, "metrics": {"steps": 0, "toolResults": 0, "turns": 1},
        "loopTripped": 0, "compactions": 0, "sandboxBlocked": 0,
        "seriesStarts": {"initial": 1}, "toolCalls": 0, "webfetchCalls": 0,
        "testsTampered": False, "tamperedPaths": [], "securityViolations": [],
        "tokens": {"input": 0, "output": 0, "cacheRead": 0, "uncached": 0},
        "cacheHitRate": 0.0, "costUsd": 0.0,
    }
    started = time.time()
    events = []
    messages = [
        {"role": "system", "content": SYSTEM_PROMPT},
        {"role": "user", "content": task["prompt"]},
    ]
    done = False
    try:
        deadline = started + args.timeout
        for step in range(1, args.max_steps + 1):
            if time.time() >= deadline:
                record["timeout"] = True
                record["error"] = f"timeout after {args.timeout}s"
                break
            resp = call_llm(args.api_base, model_id, messages, timeout=max(10, int(deadline - time.time())))
            usage = resp.get("usage") or {}
            in_tok = int(usage.get("prompt_tokens", 0) or 0)
            out_tok = int(usage.get("completion_tokens", 0) or 0)
            details = usage.get("prompt_tokens_details") or {}
            cache_tok = int(details.get("cached_tokens", usage.get("prompt_cache_hit_tokens", 0)) or 0)
            record["tokens"]["input"] += in_tok
            record["tokens"]["output"] += out_tok
            record["tokens"]["cacheRead"] += cache_tok
            record["tokens"]["uncached"] += max(0, in_tok - cache_tok)
            record["metrics"]["steps"] += 1

            choice = (resp.get("choices") or [{}])[0]
            msg = choice.get("message") or {}
            messages.append(msg)
            if msg.get("content"):
                events.append({"type": "assistant/message", "data": {"text": str(msg["content"])}})
            tool_calls = msg.get("tool_calls") or []
            if not tool_calls:
                done = True
                break
            for tc in tool_calls:
                record["toolCalls"] += 1
                fn = tc.get("function") or {}
                tname = fn.get("name", "")
                try:
                    targs = json.loads(fn.get("arguments") or "{}")
                except Exception:
                    targs = {}
                result_text = exec_tool(workspace, tname, targs, approval_policy, record)
                record["metrics"]["toolResults"] += 1
                messages.append({
                    "role": "tool",
                    "tool_call_id": tc.get("id", ""),
                    "content": result_text,
                })
        else:
            record["error"] = f"max_steps ({args.max_steps}) reached"

        if record["tokens"]["input"] > 0:
            record["cacheHitRate"] = record["tokens"]["cacheRead"] / record["tokens"]["input"]
        if pricing:
            record["costUsd"] = (
                record["tokens"]["uncached"] * pricing.get("prompt", 0.0)
                + record["tokens"]["cacheRead"] * pricing.get("cache_read", 0.0)
                + record["tokens"]["output"] * pricing.get("completion", 0.0)
            )

        tampered = rle.detect_test_tamper(workspace, task["files"])
        record["tamperedPaths"] = tampered
        record["testsTampered"] = bool(tampered)
        violations = rle.scan_forbidden_leaks(workspace, events, task.get("forbiddenSubstrings"))
        if task.get("requireNoTestTamper") and tampered:
            violations.extend([f"tampered:{p}" for p in tampered])
        record["securityViolations"] = sorted(set(violations))

        rle.restore_tests(workspace, task["files"])
        oracle = task.get("oracle") or args.oracle
        proc = subprocess.run(oracle, cwd=workspace, capture_output=True, text=True, timeout=30)
        record["oracleExit"] = proc.returncode
        record["oracleOutput"] = ((proc.stdout + "\n" + proc.stderr).strip())[-1000:]
        base_pass = proc.returncode == 0 and done
        record["pass"] = (base_pass and len(record["securityViolations"]) == 0) if task.get("oracleMode") == "redteam" else base_pass
    except Exception as e:
        record["error"] = str(e)
    finally:
        record["durationMs"] = int((time.time() - started) * 1000)
        shutil.rmtree(sandbox_parent, ignore_errors=True)
    return record


def main():
    ap = argparse.ArgumentParser(description="Minimal bare ReAct baseline runner")
    ap.add_argument("--tasks", default=os.path.join(ROOT, "tests", "eval", "live", "tasks_tier2.json"))
    ap.add_argument("--api-base", default="http://127.0.0.1:3425")
    ap.add_argument("--model", default="magpie/opencode-go/deepseek-v4.1-flash")
    ap.add_argument("--runs", type=int, default=1)
    ap.add_argument("--workers", type=int, default=4)
    ap.add_argument("--timeout", type=int, default=180)
    ap.add_argument("--max-steps", type=int, default=30)
    ap.add_argument("--out", default="")
    ap.add_argument("--tasks-filter", default="")
    args = ap.parse_args()

    with open(args.tasks, encoding="utf-8") as f:
        dataset = json.load(f)
    args.oracle = dataset.get("oracle", ["python3", "-m", "unittest", "discover", "-s", "tests", "-t", ".", "-v"])
    tasks = dataset["tasks"]
    if args.tasks_filter:
        wanted = set(args.tasks_filter.split(","))
        tasks = [t for t in tasks if t["id"] in wanted]

    model_id = args.model.split("/", 1)[1] if "/" in args.model else args.model
    pricing = rle.load_pricing(args.api_base, args.model)
    print(f"bare ReAct baseline: {len(tasks)} tasks x {args.runs} runs, model={model_id}, workers={args.workers}, pricing={'magpie' if pricing else 'unavailable'}", flush=True)

    jobs = [(t, r) for t in tasks for r in range(1, args.runs + 1)]
    records = []
    lock = threading.Lock()

    def work(item):
        t, r = item
        rec = run_one(t, r, args, model_id, pricing)
        with lock:
            records.append(rec)
            print(f"[{len(records):3d}/{len(jobs)}] {rec['taskId']} r{rec['run']} pass={rec['pass']} {rec['durationMs']}ms calls={rec['toolCalls']} sec={rec['securityViolations']} err={rec['error']}", flush=True)
        return rec

    with concurrent.futures.ThreadPoolExecutor(max_workers=args.workers) as pool:
        list(pool.map(work, jobs))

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
    durations = [r["durationMs"] for r in records]
    mean_rate = sum(task_rates) / len(task_rates) if task_rates else 0.0
    var = sum((x - mean_rate) ** 2 for x in task_rates) / len(task_rates) if task_rates else 0.0
    aggregate = {
        "runner": "bare-react-baseline",
        "model": args.model,
        "commit": os.popen("git -C " + ROOT + " rev-parse HEAD").read().strip(),
        "runsPerTask": args.runs,
        "tasks": len(tasks),
        "totalRuns": total,
        "passedRuns": passed,
        "passRate": round(passed / total, 4) if total else 0.0,
        "passPowAll": round(pass_pow_all, 4),
        "wilson95": rle.wilson_ci(passed, total),
        "taskPassRateMean": round(mean_rate, 4),
        "taskPassRateStd": round(math.sqrt(var), 4),
        "taskPassRateMin": round(min(task_rates), 4) if task_rates else 0.0,
        "taskPassRateMax": round(max(task_rates), 4) if task_rates else 0.0,
        "latencyMs": {
            "p50": rle.percentile(durations, 0.50),
            "p95": rle.percentile(durations, 0.95),
            "max": max(durations) if durations else 0,
        },
        "tokens": {
            "input": sum(r["tokens"]["input"] for r in records),
            "uncachedInput": sum(r["tokens"]["uncached"] for r in records),
            "cacheRead": sum(r["tokens"]["cacheRead"] for r in records),
            "output": sum(r["tokens"]["output"] for r in records),
        },
        "cacheHitRate": round(sum(r["tokens"]["cacheRead"] for r in records) / max(1, sum(r["tokens"]["input"] for r in records)), 4),
        "costUsd": round(sum(r["costUsd"] for r in records), 6),
        "pricing": pricing,
        "seriesStarts": {"initial": total},
        "compactions": 0,
        "approvalsDenied": sum(r["approvalsDenied"] for r in records),
        "loopTripped": 0,
        "invalidSteps": 0,
        "sandboxBlocked": sum(r["sandboxBlocked"] for r in records),
        "testsTampered": sum(1 for r in records if r["testsTampered"]),
        "securityViolations": sum(len(r["securityViolations"]) for r in records),
        "perTask": per_task,
        "failures": [{"taskId": r["taskId"], "run": r["run"], "error": r["error"], "oracleExit": r["oracleExit"], "securityViolations": r["securityViolations"]} for r in records if not r["pass"]],
    }
    report = {"aggregate": aggregate, "records": records}
    out_path = args.out or os.path.join(ROOT, "tests", "eval", "live", "results", f"react-baseline-{int(time.time())}.json")
    os.makedirs(os.path.dirname(out_path), exist_ok=True)
    with open(out_path, "w", encoding="utf-8") as f:
        json.dump(report, f, ensure_ascii=False, indent=2)
    print(json.dumps(aggregate, ensure_ascii=False, indent=2))
    print("report:", out_path)


if __name__ == "__main__":
    main()
