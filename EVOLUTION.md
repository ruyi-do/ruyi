# EVOLUTION.md

## Baseline
- Tech stack: TypeScript (Node 24 type-stripping, pnpm 12), Blood 0.0.25 (`kernel/`), Go 1.27.5 (`clients/tui/`)
- Protected uncommitted files at cold start: none (working tree clean at `404711b`)
- Check chain (fast -> slow):
  1. `pnpm typecheck`
  2. Targeted `node --test <file>`
  3. `pnpm test && node --test tests/invariants/invariants.test.ts`
  4. `BLOOD_BIN=/Users/laijihua/.blood/bin/blood pnpm kernel:test` (when `kernel/` changes)
- Health: 0 typecheck errors, 21 protocol + 137 host + 7 invariant + 6 Go TUI + 29 Blood tests passing, 10/10 kernel integration suites (incl. 8/8 T8/T16/steer/question/patch/MCP/LSP scenarios) passing, 24/24 eval oracles passing.

## Invariants & Lessons
- `event` table is append-only; `blob_ref` tracks explicit blob refs (`resultRef`/`outputBlob`/`blob:<sha256>`) and must stay in sync across `forkSession` and `deleteSession`.
- Never attach Claude `Co-Authored-By` trailers (repo license is `MITNC-1.0`).
- Child stdio processes (`McpClient`, `SessionManager`) must always attach `stdin.on('error')` and drain `stderr` to prevent `EPIPE` crashes or pipe-buffer deadlocks.
- Compact control ranges must never mask `system/message` headers or emit empty `replace` ranges (§6.3).
- Process-group kill targets must reject `pgid <= 1`, `process.pid`, and `process.ppid`; `JobManager.finalize` must never leave a job stuck `'running'` or emit a dangling `outputBlob` on blob/metadata errors.

## Open
- `[EV-019]` [L2] `host/src/snapshot/shadow-git.ts` | `restorePaths` misses dangling symlinks, runs `mkdirSync` before parent symlink confinement check, fails replacing dirs, and leaks temp files | deterministic unit tests in `snapshot.test.ts` | 高
- `[EV-020]` [L2] `host/src/jobs/job-manager.ts` | unbounded `jobSessions` Map leak + repeated `Buffer.concat` on `peekOutput` polling | deterministic unit tests in `jobs.test.ts` | 高
- `[EV-021]` [L2] `host/src/exec/tool-executor.ts` | `PTY_BRIDGE_SCRIPT` lacks write-all loop and catches neither `os.write(m,d)` nor `os.write(1,o)` `OSError`/`BrokenPipeError` | deterministic PTY test in `jobs.test.ts` | 高
- `[EV-022]` [L2] `host/src/extensions/patch.ts` | `parseUnifiedPatch` ignores hunk line counts (misreads `--- `/`+++ ` inside hunks, allows truncated/empty hunks) | deterministic unit tests in `extensions.test.ts` | 高

## Done
- `[EV-018]` `host/src/lsp/client.ts`, `host/test/lsp.test.ts` | typecheck + lsp PASS(4/4) | pending-commit
- `[EV-017]` `host/src/jobs/job-manager.ts`, `host/test/jobs.test.ts` | typecheck + full suite (21 protocol + 127 host + 7 invariants) PASS | `073154d`
- `[EV-016]` `host/src/ehabi/fixtures.ts`, `host/test/remaining-endpoints.test.ts` | typecheck + remaining-endpoints PASS | `b528bab`
- `[EV-015]` `host/src/jobs/job-manager.ts`, `host/test/jobs.test.ts` | typecheck + jobs PASS(5/5) | `2879611`
- `[EV-014]` `host/src/session/controls.ts`, `host/test/lifecycle-blob-controls.test.ts` | typecheck + lifecycle-blob-controls PASS(6/6) | `83a3bc8`
- `[EV-013]` `host/src/server/http-api.ts`, `host/test/remaining-endpoints.test.ts` | typecheck + remaining-endpoints PASS | `f590b7a`
- `[EV-012]` `host/src/snapshot/shadow-git.ts`, `host/test/remaining-endpoints.test.ts` | typecheck + remaining-endpoints PASS | `e7d5e81`
- `[EV-011]` `host/src/exec/capability.ts`, `host/test/review-fixes.test.ts` | typecheck + review-fixes PASS | `9dce05e`
- `[EV-010]` `clients/web-ide/client.ts`, `host/test/m6-integration.test.ts` | typecheck + m6-integration PASS | `788bfdb`
- `[EV-009]` `clients/cli/ruyi.ts`, `host/test/m6-integration.test.ts` | typecheck + m6-integration PASS | `aa055ed`
- `[EV-008]` `host/src/extensions/registry.ts`, `host/test/extensions.test.ts` | typecheck + extensions PASS | `02deb07`
- `[EV-007]` `host/src/blob/blob-store.ts`, `host/src/context/spill.ts`, `host/test/lifecycle-blob-controls.test.ts` | typecheck + 121 host + 21 protocol + 7 invariants PASS | `2ed7a55`
- `[EV-006]` `host/src/obs/metrics.ts`, `host/test/obs.test.ts` | typecheck + obs PASS(4/4) | `6b1cd49`
- `[EV-005]` `host/src/extensions/patch.ts`, `host/test/extensions.test.ts` | typecheck + extensions PASS(4/4) | `dc4068d`
- `[EV-004]` `host/src/extensions/attachments.ts`, `host/test/extensions.test.ts` | typecheck + extensions PASS(4/4) | `d6cba59`
- `[EV-003]` `host/src/session/controls.ts`, `host/test/lifecycle-blob-controls.test.ts` | typecheck + lifecycle-blob-controls PASS(5/5) | `650ba66`
- `[EV-002]` `host/src/mcp/client.ts`, `host/test/mcp.test.ts` | typecheck + 118 host + 21 protocol + 7 invariants PASS | `4119e62`
- `[EV-001]` `host/src/session/event-store.ts`, `host/test/p1-wiring.test.ts` | typecheck + 117 host + 21 protocol + 7 invariants PASS | `6798f7c`

## Blocked & Proposals
- `RFC-001` (in progress): Extracted `host/src/ehabi/saved-rules.ts` (92 LOC), `host/src/session/schema.ts` (222 LOC), and `host/src/server/http-helpers.ts` (97 LOC) with full re-export compatibility. Remaining splits: `host/src/ehabi/server.ts` (2,060 LOC), `kernel/runtime.blood` (~1.6k LOC), `host/src/session/event-store.ts` (1,032 LOC), `host/src/server/http-api.ts` (1,030 LOC).
- ~~`RFC-002`~~ (Done): `question`, capability-gated `patch`, dynamic `MCP` (`mcp.list`/`mcp.call` + default `ask` approval gate), and read-only `LSP` (`lsp.query`) are wired into `kernel/runtime.blood` and verified end-to-end.
