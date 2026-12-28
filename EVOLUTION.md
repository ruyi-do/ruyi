# EVOLUTION.md

## Baseline
- Tech stack: TypeScript (Node 24 type-stripping, pnpm 12), Blood 0.0.25 (`kernel/`), Go 1.27.5 (`clients/tui/`)
- Protected uncommitted files at cold start: none (working tree clean at `404711b`)
- Check chain (fast -> slow):
  1. `pnpm typecheck`
  2. Targeted `node --test <file>`
  3. `pnpm test && node --test tests/invariants/invariants.test.ts`
  4. `BLOOD_BIN=/Users/laijihua/.blood/bin/blood pnpm kernel:test` (when `kernel/` changes)
- Health: 0 typecheck errors, 21 protocol + 117 host + 7 invariant + 5 Go TUI + 29 Blood tests passing, 10/10 kernel integration suites passing.

## Invariants & Lessons
- `event` table is append-only; `blob_ref` tracks explicit blob refs (`resultRef`/`outputBlob`/`blob:<sha256>`) and must stay in sync across `forkSession` and `deleteSession`.
- Never attach Claude `Co-Authored-By` trailers (repo license is `MITNC-1.0`).
- Child stdio processes (`McpClient`, `SessionManager`) must always attach `stdin.on('error')` and drain `stderr` to prevent `EPIPE` crashes or pipe-buffer deadlocks.
- Compact control ranges must never mask `system/message` headers or emit empty `replace` ranges (§6.3).

## Open
- `[EV-002] [L2]` `host/src/mcp/client.ts` (`StdioMcpConnection`) | Missing `child.stdin.on('error')` and `child.stderr` drain; `EPIPE` crashes host, noisy stderr deadlocks pipe | Add failing test -> attach `stdin` error handler & drain `stderr` -> green | 高
- `[EV-003] [L2]` `host/src/session/controls.ts` (`compact`) | Explicit `startSeq`/`endSeq` can mask `system/message` or emit empty `compaction/summary` replace range | Reject empty range or `system/message` overlap with HTTP 400/409 | 中

## Done
- `[EV-001]` `host/src/session/event-store.ts`, `host/test/p1-wiring.test.ts` | typecheck + 117 host + 21 protocol + 7 invariants PASS | (pending commit)

## Blocked & Proposals
- `RFC-001`: Split `host/src/ehabi/server.ts` (1.8k LOC), `kernel/runtime.blood` (1.3k LOC), and `host/src/session/event-store.ts` (1.2k LOC) into cohesive modules once feature churn settles.
- `RFC-002`: Expose MCP/Extension/`patch` tools through `kernel/runtime.blood` `tools_json` and dynamic tool registry.
