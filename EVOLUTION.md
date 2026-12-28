# EVOLUTION.md

## Baseline
- Tech stack: TypeScript (Node 24 type-stripping, pnpm 12), Blood 0.0.25 (`kernel/`), Go 1.27.5 (`clients/tui/`)
- Protected uncommitted files at cold start: none (working tree clean at `404711b`)
- Check chain (fast -> slow):
  1. `pnpm typecheck`
  2. Targeted `node --test <file>`
  3. `pnpm test && node --test tests/invariants/invariants.test.ts`
  4. `BLOOD_BIN=/Users/laijihua/.blood/bin/blood pnpm kernel:test` (when `kernel/` changes)
- Health: 0 typecheck errors, 21 protocol + 121 host + 7 invariant + 5 Go TUI + 29 Blood tests passing, 10/10 kernel integration suites passing.

## Invariants & Lessons
- `event` table is append-only; `blob_ref` tracks explicit blob refs (`resultRef`/`outputBlob`/`blob:<sha256>`) and must stay in sync across `forkSession` and `deleteSession`.
- Never attach Claude `Co-Authored-By` trailers (repo license is `MITNC-1.0`).
- Child stdio processes (`McpClient`, `SessionManager`) must always attach `stdin.on('error')` and drain `stderr` to prevent `EPIPE` crashes or pipe-buffer deadlocks.
- Compact control ranges must never mask `system/message` headers or emit empty `replace` ranges (§6.3).

## Open
- (L1–L4 queue empty after 7 rounds; remaining architectural items recorded under Proposals)

## Done
- `[EV-009]` `clients/cli/ruyi.ts`, `host/test/m6-integration.test.ts` | typecheck + m6-integration PASS(2/2) | (pending commit)
- `[EV-008]` `host/src/extensions/registry.ts`, `host/test/extensions.test.ts` | typecheck + extensions PASS(4/4) | `02deb07`
- `[EV-007]` `host/src/blob/blob-store.ts`, `host/src/context/spill.ts`, `host/test/lifecycle-blob-controls.test.ts` | typecheck + 121 host + 21 protocol + 7 invariants PASS | `2ed7a55`
- `[EV-006]` `host/src/obs/metrics.ts`, `host/test/obs.test.ts` | typecheck + obs PASS(4/4) | `6b1cd49`
- `[EV-005]` `host/src/extensions/patch.ts`, `host/test/extensions.test.ts` | typecheck + extensions PASS(4/4) | `dc4068d`
- `[EV-004]` `host/src/extensions/attachments.ts`, `host/test/extensions.test.ts` | typecheck + extensions PASS(4/4) | `d6cba59`
- `[EV-003]` `host/src/session/controls.ts`, `host/test/lifecycle-blob-controls.test.ts` | typecheck + lifecycle-blob-controls PASS(5/5) | `650ba66`
- `[EV-002]` `host/src/mcp/client.ts`, `host/test/mcp.test.ts` | typecheck + 118 host + 21 protocol + 7 invariants PASS | `4119e62`
- `[EV-001]` `host/src/session/event-store.ts`, `host/test/p1-wiring.test.ts` | typecheck + 117 host + 21 protocol + 7 invariants PASS | `6798f7c`

## Blocked & Proposals
- `RFC-001`: Split `host/src/ehabi/server.ts` (1.8k LOC), `kernel/runtime.blood` (1.3k LOC), and `host/src/session/event-store.ts` (1.2k LOC) into cohesive modules once feature churn settles.
- `RFC-002`: Expose MCP/Extension/`patch` tools through `kernel/runtime.blood` `tools_json` and dynamic tool registry.
