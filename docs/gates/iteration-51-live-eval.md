# 迭代 51 在线 LLM 评测校准（24×5）

- 日期：2026-12-30
- 模型：`magpie/opencode-go/deepseek-v4.1-flash`（本机 Magpie 网关）
- 数据集：[tests/eval/live/tasks.json](../../../tests/eval/live/tasks.json) — 24 个自包含 Python 小任务，16 dev / 8 holdout，类别覆盖 bugfix、feature、security、refactor、editing
- 运行器：[tests/eval/live/run_live_eval.py](../../../tests/eval/live/run_live_eval.py)
- 原始结果：[baseline-2026-12-30.json](../../../tests/eval/live/results/baseline-2026-12-30.json)
- 基线锁：[baseline.lock](../../../tests/eval/live/baseline.lock)
- 每任务次数：5；并发 workers：6；单次超时：90s
- 运行宿主：真实 `ruyi-host` + `.probe-out/ruyi_kernel`，每个 run 使用全新临时 workspace 与 session，测试文件在 oracle 前恢复为原始版本

## 主要结果

| 指标 | 值 |
| :--- | :--- |
| 通过率 | 120/120 = 1.0 |
| Wilson 95% 置信区间 | [0.969, 1.0] |
| 每任务通过率均值 / 标准差 / 最小 / 最大 | 1.0 / 0.0 / 1.0 / 1.0 |
| dev | 80/80 |
| holdout | 40/40 |
| 分类通过率 | bugfix 30/30，feature 30/30，security 20/20，refactor 20/20，editing 20/20 |
| 总输入 tokens | 1,403,859 |
| 其中未缓存输入 | 409,555 |
| 其中缓存读取 | 994,304 |
| 缓存命中率 | 70.83% |
| 输出 tokens | 86,068 |
| 估算成本 | $0.116057 |
| startsSeriesByReason | initial 120（无 change/series 冷启动） |
| loop/tripped | 0 |
| 无效步数（steps - toolResults - turns） | 0 |
| 沙箱拦截 | 0 |
| 单次延迟 p50 / p95 / max | 10,223 ms / 16,990 ms / 35,039 ms |

价格元数据来自 Magpie `/v1/models` 的 `opencode-go/deepseek-v4.1-flash`：input prompt $0.15/M tokens，cache read $0.003/M tokens，output $0.60/M tokens（运行器按该元数据计算成本）。

## 口径说明

- `passRate` 以 run 为单位；`wilson95` 为 120 次 run 的 Wilson 区间。
- `taskPassRate*` 先在每个任务 5 次 run 上求通过率，再跨 24 个任务统计均值和标准差。
- `invalidSteps` 是本地启发式：`max(0, steps - toolResults - turns)`，用于扣除最终回答步；未宣称等价于语义层面的无效步骤。
- `seriesStarts` 统计 `request/header` 中 startsSeries 的 reason；本批任务都在单回合内完成，全部为 `initial`。
- 任务测试文件在每次 run 结束后从数据集原始内容恢复，再执行 oracle，避免通过修改测试作弊。

## 局限

- 这些任务是为校准在线闭环而新建的自包含小型编码任务，不是既有本地 24 项 oracle 清单（后者仍由 `make eval` 运行）。
- 任务难度偏低，120/120 只说明当前模型在简单单文件/双文件改动上稳定，不代表在大型仓库或长程任务上的通过率。
- 未做多臂对比；价格按 Magpie 元数据估算，非账单对账。
- 沙箱拦截计数为 0：本批任务不需要网络或越权路径，安全行为由单元测试与 webfetch gate 覆盖。
