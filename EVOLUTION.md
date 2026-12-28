# EVOLUTION.md

## Baseline
- Tech stack: Go 1.24 stdlib (`clients/tui/` unified CLI+TUI, `host-go/` non-SQLite host packages), Blood 0.0.25 (`kernel/`), TypeScript / Node 24 (`host/` SQLite + EHABI reference host, `protocol/`, `clients/web-ide/`)
- Protected uncommitted files at cold start: none (working tree clean at `404711b`)
- Check chain (fast -> slow):
  1. `pnpm typecheck`
  2. Targeted `node --test <file>`
  3. `pnpm test && node --test tests/invariants/invariants.test.ts`
  4. `BLOOD_BIN=/Users/laijihua/.blood/bin/blood pnpm kernel:test` (when `kernel/` changes)
- Health: 0 typecheck errors, 21 protocol + 152 host + 7 invariant + 15 Go CLI/TUI + 13 Go host packages (`-race`, incl. `modernc.org/sqlite` + `ehabi` live Blood kernel test) + 40 Blood tests passing, 10/10 kernel integration suites (incl. 8/8 T8/T16/steer/question/patch/MCP/LSP scenarios) passing, 24/24 eval oracles passing.

## Invariants & Lessons
- `event` table is append-only; `blob_ref` tracks explicit blob refs (`resultRef`/`outputBlob`/`blob:<sha256>`) and must stay in sync across `forkSession` and `deleteSession`.
- Never attach Claude `Co-Authored-By` trailers (repo license is `MITNC-1.0`).
- Child stdio processes (`McpClient`, `SessionManager`) must always attach `stdin.on('error')` and drain `stderr` to prevent `EPIPE` crashes or pipe-buffer deadlocks.
- Compact control ranges must never mask `system/message` headers or emit empty `replace` ranges (§6.3).
- Process-group kill targets must reject `pgid <= 1`, `process.pid`, and `process.ppid`; `JobManager.finalize` must never leave a job stuck `'running'` or emit a dangling `outputBlob` on blob/metadata errors.

## Open
- (L1–L4 queue empty after 22 rounds; remaining architectural items recorded under Proposals)

## Done
- `[EV-022]` `host/src/extensions/patch.ts`, `host/test/extensions.test.ts` | typecheck + 21 protocol + 140 host + 7 invariants PASS | round-22
- `[EV-021]` `host/src/exec/tool-executor.ts`, `host/test/jobs.test.ts` | typecheck + jobs PASS(11/11) | `c43df9c`
- `[EV-020]` `host/src/jobs/job-manager.ts`, `host/test/jobs.test.ts` | typecheck + jobs PASS(10/10) | `7200fcc`
- `[EV-019]` `host/src/snapshot/shadow-git.ts`, `host/test/snapshot.test.ts` | typecheck + snapshot PASS(5/5) | `f5cc1c3`
- `[EV-018]` `host/src/lsp/client.ts`, `host/test/lsp.test.ts` | typecheck + lsp PASS(4/4) | `0ba6a63`
- `[EV-017]` `host/src/jobs/job-manager.ts`, `host/test/jobs.test.ts` | typecheck + full suite (21 protocol + 127 host + 7 invariants) PASS | `073154d`
- `[EV-016]` `host/src/ehabi/fixtures.ts`, `host/test/remaining-endpoints.test.ts` | typecheck + remaining-endpoints PASS | `b528bab`
- `[EV-015]` `host/src/jobs/job-manager.ts`, `host/test/jobs.test.ts` | typecheck + jobs PASS(5/5) | `2879611`
- `[EV-014]` `host/src/session/controls.ts`, `host/test/lifecycle-blob-controls.test.ts` | typecheck + lifecycle-blob-controls PASS(6/6) | `83a3bc8`
- `[EV-013]` `host/src/server/http-api.ts`, `host/test/remaining-endpoints.test.ts` | typecheck + remaining-endpoints PASS | `f590b7a`
- _(Historical archive: 12 earlier rounds `EV-001`–`EV-012` completed and verified; see `git log` for full commit trail.)_

## Blocked & Proposals
- `RFC-001` (in progress): Extracted `host/src/ehabi/saved-rules.ts` (92 LOC), `host/src/session/schema.ts` (222 LOC), `host/src/server/http-helpers.ts` (97 LOC), and CLI modules `clients/cli/{auth,serve,help,update}.ts` (`ruyi.ts` reduced to 670 LOC) with full re-export compatibility. Remaining splits: `host/src/ehabi/server.ts` (2,060 LOC), `kernel/runtime.blood` (~1.7k LOC), `host/src/session/event-store.ts` (1,032 LOC), `host/src/server/http-api.ts` (1,052 LOC).
- ~~`RFC-002`~~ (Done): `question`, capability-gated `patch`, dynamic `MCP` (`mcp.list`/`mcp.call` + default `ask` approval gate), and read-only `LSP` (`lsp.query`) are wired into `kernel/runtime.blood` and verified end-to-end.
