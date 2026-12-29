# Performance Measurements (§7.2)

Environment:
- OS: `darwin` `arm64` (kernel `27.2.0`)
- CPU: `Apple M2`
- Runtime: Node.js `v24.18.0`

| Metric | Budget (§7.2) | Measured | Notes |
| :--- | :--- | :--- | :--- |
| EventStore append + fsync (1,000 ops, WAL + `synchronous=FULL`) | p95 ≤ 10 ms | p50 0.065 ms · p95 0.100 ms · max 0.745 ms | Pass (`scripts/bench-perf.sh`) |
| Shadow-git pre-step snapshot (20 / 1,000 / 5,000 files, incremental index) | p95 ≤ 150 ms (≤100k files) | 20f: p50 65.93 ms · p95 67.23 ms<br>1,000f: p50 69.36 ms · p95 69.72 ms (was 159.95 ms)<br>5,000f: p50 79.78 ms · p95 79.78 ms (was 666.59 ms) | Pass (8.4x speedup at 5,000 files via persistent shadow index; 100k-file run not executed) |
| Process RSS delta (10 active sessions × 50 events) | ≤ 50 MB / active session | base 118.52 MB · +0.017 MB / session (10 sessions) | Pass (`scripts/bench-perf.sh`, historical Node 24 run; Go host RSS benchmark pending) |
| EHABI control round-trip (2,000 trips, 1 KiB pad) | p95 ≤ 2 ms | p50 0.014 ms · p95 0.029 ms · max 1.515 ms | Pass (`.probe-out/raw/probe-ehabi-bench.json`, Blood kernel) |
| Host → SSE event visibility (100 samples) | p95 ≤ 100 ms | p50 0.155 ms · p95 0.241 ms · max 0.794 ms | Pass (`scripts/bench-perf.sh`; excludes terminal rendering paint) |
