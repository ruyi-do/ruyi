#!/usr/bin/env bash
# Black-box chaos and adversarial smoke test for compiled ruyi-host.
# Read-only against the repository: only writes minimal repro logs to
# .probe-out/chaos-failures/ on failure and uses a scratch temp directory.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
GO_BIN="${GO:-$(command -v go || echo /usr/local/go/bin/go)}"
FAIL_DIR="$ROOT/.probe-out/chaos-failures"
TS="$(date +%Y%m%d-%H%M%S)"
TMPDIR_WORK="$(mktemp -d "${TMPDIR:-/tmp}/ruyi-chaos-${TS}-XXXXXX")"
HOST_BIN="$TMPDIR_WORK/ruyi-host"
HOST_LOG="$TMPDIR_WORK/host.log"
HOST_PID=""

cleanup() {
  if [[ -n "$HOST_PID" ]] && kill -0 "$HOST_PID" 2>/dev/null; then
    kill -9 "$HOST_PID" 2>/dev/null || true
    wait "$HOST_PID" 2>/dev/null || true
  fi
  rm -rf "$TMPDIR_WORK"
}
trap cleanup EXIT

fail() {
  local msg="$1"
  mkdir -p "$FAIL_DIR"
  local repro="$FAIL_DIR/${TS}.log"
  {
    echo "timestamp=$TS"
    echo "failure=$msg"
    echo "--- host.log (tail 100) ---"
    tail -n 100 "$HOST_LOG" 2>/dev/null || true
  } > "$repro"
  echo "CHAOS_FAIL: $msg (repro: $repro)" >&2
  exit 1
}

pick_port() {
  python3 -c 'import socket; s=socket.socket(); s.bind(("127.0.0.1",0)); print(s.getsockname()[1]); s.close()'
}

wait_health() {
  local port="$1"
  for _ in $(seq 1 50); do
    if curl -fsS "http://127.0.0.1:${port}/health" >/dev/null 2>&1; then
      return 0
    fi
    sleep 0.1
  done
  return 1
}

start_host() {
  local port="$1"
  "$HOST_BIN" \
    -host 127.0.0.1 \
    -port "$port" \
    -db "$TMPDIR_WORK/sessions.db" \
    -blobs "$TMPDIR_WORK/blobs" \
    -snapshots "$TMPDIR_WORK/snapshots" \
    -workspace "$TMPDIR_WORK/ws" \
    >>"$HOST_LOG" 2>&1 &
  HOST_PID=$!
  wait_health "$port" || fail "host failed to become healthy on port $port"
}

mkdir -p "$TMPDIR_WORK/blobs" "$TMPDIR_WORK/snapshots" "$TMPDIR_WORK/ws"
(cd "$ROOT/host-go" && "$GO_BIN" build -o "$HOST_BIN" ./cmd/ruyi-host)

PORT="$(pick_port)"
BASE="http://127.0.0.1:${PORT}"
start_host "$PORT"

# 1. Concurrency burst against /health and /sessions
echo "[1/4] concurrency burst..."
if ! python3 - "$BASE" <<'PY'
import concurrent.futures, sys, urllib.request
base = sys.argv[1]
urls = [f"{base}/health", f"{base}/sessions", f"{base}/openapi.json"] * 12
def hit(u):
    with urllib.request.urlopen(u, timeout=5) as r:
        assert r.status == 200, (u, r.status)
with concurrent.futures.ThreadPoolExecutor(max_workers=12) as ex:
    list(ex.map(hit, urls))
PY
then
  fail "concurrency burst failed"
fi

# 2. Abrupt client disconnect mid-SSE stream + malformed JSON payload
echo "[2/4] aborted SSE + malformed JSON..."
curl -sS --max-time 0.3 "$BASE/sessions/summary/stream" >/dev/null 2>&1 || true
STATUS="$(curl -sS -o /dev/null -w '%{http_code}' -X POST -H 'Content-Type: application/json' --data '{not-json' "$BASE/fixtures/import")"
if [[ "$STATUS" -ge 500 ]]; then
  fail "malformed JSON caused 5xx ($STATUS)"
fi
curl -fsS "$BASE/health" >/dev/null || fail "host unhealthy after aborted SSE/malformed JSON"

# 3. Oversized file creation + oversized HTTP body handling
echo "[3/4] oversized payload handling..."
dd if=/dev/zero of="$TMPDIR_WORK/ws/big.bin" bs=1048576 count=16 >/dev/null 2>&1
BIG_BODY="$TMPDIR_WORK/big_body.json"
python3 -c 'import sys; sys.stdout.write("{\"data\":\"" + "x"* (8*1024*1024) + "\"}")' > "$BIG_BODY"
BIG_STATUS="$(curl -sS -o /dev/null -w '%{http_code}' --max-time 10 -X POST -H 'Content-Type: application/json' --data-binary @"$BIG_BODY" "$BASE/fixtures/import" || echo "000")"
if [[ "$BIG_STATUS" -ge 500 ]]; then
  fail "oversized HTTP body caused 5xx ($BIG_STATUS)"
fi
curl -fsS "$BASE/health" >/dev/null || fail "host unhealthy after oversized payload"

# 4. SIGKILL crash and clean restart recovery
echo "[4/4] SIGKILL + restart recovery..."
kill -9 "$HOST_PID"
wait "$HOST_PID" 2>/dev/null || true
HOST_PID=""
PORT2="$(pick_port)"
start_host "$PORT2"
curl -fsS "http://127.0.0.1:${PORT2}/sessions" >/dev/null || fail "sessions endpoint failed after SIGKILL restart"

echo "CHAOS_SMOKE_OK"
