# Tests (`tests/`)

仓库级验证由 **核心不变量 + 架构守护 + 24 项评估基准 + SSE Fixtures** 组成，全部面向唯一宿主 `host-go/` 与共享契约 `protocol/` 运行（零 `host/` 依赖）。

| 路径 | 覆盖内容 | 用例数 | 运行命令 |
| :--- | :--- | :---: | :--- |
| [`invariants/invariants.test.ts`](./invariants/invariants.test.ts) | 只追加事件触发器（直接校验 `host-go` `SchemaSQL`）、路径 confine、`canonicalJson`、通配符硬限制、恢复幂等、Blob 去重配额、revert 投影 | 7 | `node --test tests/invariants/invariants.test.ts` |
| [`invariants/architecture.test.ts`](./invariants/architecture.test.ts) | `A0` 禁止 `host/` 复活、`A1` TS 隔离、`A2` `host-go` DAG 无环、`A3` 21/21 EHABI、`A4` SQLite 8 表 2 触发器、`A5` 零孤立包、`A6` `MITNC-1.0` | 7 | `node --test tests/invariants/architecture.test.ts` |
| [`eval/`](./eval) | 24 任务标识映射到 19 条不同的本地单测/不变量 oracle 命令（回归冒烟；实时 LLM 校准仍待 API 预算） | 24 | `pnpm eval` |
| [`fixtures/deepseek/`](./fixtures/deepseek) | 流式 SSE 异常/并行工具/推理/截断样本 | 5 文件 | 参考样本 |

## 其他包级测试

- `protocol/test/` + `web-ide`（21 + 2 项）：`pnpm test`
- `kernel/*_tests.blood`（43 项）：`pnpm kernel:test`
- `clients/tui/*_test.go`（18 项）：`cd clients/tui && go test ./...`
- `host-go/**/*_test.go`（14 包，74 个 `Test` 函数 `-race`，含跨宿主 `policyDigest`、零 TS Blood `serve` 多轮投影/控制输入 E2E）：`cd host-go && go test -race -count=1 ./...`
