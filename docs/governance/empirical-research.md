# Empirical Research & Continuous Refinement（实证调研与原则/目标持续细化）

本文档定义 `ruyi` 评估新需求、架构想法与路线图待办的**实证调研方法（Empirical Research Protocol）**，并持续记录对照 [设计原则（`P1`–`P7`）](./design-principles.md) 与 [成功度量（`I1`–`I11` / `G1`–`G4`）](./project-goals.md) 核查后的代码实证结论与细化待办。

---

## 一、实证调研工作流（新需求 / 新想法评审标准）

凡提出新功能、新架构调整或路线图更新，须按以下 4 步完成实证评估后再排入实施：

1. **源码实证核查（Verify Against Code, Not Prose）**
   - 直接检索目标模块源码、测试与 CI 配置，确认需求是“真缺口”、“部分已实现”还是“仅文档未同步”，禁止仅凭历史路线图或记忆下结论。
2. **原则合规校验（`P1`–`P7` Gate）**
   - 逐项核对是否满足 [design-principles.md](./design-principles.md) 中的 7 条原则与 6 项 ADR 自检清单（事实源、EHABI/Token 边界、三模式隔离、Fail-Closed 护栏、前缀缓存纪律、单运行时与无状态桌面端、克制演进）。
   - 任何违背 `P1`–`P6` 的需求必须先修改方案或显式走 ADR 变更，不得绕过守卫。
3. **目标与杠杆评估（`I1`–`I11` / `G1`–`G4` / §7.2）**
   - 评估该改动对 [project-goals.md](./project-goals.md) 的具体指标影响：是否关闭某个未验证闸门（如 `G1` Linux 探针、§7.2 100k 快照/RSS 基准）、降低漂移风险，还是引入额外维护面与复杂性。
4. **沉淀并反哺规则（Close the Loop）**
   - 每完成一轮调研或实现：
     - 将可机检约束沉淀到 [tests/go/principles_test.go](../../tests/go/principles_test.go) / [tests/go/architecture_test.go](../../tests/go/architecture_test.go)；
     - 将实测数据回填到 [perf.md](../gates/perf.md) / [G1.md](../gates/G1.md)；
     - 通过 `make goals` / `make goals-full` 校验全仓基线不退化。

---

## 二、当前实证核查基线（2026-12-29）

### 2.1 已实现但文档仍标为待办的项目

通过核查 `host-go/` 与打包配置，以下原记录为断点/待办的能力已落地：

