# EVOLUTION.md

## Baseline
- Tech stack: Go 1.26 `host-go/` (sole host, 14 pkgs, pure-Go SQLite `modernc.org/sqlite`, host-owned policy revision), Blood 0.0.25 `kernel/` (41 tests), Flutter 3.50 / Dart 3.14 `clients/desktop/` (sole first-party client), Go `tests/go` contract/guard/eval/goals/probe tools, language-neutral `protocol/*.json`; retired `host/`, non-desktop clients (`clients/tui`, `clients/cli`, `clients/web-ide`), TypeScript/Node/pnpm toolchain and cross-language canonical JSON contract must stay absent.
- Protected uncommitted files at cold start (DO NOT touch/stage/revert): `docs/audit/remaining-deliverables.md`, `docs/governance/project-goals.md`, `host-go/blob/blob.go`, `host-go/cmd/ruyi-host/main.go`, `host-go/ehabi/{recovery,server,sessions,tools,spill,spill_test}.go`, `host-go/extensions/`, `host-go/httpapi/{server.go,server_routes_test.go,extensions.go}`, `kernel/{antiloop,antiloop_tests,effects,effects_tests,ehabi,runtime}.blood`.
- Local toolchain: Go `/Users/laijihua/sdk/go1.27.5/bin/go`, Blood `~/.blood/bin/blood` (0.0.26); desktop checks use Flutter `~/fvm/default/bin/flutter` (3.50.3). No Node/pnpm required.
- Check chain (fast -> slow):
  1. `cd tests/go && go test -count=1 ./...` (contract/invariant/architecture/principle)
  2. targeted `cd host-go && go test ./<pkg>` or `cd clients/desktop && flutter analyze && flutter test`
  3. `cd host-go && go test -race ./... && go vet ./...`; `cd clients/desktop && flutter analyze && flutter test`
  4. `BLOOD_BIN=/Users/laijihua/.blood/bin/blood make kernel-test` / `make kernel-integration`
  5. `make eval`; `make goals`; `bash probe/run-p0.sh` (Go probe tool + Blood)
- Health: 0 build errors; Go `tests/go` passing; `host-go` 14 pkgs / 95 `Test*` funcs (`-race` + `go vet`) passing; Blood 41/41 passing; Flutter desktop `flutter analyze` clean + 30/30 tests passing.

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
- `[EV-215b]` `[L2]` `host-go/cmd/ruyi-host/main.go` (protected at cold start) | Call `if lspMgr != nil { defer lspMgr.Close() }` on graceful host shutdown | Warm LSP child processes exit cleanly on SIGTERM | 中

