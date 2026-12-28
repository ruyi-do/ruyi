# EVOLUTION.md

## Baseline
- Tech stack: Go 1.24 `clients/tui/` (unified CLI+TUI), Go 1.26 `host-go/` (sole host, pure-Go SQLite `modernc.org/sqlite`), Blood 0.0.25 `kernel/`, TypeScript/Node 24 `protocol/` + `clients/web-ide/`, static guide `docs/`; retired TS `host/` must stay absent.
- Protected uncommitted files at cold start: none (working tree clean at `be4a230`).
- Local toolchain: Go `/Users/laijihua/sdk/go1.27.5/bin/go`, Blood `~/.blood/bin/blood`, pnpm 12.16.1 / Node 26.
- Check chain (fast -> slow):
  1. `pnpm typecheck`
  2. targeted `cd host-go && go test ./<pkg>` or `cd clients/tui && go test ./...`
  3. `pnpm test && node --test tests/invariants/invariants.test.ts tests/invariants/architecture.test.ts`
  4. `cd host-go && go test -race ./... && go vet ./...`; `cd clients/tui && go test ./... && go vet ./...`
  5. `BLOOD_BIN=/Users/laijihua/.blood/bin/blood pnpm kernel:test`
- Health: 0 typecheck errors; 21 protocol + 14 invariants/architecture + 64 host-go + 18 tui (`-race`, 14 pkgs) + 15 Go CLI/TUI + 40 Blood tests passing; `go vet` clean.

## Invariants & Lessons
- `event` table is append-only (UPDATE/DELETE triggers); never append events for nonexistent sessions; `blob_ref` tracks explicit refs and must stay consistent on delete/fork.
- DryRun/Replay must have zero OS/network side effects; every mutating EHABI handler checks replay fixtures and records outcomes; missing replay fixture returns `REPLAY_MISMATCH`.
- Capability tokens are single-use and bound to session/effectKind/op/resource/preset/policyDigest; never trust optional tokens on capability effects; `plan` forbids writes.
- Path confinement denies traversal/symlink escapes/sensitive dirs (.git/.ssh/.aws/.gnupg/.kube) for reads, writes, patches, and snapshot restores; edits must preserve file modes.
- Approval/question brokers are fail-closed: savedRule must equal suggested pattern and pass width guards; audit pair atomic; resolve each pending entry at most once.
- Background jobs: 4/session hard cap, 16 MiB retained output cap, block-free stdin writes, kill escalation TERM->KILL, and lifecycle events must survive host restart reconciliation.
- `policyDigest` must match protocol RFC 8785 canonical JSON (alphabetical keys, no HTML escaping); policy fold parity with `protocol/src/policy.ts`.
- Never attach Claude `Co-Authored-By` trailers (repo license `MITNC-1.0`); do not add new third-party dependencies.

## Open

## Done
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
- `[EV-120]` `host-go/jobs/jobs.go`, `eventstore/store.go`, `ehabi/job_hooks.go`, wires/tests | host-go race tests PASS | round-20
- `[EV-119]` `host-go/eventstore/store.go`, `store_test.go` | host-go race tests PASS | round-19
- `[EV-118]` `clients/tui/{model,client,main}.go`, `model_test.go` | tui tests PASS | round-18
- `[EV-117]` `clients/tui/cli.go`, `cli_test.go` | tui tests PASS | round-17
- `[EV-116]` `host-go/workspace/workspace.go`, `workspace_test.go` | workspace race tests PASS | round-16
- `[EV-115]` `host-go/ehabi/tools.go`, `server_test.go` | ehabi race tests PASS | round-15
- `[EV-114]` `host-go/httpapi/server.go`, `server_test.go` | httpapi race tests PASS | round-14
- `[EV-113]` `host-go/httpapi/server.go`, `clients/tui/{client,model_test}.go` | httpapi race + tui tests PASS | round-13
- `[EV-112]` `host-go/httpapi/server.go`, `eventstore/store.go`, tests | httpapi+store race tests PASS | round-12
- `[EV-111]` `host-go/ehabi/server.go`, `server_test.go` | ehabi race tests PASS | round-11
- `[EV-110]` `host-go/ehabi/brokers.go`, `server_test.go` | ehabi race tests PASS | round-10
- `[EV-109]` `host-go/httpapi/server.go`, `server_test.go` | httpapi race tests PASS | round-9
- `[EV-108]` `host-go/httpapi/server.go`, `server_test.go` | httpapi race tests PASS | round-8
- `[EV-107]` `host-go/eventstore/store.go`, `store_test.go` | host-go race tests PASS | round-7
- `[EV-106]` `host-go/capability/capability.go`, `capability_test.go` | capability race tests PASS | round-6
- `[EV-105]` `host-go/jobs/jobs.go`, `jobs_test.go` | jobs race tests PASS | round-5
- `[EV-104]` `host-go/jobs/jobs.go`, `jobs_test.go` | jobs race tests PASS | round-4
- `[EV-103]` `host-go/snapshot/shadow_git.go`, `shadow_git_test.go` | snapshot race tests PASS | round-3
- `[EV-102]` `host-go/ehabi/{tools,mcp,lsp}.go`, `phase1_test.go` | ehabi race tests PASS | round-2
- `[EV-101]` `host-go/ehabi/{tools,patch}.go`, `phase1_test.go` | ehabi race tests PASS | round-1
- `[EV-000]` baseline audit | typecheck + 21 protocol + 14 invariants + 38 host-go + 15 tui + 40 blood PASS | `be4a230`

## Blocked & Proposals
- `RFC-103`: Manual `/compact`/`revert` control inputs are admitted as `kind=control` and the Blood kernel does not yet apply forced compaction or skip control turns; host-side `mode.set` policy updates work independently. Follow-up: interpret `kind=control` in `kernel/runtime.blood` and promote/acknowledge control inputs without running a model turn.
- `RFC-101`: Full Web-IDE browser E2E automation harness (needs headless browser in CI; out of current Go/Node stdlib scope).
- `RFC-102`: 100k-file shadow-git snapshot perf benchmark (§7.2 remaining).
