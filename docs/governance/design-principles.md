# Design Principles（持久设计原则与决策准绳）

本文档沉淀 `ruyi` 在架构演进、代码评审与技术取舍中长期遵守的**7 条持久设计原则**，以及对应的机械化守护与反模式清单。完整规格见 [deepseek_native_effect_driven_harness.md](../../deepseek_native_effect_driven_harness.md)，演进决策见 [ADR 0002](../adr/0002-macos-first-gate.md)–[ADR 0007](../adr/0007-single-writer-identities.md)，成功度量见 [project-goals.md](./project-goals.md)。

一键校验可机检原则与架构守护：

```sh
cd tests/go && go test -count=1 ./...
cd tests/go && go run ./cmd/ruyi-goals      # 或 make goals
```

---

## 一、七条核心设计原则

### P1 · 事件溯源单一事实源（Event-Sourced Single Truth）
- **决策依据**：`D1`、`D2`、`I1`、`I2`、`A4`
- **原则**：SQLite 追加式 `event` 表（由 `event_no_update` / `event_no_delete` 触发器硬保护）是会话状态的唯一事实源；模型上下文（`project_log`）与前端视图均为事件日志的纯投影（`Model-visible means logged`）。
- **禁止**：在内存共享上下文或客户端本地数据库中维护第二套权威会话状态；直接 `UPDATE`/`DELETE` 事件记录；静默改写历史消息而不通过 `surfaceOp.replace` 或 `revert` 事件。

### P2 · 信任分置与窄边界（Split Trust Across a Narrow Process Boundary）
- **决策依据**：`D3`、`D4`、`D5`、`I3`、`I4`、`A3`
- **原则**：策略判断与状态机在纯 Blood 内核（`kernel/`），OS 执行、沙箱隔离（Seatbelt/`bwrap`）与不可变落盘在唯一 Go 宿主（`host-go/`）。两者仅通过 stdio NDJSON **EHABI v1（21/21 方法）** 通信。
- **禁止**：让内核直接链接或访问 OS 文件/网络/时钟；让宿主盲信内核输入而不独立校验单次 Capability Token、路径收口、敏感目录拒绝（`.git`/`.ssh`/`.aws`/`.gnupg`/`.kube`）与 `policyDigest`。

### P3 · 模式分离靠切换绑定，不改状态机（Swap Bindings, Never Branch the Loop）
- **决策依据**：`D6`、`D9`、`I7`、`G4`
- **原则**：`Real`、`DryRun`、`Replay` 三模式运行同一份 Blood `AgentLoop` 二进制与状态机代码，差异完全收敛在宿主的 EHABI Handler 绑定中；确定性回放仅对录制 fixture 成立，请求哈希不一致必硬失败 `REPLAY_MISMATCH`。
- **禁止**：在 `kernel/` 中硬编码 `dry-run` / `replay` 分支；宣称真实世界外部副作用可 100% 确定性重执行。

### P4 · Fail-Closed 安全与不可覆写护栏（Fail-Closed & Non-Overridable Guardrails）
- **决策依据**：`I5`、`I8`、`I10`、`I11`、`§9`
- **原则**：审批默认拒绝（仅 `allowed-once` 或合法 `savedRule` 放行），恢复幂等且不自动重派发副作用；扩展点严格限定于策略、Prompt、压缩、声明式工具与 UI 层。
- **禁止**：采纳 *everything-is-plugin* 架构；允许配置、插件或 `steer` 覆写 `AgentLoop`、`EffectKind` 词表、日志落盘、路径收口、防死循环阈值或硬上限（如 64 步、4 后台任务、16 MiB 帧、禁止 shell 裸 `*` 与写操作 `*`/`**`）。

### P5 · DeepSeek 原生适配与前缀缓存纪律（Adapter-Owned Model Semantics & Prefix Discipline）
- **决策依据**：`§0.1`、`§0.2`、`I6`、`G2`
- **原则**：推理条目生命周期、思考/非思考路由、并行 `toolCalls` 流式拼接与缓存命中计账归 Adapter 与请求系列边界（`request/header` + `startsSeries`）所有；同一系列保持规范化前缀单调增长。
- **禁止**：把特定版本 API 的推理保留/丢弃规则写死在内核状态机；为更新提示词而原地改写历史头部破坏前缀缓存。

