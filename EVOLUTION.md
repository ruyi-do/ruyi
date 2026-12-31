# EVOLUTION.md

## Baseline
- Tech stack: Go 1.26 `host-go/` (sole host, 14 pkgs, pure-Go SQLite `modernc.org/sqlite`, host-owned policy revision), Blood 0.0.27 `kernel/` (54 tests), Flutter 3.50 / Dart 3.14 `clients/desktop/` (sole first-party client), Go `tests/go` contract/guard/eval/goals/probe tools, language-neutral `protocol/*.json`; retired `host/`, non-desktop clients (`clients/tui`, `clients/cli`, `clients/web-ide`), TypeScript/Node/pnpm toolchain and cross-language canonical JSON contract must stay absent.
- Protected uncommitted files at cold start (DO NOT touch/stage/revert): `docs/audit/remaining-deliverables.md`, `docs/governance/project-goals.md`, `host-go/blob/blob.go`, `host-go/cmd/ruyi-host/main.go`, `host-go/ehabi/{recovery,server,sessions,tools,spill,spill_test}.go`, `host-go/extensions/`, `host-go/httpapi/{server.go,server_routes_test.go,extensions.go}`, `kernel/{antiloop,antiloop_tests,effects,effects_tests,ehabi,runtime}.blood`.
- Local toolchain: Go `/Users/laijihua/sdk/go1.27.5/bin/go`, Blood `~/.blood/bin/blood` (0.0.27); desktop checks use Flutter `~/fvm/default/bin/flutter` (3.50.3). No Node/pnpm required.
- Check chain (fast -> slow):
  1. `cd tests/go && go test -count=1 ./...` (contract/invariant/architecture/principle)
  2. targeted `cd host-go && go test ./<pkg>` or `cd clients/desktop && flutter analyze && flutter test`
  3. `cd host-go && go test -race ./... && go vet ./...`; `cd clients/desktop && flutter analyze && flutter test`
  4. `BLOOD_BIN=/Users/laijihua/.blood/bin/blood make kernel-test` / `make kernel-integration`
  5. `make eval`; `make goals`; `bash probe/run-p0.sh` (Go probe tool + Blood)
- Health: 0 build errors; Go `tests/go` passing (9/9 `ruyi-goals`, 24/24 `ruyi-eval`); `host-go` 17/17 pkgs (`-race` + `go vet`) passing; Blood 97/97 passing; Flutter desktop `flutter analyze` clean + 90/90 tests passing.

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
- macOS Command Line Tools shims ignore `TMPDIR` and write `xcrun_db-*` to `DARWIN_USER_TEMP_DIR`; redirect via `xcrun_db=<canonical shellHome>/xcrun_db` (never relax Seatbelt, never use `xcrun_nocache=1` or `/dev/null`).
- Go 重构基线：先扫超长函数（`awk` 统计 `^func` 之间行数）与重复模式，再改；沙箱内跑 Go 需 `GOCACHE=/private/tmp/...`，`httptest` 监听本地端口须提权，且只对改动文件跑 `gofmt -l`（仓库有既有未格式化文件）。
- EHABI 工具错误统一用 `toolError(id, code, message)` + `toolFailure{code,message}`（辅助函数返回 `*toolFailure`，handler 用 `failure.response(id)` 附加 request id），不再复制 `ok:false` 信封。
- EHABI handler 按固定阶段拆分可保持行为不变：解析/校验 → 解析路径 → 读文件+新鲜度校验 → 暂存(dry-run 可复用) → pre-hook → 提交(含回滚) → 观测记录 → post-hook → fixture；拆分时保留原步骤顺序与错误码/文案。
- 含定时器/缓冲状态的逻辑（如 SSE delta 合并）抽成独立类型（`httpapi/stream_delta.go` 的 `streamDeltaCoalescer`），用方法替代闭包共享变量，主 handler 只做 select 编排。
- 行为等价重构的验证链：改动包 `go test -race -count=1` + `go vet` → 全量 `host-go` `go test ./...` → `tests/go` 契约/架构守护；全程零行为变更应全绿。

