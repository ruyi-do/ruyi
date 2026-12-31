# EVOLUTION.md 历史归档

本文件保存从根目录 [`EVOLUTION.md`](../../EVOLUTION.md) `## Done` 归档的历史演进记录，以保持每轮自治执行时根层上下文精简、降低 Token 消耗。

## 已归档记录（EV-215b – EV-230）

- `[EV-215b]` `host-go/cmd/ruyi-host/main.go` | registered `defer lspMgr.Close()` so warm LSP children exit on SIGTERM (GAP-05) | docs aligned PR1
- `[EV-230]` `EVOLUTION.md` | full-stack final gate (`ruyi-goals` 9/9, `host-go` 16/16 `-race` + `go vet`, Blood 44/44, Flutter analyze + 78/78, `ruyi-eval` 24/24) PASS | round-50
- `[EV-229]` `docs/gates/perf.md` | `tests/go` PASS | round-49
- `[EV-228]` `scripts/bench-perf.sh` | Go-native microbenchmark suite (`mcpclient`, `lsp`, `eventstore`, `snapshot`, `adapter`, `framing`, `workspace`) PASS | round-48
- `[EV-227]` `kernel/compaction.blood`, `kernel/compaction_tests.blood` | `blood check . && blood test .` (44/44) PASS | round-47
- `[EV-226]` `host-go/httpapi/mcp_status.go` | `go test -race ./httpapi && go vet` + `TestArchitectureGuards` PASS | round-46
- `[EV-225]` `clients/desktop/lib/core/network/ruyi_api_client.dart` | `flutter analyze` clean + `workbench_wave1_test` 13/13 PASS (-94 lines dup) | round-45
- `[EV-224]` `clients/desktop/lib/core/host/daemon_manager.dart` | `flutter analyze` clean + `workbench_wave1_test` 13/13 PASS | round-44
- `[EV-223]` `clients/desktop/lib/features/workbench/domain/usecases/event_projector.dart` | `flutter analyze` clean + `workbench_wave1_test` 13/13 PASS | round-43
- `[EV-222]` `clients/desktop/lib/features/workbench/domain/usecases/diff_parser.dart` | `flutter analyze` clean + `workbench_wave1_test` 13/13 PASS | round-42
- `[EV-221]` `clients/desktop/lib/core/utils/ansi_parser.dart` | `flutter analyze` clean + 78/78 tests PASS | round-41
- Earlier `EV-000`–`EV-220` rounds: see `git log` for full commit trail.
