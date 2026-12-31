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
- Health: 0 build errors; Go `tests/go` passing (9/9 `ruyi-goals`, 24/24 `ruyi-eval`); `host-go` 17/17 pkgs (`-race` + `go vet`) passing; Blood 53/53 passing; Flutter desktop `flutter analyze` clean + 90/90 tests passing.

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

## Open
- `[EV-233a]` `[L3]` `host-go/ehabi/compact.go:108-161`, `host-go/ehabi/compact_test.go`, `protocol/ehabi/methods.json` | 拆自 EV-233（1/3）：`handleCompactSummarize` 丢弃了模型流耗时与 token 用量，导致压缩场景下 `ruyiOverheadShare` 虚高（证据：`tests/eval/live/results/tier5-holdout-6k-scaled-2026-12-30.json` `compactions=5, ruyiOverheadMs=34994/130065`） | DoD(验收命令与标准): `compact.summarize` 返回 `durationMs`（单调时钟 >=0）+ 可选 `usage` + 可选 `usedModel`，同步 `protocol/ehabi/methods.json`，无 provider / DryRun / Replay 向后兼容并补单测；`cd host-go && go test -race ./ehabi && go vet ./ehabi` 与 `make invariants-test` 全绿 | 杠杆(高)
- `[EV-233b]` `[L3]` `kernel/ehabi.blood:178-181`, `kernel/runtime_events.blood`, `kernel/runtime.blood:450-498`, `kernel/runtime_tests.blood` | 拆自 EV-233（2/3）：内核 `CompactSummaryResultJson` 与 `ev_compaction_summary` 未持久化压缩模型遥测字段（依赖 `EV-233a`） | DoD(验收命令与标准): `CompactSummaryResultJson` 新增可选 `durationMs`/`usage`/`usedModel`，`ev_compaction_summary` 复用 `usage_field` 输出并在全部 3 处调用点透传，补 Blood 单测；`cd kernel && $BLOOD_BIN check . && $BLOOD_BIN test .` 全绿 | 杠杆(高)
- `[EV-233c]` `[L3]` `host-go/httpapi/server.go:1068-1155`, `host-go/httpapi/session_metrics_cost_test.go` | 拆自 EV-233（3/3）：`handleSessionMetrics` 未聚合 `compaction/summary` 的成本与延迟（依赖 `EV-233b`） | DoD(验收命令与标准): `handleSessionMetrics` 聚合 `compaction/summary` 的 `durationMs`、`usage` 与按 `usedModel` 计价（防顶层与 `usage.durationMs` 重复计数）并补单测；`cd host-go && go test -race ./httpapi && go vet ./httpapi` 与 `make invariants-test` 全绿 | 杠杆(高)
- `[EV-234]` `[L4]` `kernel/runtime.blood:425,490,714-725`, `kernel/compaction.blood:46-64` | 压缩 token 估算仍硬编码 `(history_json.len() + tools_json.len()) / 4`，`kernel/compaction.blood:46` 已实现并单测（`kernel/compaction_tests.blood:23-31`）的 `calibrate_chars_per_token_x100` 未接线（死代码），`docs/governance/remaining-work.md` 亦已记录该缺口；紧预算下易过度压缩（证据：`tests/eval/live/results/tier5-holdout-6k-2026-12-30.json` 4 任务触发 `compactions=19`、`tier5-holdout-6k-fixed-2026-12-30.json` `compactions=9`） | DoD(验收命令与标准): 在 `run_turn` 收到 `outcome.usage.inputTokens > 0` 后调用 `calibrate_chars_per_token_x100` 更新会话 ratio，`estimate_tokens` 与 `last_compact_tokens` 复用校准值并补单测；`cd kernel && $BLOOD_BIN check . && $BLOOD_BIN test .` 与 `cd host-go && go test -race -run TestLiveKernel ./ehabi` 全绿 | 杠杆(中)
- `[EV-237]` `[L3]` `host-go/ehabi/routing_helper.go`, `host-go/ehabi/llm.go`, `host-go/ehabi/compact.go` | 按 ADR 0008 提取统一 `streamWithRouting`（复用 `FallbackChain` / `Health` 熔断 / 退避重试），接入 `handleCompactSummarize`（保留 `handleLlmCall` 零行为变化与 Replay 兼容，全候选失败再降级机械摘要） | DoD(验收命令与标准): 补齐 `compact.summarize` fallback/熔断/Replay 兼容单测；`cd host-go && go test -race ./ehabi && go vet ./ehabi` 与 `make invariants-test` 全绿 | 杠杆(高)
- `[EV-238]` `[L3]` `host-go/ehabi/subagent_parallel.go`, `host-go/ehabi/subagent_parallel_test.go` | 按 ADR 0008 将 `execSubagentLoop` 接入 `streamWithRouting`，在 `SubagentTaskResult` 聚合 `steps`/`durationMs`/`usedModel`/`usage`，并为 `handleSubagentParallel` 补齐 `ModeDryRun`/`ModeReplay` fixture 守卫 | DoD(验收命令与标准): 补齐子代理 fallback/DryRun/Replay（零 worktree/网络副作用 + `REPLAY_MISMATCH`）单测；`cd host-go && go test -race ./ehabi && go vet ./ehabi` 全绿 | 杠杆(高)
- `[EV-239]` `[L3]` `host-go/ehabi/subagent_parallel.go`, `host-go/httpapi/server.go` | 按 ADR 0008 在子代理完成时持久化非投影审计事件 `subagent/completed`（可选 `transcriptBlobRef` 落 `blob` 且不污染父会话 `projection.blood`），并在 `handleMetrics` 聚合子代理耗时与成本 | DoD(验收命令与标准): 补齐审计事件持久化、blob 引用清理及 `handleMetrics` 聚合单测；`cd host-go && go test -race ./ehabi ./httpapi && go vet ./ehabi ./httpapi` 与 `make invariants-test` 全绿 | 杠杆(中)

