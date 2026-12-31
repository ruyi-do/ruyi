# 自治演进闭环方案与运维指南（Self-Evolution）

本文档是 `ruyi` 软件自治演进闭环的单一事实来源，汇总双环架构、五条硬工程约束、三层低成本异步检验金字塔、全量文件索引、日常运行与排障手册。

## 一、设计原理与五条硬约束

纯 Prompt 驱动的自我演进在超过 50 轮后通常会因零熵回音室、指标作弊（Goodhart's Law）、贪心爬山熵增和软约束失效而退化。本方案假设模型随时可能偷懒、幻觉或堆砌代码，通过五条机械式硬约束把风险锁死在系统结构中：

1. **确定性外层控制面**：循环调度、工作区隔离、按模式超时强杀进程组（`os.killpg`）、单实例文件锁（`.git/evolve.lock`）、连续失败熔断与每日轮次上限全部由 [`scripts/evolve_loop.py`](../../scripts/evolve_loop.py) 强执行，不依赖 LLM 自觉。
2. **物理隔离与乐观快合**：每轮在 `/tmp/ruyi-wt-<ts>` 开独立 `git worktree`；本地零成本 L0 门禁全绿后以 `git update-ref` 原子 fast-forward 到集成分支 `evolve/auto`，全程不切换或污染 `main` 与本地未提交工作区；当 `evolve/auto` 已被合入 `main` 时自动追齐最新 `main`。
3. **不可伪造的外部信号驱动发现**：外环只读发现优先消费 `tests/eval/live/results/canary-failures/`、`tests/eval/live/results/dogfood/`、`.probe-out/chaos-failures/`（[`probe/chaos-smoke.sh`](../../probe/chaos-smoke.sh)）与离线/在线评测失败报告，严禁凭空编造需求。
4. **修改权与裁判权物理隔离**：宪法守卫、评测题库、提示词与调度/抽检脚本全部列入 `immutable_globs` 禁止 Agent 修改；演进与高成本在线盲测在物理进程和时间上解耦。
5. **强制负代码行减熵轮**：每累计合入 6 轮 `evolve` 自动切入 1 轮 `shrink`，机械校验净删行数必须满足 `deletions > insertions` 且 L0 门禁全绿，持续对抗 AI 的增量堆砌倾向。

## 二、成本优化与三层检验金字塔（10x 架构）

为兼顾迭代速度、API Token 成本与真实回归检出率，系统采用**「乐观快合 + 异步攒批抽检 + A/B 对照防误杀 + 自动二分踢出 + 失败蒸馏」**三层结构：

| 层级 | 触发方式 | 执行内容 | 耗时 / 成本 | 核心作用 |
| :--- | :--- | :--- | :--- | :--- |
| **L0 免费确定性底座** | 每轮 100% 必跑 | `invariants-test` + 按路径路由的 `host-test` / `kernel-test` / `desktop-test` | 15–90s / **\$0** | 零阻塞快合；Agent 会话内仅跑定向单测，避免双重跑全量浪费上下文 |
| **L1 异步风险抽检（Canary）** | 累积风险积分达标（默认阈值 `60 ± 20%` 抖动）且未超日上限（`2` 次/天） | [`scripts/evolve_canary.py`](../../scripts/evolve_canary.py) 对 `evolve/auto` 一批提交仅编译一次，按“模块相关性 + 历史脆弱度 + 久未覆盖度”动态加权抽 **2 题 × `runs=1`**（1 题 `real-repo` + 1 题 `redteam`，单次上限 `\$0.35`） | 1–3 分钟 / **≤ \$0.70/天** | 攒批摊销成本；失败时在 `main` 同题跑 A/B 对照消灭模型抖动误杀；实锤回归后自动 `git bisect` + 精准 `git revert` 踢出坏提交并落盘 `canary-failures/` |
| **L2 失败蒸馏 & 手动全量** | 失败 trace 自动入队蒸馏；发版/合 `main` 前手动 `--heavy-gate-only` | 修复来自 `canary-failures/`/`dogfood/` 的缺陷时必须沉淀为永久 **\$0** 离线单测或 Replay fixture；发版前按需跑全量 `make eval-live-gate` | 蒸馏后 **\$0**；全量按需 | 同一缺陷绝不二次付费；发版前保留完整盲测背书 |

此外，控制面还实施三项直接省 Token 机制：`EVOLUTION.md` 旧记录定期归档至 [`docs/audit/evolution-archive.md`](../audit/evolution-archive.md) 保持上下文精简；`evolve` 模式自动把队列首条任务作为 `[ASSIGNED_TASK]` 置顶喂单；`scripts/evolve_policy.json` 支持 `agent_cmd_by_mode` 与 `round_timeout_by_mode`（`discover`/`shrink` 300s、`evolve` 600s），可为轻量模式绑定更低成本模型。

## 三、双环状态机与权责边界

调度器按严格优先级自动选定单轮模式：`commits_since_shrink >= 6` → `shrink`；`EVOLUTION.md` 的 `## Open` 为空 → `discover`；其余 → `evolve`。每轮固定经历 5 个可观测阶段：`[1/5 SETUP]` → `[2/5 AGENT]` → `[3/5 AUDIT]` → `[4/5 GATES]` → `[5/5 MERGED]`，全过程逐行流式输出到终端并实时写入 `.git/evolve-logs/latest.log`（静默超过 30 秒自动打印 `[HEARTBEAT]`）。

