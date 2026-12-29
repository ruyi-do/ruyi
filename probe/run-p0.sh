#!/usr/bin/env bash
# P0 feasibility probes for gate G1 (§11/§12.2).
# Writes a machine-generated report to docs/gates/G1.md and exits non-zero on failure.
set -u

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT" || exit 1

OUT="$ROOT/.probe-out"
RAW="$OUT/raw"
ROWS="$OUT/rows.tsv"
REPORT="${P0_REPORT:-$ROOT/docs/gates/G1.md}"
mkdir -p "$RAW" "$(dirname "$REPORT")"
: > "$ROWS"

BLOOD="${BLOOD_BIN:-$(command -v blood 2>/dev/null || true)}"
GO_BIN="${GO_BIN:-$(command -v go 2>/dev/null || true)}"
TIMESTAMP="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
PLATFORM="$(uname -s)-$(uname -m)"
GO_VERSION="$([ -n "$GO_BIN" ] && "$GO_BIN" version 2>/dev/null || echo missing)"
OS_VERSION="$(uname -sr 2>/dev/null || true)"
PROBE_TOOL="$OUT/ruyi_probe_tool"
if [ -n "$GO_BIN" ] && ( cd "$ROOT/tests/go" && "$GO_BIN" build -o "$PROBE_TOOL" ./cmd/probe-tool ) > "$RAW/probe-tool-build.log" 2>&1; then
  :
else
  PROBE_TOOL=""
fi
BLOOD_DESC="not found"
BLOOD_SHA="-"

record() {
  local detail
  detail="$(printf '%s' "$3" | tr '\n' ' ' | sed 's/|/\\|/g')"
  printf '%s\t%s\t%s\n' "$1" "$2" "$detail" >> "$ROWS"
}

# ---- Blood toolchain and probes -------------------------------------------
BLOOD_OK=0
if [ -z "$BLOOD" ] || [ ! -x "$BLOOD" ]; then
  record "Blood toolchain" "BLOCKED" "blood not found; set BLOOD_BIN to a Blood release binary"
else
  BLOOD_DESC="$("$BLOOD" --version 2>&1 | head -1)"
  BLOOD_SHA="$(shasum -a 256 "$BLOOD" 2>/dev/null | awk '{print $1}')"
  ( cd probe/blood && "$BLOOD" check . ) > "$RAW/blood-check.log" 2>&1
  RC_CHECK=$?
  ( cd probe/blood && "$BLOOD" test . ) > "$RAW/blood-test.log" 2>&1
  RC_TEST=$?
  ( cd probe/blood && "$BLOOD" build . -o "$OUT/ruyi_probe" ) > "$RAW/blood-build.log" 2>&1
  RC_BUILD=$?
  if [ "$RC_CHECK" -eq 0 ] && [ "$RC_TEST" -eq 0 ] && [ "$RC_BUILD" -eq 0 ] && [ -x "$OUT/ruyi_probe" ]; then
    BLOOD_OK=1
    record "Blood check / test / build" "PASS" "$BLOOD_DESC; $(tail -1 "$RAW/blood-test.log")"
  else
    record "Blood check / test / build" "FAIL" "check=$RC_CHECK test=$RC_TEST build=$RC_BUILD"
  fi
fi

PROBE="$OUT/ruyi_probe"
if [ "$BLOOD_OK" -ne 1 ]; then
  for name in "Model exploration" "Structured concurrency + cancellation" \
    "NDJSON 16 MiB frame" "Hostile JSON inputs" "EHABI round-trip microbench"; do
    record "$name" "BLOCKED" "requires the Blood probe binary"
  done
