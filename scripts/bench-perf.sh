#!/usr/bin/env bash
# Reproducible host-go performance benchmark runner (Go-only toolchain).
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
START=$SECONDS
(
  cd "$ROOT/host-go"
  go test -run='^$' -bench='Benchmark(SSEDataFrames|FrameDecoder|EventStoreAppend|EventStoreReadAfterFull1k|EventStoreReadAfterTail1k|SearchSessionMessagesPage|SearchSessionMessagesPageManySessions|SearchSessionMessagesPageLargeHistory|ShadowGitRestore40Files|StreamSSE|StreamReplayHistory|NdjsonDecoder|ResolvePath)' -benchmem -count=1 \
    ./mcpclient ./lsp ./eventstore ./snapshot ./adapter ./framing ./workspace ./httpapi
)
ELAPSED_MS=$(( (SECONDS - START) * 1000 ))
printf '{\n  "ok": true,\n  "host": "host-go",\n  "durationMs": %s\n}\n' "$ELAPSED_MS"
