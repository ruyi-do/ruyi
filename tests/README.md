# Tests (`tests/`)

仓库级验证由 **Go 契约/不变量/架构/设计原则测试（`tests/go`）+ 语言无关 golden JSON（`protocol/`）+ 24 项评估 oracle + SSE Fixtures** 组成，全部面向唯一宿主 `host-go/`、共享契约 `protocol/` 与唯一客户端 `clients/desktop/` 运行。原 TypeScript 契约与 Node 测试层已按 [ADR 0006](../docs/adr/0006-retire-typescript-contract-layer.md) 退役。

| 路径 | 覆盖内容 | 用例数 | 运行命令 |
| :--- | :--- | :---: | :--- |
| [`go/contract_test.go`](./go/contract_test.go) | 事件目录与输入校验、effects 词表、权限向量合法性、DeepSeek profile、EHABI 常量、宿主 policy revision、策略折叠与通配符、limits、revert 投影 | 4 | `cd tests/go && go test -count=1 . -run 'TestContracts\|TestPolicyRevision\|TestPolicyFold\|TestLimitsAndRevert'` |
| [`go/invariants_test.go`](./go/invariants_test.go) | 只追加事件触发器、路径 confine、policy revision 稳定单调性、通配符硬限制、恢复幂等、Blob 去重配额、revert 投影 | 7 | `cd tests/go && go test -count=1 . -run '^TestInvariant'` |
| [`go/architecture_test.go`](./go/architecture_test.go) | `A0` 禁止 `host/` 复活、`A1` TypeScript 工具链退役与桌面无本地 DB、`A2` `host-go` DAG 无环、`A3` 21/21 EHABI、`A4` SQLite 8 表 2 触发器、`A5` 零孤立包、`A6` `MITNC-1.0`、`A7` 退役客户端（tui/cli/web-ide）不得复活 | 1（8 子测试） | `cd tests/go && go test -count=1 . -run '^TestArchitectureGuards$'` |
| [`go/principles_test.go`](./go/principles_test.go) | 持久设计原则（极简依赖、内核隔离、三模式/REPLAY_MISMATCH、桌面无状态、TS/Node 退役） | 5 | `cd tests/go && go test -count=1 . -run '^TestPrinciple'` |
| [`go/spec/spec.go`](./go/spec/spec.go) | 纯 Go 契约参考助手（硬上限表、通配符、revert 投影） | — | 共享包 |
| [`eval/`](./eval) | 24 任务标识映射到 19 条不同的本地 Go 单测/不变量 oracle 命令（回归冒烟；在线 LLM 校准套件见 [`eval/live/`](./eval/live/README.md)） | 24 | `make eval`（`cd tests/go && go run ./cmd/ruyi-eval`） |
| [`fixtures/deepseek/`](./fixtures/deepseek) | 流式 SSE 异常/并行工具/推理/截断样本 | 5 文件 | 参考样本 |

## 其他包级测试

- `protocol/**/*.json`：语言无关 catalog / 规则向量 / EHABI schema / DeepSeek profile，由 `tests/go/contract_test.go` 与 `kernel/*_tests.blood` 消费；`policyDigest` 为宿主 revision，`requestHash` 为内核请求字节哈希（ADR 0007）。
- `kernel/*_tests.blood`（56 项）：`make kernel-test`（`cd kernel && blood check . && blood test .`）。
- `host-go/**/*_test.go`（17 包，260+ 个 `Test` 函数 `-race`，含策略 revision 单调性、零 TS Blood `serve` 多轮投影/控制输入 E2E）：`cd host-go && go test -race -count=1 ./...`。
- `clients/desktop/`（Flutter 桌面端，唯一官方客户端）：`cd clients/desktop && flutter analyze && flutter test`。
- 一键记分卡：`make goals` / `make goals-full`（Go 实现见 [`tests/go/cmd/ruyi-goals`](./go/cmd/ruyi-goals/main.go)）。
