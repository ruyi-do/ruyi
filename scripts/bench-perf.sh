#!/usr/bin/env bash
# Reproducible host-go performance benchmark runner (Go-only toolchain).
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
START=$SECONDS
(
  cd "$ROOT/host-go"
  go test -v -count=1 ./eventstore ./snapshot ./ehabi -run 'TestEventStore|TestShadowGit|TestRealBloodKernelServeTurnWithGoHost'
)
ELAPSED_MS=$(( (SECONDS - START) * 1000 ))
printf '{\n  "ok": true,\n  "host": "host-go",\n  "durationMs": %s\n}\n' "$ELAPSED_MS"