| 原待办出处 | 源码实证位置 | 实际状态 |
| :--- | :--- | :--- |
| 父进程断连防孤儿进程（`desktop-roadmap.md` §4） | [main.go](../../host-go/cmd/ruyi-host/main.go#L36)（`--watch-parent-stdin` 及 stdin EOF 优雅关停循环） | 已实现（单实例锁文件仍未实现） |
| Provider 热重载接口（`desktop-roadmap.md` §4） | [server.go](../../host-go/httpapi/server.go#L78)（`POST /providers/reload`） | 已实现 |
| Snapshot Unified Diff 接口（`desktop-roadmap.md` §4） | [server.go](../../host-go/httpapi/server.go#L104)（`GET /sessions/{id}/snapshots/diff`） | 已实现 |
| Release 无沙箱签名打包（`desktop-roadmap.md` Phase 1） | [Release.entitlements](../../clients/desktop/macos/Runner/Release.entitlements) + [package-macos-desktop.sh](../../scripts/package-macos-desktop.sh)（双二进制签名与 `codesign --verify --deep --strict`） | 已落地（完整用户目录 TCC 实测仍需持续验证） |

### 2.2 现存缺口与提案的实证评估结论

| 候选项 | 源码实证现状 | 原则 & 目标校验 | 结论与后续细化动作 |
| :--- | :--- | :--- | :--- |
| **§7.2 `host-go` 性能实测补全**（10 万文件快照 + Go 多会话 RSS） | [perf.md](../gates/perf.md) 仅有历史 Node 5k 文件（`79.78 ms`）与 Node RSS（`+0.017 MB/session`）；[bench-perf.sh](../../scripts/bench-perf.sh) 尚未归档 100k 文件与 `host-go` RSS 数据 | **高契合 `P7`**：直接补齐 §7.2 目标实证，零架构风险 | **优先推进**：扩展 `bench-perf.sh` 并更新 `perf.md` |
| **Linux CI `G1` 探针报告归档** | [G1.md](../gates/G1.md) 仍记录 Linux x86-64/arm64 为 pending | **高契合 `P7`（`ADR 0002`）**：发布前必关闸门 | **发版前必做**：从 Linux CI 产物刷新 `docs/gates/` |
| **Desktop DTO ↔ `protocol/` 契约联防** | `clients/desktop/test/` 暂未直接校验 `protocol/` 事件目录/方法 schema 或 `/openapi.json` | **高契合 `P6`/`P7`**：低成本防漂移 | **中高优先级**：在 `clients/desktop/test/` 增加事件目录 / OpenAPI 契约校验 |
| **MCP 具体传输层接入 `ruyi-host`** | [mcp.go](../../host-go/ehabi/mcp.go#L22-L68) 已定义 `McpClient`、`NetFetch` Token 与 `DryRun`/`Replay`（`REPLAY_MISMATCH`），但 [main.go](../../host-go/cmd/ruyi-host/main.go) 未注入实例（实跑返回 `MCP_UNAVAILABLE`） | **条件契合 `P2`/`P4`/`P6`**：须确保项目级配置不得新增未授权 MCP（`hold-06`）、凭证隔离且无重依赖 | **按需推进**：接入前先过威胁边界与 `SavedRule` 审查 |
| **`kernel/` 只读工具并行批调度（§5.3）** | [runtime.blood](../../kernel/runtime.blood) 当前顺序执行工具批次（天然满足 `I9`） | **条件契合 `P2`/`P7`**：须先定义资源冲突图并保证写不并发 | **中低优先级**：仅在基准证明串行成为瓶颈后启用只读并发 |
| **策略层扩展（`ExtensionRegistry` / 技能 / 子代理 / 附件）** | `server.go` 已有 `POST /sessions/{id}/fork` 与 `--enable-patch`，但无扩展注册表 | **严格受限于 `P4`（§9）**：禁止可替换 `AgentLoop`/审批/日志/守卫的插件 API（`hold-07`） | **中低优先级**：仅允许声明式清单与 Markdown 技能注入 |
| **将 `protocol/` 与 `tests/invariants/` 迁往 Dart/Go** | 2026-12-29 已按 ADR 0006 完成 TypeScript/Node 退场：契约 JSON 留 `protocol/`、Go 测试/守护/评估/记分卡迁至 `tests/go`、`make goals` 全量可用 | **已满足 `P7`**：工具链由四条收敛为 Blood + Go + Dart | **已完成**：保留可选后续——Dart DTO 契约测试与 OpenAPI 校验 |

---

## 三、原则与目标的演进追踪记录

| 日期 | 触发来源 | 细化内容 | 对应资产 |
| :--- | :--- | :--- | :--- |
| 2026-12-29 | 桌面单端化（ADR 0005） | 收口为 `clients/desktop/` 单一客户端，建立 `A7` 架构守护与 `make goals` 记分卡 | [project-goals.md](./project-goals.md)、[ruyi-goals](../../tests/go/cmd/ruyi-goals/main.go) |
| 2026-12-29 | TypeScript 契约/测试层退场（ADR 0006） | 删除 TS/Node/pnpm 工具链；建立 `tests/go`（契约/守护/eval/goals/probe-tool）与 `Makefile`；CI/release 去除 Node | [protocol/README.md](../../protocol/README.md)、[tests/go](../../tests/go/go.mod)、[Makefile](../../Makefile) |
| 2026-12-29 | 单写者身份（ADR 0007） | 删除跨语言 canonical JSON 契约与 `host-go/canonical`；`policyDigest` 改为宿主策略事件 revision，`requestHash` 改为内核请求字节哈希，`headerId` 替代 header 规范化比较 | [ADR 0007](../adr/0007-single-writer-identities.md)、[kernel/projection.blood](../../kernel/projection.blood) |
| 2026-12-29 | 原则显式化与实证审计 | 固化 `P1`–`P7` 持久设计原则、5 项 Go 原则守卫及当前路线图实证核查基线 | [design-principles.md](./design-principles.md)、[principles_test.go](../../tests/go/principles_test.go)、本文档 |