| 演进类型 | 触发模式 | 自动合入 `evolve/auto` | 人工闸门 |
| :--- | :--- | :--- | :--- |
| 客观信号发现与入队 | `discover` | 是（仅允许修改 `EVOLUTION.md`） | 仅审阅新增 `Proposals` RFC |
| L1–L5 缺陷修复、测试补齐、明确小切片 | `evolve` | 是（≤5 文件、≤150 生产净增行、过 L0 门禁） | 异步 Canary 守卫 + 定期 `git log main..evolve/auto` 审阅合回 `main` |
| 定期去重与删死代码 | `shrink` | 是（强制 `deletions > insertions`、过 L0 门禁） | 随 `evolve/auto` 一并审阅 |
| 新产品方向、架构重构、新依赖、改宪法守卫 | `discover` 输出 RFC | 否（写入 `Blocked & Proposals`） | 人工批准并沉淀 ADR 后再拆解入队 |

## 四、方案全量文件索引

| 类别 | 文件 | 职责 |
| :--- | :--- | :--- |
| 主控调度器 | [`scripts/evolve_loop.py`](../../scripts/evolve_loop.py) | 确定性状态机、精准喂单、按模式模型/超时路由、worktree 隔离、进程组超时强杀、实时流式 tee、机械 diff 审计、L0 门禁与风险积分累加 |
| 异步抽检器 | [`scripts/evolve_canary.py`](../../scripts/evolve_canary.py) | 风险积分随机触发、日预算硬封顶、动态加权抽题、`main` 同题 A/B 对照、自动 `git bisect` + `git revert` 与失败蒸馏落盘 |
| 硬策略配置 | [`scripts/evolve_policy.json`](../../scripts/evolve_policy.json) | `agent_cmd_template` / `agent_cmd_by_mode`、按模式超时、爆炸半径、减熵周期、`canary` 预算与题池、重门禁模式（默认 `manual`）、`immutable_globs` 与熔断阈值 |
| 控制面单测 | [`scripts/test_evolve_loop.py`](../../scripts/test_evolve_loop.py)、[`scripts/test_evolve_canary.py`](../../scripts/test_evolve_canary.py) | 纯离线确定性单测，覆盖主控安全不变量、重门禁手动门控、风险积分、动态抽题、二分定位与安全回滚 |
| 定时无人值守 | [`scripts/com.ruyi.evolve.plist.tmpl`](../../scripts/com.ruyi.evolve.plist.tmpl)、[`scripts/install-evolve-launchd.sh`](../../scripts/install-evolve-launchd.sh) | macOS `launchd` 后台定时模板与一键 `install / uninstall / status / run-now / render-check` 管理脚本 |
| 角色提示词 | [`code-self.md`](../../code-self.md)、[`discover-self.md`](../../discover-self.md)、[`shrink-self.md`](../../shrink-self.md) | 执行环、只读发现环、强制减熵环提示词（含定向验证与 Trace 蒸馏约束，均受 `immutable_globs` 保护） |
| 状态与归档 | [`EVOLUTION.md`](../../EVOLUTION.md)、[`docs/audit/evolution-archive.md`](../audit/evolution-archive.md)、[`EVOLVE_TODO.md`](../../EVOLVE_TODO.md) | 精简持久化演进记忆、历史归档与上线清单 |
| 外部压力源 | [`probe/chaos-smoke.sh`](../../probe/chaos-smoke.sh)、[`tests/eval/live/tasks_real_repo.json`](../../tests/eval/live/tasks_real_repo.json)、[`tests/eval/live/suites.json`](../../tests/eval/live/suites.json) | 黑盒混沌冒烟脚本与 9 题 SWE-bench 风格真实仓库评测集 |
| 关联 ADR | [`docs/adr/0008-unified-routing-and-subagent-audit.md`](../adr/0008-unified-routing-and-subagent-audit.md) | 统一 LLM Routing、熔断与非投影子代理审计事件架构决策（已拆解为 `EV-237`–`EV-239`） |

## 五、日常运行与排障命令速查

```sh
# 1. 验证控制面与抽检器全部离线单测 + launchd 模板（零网络、秒级完成）
make evolve-test

# 2. 查看演进计数、风险积分、worktree、待审阅提交与最近日志
make evolve-status

# 3. 隔离演练与日常 L0 快合演进（零在线 API 门禁成本，实时流式输出）
python3 scripts/evolve_loop.py --dry-run
python3 scripts/evolve_loop.py --rounds 3
python3 scripts/evolve_loop.py --mode discover --rounds 1
python3 scripts/evolve_loop.py --mode shrink --rounds 1

# 4. 异步风险抽检（查看抽检计划 / 按风险积分触发 / 强制抽检 2 题）
make evolve-canary-dry
make evolve-canary
python3 scripts/evolve_canary.py --force

# 5. 仅在合入 main 或发版前手动触发全量盲测重门禁
python3 scripts/evolve_loop.py --heavy-gate-only

# 6. 另开终端实时跟踪当前日志
tail -f .git/evolve-logs/latest.log

# 7. 测试 Webhook 推送与熔断复位
EVOLVE_WEBHOOK_URL="https://你的webhook" python3 scripts/evolve_loop.py --test-webhook
python3 scripts/evolve_loop.py --reset-breaker --rounds 1

# 8. 审阅并合回 main
git log --stat main..evolve/auto
git merge --no-ff evolve/auto

# 9. 安装或卸载 macOS 每日定时任务
ROUNDS=3 HOUR=3 MINUTE=0 EVOLVE_WEBHOOK_URL="https://你的webhook" \
  bash scripts/install-evolve-launchd.sh install
bash scripts/install-evolve-launchd.sh status
bash scripts/install-evolve-launchd.sh uninstall
```