else
  # Model exploration
  "$PROBE" modelcheck > "$RAW/probe-modelcheck.txt" 2>&1
  RC=$?
  if [ "$RC" -eq 0 ] && grep -q '"explored":7,"violations":0' "$RAW/probe-modelcheck.txt"; then
    record "Model exploration" "PASS" "$(cat "$RAW/probe-modelcheck.txt")"
  else
    record "Model exploration" "FAIL" "exit=$RC $(head -c 200 "$RAW/probe-modelcheck.txt")"
  fi

  # Cancellation
  "$PROBE" cancel > "$RAW/probe-cancel.txt" 2>&1
  RC=$?
  if [ "$RC" -eq 0 ] && grep -q '"sleep_timed_out":true,"recv_timed_out":true' "$RAW/probe-cancel.txt"; then
    record "Structured concurrency + cancellation" "PASS" "$(cat "$RAW/probe-cancel.txt")"
  else
    record "Structured concurrency + cancellation" "FAIL" "exit=$RC $(head -c 200 "$RAW/probe-cancel.txt")"
  fi

  # NDJSON frames: exact 16 MiB accepted, 16 MiB + 1 rejected
  FRAME_M=$((16 * 1024 * 1024))
  FRAME_OVERHEAD=11
  FRAME_BODY=$((FRAME_M - FRAME_OVERHEAD))
  { printf '{"text":"'; head -c "$FRAME_BODY" /dev/zero | tr '\0' x; printf '"}\n'; } > "$OUT/frame16m.ndjson"
  { printf '{"text":"'; head -c $((FRAME_BODY + 1)) /dev/zero | tr '\0' x; printf '"}\n'; } > "$OUT/frame16m_plus1.ndjson"
  "$PROBE" ndjson < "$OUT/frame16m.ndjson" > "$RAW/probe-ndjson-ok.txt" 2>&1
  RC_OK=$?
  "$PROBE" ndjson < "$OUT/frame16m_plus1.ndjson" > "$RAW/probe-ndjson-big.txt" 2>&1
  RC_BIG=$?
  OK_LINE="$(cat "$RAW/probe-ndjson-ok.txt")"
  BIG_LINE="$(cat "$RAW/probe-ndjson-big.txt")"
  if [ "$RC_OK" -eq 0 ] && printf '%s' "$OK_LINE" | grep -q '"ok":true,"bytes":16777216' \
    && [ "$RC_BIG" -ne 0 ] && printf '%s' "$BIG_LINE" | grep -q 'frame exceeds 16 MiB'; then
    record "NDJSON 16 MiB frame" "PASS" "exact: $OK_LINE; oversize: $BIG_LINE"
  else
    record "NDJSON 16 MiB frame" "FAIL" "ok(rc=$RC_OK): $OK_LINE; oversize(rc=$RC_BIG): $BIG_LINE"
  fi

  # Hostile JSON inputs
  if [ -n "$PROBE_TOOL" ]; then
    "$PROBE_TOOL" hostile "$PROBE" > "$RAW/probe-hostile.json" 2> "$RAW/probe-hostile.err"
    RC=$?
    HOSTILE_SUMMARY="$("$PROBE_TOOL" summary-hostile "$RAW/probe-hostile.json" 2>/dev/null)"
  else
    RC=1
    HOSTILE_SUMMARY="go probe tool unavailable"
  fi
  if [ "$RC" -eq 0 ] && printf '%s' "$HOSTILE_SUMMARY" | grep -q 'graceful=true'; then
    record "Hostile JSON inputs" "PASS" "$HOSTILE_SUMMARY"
  else
    record "Hostile JSON inputs" "FAIL" "exit=$RC $HOSTILE_SUMMARY $(head -c 160 "$RAW/probe-hostile.err")"
  fi

  # EHABI round-trip microbench
  if [ -n "$PROBE_TOOL" ]; then
    "$PROBE_TOOL" bench "$PROBE" 2000 1024 > "$RAW/probe-ehabi-bench.json" 2> "$RAW/probe-ehabi-bench.err"
    RC=$?
    BENCH_SUMMARY="$("$PROBE_TOOL" summary-bench "$RAW/probe-ehabi-bench.json" 2>/dev/null)"
  else
    RC=1
    BENCH_SUMMARY="go probe tool unavailable"
  fi
  if [ "$RC" -eq 0 ] && printf '%s' "$BENCH_SUMMARY" | grep -q 'pass=true'; then
    record "EHABI round-trip microbench" "PASS" "$BENCH_SUMMARY"
  else
    record "EHABI round-trip microbench" "FAIL" "exit=$RC $BENCH_SUMMARY $(head -c 160 "$RAW/probe-ehabi-bench.err")"
  fi
