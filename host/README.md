# Host (TS / Node 24) — Frozen Reference Oracle

> **状态：冻结（Reference Oracle）**。新功能一律只写入 [`host-go/`](../host-go)；`host-go/` 已完成 **EHABI 20/20 全量对齐、39 个 HTTP 路由、DryRun/Replay、Recovery、GC、Revert、Controls** 以及零 TS Blood `serve` E2E 验证（`12155f0`）。本目录仅接收契约缺陷修正与黄金向量维护，直至解除下列 4 处现役依赖后归档（参见 [ADR 0003](../docs/adr/0003-dual-host-and-unified-go-cli.md)）。

## 剩余退场阻塞依赖

| 依赖方 | 具体引用 | 解除动作 |
| :--- | :--- | :--- |
| 10 个 Blood 集成测试 | `probe/node/*-integration.mjs`（`pnpm kernel:integration`） | 迁出至 `tests/integration/` 并切换至 `bin/ruyi-host` |
| 核心不变量测试 | `tests/invariants/invariants.test.ts` | 改用 `host-go` 测试或 `protocol/` 黄金向量校验 |
| 性能基准脚本 | `scripts/bench-perf.mjs` | 切换至 `bin/ruyi-host` |
| npm `@ruyido/ruyi` | `clients/cli/serve.ts`、`clients/cli/auth.ts`、`package.json` `exports` | npm CLI 改为薄壳分发 Go `ruyi` / `ruyi-host` 二进制 |

> 已完成解除：`scripts/package-release.sh` 已于 `12155f0` 移除对 `host/src/` 与重复 TS CLI 的打包拷贝。

## 最终退场步骤

1. 迁移 `probe/node/*-integration.mjs` 与 `scripts/bench-perf.mjs` 至 `bin/ruyi-host`。
2. 将 npm `@ruyido/ruyi` 切换为平台原生 Go `ruyi` 二进制薄壳。
3. 打 `archive/ts-host` Git tag，移除 `host/src/` 运行时代码，保留 `protocol/` 契约与黄金向量。
