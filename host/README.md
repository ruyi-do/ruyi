# Host (TS / Node 24) — Frozen Reference Oracle

> **状态：冻结（Reference Oracle）**。新功能一律只写入 [`host-go/`](../host-go)；本目录仅接收契约缺陷修正与黄金向量维护，直至满足下列 5 项退场条件后归档（参见 [ADR 0003](../docs/adr/0003-dual-host-and-unified-go-cli.md)）。

## 为何暂不直接删除 `host/`

以下现役入口仍直接依赖 `host/src/`：

| 依赖方 | 具体引用 | 解除条件 |
| :--- | :--- | :--- |
| 10 个 Blood 集成测试 | `probe/node/*-integration.mjs`（`pnpm kernel:integration`） | `host-go` 补齐 `mcp.*`、崩溃恢复、DryRun/Replay 后迁移至 `ruyi-host` |
| 核心不变量测试 | `tests/invariants/invariants.test.ts` | 改用 `host-go` 测试或 `protocol/` 黄金向量校验 |
| 性能基准脚本 | `scripts/bench-perf.mjs` | 切换至 `bin/ruyi-host` |
| npm `@ruyido/ruyi` | `clients/cli/serve.ts`、`clients/cli/auth.ts`、`package.json` `exports` | npm CLI 改为薄壳分发 Go `ruyi` / `ruyi-host` 二进制 |
| 发行脚本 | `scripts/package-release.sh`（当前额外拷贝 `host/src`） | 上述 4 项完成后移除冗余源码拷贝 |

## 退场步骤

1. 在 `host-go/` 补齐退场阻塞项：`mcp.list`/`mcp.call`、崩溃恢复 `recoverSession`、DryRun/Replay 模式绑定、控制面路由（`/revert`、`/export`、`/fork`、`/metrics`、`/controls`、`/rules/:id/remove`、`/snapshots/gc`、`/interrupt`、`DELETE /sessions/:id`、`POST /blobs/gc`）。
2. 将 `probe/node/*-integration.mjs` 迁出至 `tests/integration/` 并指向 `bin/ruyi-host` 全绿。
3. 打 `archive/ts-host` Git tag 后移除 `host/src/` 运行时代码，仅保留 `protocol/` 契约与黄金向量。