### P6 · 单运行时收口与无状态客户端（Single-Runtime Consolidation & Stateless Client）
- **决策依据**：`ADR 0003`、`ADR 0004`、`ADR 0005`、`A0`–`A2`、`A5`、`A7`
- **原则**：后端收口为单一纯 Go 宿主（`host-go/`，无环分层 DAG、零孤立包、`CGO_ENABLED=0`），客户端收口为单一 Flutter macOS 原生工作台（`clients/desktop/`）。客户端仅通过 loopback `HTTP + SSE` 消费宿主状态，聚焦 Agent 编排工作台定位而非替代重度 IDE。
- **禁止**：恢复已退役的 `host/`、非桌面客户端（`clients/tui`、`clients/cli`、`clients/web-ide`）或 npm/CLI 包分发；在 `clients/desktop/` 引入 `sqflite`/`drift`/`isar`/`hive` 等本地数据库或无故增加外部重依赖。

### P7 · 证据先行与克制演进（Shift-Left Evidence & Restrained Evolution）
- **决策依据**：`D10`、`ADR 0002`、`ADR 0004`、[EVOLUTION.md](../../EVOLUTION.md)、[code-self.md](../../code-self.md)
- **原则**：先用 P0 探针（`G1`）与语言无关契约向量（`protocol/`）验证可行性与契约一致性再推进实现；`policyDigest` 与 `requestHash` 由单一写入方负责（宿主策略事件 revision、内核确定性请求字节哈希）；以当前主平台（macOS arm64）高速闭环，同时保留 Linux CI 作为发布阻断门禁；遵循“快→慢”检查链与最小爆炸半径，不为了“技术洁癖”而过早重写稳定工作的契约或验证层。
- **禁止**：跳过不变量/架构守护换取进度；以空判、吞异常或加 `sleep` 掩盖根因；在未测实证下修改预算或删改无关测试。

---

## 二、新提案 / 新 ADR 决策检查清单

在提交架构变更或新增 ADR 前，逐项自检：

1. **事实源**：新状态是否全部以追加式事件落盘？客户端重启或断线重连能否仅靠宿主日志重建视图？
2. **信任边界**：新副作用是否属于封闭 `EffectKind` 词表并持有宿主侧可独立核验的单次 Capability Token？
3. **三模式兼容**：`DryRun` 是否零 OS/网络副作用？`Replay` 是否在输入/上下文变更时触发 `REPLAY_MISMATCH`？
4. **安全下限**：是否引入了可放宽硬上限、绕过路径收口/沙箱或扩大插件权限的入口？
5. **依赖与拓扑**：是否遵守 `host-go/` DAG 方向（无循环、无孤立包）？`protocol/` 是否保持语言无关 JSON 契约且无 Node/TS 工具链？`clients/desktop/` 是否保持无本地 DB？
6. **最小复杂度**：能否通过复用已有模块或删除冗余代码解决，而不是新增抽象或第二套通道？

---

## 三、自动化守护映射

| 原则 | 自动化守护 | 校验位置 |
| :--- | :--- | :--- |
| `P1`（只追加事件与投影） | `event_no_update` / `event_no_delete`、`A4`、revert 投影 | [tests/go/invariants_test.go](../../tests/go/invariants_test.go)、[tests/go/architecture_test.go](../../tests/go/architecture_test.go) |
| `P2`（内核/宿主隔离与 21/21 EHABI） | `A3`、`kernel/` 无 `dry-run`/宿主耦合、`effects.json` 封闭词表 | [tests/go/architecture_test.go](../../tests/go/architecture_test.go)、[tests/go/principles_test.go](../../tests/go/principles_test.go) |
| `P3`（三模式绑定在宿主） | `kernel/` 不含模式分支、`host-go/ehabi/modes.go` + `REPLAY_MISMATCH` | [tests/go/principles_test.go](../../tests/go/principles_test.go) |
| `P4`（硬上限与规则宽度） | 通配符硬限、能力规则、不可覆写配置 | [tests/go/invariants_test.go](../../tests/go/invariants_test.go) |
| `P5`（规范化序列化与前缀契约） | 宿主策略 revision 单调、内核 `requestHash` 确定性、`headerId` 系列复用 | [tests/go/invariants_test.go](../../tests/go/invariants_test.go)、[tests/go/contract_test.go](../../tests/go/contract_test.go)、`kernel/projection_tests.blood` |
| `P6`（单运行时与桌面单端） | `A0`、`A1`、`A2`、`A5`、`A7`、极简依赖与无本地 DB 检查 | [tests/go/architecture_test.go](../../tests/go/architecture_test.go)、[tests/go/principles_test.go](../../tests/go/principles_test.go) |
| `P7`（许可与验证门禁） | `A6`（`MITNC-1.0`）、`make goals` 一键门禁 | [tests/go/architecture_test.go](../../tests/go/architecture_test.go)、[tests/go/cmd/ruyi-goals/main.go](../../tests/go/cmd/ruyi-goals/main.go) |
