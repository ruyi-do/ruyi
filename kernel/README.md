# Kernel (Blood)

Status: M1 in progress on macOS arm64. G1's local gate is satisfied by the macOS P0 probes; Linux probes remain a release-blocking CI item (ADR 0002).

Implemented:

- `policy.blood`: permission precedence engine (hard guards, ordered rules with last-match-wins, saved project rules that only upgrade ask to allow, hard policies that only deny, multi-resource aggregation) and codepoint-based `*`/`?` wildcard matching.
- `loop.blood`: pure AgentLoop state machine with phases Idle, Claim, Assemble, Think, Act, Settle, Compact, Recover, Finish; transitions T1–T21 incl. truncation continuation, reasoning-repair new series, compaction, cancellation, finalize; soft step allowance 24 reset on promotion and hard per-turn cap 64.
- `effects.blood`: closed EffectKind vocabulary (7 capability + 5 meta), token issuance only for capability effects, token checks (used, expired, kind, write escalation), single-use consume, approval gate (`allowed-once` only), and recovery disposition per error code.
- `canonical.blood`: `canonicalJson` parity with the TypeScript implementation (UTF-16 key sort, ES6 number formatting, string escaping, `json_escape`), `sha256_hex_text`, `canonical_digest_hex`; matches all shared vectors plus digests.
- `projection.blood`: surface op fold (`Append` / `Replace` with contiguous-range validation) and `request_hash_hex`; matches shared request-hash vectors.
- `ehabi.blood` + `main.blood`: NDJSON EHABI client (`ehabi.initialize`, `log.append`, typed `llm.call` skipping `$/stream` notifications, `fs.read`, `fs.write`, `fs.edit`, `shell.exec`, `clock.now`, `inbox.claim`), plus `ehabi-selftest`, `runtime`, and long-lived `serve` entry modes.
- `runtime.blood`: drives `AgentLoop` over EHABI for one turn: T1 turn/start, T3 user/message + step/start, T5 request/header snapshot + request/dispatch + requestHash, `effect/intent` → streaming `llm.call` → `effect/outcome` → assistant/message, ThinkToolCalls → Act, tool dispatch for `read` (`fs.read`), `write` (`fs.write`), `edit` (`fs.edit`), `shell` (`shell.exec`) with one-time capability tokens, `tool/result` + `effect/outcome`, Settle/ToolResultsOweRequest → next step, stop → ThinkTextOnly/SettleFinish/Finalize → turn/end; error/cancel → assistant/attempt + RecoverAbort → turn/end(error). The runtime calls `clock.now` once to mint token timestamps + 60s TTL and resolves relative paths against the workspace root from `initialize`.

Tests (`pnpm kernel:test`, Blood 0.0.25): 26 passing — policy 3, loop 13, effects 4, canonical 3, projection 3.

Integration evidence (build with `pnpm kernel:build`):
- `pnpm kernel:ehabi-test`: Blood kernel process ↔ host `EhabiServer` ↔ SQLite EventStore (initialize + log.append seqs 0,1).
- `pnpm kernel:runtime-test`: 20-event success turn (2 `llm.call` with 16 `$/stream` notifications, 3 effects with paired intent/outcome, read tool result `hello from a.txt`, 2 distinct requestHashes, turn/end completed) and a cancel scenario (host `$/cancelRequest` aborts in-flight llm.call → finishReason aborted → kernel logs error outcome, assistant/attempt ABORTED, turn/end error).
- `pnpm kernel:http-test`: HTTP API (`POST /sessions`) spawns a Blood kernel child via `SessionManager`; prompt admission wakes `inbox.claim`; kernel logs `turn/start` + `user/message(inputId)` (append promotes the inbox row), streams SSE events to `turn/end`, then serves a second queued prompt as turn 2; `http.close()` terminates the kernel (`SIGTERM`).
- `pnpm kernel:tools-test`: 40-event turn exercising `write`, `edit`, `shell` (in-workspace append + sandbox-escape attempt), `read`, and a path-escape `write` rejected with `PATH_DENIED`; 8 effects journaled (`LLMCall, FsWrite, FsWrite, ShellExec, ShellExec, FsRead, FsWrite(error), LLMCall`), unique capability tokens bound to concrete resources, final file `HELLO tools\nshell-appended`, no outside files created.

Planned (§3, §10):

- Kernel runtime: full request assembly from the persisted log/projection (reload on restart), T8/T16 truncation continuation, tool loop budgets/anti-loop runtime wiring, approval interaction for ask decisions
- Three-mode handler binding tests (real mock / dry-run / replay) through the runtime
