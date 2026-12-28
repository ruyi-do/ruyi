# Tests (`tests/`)

仓库级验证由 **不变量测试 + 架构守护 + 评估基准 + SSE Fixtures** 组成，并与各包单元测试配合运行。

| 路径 | 覆盖内容 | 用例数 | 运行命令 |
| :--- | :--- | :---: | :--- |
| [`invariants/invariants.test.ts`](./invariants/invariants.test.ts) | 只追加事件触发器、路径 confine、`canonicalJson`、通配符硬限制、恢复幂等、spill 外置、revert 投影 | 7 | `node --test tests/invariants/invariants.test.ts` |
| [`invariants/architecture.test.ts`](./invariants/architecture.test.ts) | TS/`host-go` 分层 DAG 与无环、EHABI 三端覆盖矩阵、SQLite Schema/触发器一致、零孤立包、`MITNC-1.0` | 6 | `node --test tests/invariants/architecture.test.ts` |
| [`eval/`](./eval) | 24 任务端到端评估集（16 dev / 8 holdout）与 `baseline.lock` | 24 | `pnpm eval` |
| [`fixtures/deepseek/`](./fixtures/deepseek) | 流式 SSE 异常/并行工具/推理/截断样本 | 5 文件 | 由 `host` 测试引用 |

## 其他包级测试位置

- `protocol/test/`（21 项）与 `host/test/`（152 项）：`pnpm test`
- `kernel/*_tests.blood`（40 项）：`pnpm kernel:test`
- `clients/tui/*_test.go`（15 项）：`cd clients/tui && go test ./...`
- `host-go/**/*_test.go`（14 包，含跨宿主 `policyDigest` 黄金测试与 `ruyi-host` 烟测）：`cd host-go && go test -race -count=1 ./...`
