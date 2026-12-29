# Kernel (`kernel/` — Blood `0.0.25`)

确定性、无副作用的编码 Agent 内核。通过 stdio NDJSON EHABI v1 与宿主（`host-go/` 或 `host/`）通信，所有 OS/网络/磁盘副作用均经单次 Capability Token 授权并由宿主执行。

## AgentLoop 状态机

```mermaid
stateDiagram-v2
    [*] --> Idle
    Idle --> Claim: inbox.claim (turn boundary)
    Claim --> Assemble: input/promoted
    Assemble --> Compact: context ≥ 75%
    Compact --> Assemble: compaction/summary (new series)
    Assemble --> Think: request/header + llm.call
    Think --> Act: tool_calls
    Think --> Settle: stop (text only)
    Think --> Recover: error / abort / length
    Act --> Settle: tool/result (pre/post snapshot)
    Settle --> Assemble: ToolResultsOweRequest / steer
    Settle --> Finish: Finalize
    Recover --> Assemble: retry / reasoning-repair (≤ 2)
    Recover --> Finish: terminal error / budget / cancel
    Finish --> Idle: turn/end
```

## 模块清单

| 文件 | 职责 | 配套测试 |
| :--- | :--- | :--- |
| `loop.blood` | `AgentLoop` 纯状态机（T1–T21 转换、软步数 24 / 硬上限 64） | `loop_tests.blood` |
| `policy.blood` | 权限优先级引擎（硬规则 / 有序规则 / `savedRule` / `*`/`?` 通配匹配） | `policy_tests.blood` |
| `policy_fold.blood` | `policy/set` + `permission/rule-added|removed` 策略快照折叠 | `policy_fold_tests.blood` |
| `effects.blood` | 封闭 `EffectKind` 词表（7 capability + 5 meta）、单次 token 签发/核验/消费 | `effects_tests.blood` |
| `antiloop.blood` | 调用/失败签名（L1 重复调用 2、L2 重复失败 3 / 无进展 6、L3 步数预算） | `antiloop_tests.blood` |
| `canonical.blood` | 内核内部确定性 JSON 渲染（消息投影与少量哈希辅助）、`sha256_hex_text`；不承诺跨语言 canonical JSON 兼容 | `canonical_tests.blood` |
| `projection.blood` | 日志投影 `project_log`（surface `Append`/`Replace`、revert 隐藏、多轮历史重建、请求系列元数据）与 `request_hash_hex` | `projection_tests.blood` |
| `compaction.blood` | 上下文压力计量与压缩区间不变量 | `compaction_tests.blood` |
| `revert.blood` | Undo/Redo revert 区间投影与隐藏范围计算 | `revert_tests.blood` |
| `recovery.blood` | 崩溃恢复全枚举裁决矩阵（与 `host-go/ehabi/recovery.go` 对齐） | `recovery_tests.blood` |
| `ehabi.blood` | EHABI v1 NDJSON 客户端（20 个 `rpc_request` 方法，含 `log.read`） | — |
| `runtime.blood` | 驱动单轮与长驻 `serve` 会话循环（工具调度、审批、快照、压缩、反死循环） | 集成套件 |
| `main.blood` / `package.blood` | 入口（`ehabi-selftest`、`runtime`、`serve`）与包清单 | — |

## 验证命令

```sh
make kernel-test          # Blood check + 41 项单元测试
make kernel-build         # 编译 .probe-out/ruyi_kernel
cd host-go && go test -v -race -count=1 ./ehabi -run TestRunRealBloodKernelEhabiSelftest      # kernel ↔ host EHABI ↔ EventStore
cd host-go && go test -v -race -count=1 ./ehabi -run TestRealBloodKernelServeTurnWithGoHost   # 实时多轮 + control 输入
make kernel-integration   # 构建内核并运行端到端集成切片
```

> Go 宿主侧对应验证：`cd host-go && go test -v -race ./ehabi -run TestRunRealBloodKernelEhabiSelftest`