## Done
- `[EV-229]` `docs/gates/perf.md` | `tests/go` PASS | round-49
- `[EV-228]` `scripts/bench-perf.sh` | Go-native microbenchmark suite (`mcpclient`, `lsp`, `eventstore`, `snapshot`, `adapter`, `framing`, `workspace`) PASS | round-48
- `[EV-227]` `kernel/compaction.blood`, `kernel/compaction_tests.blood` | `blood check . && blood test .` (44/44) PASS | round-47
- `[EV-226]` `host-go/httpapi/mcp_status.go` | `go test -race ./httpapi && go vet` + `TestArchitectureGuards` PASS | round-46
- `[EV-225]` `clients/desktop/lib/core/network/ruyi_api_client.dart` | `flutter analyze` clean + `workbench_wave1_test` 13/13 PASS (-94 lines dup) | round-45
- `[EV-224]` `clients/desktop/lib/core/host/daemon_manager.dart` | `flutter analyze` clean + `workbench_wave1_test` 13/13 PASS | round-44
- `[EV-223]` `clients/desktop/lib/features/workbench/domain/usecases/event_projector.dart` | `flutter analyze` clean + `workbench_wave1_test` 13/13 PASS | round-43
- `[EV-222]` `clients/desktop/lib/features/workbench/domain/usecases/diff_parser.dart` | `flutter analyze` clean + `workbench_wave1_test` 13/13 PASS | round-42
- `[EV-221]` `clients/desktop/lib/core/utils/ansi_parser.dart` | `flutter analyze` clean + 78/78 tests PASS | round-41
- `[EV-220]` `host-go/httpapi/workspace.go` | `go test -race ./httpapi && go vet` PASS | round-40
- `[EV-219]` `host-go/httpapi/summary.go` | `go test -race ./httpapi && go vet` PASS | round-39
- `[EV-218]` `host-go/httpapi/job_stream.go` | `go test -race ./httpapi && go vet` PASS | round-38
- `[EV-217]` `host-go/httpapi/providers_probe.go` | `go test -race ./httpapi && go vet` PASS | round-37
- `[EV-216]` `host-go/httpapi/otel.go` | `go test -race ./httpapi && go vet` PASS | round-36
- `[EV-215]` `host-go/lsp/client.go`, `host-go/lsp/client_test.go` | `go test -race ./lsp && go vet` PASS | round-35
- `[EV-214]` `host-go/ehabi/patch.go`, `host-go/ehabi/patch_test.go` | `go test -race -run TestHandleFsPatch ./ehabi && go vet` PASS | round-34
- `[EV-213]` `host-go/ehabi/compact.go`, `host-go/ehabi/compact_test.go` | `go test -race -run 'TestBuildMechanicalSummary|TestTruncateRunes' ./ehabi && go vet` PASS | round-33
- `[EV-212]` `host-go/provider/registry.go`, `host-go/provider/registry_test.go` | `go test -race ./provider && go vet` PASS | round-32
- `[EV-211]` `host-go/provider/registry.go`, `host-go/provider/registry_test.go` | `go test -race ./provider && go vet` PASS | round-31
- `[EV-210]` `host-go/jobs/jobs_test.go` | `go test -race ./jobs && go vet` PASS | round-30
- `[EV-209]` `host-go/jobs/jobs.go` | `go test -race ./jobs && go vet` PASS | round-29
- `[EV-208]` `host-go/executil/exec.go`, `host-go/executil/exec_test.go` | `go test -race ./executil && go vet` PASS | round-28
- `[EV-207]` `host-go/workspace/workspace.go`, `host-go/workspace/workspace_test.go` | `go test -race ./workspace && go vet` PASS | round-27
- `[EV-206]` `host-go/workspace/workspace.go`, `host-go/workspace/workspace_test.go` | `go test -race -bench=BenchmarkResolvePath ./workspace` (44.4 µs/op) + `go vet` PASS | round-26
- `[EV-205]` `host-go/capability/capability.go`, `host-go/capability/capability_test.go` | mid-point full check (`tests/go`, all 16 `host-go` pkgs `-race` + `go vet`) PASS | round-25
- `[EV-204]` `host-go/framing/framing.go`, `host-go/framing/framing_test.go` | `go test -race -bench=BenchmarkNdjsonDecoder ./framing` (256 µs/op, 64 frames) + `go vet` PASS | round-24
- `[EV-203]` `host-go/adapter/adapter.go`, `host-go/adapter/adapter_test.go` | `go test -race -bench=BenchmarkStreamSSE ./adapter` (977 µs/op, 64 chunks) + `go vet` PASS | round-23
- `[EV-202]` `host-go/adapter/adapter.go`, `host-go/adapter/adapter_test.go` | `go test -race ./adapter && go vet` PASS | round-22
- `[EV-201]` `host-go/adapter/adapter.go`, `host-go/adapter/adapter_test.go` | `go test -race ./adapter && go vet` PASS | round-21
- `[EV-200]` `host-go/adapter/adapter.go`, `host-go/adapter/adapter_test.go` | `go test -race ./adapter && go vet` PASS | round-20
- `[EV-199]` `host-go/snapshot/shadow_git.go`, `host-go/snapshot/shadow_git_test.go` | `go test -race ./snapshot && go vet` PASS | round-19
- `[EV-198]` `host-go/snapshot/shadow_git.go`, `host-go/snapshot/shadow_git_test.go` | `go test -race ./snapshot && go vet` PASS | round-18
- `[EV-197]` `host-go/snapshot/shadow_git.go`, `host-go/snapshot/shadow_git_test.go` | `go test -race -bench=BenchmarkShadowGitRestore40Files ./snapshot` (37.4 ms/40 files, 2 subprocesses) + `go vet` PASS | round-17
- `[EV-196]` `host-go/snapshot/shadow_git.go`, `host-go/snapshot/shadow_git_test.go` | `go test -race ./snapshot && go vet` PASS | round-16
- _(Historical archive: earlier `EV-000`–`EV-195` rounds completed, incl. rounds 1–15 of this 50-round run; see `git log` for full commit trail.)_

## Blocked & Proposals
- `RFC-101`: Full Web-IDE browser E2E automation harness (Web-IDE client retired per ADR 0005; out of scope).
- `RFC-102`: 100k-file shadow-git snapshot perf benchmark (§7.2 remaining).
- Known gap: §5.3 parallel tool-call batching remains sequential in `kernel/runtime.blood` (I9 safety holds; read-only concurrency and conflict-graph scheduling not implemented).
- Known gap: MCP concrete transports, subagents/skills/attachments, and declarative extension registry are still `[~]` in `docs/audit/remaining-deliverables.md`.
- Optional follow-up: migrate `tests/go` contract coverage into Dart DTO tests and validate `/openapi.json` in `clients/desktop/test/`; not required by ADR 0005/0007.
