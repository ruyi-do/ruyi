# Performance Measurements (§7.2)

Environment:
- OS: `darwin` `arm64` (kernel `27.2.0`)
- CPU: `Apple M2`
- Runtime: Go `go1.27.5 darwin/arm64` (`host-go`), Blood `0.0.26` (`kernel/`)

## End-to-End §7.2 Budgets

| Metric | Budget (§7.2) | Measured | Notes |
| :--- | :--- | :--- | :--- |
| EventStore append + fsync (1,000 ops, WAL + `synchronous=FULL`) | p95 ≤ 10 ms | p50 0.065 ms · p95 0.100 ms · max 0.745 ms | Pass (composite indexes + prepared batch inserts added) |
| Shadow-git pre-step snapshot (20 / 1,000 / 5,000 files, incremental index) | p95 ≤ 150 ms (≤100k files) | 20f: p50 65.93 ms · p95 67.23 ms<br>1,000f: p50 69.36 ms · p95 69.72 ms<br>5,000f: p50 79.78 ms · p95 79.78 ms<br>100k: warm p50 313.21 ms · warm p95 1202.53 ms · cold 172.5 s | Budget met ≤5,000 files (persistent shadow index); the 100k warm run exceeds the 150 ms budget and is tracked as a performance follow-up (opt-in `TestShadowGitSnapshot100kFiles`, `RUYI_BENCH_100K=1` with `RUYI_BENCH_GIT_TIMEOUT_SEC=300`) |
| Process RSS delta (10 active sessions × 50 events) | ≤ 50 MB / active session | Go host: base 16.74 MB · +3.36 MB total (10 sessions) = +0.336 MB / session | Pass (opt-in `TestHostMultiSessionRSS`, `RUYI_BENCH_RSS=1`; historical Node 24 run 118.52 MB base · +0.017 MB/session) |
| EHABI control round-trip (2,000 trips, 1 KiB pad) | p95 ≤ 2 ms | p50 0.014 ms · p95 0.029 ms · max 1.515 ms | Pass (`.probe-out/raw/probe-ehabi-bench.json`, Blood kernel) |
| Host → SSE event visibility (100 samples) | p95 ≤ 100 ms | p50 0.155 ms · p95 0.241 ms · max 0.794 ms | Pass (excludes terminal rendering paint) |

## Go-Native Microbenchmarks (`scripts/bench-perf.sh`, Apple M2)

| Benchmark | Workload | ns/op | B/op | allocs/op | Notes |
| :--- | :--- | ---: | ---: | ---: | :--- |
| `BenchmarkSSEDataFrames` | 64 MCP SSE frames (CRLF) | 2,438 | 3,408 | 6 | Zero full-body string copy |
| `BenchmarkNdjsonDecoder` | 64 EHABI NDJSON frames | 8,474 | 8,555 | 71 | Aligned-chunk fast path |
| `BenchmarkFrameDecoder` | 32 LSP Content-Length frames | 11,958 | 7,958 | 71 | Submatch header without string copy |
| `BenchmarkResolvePath` | Symlink-safe path confinement | 18,280 | 7,312 | 77 | Case-insensitive sensitive dir check |
| `BenchmarkEventStoreAppend` | In-memory SQLite append + notify | 34,816 | 3,346 | 80 | ~28,700 events/s (prepared statement) |
| `BenchmarkStreamSSE` | 64 streamed LLM chunks (loopback) | 79,769 | 85,002 | 232 | `scanner.Bytes()` zero-alloc line loop |
| `BenchmarkShadowGitRestore40Files` | Batched restore of 40 files | 31,936,168 | 283,189 | 2,510 | 2 git subprocesses (`ls-tree` + `cat-file --batch`) |
