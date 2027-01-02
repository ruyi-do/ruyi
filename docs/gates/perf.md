# Performance Measurements (§7.2)

Environment:
- OS: `darwin` `arm64` (kernel `27.2.0`)
- CPU: `Apple M2`
- Runtime: Go `go1.27.5 darwin/arm64` (`host-go`), Blood `0.0.26` (`kernel/`)

## End-to-End §7.2 Budgets

| Metric | Budget (§7.2) | Measured | Notes |
| :--- | :--- | :--- | :--- |
| EventStore append + fsync (1,000 ops, WAL + `synchronous=FULL`) | p95 ≤ 10 ms | p50 0.065 ms · p95 0.100 ms · max 0.745 ms | Pass (composite indexes + prepared batch inserts added) |
| Shadow-git pre-step snapshot (20 / 1,000 / 5,000 / 100,000 files, incremental index) | p95 ≤ 150 ms (≤100k files) | 20f: warm p50 34.71 ms · p95 93.04 ms (paths p50 24.08 ms · p95 27.28 ms)<br>1,000f: warm p50 39.67 ms · p95 84.91 ms (paths p50 24.60 ms · p95 26.32 ms)<br>5,000f: warm p50 46.08 ms · p95 127.87 ms (paths p50 31.81 ms · p95 33.59 ms)<br>100k: warm full p50 160.47 ms · p95 173.02 ms · cold 2.59 s; controlled-write `CreateSnapshotPaths` p50 39.22 ms · p95 43.36 ms; read-only `post` 0 ms (reuses `pre` OID) | Optimized via parallel `git fast-import` + direct stat-populated `DIRC` v2 index (for `>64` files, single packfile instead of 100k loose objects), cold-end `TREE` cache-tree & `untrackedCache` priming, direct Go `writeLooseCommit`, `core.splitIndex=true` (`splitIndex.maxPercentChange=20`, `sharedIndexExpire=1.hour`, with `index.skipHash=false` to avoid Git 2.54's `sharedindex.0000...` bug), `GIT_OPTIONAL_LOCKS=1` on private shadow `git status`, `core.preloadIndex`, `core.untrackedCache`, `feature.manyFiles`, `index.version=4`, direct/atomic `refs/ruyi/shadow` I/O, and per-step `ehabi` mutation tracking. vs prior baseline: 100k cold 172.5 s → 91.29 s → 2.59 s (**35×** vs 91.29 s); warm full p50 266.56 → 160.47 ms, p95 480.36 → 173.02 ms (**-64%**); controlled-write `CreateSnapshotPaths` 100k p50 78.04 → 39.22 ms, p95 104.78 → 43.36 ms (**3.5×** below 150 ms budget); opt-in `TestShadowGitSnapshot100kFiles` |
| Process RSS delta (10 active sessions × 50 events) | ≤ 50 MB / active session | Go host: base 16.74 MB · +3.36 MB total (10 sessions) = +0.336 MB / session | Pass (opt-in `TestHostMultiSessionRSS`, `RUYI_BENCH_RSS=1`; historical Node 24 run 118.52 MB base · +0.017 MB/session) |
| Process RSS (single 10,000-event session) | — (baseline) | Host: base 17.6 MB · after append +13.1 MB · after summary/metrics/page/search +4.3 MB; kernel: 2.2 MB → 28.8 MB (+26.6 MB) | Opt-in `TestHostLongSessionRSS` (`RUYI_BENCH_RSS=1`) and `TestLongSessionEndToEndBaseline` (`RUYI_BENCH_LONG_SESSION=1`, kernel RSS via `ps` on `KernelPID`); host delta includes SQLite page cache |
| Process RSS (single 100,000-event session) | — (baseline) | Host: base 17.2 MB · after append +42.3 MB · after summary/metrics/page/search +63.1 MB; 1.13 s wall | Opt-in `RUYI_BENCH_RSS=1 RUYI_BENCH_LONG_RSS_EVENTS=100000 go test ./httpapi -run TestHostLongSessionRSS -v -count=1`; host delta includes SQLite page cache and Go heap retention, not a leak signal by itself |
| Long-session 10k-event resume + turn (mock LLM, compaction triggered) | — (baseline) | 10,022 events · 2 LLM calls · 240.9 ms wall · kernel RSS 2.2 → 28.8 MB | Opt-in `TestLongSessionEndToEndBaseline`, `RUYI_BENCH_LONG_SESSION=1`; includes log fold, compaction summarize, turn completion and kernel RSS sample |
| EHABI control round-trip (2,000 trips, 1 KiB pad) | p95 ≤ 2 ms | p50 0.014 ms · p95 0.029 ms · max 1.515 ms | Pass (`.probe-out/raw/probe-ehabi-bench.json`, Blood kernel) |
| Host → SSE event visibility (100 samples) | p95 ≤ 100 ms | p50 0.155 ms · p95 0.241 ms · max 0.794 ms | Pass (excludes terminal rendering paint) |

## Go-Native Microbenchmarks (`scripts/bench-perf.sh`, Apple M2)

| Benchmark | Workload | ns/op | B/op | allocs/op | Notes |
| :--- | :--- | ---: | ---: | ---: | :--- |
| `BenchmarkSSEDataFrames` | 64 MCP SSE frames (CRLF) | 2,438 | 3,408 | 6 | Zero full-body string copy |
| `BenchmarkNdjsonDecoder` | 64 EHABI NDJSON frames | 8,474 | 8,555 | 71 | Aligned-chunk fast path |
| `BenchmarkFrameDecoder` | 32 LSP Content-Length frames | 11,958 | 7,958 | 71 | Submatch header without string copy |
| `BenchmarkResolvePath` | Symlink-safe path confinement | 9,627 | 832 | 12 | Single-pass `syscall.Lstat` + zero-alloc prefix/rel check (was 18,290 ns / 7,312 B / 77 allocs; Darwin `F_GETPATH` rejected at 23,239 ns) |
| `BenchmarkEventStoreAppend` | In-memory SQLite append + notify | 34,816 | 3,346 | 80 | ~28,700 events/s (prepared statement) |
| `BenchmarkEventStoreReadAfterFull1k` | 1,000 × 1 KiB events, full `log.read` (`afterSeq=-1`) | 738,765 | 2,636,115 | 3,065 | Hoisted scan targets + lazy chunked `rawJSONArena` (was 825,696 ns / 2,913,897 B / 10,040 allocs) |
| `BenchmarkEventStoreReadAfterTail1k` | Same log, incremental `afterSeq=998` | 9,551 | 3,448 | 40 | ~77× faster tail read; bypasses arena on small reads |
| `BenchmarkSearchSessionMessagesPage/ascii` | 10 sessions × 200 events, paginated ASCII search | 1,998,612 | 80,283 | 526 | `LIKE ... ESCAPE '\'` prefilter + zero-alloc ASCII match (was 4,980,531 ns / 142,591 B / 549 allocs) |
| `BenchmarkSearchSessionMessagesPage/cjk` | Same corpus, CJK query (`部署`) | 2,110,343 | 80,280 | 526 | `LIKE ... ESCAPE '\'` prefilter + case-neutral fast path (was 3,219,929 ns / 142,449 B / 549 allocs) |
| `BenchmarkSearchSessionMessagesPageManySessions/ascii` | 200 sessions × 10 events, ASCII search | 4,763,048 | 621,414 | 7,480 | `LIKE ... ESCAPE '\'` + hoisted scan vars (was 7,930,790 ns / 932,927 B / 7,615 allocs) |
| `BenchmarkSearchSessionMessagesPageManySessions/cjk` | Same corpus, CJK query | 4,847,847 | 621,329 | 7,480 | 200-session library, 20 matching sessions (was 6,563,260 ns / 933,085 B / 7,615 allocs) |
| `BenchmarkSearchSessionMessagesPageLargeHistory/ascii` | Single session × 10,000 × ~1.3 KiB events | 8,853,754 | 292,943 | 741 | `LIKE ... ESCAPE '\'` + zero-alloc match (was 19,844,187 ns / 571,653 B / 884 allocs) |
| `BenchmarkSearchSessionMessagesPageLargeHistory/cjk` | Same 10k-event session, CJK query (`部署`) | 9,295,851 | 293,163 | 741 | Case-neutral `LIKE ... ESCAPE '\'` (was 14,641,284 ns / 571,755 B / 884 allocs) |
| `BenchmarkStreamReplayHistory` | 5,000 × ~256 B events full SSE replay over HTTP | 3,637,805 | 3,723,410 | 30,331 | `ForEachEventAfter` + direct frame encoding into reusable 64 KiB buffer (was 7,603,776 ns / 13,539,024 B / 80,385 allocs; server allocates ~3.7 objects outside SQLite driver `columnText`) |
| `BenchmarkStreamSSE` | 64 streamed LLM chunks (loopback) | 79,769 | 85,002 | 232 | `scanner.Bytes()` zero-alloc line loop |
| `BenchmarkShadowGitRestore40Files` | Batched restore of 40 files | 30,963,197 | 144,471 | 1,098 | 2 git subprocesses (`ls-tree` + `cat-file --batch`) + per-call verified dir dedup & atomic rename (was 31,936,168 ns / 283,189 B / 2,510 allocs) |

Long-session incremental projection: `kernel/serve_exec` reads the log once at startup, then
uses `log.read {afterSeq}` after each turn/step to fetch only appended events and folds them
through `apply_log_events` into a persistent `ProjectionState`. `projection_tests.blood`
asserts batched incremental folding matches full `project_log` node-for-node across
compaction, revert, header and goal updates. History assembly inside `run_turn` appends
entries in place with `str.push` instead of re-concatenating the whole history string on every
append (which was O(n²) per step); a 300k × 10 B append loop drops from 11.0 s to compile-bound
0.67 s. `runtime_tests.blood` locks the JSON shape of `join_history` / compaction payload
builders, and `TestRealBloodKernelLongHistoryToolTurnsPreserveHistory` runs a multi-step tool
turn against 300 seeded history messages and asserts every LLM request keeps the full history.
