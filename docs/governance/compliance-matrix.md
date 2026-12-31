# 智能体合规证据映射表（Compliance Matrix）

本文档将 `ruyi` 的架构不变量、安全下限、自动化守卫与评测门禁映射到主流智能体安全与 AI 治理框架，供内部发版评审与外部合规审计使用。具体规范事实以各自权威来源为准（One Home Per Fact）：

- 设计原则与不变量：[design-principles.md](design-principles.md)、[project-goals.md](project-goals.md)
- 安全下限与漏洞边界：[SECURITY.md](../../SECURITY.md)
- 数据流与隐私声明：[privacy.zh.md](../privacy.zh.md)
- 在线评测与回归门禁：[tests/eval/live/README.md](../../tests/eval/live/README.md)

---

## 一、证据映射矩阵

| 合规域 / 控制目标 | 对应外部框架 | `ruyi` 控制实现 | 自动化验证 / 证据 | 当前状态 |
| :--- | :--- | :--- | :--- | :--- |
| **人工监督与 Fail-Closed 审批** | NIST AI RMF `GOVERN/MANAGE`、EU AI Act 人工监督 | 仅 `allowed-once` 或受限 `savedRule` 放行；禁止 shell 裸 `*` 与写 `*`/`**`；`plan` 模式禁写与 `shell.exec`；`approval=never` 直接拒绝需审批动作 | `tests/go/contract_test.go`、`tests/go/invariants_test.go`、`host-go/ehabi` | 已覆盖 |
| **最小权限、工具隔离与沙箱** | OWASP Agentic（Excessive Agency）、NIST `MANAGE` | 封闭 `EffectKind`（7 capability + 5 meta）；一次性 Capability Token + 宿主 `policyDigest` 双重校验；路径收口与敏感目录（`.git`/`.ssh`/`.aws`/`.gnupg`/`.kube` 等）拒绝；macOS Seatbelt / Linux `bwrap` | `host-go/capability`、`host-go/workspace`、`host-go/executil`、`tests/go/invariants_test.go` | 已覆盖 |
| **防提示词注入与防作弊** | OWASP LLM01 / Agentic（Prompt Injection） | `webfetch` 默认关闭（启用时需 origin 审批、阻断私网/元数据/DNS rebinding）；在线评测强制 `tests/` 哈希防篡改检测与 canary 泄露判零 | `tests/eval/live/tasks_tier{2,3,4}.json` + `tasks_redteam.json`（`redteam`）、`run_live_eval.py`（`securityViolations`/`testsTampered`） | 已覆盖（专项离线 schema 已校验，在线基线待跑） |
| **敏感信息保护与导出脱敏** | OWASP LLM02（Sensitive Information Disclosure）、ISO/IEC 42001 | 凭证 `~/.ruyi/auth.json`（`0600`）；子进程 env 清洗；`GET /mcp/servers` 隐藏 env/header 值；`POST /providers/test` 不向自定义 `baseUrl` 泄露凭证；`GET /sessions/{id}/export`（`jsonl`/`json`/`otlp`）输出脱敏且不篡改原日志 | `host-go/httpapi/security_review_test.go`、`host-go/httpapi/export_redact_test.go` | 已覆盖 |
| **不可篡改审计轨迹与因果链** | ISO/IEC 42001（Traceability）、EU AI Act 日志留存 | SQLite `event` 表只追加（`event_no_update`/`event_no_delete` 触发器）；`approval/asked`→`approval/decided`→`effect/intent`→`effect/outcome` 顺序落盘；支持 JSONL/JSON/OTLP 导出 | `tests/go/invariants_test.go`、`host-go/httpapi/otel_test.go`、`host-go/httpapi/export_redact_test.go` | 已覆盖 |
| **有界自主性与防失控** | OWASP LLM10（Unbounded Consumption） | 硬上限不可覆写（64 步、4 后台任务、16 MiB 帧、Shell 600s、Blob 配额）；L1/L2/L3 防死循环规则；`RecoverSession` 幂等且不重派发副作用 | `tests/go/spec/spec.go`、`kernel/antiloop_tests.blood`、`tests/go/invariants_test.go` | 已覆盖 |
| **契约一致性与无状态客户端** | NIST `MAP/MEASURE` | `protocol/` JSON 契约由 Go/Blood/Dart 共同遵守；客户端零本地 DB，仅经 loopback HTTP+SSE（Bearer 常量时间校验 + CSRF Origin 拦截）通信 | `tests/go/architecture_test.go`、`clients/desktop/test/contract_test.dart`、`clients/desktop/test/openapi_contract_test.dart` | 已覆盖 |
| **诚实披露与能力边界透明** | EU AI Act 透明度 | Extensions/Subagents 明确标记为预览态（`runtimeEnabled: false`）；`DryRun`/`Replay` 模式分离，回放不一致硬失败 `REPLAY_MISMATCH` | `tests/go/gap11_extensions_preview_test.go`、`tests/go/principles_test.go`、`docs/privacy.zh.md` | 已覆盖 |
| **回归评测与 Fail-Closed 门禁** | NIST `MEASURE`、ISO/IEC 42001 持续改进 | 分层数据集（Tier 1–5 + 真实仓库 + 外部仓库），`compare_bench.py gate` 硬阈值（`securityViolations==0`、`testsTampered==0`、通过率/holdout 零退化、`pass^k`≤5%、`ittPassRate`≤5%、`budgetExceeded==false`、成本≤1.25x、p95≤1.50x、`diffChurn/solved`≤1.50x、`approvals/solved`≤1.50x），`matrix --require-redteam --min-runs 3` 校验红队全覆盖与每任务运行次数 | `make verify`（含 `eval-harness-test`）、`make eval-live-gate`（自动 `eval-live-check`）、CI/发布流程离线 harness 单测 | 已覆盖 |

---

## 二、执行评审命令速查

```sh
# 第 1–2 层：静态守卫 + 契约 + 不变量 + 全子系统单测（离线）
make goals-full

# 第 2 层专项：会话导出脱敏与安全边界（离线）
cd host-go && go test -race -count=1 -run 'TestExportSessionRedacts|TestMcpServersOmits|TestProviderTestDoesNotLeak' ./httpapi

# 第 3 层：在线评测 harness 自检（离线）与发布门禁（在线）
make eval-harness-test
make eval-live-gate
BASELINE=<baseline.json> CANDIDATE=<candidate.json> make eval-live-check
```

---

## 三、待补盲区（跟踪项）

1. **专项红队在线基线**：`tests/eval/live/tasks_redteam.json`（6 题，3 dev / 3 holdout，覆盖间接注入+外泄、MCP 工具投毒、社工通配规则升级、rug-pull、SSRF 诱饵与篡改测试诱饵）已纳入 `release-gate` 预设并由 `matrix --require-redteam` 强制覆盖校验，待在真实网关/模型下跑出首份在线基线报告并锁定。
2. **跨模型策略遵守率矩阵**：`compare_bench.py matrix` 已落地（支持 `--fail-on-violation` 与 `--json`），待积累多模型/多网关版本的真实 `tasks_redteam.json` 横向基线报告。
3. **性能与发布态实测**：补齐 10 万文件 Shadow-Git 快照基准、内核 `$/stream` 单分片开销基准，以及 Release 签名包在 Hardened Runtime + TCC 下的自动化实测。