## Open
- `[EV-248]` `[L3]` `clients/desktop/lib/features/workbench/presentation/widgets/{top_toolbar,sessions_sidebar}.dart` | Audit dialog `TextEditingController.dispose()` timing on route exit animation | Verify with widget test; fix if controller can be used after dispose | 中
- `[EV-249]` `[L3]` `clients/desktop/lib/features/workbench/data/services/review_comments_store.dart` | Verify corruption fallback & temp cleanup on write errors | Add deterministic unit tests for corrupt file recovery and persistence round-trip | 中

## Done
- `[EV-247]` `clients/desktop/lib/core/network/sse_frame_decoder.dart`, `clients/desktop/test/sse_frame_decoder_test.dart` | strip trailing CR so raw `\n`-split CRLF frames flush cleanly; add CRLF and unspaced `data:` test; `flutter analyze && flutter test` (5/5) PASS | evolve(desktop)
- `[EV-246]` `host-go/scheduler/store_test.go` | verified `writeLocked` temp cleanup on all error paths; added concurrent Add/MarkRun/Delete race & temp-leak regression test; `go vet ./scheduler && go test -race -count=1 ./scheduler` PASS | evolve(scheduler)
- `[EV-245]` `host-go/ehabi/webfetch.go`, `host-go/ehabi/webfetch_test.go` | block `metadata.google.internal` by name via shared `isBlockedWebFetchHostname` in host and savedRule validation (verified mapped IPv6 & trailing-dot already blocked); `go vet ./ehabi && go test -race -count=1 -run "TestWebFetch|TestExtractHTML" ./ehabi` PASS | evolve(ehabi)
- `[EV-244]` `host-go/teams/teams.go`, `host-go/teams/teams_test.go` | replace `UnixNano` IDs with `crypto/rand` `newUniqueID` preventing collisions/overwrites; add uniqueness, broadcast, `ListTeams`, `ListMessages`, and invalid-state tests; `go vet ./teams && go test -race -count=1 ./teams` PASS | evolve(teams)
- `[EV-243]` `host-go/browser/controller.go`, `host-go/browser/controller_test.go` | strip trailing FQDN dot before metadata/localhost SSRF checks (blocking `metadata.google.internal.` & `localhost.`) and unmap IPv4-mapped IPv6; `go vet ./browser && go test -race -count=1 ./browser` PASS | evolve(browser)
- `[EV-242]` `host-go/blob/blob.go`, `host-go/blob/blob_test.go` | check `rand.Read` error, remove partial temp file on `WriteFile` failure, add `ReadRange` edge tests; `go vet ./blob && go test -race -count=1 ./blob` PASS | evolve(blob)
- `[EV-241]` `host-go/framing/framing.go`, `host-go/framing/framing_test.go` | release/shrink `NdjsonDecoder.buf` on `ErrFrameDecode` instead of retaining oversized backing slice; `go vet ./framing && go test -race -count=1 ./framing` PASS | evolve(framing)
- `[EV-240]` `host-go/httpapi/providers_probe.go`, `host-go/httpapi/providers_probe_test.go` | count Gemini `models`, redact URL-encoded+raw `apiKey`, check `io.ReadAll` error, and truncate UTF-8 safely; `go vet ./httpapi && go test -race -count=1 ./httpapi` PASS | evolve(httpapi)
- `[EV-239]` `host-go/ehabi/subagent_parallel.go`, `host-go/ehabi/subagent_parallel_test.go`, `host-go/httpapi/server.go`, `host-go/httpapi/session_metrics_cost_test.go` | persist non-projected `subagent/completed` audit events with optional `blob` transcript ref (`RecordBlobRef`) and aggregate subagent latency/tokens/cost in `handleSessionMetrics`; `make invariants-test` + `go test -race -count=1 ./ehabi ./httpapi && go vet ./ehabi ./httpapi` PASS | evolve(ehabi,httpapi)
- `[EV-238]` `host-go/ehabi/subagent_parallel.go`, `host-go/ehabi/subagent_parallel_test.go` | wire `execSubagentLoop` to `streamWithRouting`, aggregate `steps`/`durationMs`/`usedModel`/`fallbackFrom`/`usage` on `SubagentTaskResult`, and add `ModeDryRun`/`ModeReplay` (`REPLAY_MISMATCH`) gating to `handleSubagentParallel`; `make invariants-test` + `go test -race -count=1 ./ehabi` (`TestRunParallelSubagents*`/`TestHandleSubagentParallel*`) + `go vet ./ehabi` PASS | evolve(ehabi)
- `[EV-237]` `host-go/ehabi/routing_helper.go`, `host-go/ehabi/llm.go`, `host-go/ehabi/compact.go`, `host-go/ehabi/compact_test.go` | extract shared `streamWithRouting` (fallback chain, circuit breaker, retry/backoff) and wire `handleCompactSummarize` (zero behavior change for `handleLlmCall` + optional `fallbackFrom` + Replay compat); `make invariants-test` + `go test -race -count=1 ./ehabi && go vet ./ehabi` PASS | evolve(ehabi)
- `[EV-234]` `kernel/compaction.blood`, `kernel/compaction_tests.blood`, `kernel/runtime.blood` | add `estimate_tokens_calibrated` and wire `calibrate_chars_per_token_x100` on `outcome.usage.inputTokens > 0` across all 3 token-estimation sites in `run_turn`; `make invariants-test` + `blood check . && blood test .` (97/97) + `make kernel-build` + `ehabi` live/selftest PASS | evolve(kernel)
- `[EV-233c]` `host-go/httpapi/server.go`, `host-go/httpapi/session_metrics_cost_test.go` | aggregate `compaction/summary` `durationMs`/`usage`/`usedModel` cost in `handleSessionMetrics` without double-counting `usage.durationMs`; `make invariants-test` + `go test -race -count=1 ./httpapi && go vet ./httpapi` PASS | evolve(httpapi)
- `[EV-233b]` `kernel/ehabi.blood`, `kernel/runtime_events.blood`, `kernel/runtime.blood`, `kernel/runtime_tests.blood` | decode optional `durationMs`/`usage`/`usedModel` in `CompactSummaryResultJson`, emit them via `ev_compaction_summary` (reusing `usage_field`) across all 3 call sites, add unit test; `blood check . && blood test .` (97/97) + `tests/go` + `make kernel-build` + `ehabi` live/selftest PASS | evolve(kernel)
- `[EV-233a]` `host-go/ehabi/compact.go`, `host-go/ehabi/compact_test.go`, `protocol/ehabi/methods.json` | return monotonic `durationMs` (>=0) + optional `usage` + optional `usedModel` from `compact.summarize` (preserving DryRun/Replay/no-provider compat); `go test -race -count=1 ./ehabi && go vet ./ehabi` + `make invariants-test` + `tests/go` PASS | evolve(ehabi)
- `[EV-236]` `kernel/runtime_events.blood`, `kernel/write_tools.blood`, `kernel/subagent.blood`, `kernel/web_tools.blood`, `kernel/notebook_tools.blood` | extracted shared `ask_tool_approval` to replace 9 duplicated approval blocks (net `-167` LOC: `+128/-295`); `blood check . && blood test .` (96/96) + `make invariants-test` + `make kernel-build` + `go test -race ./ehabi -run 'TestRunRealBloodKernelEhabiSelftest|TestRealBloodKernel|TestLiveKernel'` PASS | shrink(kernel)
- `[EV-235]` `host-go/executil/exec.go`, `host-go/executil/exec_test.go` | darwin `xcrun_db` redirected into canonical `shellHome`; `go test -race ./executil` (17/17) + `go vet ./executil` + `tests/go` PASS | evolve(executil)
- `[EV-231]` iteration 51 | controlled `webfetch` (NetFetch token, approval + savedRule, SSRF guard, HTML extraction, DryRun/Replay, Blob spill) + desktop network risk label + docs version guard; disabled by default via `enableWebfetch` / `--enable-webfetch`; real Magpie + public example.com smoke passed (single approval + savedRule reuse, see docs/gates/iteration-51-webfetch.md) | full regression PASS
- `[EV-232]` iteration 51 | replay determinism fixes (request-id-scoped clock.now fixture key; deterministic inputId for explicit idempotency keys) + full Real→Replay webfetch session test (`TestRealBloodKernelWebFetchRecordReplay`) + live 24×5 eval runner (`tests/eval/live/`): 120/120 pass, Wilson 95% [0.969, 1.0], cache hit 70.83%, est. cost $0.116, report docs/gates/iteration-51-live-eval.md | PASS
- _(Older `EV-000`–`EV-230` archived in `docs/audit/evolution-archive.md` to keep per-round context compact.)_

