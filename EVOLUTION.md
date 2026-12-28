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
- Health: 0 typecheck errors; 21 protocol + 14 invariants/architecture + 39 host-go (`-race`, 14 pkgs) + 15 Go CLI/TUI + 40 Blood tests passing; `go vet` clean.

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
- `[EV-102] [L2]` `host-go/ehabi/{tools,mcp,lsp}.go` | `fs.read`/`mcp.call`/`lsp.query` touch OS/network in DryRun/Replay | Replay strictly fixture-backed; DryRun simulates external effects; tests | 高
- `[EV-103] [L2]` `host-go/snapshot/shadow_git.go` | `RestorePaths` delete branch skips ancestor symlink confinement | resolve ancestor before delete; symlink escape test | 高
- `[EV-104] [L2]` `host-go/jobs/jobs.go` | `WriteInput` holds job mutex during blocking pipe write (deadlock with Kill/Peek) | release lock before write; bounded concurrent test | 高
- `[EV-105] [L2]` `host-go/jobs/jobs.go` | `Kill` only sends SIGTERM (can survive) and drops output immediately; List order nondeterministic | TERM->KILL grace escalation, keep summary/output, deterministic List | 高
- `[EV-106] [L2]` `host-go/capability/capability.go` | consumed-token map grows unbounded for host lifetime | prune expired entries with expiry map; memory-bounded test | 中
- `[EV-107] [L2]` `host-go/eventstore/store.go` | `Append` allows orphan events for unknown sessions; `OpenSession` maps any SQL error to `SESSION_EXISTS` | existence check in tx; unique-violation detection; tests | 高
- `[EV-108] [L2]` `host-go/httpapi/server.go` | 6 handlers ignore JSON decode errors/trailing garbage | shared strict decode returning 400 `INVALID_BODY`; tests | 高
- `[EV-109] [L2]` `host-go/httpapi/server.go` | SSE drops events silently on backpressure and ignores `Last-Event-ID` | honor header cursor; close stream on overflow so clients resync; tests | 高
- `[EV-110] [L2]` `host-go/ehabi/brokers.go` | concurrent `RespondApproval`/`AnswerQuestion` can double-resolve and block on channel send; pending lists unordered | atomic claim before audit append; deterministic list order; race test | 高
- `[EV-111] [L2]` `host-go/ehabi/server.go` | initialize ignores protocolVersion mismatch and recovery/store errors; creates sessions as `real` | enforce version, propagate errors, use server mode; tests | 高
- `[EV-112] [L2]` `host-go/httpapi/server.go`, `clients/tui`, `clients/web-ide` | fork contract mismatch (`childSessionId` vs `sessionId`, response shape, mode reset to real) | align request/response + mode inheritance; Go/TS tests | 高
- `[EV-113] [L2]` `host-go/httpapi/server.go`, `clients/tui/client.go` | TUI `/compact` sends `action` not `control`; interrupt field mismatch; invalid mode.set silently ignored | align payloads, validate values; tests | 高
- `[EV-114] [L2]` `clients/tui/model.go`, `host-go/httpapi/server.go` | `/metrics` response shape mismatches TUI status bar (all zeros) | align metrics contract (turns/steps/tokens/cache/cost) + tests | 中
- `[EV-115] [L2]` `host-go/ehabi/tools.go` | shell.exec panics on empty roots; invalid workdir silently falls back to root; pipe errors ignored | explicit errors, pipe error checks; tests | 高
- `[EV-116] [L2]` `host-go/workspace/workspace.go`, `ehabi/tools.go`, `patch.go` | edit/write drop existing executable mode; restore tmp name fixed | preserve existing file mode in AtomicWrite; tests | 中
- `[EV-117] [L2]` `clients/tui/cli.go` | `export`/`metrics --format jsonl|otel` hit nonexistent `/export/jsonl` routes | use `/export?format=` and supported formats; CLI tests | 中
- `[EV-118] [L2]` `clients/tui/model.go`, `clients/tui/client.go`, `clients/tui/main.go` | TUI listens `compaction/applied` (never emitted); `/undo` omits snapshotId; `/fork`,`/compact` payload mismatches | fix event/commands + unit tests | 高
- `[EV-119] [L2]` `host-go/eventstore/store.go` | `CancelInput` mutates row without `input/cancelled` event/emit | append event + emit atomically; tests | 中
- `[EV-120] [L3]` `host-go/jobs`, `ehabi/tools.go`, `cmd/ruyi-host` | background jobs never write `job` table rows or `job/started|exited|killed` events | wire store callbacks + tests | 高
- `[EV-121] [L3]` `host-go/jobs`, `ehabi/tools.go` | job output never persisted to BlobStore; output API loses killed/restarted output | persist output blobs + persisted read fallback; tests | 高
- `[EV-122] [L2]` `host-go/ehabi/recovery.go` | recovery ignores running jobs (no job/exited host_restart, pgid cleanup, notice) | reconcile job table, append outcome+notice idempotently; tests | 高
- `[EV-123] [L2]` `host-go/httpapi/server.go`, `ehabi` | revert stage/commit only writes rows/events, never restores shadow-git files or redo snapshot | implement stage/commit restore + tests | 高
- `[EV-124] [L2]` `host-go/httpapi/server.go`, `clients/tui`, `clients/web-ide` | revert cancel no redo restore; clients send targetSeq without snapshotId | cancel redo restore + tolerate targetSeq-only stage | 高
- `[EV-125] [L2]` `host-go/ehabi/runner.go` | only 5 methods run concurrently; mcp.call/lsp.query block kernel loop; handler panics crash host | expand blocking set + recover per request; tests | 中
- `[EV-126] [L2]` `clients/web-ide/client.ts` | SDK calls missing `/history` and `/jobs/{id}` routes, wrong fork/job shapes, multiline SSE bug | align SDK with Go host + add TS tests | 高
- `[EV-127] [L2]` `host-go/httpapi/server.go` | job output accepts invalid offset/limit silently; `handleCreateSession` ignores StartSession errors | validate query params, surface kernel start failure; tests | 中
- `[EV-128] [L6]` `clients/tui/cli.go`, `client.go` | headless/CLI lacks approvals/questions/revert/snapshot commands (ask mode hangs) | add CLI commands matching existing routes + tests | 高
- `[EV-129] [L4]` `docs/audit/remaining-deliverables.md`, `docs/user-guide.md`, `docs/README.md` | stale retired TS host paths and commands | refresh to Go-only actual state | 中
- `[EV-130] [L6]` `host-go/ehabi`, `kernel` | `/model <provider/model>` route policy not honored end-to-end | decide route contract (host fold + kernel model selection) or return clear unsupported error; tests | 高

## Done
- `[EV-101]` `host-go/ehabi/{tools,patch}.go`, `phase1_test.go` | ehabi race tests PASS | round-1
- `[EV-000]` baseline audit | typecheck + 21 protocol + 14 invariants + 38 host-go + 15 tui + 40 blood PASS | `be4a230`

## Blocked & Proposals
- `RFC-101`: Full Web-IDE browser E2E automation harness (needs headless browser in CI; out of current Go/Node stdlib scope).
- `RFC-102`: 100k-file shadow-git snapshot perf benchmark (§7.2 remaining).