fi

# ---- Go framing probe (host implementation) --------------------------------
if [ -n "$PROBE_TOOL" ]; then
  "$PROBE_TOOL" framing > "$RAW/probe-framing.json" 2>&1
  RC=$?
else
  echo '{"ok":false,"error":"go probe tool unavailable"}' > "$RAW/probe-framing.json"
  RC=1
fi
if [ "$RC" -eq 0 ] && grep -Eq '"exact16MiB": *true' "$RAW/probe-framing.json" \
  && grep -Eq '"oversizeRejected": *true' "$RAW/probe-framing.json"; then
  record "NDJSON framing (Go host)" "PASS" "$(tr -d '\n ' < "$RAW/probe-framing.json")"
else
  record "NDJSON framing (Go host)" "FAIL" "exit=$RC $(head -c 200 "$RAW/probe-framing.json")"
fi

# ---- Sandbox availability --------------------------------------------------
bash probe/sandbox/check-sandbox.sh > "$RAW/probe-sandbox.json" 2>&1
RC=$?
if [ "$RC" -eq 0 ] && grep -q '"pass":true' "$RAW/probe-sandbox.json"; then
  record "OS sandbox availability" "PASS" "$(cat "$RAW/probe-sandbox.json")"
else
  record "OS sandbox availability" "FAIL" "exit=$RC $(head -c 200 "$RAW/probe-sandbox.json")"
fi

# ---- Overall and report ----------------------------------------------------
FAILS="$(awk -F'\t' '$2 == "FAIL" || $2 == "BLOCKED" { n += 1 } END { print n + 0 }' "$ROWS")"
PASSES="$(awk -F'\t' '$2 == "PASS" { n += 1 } END { print n + 0 }' "$ROWS")"
if [ "$FAILS" -eq 0 ]; then OVERALL="PASS"; else OVERALL="FAIL"; fi

if [ "$(uname -s)" = "Darwin" ]; then
  OTHER_PLATFORM="Linux x86-64 and arm64 probes: pending a Linux runner (not run in this report)."
else
  OTHER_PLATFORM="macOS arm64 probes: pending a macOS runner (not run in this report)."
fi

{
  echo "# G1 feasibility probe report"
  echo
  echo "> Machine-generated by \`bash probe/run-p0.sh\`. Do not hand-edit; rerun the probe after toolchain changes."
  echo
  echo "- Overall: **$OVERALL** ($PASSES passing, $FAILS failing or blocked)"
  echo "- Generated: $TIMESTAMP"
  echo "- Platform: $PLATFORM ($OS_VERSION)"
  echo "- Go: $GO_VERSION"
  echo "- Blood: $BLOOD_DESC"
  echo "- Blood binary sha256: \`$BLOOD_SHA\`"
  echo "- $OTHER_PLATFORM"
  echo
  echo "## Results"
  echo
  echo "| Probe | Result | Detail |"
  echo "| :--- | :--- | :--- |"
  awk -F'\t' '{ printf "| %s | %s | %s |\n", $1, $2, $3 }' "$ROWS"
  echo
  echo "## Raw outputs"
  for file in blood-check.log blood-test.log blood-build.log probe-tool-build.log probe-modelcheck.txt probe-cancel.txt \
    probe-ndjson-ok.txt probe-ndjson-big.txt probe-hostile.json probe-hostile.err \
    probe-ehabi-bench.json probe-ehabi-bench.err probe-framing.json probe-sandbox.json; do
    if [ -s "$RAW/$file" ]; then
      echo
      echo "### $file"
      echo
      echo '```text'
      head -c 4000 "$RAW/$file"
      [ "$(wc -c < "$RAW/$file")" -gt 4000 ] && echo
      [ "$(wc -c < "$RAW/$file")" -gt 4000 ] && echo "... (truncated; full output in .probe-out/raw/$file)"
      echo '```'
    fi
  done
} > "$REPORT"

echo "P0 probes: $OVERALL ($PASSES passing, $FAILS failing or blocked). Report: $REPORT"
[ "$FAILS" -eq 0 ]