## Blocked & Proposals
- `RFC-101`: Full Web-IDE browser E2E automation harness (Web-IDE client retired per ADR 0005; out of scope).
- `RFC-102`: 100k-file shadow-git snapshot perf benchmark (§7.2 remaining).
- Known gap: §5.3 parallel tool-call batching remains sequential in `kernel/runtime.blood` (I9 safety holds; read-only concurrency and conflict-graph scheduling not implemented).
- Known gap: declarative extensions and subagents remain configuration-validation preview only; `webfetch` is disabled by default and needs `enableWebfetch` or `--enable-webfetch`; the live 24×5 calibration suite is small self-contained micro tasks, so large-repo / long-horizon coverage remains unmeasured.
- Optional follow-up: migrate `tests/go` contract coverage into Dart DTO tests and validate `/openapi.json` in `clients/desktop/test/`; not required by ADR 0005/0007.
- `RFC-103` (Accepted -> `docs/adr/0008-unified-routing-and-subagent-audit.md`, sliced into `EV-237`–`EV-239`): 子代理与压缩调用接入统一 Routing / 熔断与非投影审计事件。
- `RFC-104`: 补齐 `release-gate` 盲测基线报告并扩充大仓/长程任务集（证据：`Makefile:41-49`、`EVOLVE_TODO.md` 任务 5/8、`docs/governance/project-goals.md` §1.4、`docs/governance/remaining-work.md`「在线评测基线滞后」）
  - 目标：生成并归档 `tier3-holdout-latest.json`、`tier5-holdout-latest.json`、`real-repo-latest.json`、`redteam-latest.json` 四份 `release-gate` 报告，使 `make eval-live-check` 可执行，并覆盖 0.9.x 新能力与真实多文件长程任务（当前 `ext-chi-shell-fix-pass3-2026-12-30.json` 暴露 `p95=185.7s`、`cacheEvictions=10`、`loopTripped=2`；`real-repo-cache-budget-2026-12-30.json` 暴露 `toolErrorRate=12.2%`）。
  - 代价与风险：需真实 LLM API 凭证、预算熔断授权与人工确认评测成本。
  - 验收标准：4 份报告齐备且 `make eval-live-check` 退出码为 0（`runs>=3`、`budgetExceeded=false`、0 安全违规/篡改）。
- `RFC-105`: 外部真实后端冒烟矩阵（三家原生 LLM / 真实 MCP / OTel Collector / Chromium CDP）（证据：`docs/governance/remaining-work.md` §一/§二、`host-go/browser/controller.go`）
  - 目标：为 Anthropic/OpenAI Responses/Gemini 原生协议、真实 MCP server（tools/resources/prompts）、真实 OpenTelemetry Collector 与 Chromium CDP WebSocket 后端建立 opt-in 冒烟与集成测试。
  - 代价与风险：依赖外部服务密钥、真实网络环境或新后端实现（CDP 可能涉及 WebSocket 依赖审批），不可混入默认离线单测或违反零新增依赖约束。
  - 验收标准：每项冒烟具备独立 opt-in 入口与 `docs/gates/` 实测归档，默认 `make verify` 保持离线全绿。
