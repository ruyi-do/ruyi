# Performance Measurements (§7.2)

Environment:
- OS: `darwin` `arm64` (kernel `27.2.0`)
- CPU: `Apple M2`
- Runtime: Node.js `v24.18.0`

| Metric | Budget (§7.2) | Measured | Notes |
| :--- | :--- | :--- | :--- |
| EventStore append + fsync (1,000 ops, WAL + `synchronous=FULL`) | p95 ≤ 10 ms | p50 0.065 ms · p95 0.187 ms · max 4.604 ms | Pass |
| Shadow-git pre-step snapshot (20 files, 20 runs) | p95 ≤ 150 ms (≤100k files) | p50 83.76 ms · p95 100.03 ms · max 139.66 ms | Small workspace pass; 100k-file benchmark pending |
| Process RSS (Node 24 + SQLite + git harness) | ≤ 50 MB / active session | 100.9 MB total process | Includes Node 24 base runtime; multi-session delta pending |
| EHABI control round-trip (≤64 KiB) | p95 ≤ 2 ms | See `.probe-out/raw/probe-ehabi-bench.json` | Requires Blood kernel run |
| TUI tool-event visibility | p95 ≤ 100 ms | Pending live TUI trace recording | Go TUI MVU tests pass |