## Done
- `[EV-236]` `kernel/runtime_events.blood`, `kernel/write_tools.blood`, `kernel/subagent.blood`, `kernel/web_tools.blood`, `kernel/notebook_tools.blood` | extracted shared `ask_tool_approval` to replace 9 duplicated approval blocks (net `-167` LOC: `+128/-295`); `blood check . && blood test .` (96/96) + `make invariants-test` + `make kernel-build` + `go test -race ./ehabi -run 'TestRunRealBloodKernelEhabiSelftest|TestRealBloodKernel|TestLiveKernel'` PASS | shrink(kernel)
- `[EV-235]` `host-go/executil/exec.go`, `host-go/executil/exec_test.go` | darwin `xcrun_db` redirected into canonical `shellHome`; `go test -race ./executil` (17/17) + `go vet ./executil` + `tests/go` PASS | evolve(executil)
- `[EV-231]` iteration 51 | controlled `webfetch` (NetFetch token, approval + savedRule, SSRF guard, HTML extraction, DryRun/Replay, Blob spill) + desktop network risk label + docs version guard; disabled by default via `enableWebfetch` / `--enable-webfetch`; real Magpie + public example.com smoke passed (single approval + savedRule reuse, see docs/gates/iteration-51-webfetch.md) | full regression PASS
- `[EV-232]` iteration 51 | replay determinism fixes (request-id-scoped clock.now fixture key; deterministic inputId for explicit idempotency keys) + full Real→Replay webfetch session test (`TestRealBloodKernelWebFetchRecordReplay`) + live 24×5 eval runner (`tests/eval/live/`): 120/120 pass, Wilson 95% [0.969, 1.0], cache hit 70.83%, est. cost $0.116, report docs/gates/iteration-51-live-eval.md | PASS
- `[EV-215b]` `host-go/cmd/ruyi-host/main.go` | registered `defer lspMgr.Close()` so warm LSP children exit on SIGTERM (GAP-05) | docs aligned PR1
- `[EV-230]` `EVOLUTION.md` | full-stack final gate (`ruyi-goals` 9/9, `host-go` 16/16 `-race` + `go vet`, Blood 44/44, Flutter analyze + 78/78, `ruyi-eval` 24/24) PASS | round-50
- `[EV-229]` `docs/gates/perf.md` | `tests/go` PASS | round-49
- `[EV-228]` `scripts/bench-perf.sh` | Go-native microbenchmark suite (`mcpclient`, `lsp`, `eventstore`, `snapshot`, `adapter`, `framing`, `workspace`) PASS | round-48
- `[EV-227]` `kernel/compaction.blood`, `kernel/compaction_tests.blood` | `blood check . && blood test .` (44/44) PASS | round-47
- `[EV-226]` `host-go/httpapi/mcp_status.go` | `go test -race ./httpapi && go vet` + `TestArchitectureGuards` PASS | round-46
- `[EV-225]` `clients/desktop/lib/core/network/ruyi_api_client.dart` | `flutter analyze` clean + `workbench_wave1_test` 13/13 PASS (-94 lines dup) | round-45
- `[EV-224]` `clients/desktop/lib/core/host/daemon_manager.dart` | `flutter analyze` clean + `workbench_wave1_test` 13/13 PASS | round-44
- `[EV-223]` `clients/desktop/lib/features/workbench/domain/usecases/event_projector.dart` | `flutter analyze` clean + `workbench_wave1_test` 13/13 PASS | round-43
- `[EV-222]` `clients/desktop/lib/features/workbench/domain/usecases/diff_parser.dart` | `flutter analyze` clean + `workbench_wave1_test` 13/13 PASS | round-42
- `[EV-221]` `clients/desktop/lib/core/utils/ansi_parser.dart` | `flutter analyze` clean + 78/78 tests PASS | round-41
- _(Historical archive: earlier `EV-000`–`EV-220` rounds completed, incl. rounds 1–40 of this 50-round run; see `git log` for full commit trail.)_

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
