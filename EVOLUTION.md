# EVOLUTION.md

## Baseline
- Tech stack: Go 1.26 `host-go/` (sole host, 14 pkgs, pure-Go SQLite `modernc.org/sqlite`, host-owned policy revision), Blood 0.0.25 `kernel/` (41 tests), Flutter 3.50 / Dart 3.14 `clients/desktop/` (sole first-party client), Go `tests/go` contract/guard/eval/goals/probe tools, language-neutral `protocol/*.json`; retired `host/`, non-desktop clients (`clients/tui`, `clients/cli`, `clients/web-ide`), TypeScript/Node/pnpm toolchain and cross-language canonical JSON contract must stay absent.
- Protected uncommitted files at cold start: none (the earlier guide CSS/JS/HTML work is committed; do not revert unrelated desktop-track changes).
- Local toolchain: Go `/Users/laijihua/sdk/go1.27.5/bin/go`, Blood `~/.blood/bin/blood`; desktop checks use Flutter `~/fvm/default/bin/flutter` (3.50.3). No Node/pnpm required.
- Check chain (fast -> slow):
  1. `cd tests/go && go test -count=1 ./...` (contract/invariant/architecture/principle)
  2. targeted `cd host-go && go test ./<pkg>` or `cd clients/desktop && flutter analyze && flutter test`
  3. `cd host-go && go test -race ./... && go vet ./...`; `cd clients/desktop && flutter analyze && flutter test`
  4. `BLOOD_BIN=/Users/laijihua/.blood/bin/blood make kernel-test` / `make kernel-integration`
  5. `make eval`; `make goals`; `bash probe/run-p0.sh` (Go probe tool + Blood)
- Health: 0 build errors; Go `tests/go` passing; `host-go` 14 pkgs (`-race` + `go vet`) passing; Blood 41/41 passing; Flutter desktop `flutter analyze` clean + 29/29 tests passing.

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

## Open
- `[EV-146]` `[L2]` `host-go/lsp/framing.go` | `FrameDecoder.Push` slices `d.buf` without reclaiming drained buffer; missing error-path tests | Reclaim buffer + add tests for header too large, invalid length, invalid JSON | 中

