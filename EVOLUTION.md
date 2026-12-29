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

## Open
_(No open items from prior baseline; active 50-round roadmap in progress: EventStore, ShadowGit, Adapter, Framing, Capability, Workspace, Executil, Jobs, Provider, EHABI, HTTPAPI, Desktop, Kernel, Bench.)_

## Done
- `[EV-204]` `host-go/framing/framing.go`, `host-go/framing/framing_test.go` | `go test -race -bench=BenchmarkNdjsonDecoder ./framing` (256 µs/op, 64 frames) + `go vet` PASS | round-24
- `[EV-203]` `host-go/adapter/adapter.go`, `host-go/adapter/adapter_test.go` | `go test -race -bench=BenchmarkStreamSSE ./adapter` (977 µs/op, 64 chunks) + `go vet` PASS | round-23
- `[EV-202]` `host-go/adapter/adapter.go`, `host-go/adapter/adapter_test.go` | `go test -race ./adapter && go vet` PASS | round-22
- `[EV-201]` `host-go/adapter/adapter.go`, `host-go/adapter/adapter_test.go` | `go test -race ./adapter && go vet` PASS | round-21
- `[EV-200]` `host-go/adapter/adapter.go`, `host-go/adapter/adapter_test.go` | `go test -race ./adapter && go vet` PASS | round-20
- `[EV-199]` `host-go/snapshot/shadow_git.go`, `host-go/snapshot/shadow_git_test.go` | `go test -race ./snapshot && go vet` PASS | round-19
- `[EV-198]` `host-go/snapshot/shadow_git.go`, `host-go/snapshot/shadow_git_test.go` | `go test -race ./snapshot && go vet` PASS | round-18
- `[EV-197]` `host-go/snapshot/shadow_git.go`, `host-go/snapshot/shadow_git_test.go` | `go test -race -bench=BenchmarkShadowGitRestore40Files ./snapshot` (37.4 ms/40 files, 2 subprocesses) + `go vet` PASS | round-17
- `[EV-196]` `host-go/snapshot/shadow_git.go`, `host-go/snapshot/shadow_git_test.go` | `go test -race ./snapshot && go vet` PASS | round-16
- `[EV-195]` `host-go/eventstore/store.go`, `host-go/eventstore/store_test.go` | `go test -race -bench=BenchmarkEventStoreAppend ./eventstore && go vet` PASS | round-15
- `[EV-194]` `host-go/eventstore/store.go`, `host-go/eventstore/store_test.go` | `go test -race ./eventstore && go vet` PASS | round-14
- `[EV-193]` `host-go/eventstore/store.go`, `host-go/eventstore/store_test.go` | `go test -race ./eventstore && go vet` PASS | round-13
- `[EV-192]` `host-go/eventstore/store.go`, `host-go/eventstore/store_test.go` | `go test -race ./eventstore && go vet` PASS | round-12
- `[EV-191]` `host-go/eventstore/store.go`, `host-go/eventstore/store_test.go` | `go test -race ./eventstore && go vet` + `TestArchitectureGuards` PASS | round-11
- `[EV-190]` `host-go/lsp/framing.go`, `host-go/lsp/framing_test.go` (also closes `EV-146`) | `go test -race -bench=BenchmarkFrameDecoder ./lsp && go vet` PASS | round-10
- `[EV-189]` `host-go/lsp/client_test.go` | `go test -race ./lsp && go vet` PASS | round-9
- `[EV-188]` `host-go/lsp/client_test.go` | `go test -race ./lsp && go vet` PASS | round-8
- `[EV-187]` `host-go/lsp/client.go`, `host-go/lsp/client_test.go` | `go test -race ./lsp && go vet` + `TestArchitectureGuards` PASS | round-7
- `[EV-186]` `host-go/mcpclient/manager_test.go` | `go test -race ./mcpclient && go vet` PASS | round-6
- `[EV-185]` `host-go/mcpclient/manager.go`, `host-go/mcpclient/manager_test.go` | `go test -race ./mcpclient && go vet` PASS | round-5
- `[EV-184]` `host-go/mcpclient/client.go`, `host-go/mcpclient/client_test.go` | `go test -race -bench=BenchmarkSSEDataFrames ./mcpclient` (15.4 µs/op, 8 allocs/op) + `go vet` PASS | round-4
- `[EV-183]` `host-go/mcpclient/client.go`, `host-go/mcpclient/client_test.go` | `go test -race ./mcpclient && go vet` PASS | round-3
- `[EV-182]` `host-go/mcpclient/client.go`, `host-go/mcpclient/client_test.go` | `go test -race ./mcpclient && go vet` + `TestArchitectureGuards` PASS | round-2
- `[EV-181]` `host-go/mcpclient/client.go`, `host-go/mcpclient/client_test.go` | `go test -race ./mcpclient && go vet` PASS | round-1 (50-round run)
- `[EV-180]` `EVOLUTION.md` | full stack check (`tests/go`, `host-go -race` + `go vet`, Blood 41/41, Flutter analyze + 30/30) PASS | round-40
- `[EV-179]` `README.md`, `README.zh-CN.md`, `host-go/README.md`, `tests/README.md` | `tests/go` PASS | round-39
- `[EV-178]` `host-go/httpapi/server_routes_test.go` | `go test -race -cover ./httpapi` + `go vet` PASS | round-38
- `[EV-177]` `host-go/httpapi/server_routes_test.go` | `go test -race -cover ./httpapi` + `go vet` PASS | round-37
- `[EV-176]` `host-go/ehabi/recovery_test.go` | `go test -race ./ehabi -run TestReconcileEffectMatrix` + `go vet` PASS | round-36
- `[EV-175]` `host-go/ehabi/job_hooks_test.go` | `go test -race ./ehabi -run TestAttachJobHooksPersistsLifecycleAndBlobs` + `go vet` PASS | round-35
- `[EV-174]` `host-go/ehabi/server_cancel_test.go` | `go test -race ./ehabi -run TestServerAndSessionManagerCancelAndStreams` + `go vet` PASS | round-34
- `[EV-173]` `host-go/ehabi/modes_test.go` | `go test -race ./ehabi -run TestModesWildcardSimulationAndFixtureStore` + `go vet` PASS | round-33
- `[EV-172]` `host-go/ehabi/brokers_test.go` | `go test -race ./ehabi -run 'TestIsWithinRoot|TestValidateSavedRuleMatrix'` + `go vet` PASS | round-32
- `[EV-171]` `README.md`, `README.zh-CN.md` | `tests/go` PASS | round-31
- _(Historical archive: earlier `EV-000`–`EV-170` rounds completed, incl. rounds 1–30 of this session; see `git log` for full commit trail.)_

## Blocked & Proposals
- `RFC-101`: Full Web-IDE browser E2E automation harness (Web-IDE client retired per ADR 0005; out of scope).
- `RFC-102`: 100k-file shadow-git snapshot perf benchmark (§7.2 remaining).
- Known gap: §5.3 parallel tool-call batching remains sequential in `kernel/runtime.blood` (I9 safety holds; read-only concurrency and conflict-graph scheduling not implemented).
- Known gap: MCP concrete transports, subagents/skills/attachments, and declarative extension registry are still `[~]` in `docs/audit/remaining-deliverables.md`.
- Optional follow-up: migrate `tests/go` contract coverage into Dart DTO tests and validate `/openapi.json` in `clients/desktop/test/`; not required by ADR 0005/0007.
