# EVOLUTION.md

## Baseline
- Tech stack: Go 1.26 `host-go/` (sole host, 14 pkgs, pure-Go SQLite `modernc.org/sqlite`, host-owned policy revision), Blood 0.0.27 `kernel/` (54 tests), Flutter 3.50 / Dart 3.14 `clients/desktop/` (sole first-party client), Go `tests/go` contract/guard/eval/goals/probe tools, language-neutral `protocol/*.json`; retired `host/`, non-desktop clients (`clients/tui`, `clients/cli`, `clients/web-ide`), TypeScript/Node/pnpm toolchain and cross-language canonical JSON contract must stay absent.
- Protected uncommitted files at cold start (DO NOT touch/stage/revert): `docs/audit/remaining-deliverables.md`, `docs/governance/project-goals.md`, `host-go/blob/blob.go`, `host-go/cmd/ruyi-host/main.go`, `host-go/ehabi/{recovery,server,sessions,tools,spill,spill_test}.go`, `host-go/extensions/`, `host-go/httpapi/{server.go,server_routes_test.go,extensions.go}`, `kernel/{antiloop,antiloop_tests,effects,effects_tests,ehabi,runtime}.blood`.
- Local toolchain: Go `/Users/laijihua/sdk/go1.27.5/bin/go`, Blood `~/.blood/bin/blood` (0.0.27); desktop checks use Flutter `~/fvm/default/bin/flutter` (3.50.3). No Node/pnpm required.
- Check chain (fast -> slow):
  1. `cd tests/go && go test -count=1 ./...` (contract/invariant/architecture/principle)
  2. targeted `cd host-go && go test ./<pkg>` or `cd clients/desktop && flutter analyze && flutter test`
  3. `cd host-go && go test -race ./... && go vet ./...`; `cd clients/desktop && flutter analyze && flutter test`
  4. `BLOOD_BIN=/Users/laijihua/.blood/bin/blood make kernel-test` / `make kernel-integration`
  5. `make eval`; `make goals`; `bash probe/run-p0.sh` (Go probe tool + Blood)
- Health: 0 build errors; Go `tests/go` passing (9/9 `ruyi-goals`, 24/24 `ruyi-eval`); `host-go` 17/17 pkgs (`-race` + `go vet`) passing; Blood 53/53 passing; Flutter desktop `flutter analyze` clean + 90/90 tests passing.

## Invariants & Lessons
- `event` table is append-only (UPDATE/DELETE triggers); never append events for nonexistent sessions; `blob_ref` tracks explicit refs and must stay consistent on delete/fork.
- DryRun/Replay must have zero OS/network side effects; every mutating EHABI handler checks replay fixtures and records outcomes; missing replay fixture returns `REPLAY_MISMATCH`.
- Capability tokens are single-use and bound to session/effectKind/op/resource/preset/policyDigest; never trust optional tokens on capability effects; `plan` forbids writes.
- Path confinement denies traversal/symlink escapes/sensitive dirs (.git/.ssh/.aws/.gnupg/.kube) for reads, writes, patches, and snapshot restores; edits must preserve file modes.
- Approval/question brokers are fail-closed: savedRule must equal suggested pattern and pass width guards; audit pair atomic; resolve each pending entry at most once.
- Background jobs: 4/session hard cap, 16 MiB retained output cap, block-free stdin writes, kill escalation TERM->KILL, and lifecycle events must survive host restart reconciliation.
- Single-writer identities (ADR 0007): `policyDigest` is the host-owned policy revision `pol.v2:<sessionId>:<lastPolicyEventSeq>` (kernel treats it opaque, never recomputes); `requestHash` is kernel-owned `sha256("req.v2|" + deterministic request bytes)`; `headerId = sha256("hdr.v2|" + header_json)` replaces header JSON normalization. No cross-language canonical JSON contract and no third-party canonical JSON dependency.
- Model-visible history is rebuilt from the persisted log on every turn (`kernel/projection.blood` + host `log.read`); the host must persist `surfaceOp`/`sourceEventSeqs`; `kind=control` inputs log `control/applied` and are promoted without starting a model turn; `request/header` is inherited within a series and re-logged only on change/compaction/revert.
- Desktop-only topology: `clients/desktop/` is the sole first-party client; headless automation uses `host-go` HTTP+SSE (`/openapi.json`); removed clients (`clients/tui`, `clients/cli`, `clients/web-ide`) and CLI/npm distribution must not return (guard `A7`). TypeScript/Node/pnpm toolchain is retired (guard A1 + principle guard); `protocol/` is JSON-only.
- Never attach Claude `Co-Authored-By` trailers (repo license `MITNC-1.0`); do not add new third-party dependencies.
- `host-go/lsp` is a strict zero-internal-dep leaf package (guard `A2`); keep OS helpers local instead of importing `executil`.
- `host-go/httpapi` must not import `workspace` (guard `A2` transport boundary).

## Open
- _None._

## Done
- `[EV-231]` iteration 51 | controlled `webfetch` (NetFetch token, approval + savedRule, SSRF guard, HTML extraction, DryRun/Replay, Blob spill) + desktop network risk label + docs version guard; disabled by default via `enableWebfetch` / `--enable-webfetch`; real Magpie + public example.com smoke passed (single approval + savedRule reuse, see docs/gates/iteration-51-webfetch.md) | full regression PASS
- `[EV-232]` iteration 51 | replay determinism fixes (request-id-scoped clock.now fixture key; deterministic inputId for explicit idempotency keys) + full Real→Replay webfetch session test (`TestRealBloodKernelWebFetchRecordReplay`) + live 24×5 eval runner (`tests/eval/live/`): 120/120 pass, Wilson 95% [0.969, 1.0], cache hit 70.83%, est. cost $0.116, report docs/gates/iteration-51-live-eval.md | PASS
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
- _(Historical archive: earlier `EV-000`–`EV-220` rounds completed, incl. rounds 1–40 of this 50-round run; see `git log` for full commit trail.)_

## Blocked & Proposals
- `RFC-101`: Full Web-IDE browser E2E automation harness (Web-IDE client retired per ADR 0005; out of scope).
- `RFC-102`: 100k-file shadow-git snapshot perf benchmark (§7.2 remaining).
- Known gap: §5.3 parallel tool-call batching remains sequential in `kernel/runtime.blood` (I9 safety holds; read-only concurrency and conflict-graph scheduling not implemented).
- Known gap: declarative extensions and subagents remain configuration-validation preview only; `webfetch` is disabled by default and needs `enableWebfetch` or `--enable-webfetch`; the live 24×5 calibration suite is small self-contained micro tasks, so large-repo / long-horizon coverage remains unmeasured.
- Optional follow-up: migrate `tests/go` contract coverage into Dart DTO tests and validate `/openapi.json` in `clients/desktop/test/`; not required by ADR 0005/0007.