## Done
- `[EV-169]` `README.md`, `README.zh-CN.md`, `host-go/README.md`, `tests/README.md` | `tests/go` PASS | round-29
- `[EV-168]` `clients/desktop/test/daemon_manager_test.dart` | `flutter test test/daemon_manager_test.dart` PASS | round-28
- `[EV-167]` `host-go/adapter/adapter_test.go` | `go test -race -cover ./adapter` + `go vet` PASS | round-27
- `[EV-166]` `host-go/workspace/workspace_test.go` | `go test -race -cover ./workspace` + `go vet` PASS | round-26
- `[EV-165]` `host-go/provider/registry_test.go` | `go test -race -cover ./provider` + `go vet` PASS | round-25
- `[EV-164]` `host-go/httpapi/server.go` | `go test -race ./httpapi` + `go vet` PASS | round-24
- `[EV-163]` `README.md`, `README.zh-CN.md`, `host-go/README.md` | `tests/go` PASS | round-23
- `[EV-162]` `host-go/ehabi/llm.go` | `go test -race ./ehabi` + `go vet` PASS | round-22
- `[EV-161]` `host-go/ehabi/sessions.go` | `go test -race ./ehabi` + `go vet` PASS | round-21
- `[EV-160]` `README.md`, `README.zh-CN.md`, `host-go/README.md` | `tests/go` PASS | round-20
- `[EV-159]` `tests/README.md` | `tests/go` PASS | round-19
- `[EV-158]` `docs/README.md` | `tests/go` PASS | round-18
- `[EV-157]` `host-go/snapshot/{shadow_git.go,shadow_git_test.go}` | `go test -race -cover ./snapshot` + `go vet` PASS | round-17
- `[EV-156]` `host-go/ehabi/brokers.go` | `go test -race ./ehabi` + `go vet` PASS | round-16
- `[EV-155]` `host-go/jobs/{jobs.go,jobs_test.go}` | `go test -race -cover ./jobs` + `go vet` PASS | round-15
- `[EV-154]` `host-go/ehabi/lsp.go` | `go test -race ./ehabi` + `go vet` PASS | round-14
- `[EV-153]` `host-go/ehabi/{compact.go,compact_test.go}` | `go test -race ./ehabi` + `go vet` PASS | round-13
- `[EV-152]` `host-go/httpapi/otel_test.go` | `go test -race -cover ./httpapi` + `go vet` PASS | round-12
- `[EV-151]` `host-go/executil/exec_test.go` | `go test -race -cover ./executil` + `go vet` PASS | round-11
- `[EV-150]` `host-go/capability/capability_test.go` | `go test -race -cover ./capability` + `go vet` PASS | round-10
- `[EV-149]` `host-go/cmd/ruyi-host/main.go` | `go test -race ./cmd/ruyi-host` + `go vet` PASS | round-9
- `[EV-148]` `host-go/README.md` | `tests/go` PASS | round-8
- `[EV-147]` `kernel/README.md` | `tests/go` PASS | round-7
- `[EV-145]` `host-go/eventstore/store_test.go` | `go test -race -cover ./eventstore` + `go vet` PASS | round-6
- `[EV-146]` `host-go/lsp/{framing.go,framing_test.go}` | `go test -race -cover ./lsp` + `go vet` PASS | round-5
- `[EV-144]` `host-go/framing/{framing.go,framing_test.go}` | `go test -race -cover ./framing` + `go vet` PASS | round-4
- `[EV-143]` `host-go/lsp/{client.go,client_test.go}` | `go test -race -cover ./lsp` + `go vet` PASS | round-3
- `[EV-142]` `host-go/blob/{blob.go,blob_test.go}` | `go test -race -cover ./blob` + `go vet` PASS | round-2
- `[EV-141]` `docs/audit/remaining-deliverables.md`, `docs/desktop-roadmap.md` | `tests/go` PASS | round-1
- `[EV-140]` single-writer identities (ADR 0007) | removed `host-go/canonical` + canonical vectors; host `policyDigest` = `pol.v2:<session>:<seq>` revision; kernel `requestHash` = `req.v2|` deterministic bytes; `headerId` reuse; Go 4 contract + host-go 74 + Blood 41 PASS | ADR 0007
- `[EV-139]` TypeScript contract/test layer retired (ADR 0006) | removed TS/Node/pnpm files, probe/node, .mjs scripts; added Go `tests/go` (spec/invariants/architecture/principles/eval/goals/probe-tool), `Makefile`, `VERSION`; CI/release Node-free; eval 24/24; P0 8/8 | ADR 0006
- `[EV-138]` desktop-only consolidation | removed `clients/tui`, `clients/cli`, `clients/web-ide`, `scripts/package-release.sh`; desktop release/CI/docs/guards updated; 21 protocol + 15 invariants/architecture + host-go 74 + Blood 43 PASS | ADR 0005
- `[EV-137]` `host-go/{eventstore/store.go,ehabi/server.go}`, `kernel/{projection,ehabi,runtime}.blood`, `protocol/{events.ts,methods.json}` | multi-turn log projection + `log.read` + control handling + header series reuse; host-go 74 + Blood 43 + invariants 14 PASS | d0e5171 / 856c447
- `[EV-136]` `clients/web-ide/index.html` | headless browser contract test PASS (stage snapshotId / commit / cancel) | round-5-of-5
- `[EV-135]` `host-go/ehabi/{recovery.go,phase1_test.go}` | ehabi race tests PASS | round-4-of-5
- `[EV-134]` `host-go/httpapi/{otel.go,server.go,server_test.go}` | httpapi race tests PASS | round-3-of-5
- `[EV-133]` `host-go/ehabi/{server.go,server_test.go}` | ehabi race tests PASS | round-2-of-5
- `[EV-132]` `host-go/ehabi/{tools.go,phase1_test.go}` | fs.read race tests PASS | round-1-of-5
- `[EV-131]` `host-go/eventstore/store.go`, `store_test.go`, `ehabi/live_kernel_test.go` | eventstore+ehabi race tests incl. live kernel single-turn PASS | round-30
- `[EV-129]` `docs/audit/remaining-deliverables.md`, `docs/user-guide.md` | docs-only refresh | round-29
- `[EV-130]` `host-go/ehabi/{policy,server}.go`, `httpapi/server.go`, `clients/tui/{client,model}.go`, `kernel/{ehabi,runtime}.blood` | host+tui race tests + 40 blood + integration PASS | round-28
- `[EV-128]` `clients/tui/cli.go`, `cli_test.go` | tui tests PASS (18) | round-27
- `[EV-127]` `host-go/httpapi/server.go`, `ehabi/sessions.go`, `server_test.go` | httpapi+ehabi race tests PASS | round-26
- `[EV-126]` `clients/web-ide/client.ts`, `client.test.ts`, `package.json` | typecheck + 21 protocol + 2 web-ide tests PASS | round-25
- `[EV-125]` `host-go/ehabi/runner.go`, `runner_test.go` | ehabi race tests PASS | round-24
- `[EV-123/124]` `host-go/httpapi/server.go`, `snapshot/shadow_git.go`, `eventstore/store.go`, `cmd/ruyi-host/main.go` + test | httpapi+snapshot+eventstore race tests PASS | round-23
- `[EV-122]` `host-go/ehabi/recovery.go`, `phase1_test.go` | ehabi race tests PASS | round-22
- `[EV-121]` `host-go/jobs/jobs.go`, `eventstore/store.go`, `ehabi/job_hooks.go`, `httpapi/server.go` + tests | host-go race tests PASS | round-21
- _(Historical archive: earlier `EV-000`–`EV-112` rounds completed; see `git log` for full commit trail.)_

## Blocked & Proposals
- `RFC-101`: Full Web-IDE browser E2E automation harness (Web-IDE client retired per ADR 0005; out of scope).
- `RFC-102`: 100k-file shadow-git snapshot perf benchmark (§7.2 remaining).
- Known gap: §5.3 parallel tool-call batching remains sequential in `kernel/runtime.blood` (I9 safety holds; read-only concurrency and conflict-graph scheduling not implemented).
- Known gap: MCP concrete transports, subagents/skills/attachments, and declarative extension registry are still `[~]` in `docs/audit/remaining-deliverables.md`.
- Optional follow-up: migrate `tests/go` contract coverage into Dart DTO tests and validate `/openapi.json` in `clients/desktop/test/`; not required by ADR 0005/0007.
