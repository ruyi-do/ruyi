# 自治演进闭环方案与运维指南（Self-Evolution）

本文档是 `ruyi` 软件自治演进闭环的单一事实来源，汇总双环架构、五条硬工程约束、全量文件索引、日常运行与排障手册。

## 一、设计原理与五条硬约束

纯 Prompt 驱动的自我演进在超过 50 轮后通常会因零熵回音室、指标作弊（Goodhart's Law）、贪心爬山熵增和软约束失效而退化。本方案假设模型随时可能偷懒、幻觉或堆砌代码，通过五条机械式硬约束把风险锁死在系统结构中：

1. **确定性外层控制面**：循环调度、工作区隔离、超时强杀进程组（`os.killpg`）、单实例文件锁（`.git/evolve.lock`）、连续失败熔断与每日轮次上限全部由 [`scripts/evolve_loop.py`](../../scripts/evolve_loop.py) 强执行，不依赖 LLM 自觉。
2. **物理隔离与无感合入**：每轮在 `/tmp/ruyi-wt-<ts>` 开独立 `git worktree`；全门禁通过后以 `git update-ref` 原子 fast-forward 到集成分支 `evolve/auto`，全程不切换或污染 `main` 与本地未提交工作区；当 `evolve/auto` 已被合入 `main` 时自动追齐最新 `main`。
3. **不可伪造的外部信号驱动发现**：外环只读发现优先消费 `tests/eval/live/results/dogfood/`、`.probe-out/chaos-failures/`（[`probe/chaos-smoke.sh`](../../probe/chaos-smoke.sh)）与离线/在线评测失败报告，严禁凭空编造需求。
4. **修改权与裁判权物理隔离**：日常演进默认只跑零 API 成本的本地确定性快门禁（`invariants-test` / `host-test` / `kernel-test` / `desktop-test`）；高消耗的盲测与红队重门禁（`make eval-live-gate`）默认关闭自动触发（`heavy_gate_mode: "manual"`），仅在人工显式传 `--with-heavy-gate` 或 `--heavy-gate-only`（如合入 `main` 前或发版前）时运行；宪法守卫、评测题库、提示词与调度脚本全部列入 `immutable_globs` 禁止修改。
5. **强制负代码行减熵轮**：每累计合入 6 轮 `evolve` 自动切入 1 轮 `shrink`，机械校验净删行数必须满足 `deletions > insertions` 且全门禁全绿，持续对抗 AI 的增量堆砌倾向。

## 二、双环状态机与权责边界

调度器按严格优先级自动选定单轮模式：`commits_since_shrink >= 6` → `shrink`；`EVOLUTION.md` 的 `## Open` 为空 → `discover`；其余 → `evolve`。每轮固定经历 5 个可观测阶段：`[1/5 SETUP]` → `[2/5 AGENT]` → `[3/5 AUDIT]` → `[4/5 GATES]` → `[5/5 MERGED]`，全过程逐行流式输出到终端并实时写入 `.git/evolve-logs/latest.log`（静默超过 30 秒自动打印 `[HEARTBEAT]`）。

| 演进类型 | 触发模式 | 自动合入 `evolve/auto` | 人工闸门 |
| :--- | :--- | :--- | :--- |
| 客观信号发现与入队 | `discover` | 是（仅允许修改 `EVOLUTION.md`） | 仅审阅新增 `Proposals` RFC |
| L1–L5 缺陷修复、测试补齐、明确小切片 | `evolve` | 是（≤5 文件、≤150 净增行、过双层门禁） | 定期 `git log main..evolve/auto` 审阅合回 `main` |
| 定期去重与删死代码 | `shrink` | 是（强制 `deletions > insertions`、过双层门禁） | 随 `evolve/auto` 一并审阅 |
| 新产品方向、架构重构、新依赖、改宪法守卫 | `discover` 输出 RFC | 否（写入 `Blocked & Proposals`） | 人工批准并沉淀 ADR 后再拆解入队 |

## 三、方案全量文件索引

| 类别 | 文件 | 职责 |
| :--- | :--- | :--- |
| 控制面脚本 | [`scripts/evolve_loop.py`](../../scripts/evolve_loop.py) | 确定性状态机、worktree 隔离、进程组超时强杀、实时流式 tee、机械 diff 审计、双层门禁路由、Webhook 推送与单实例锁 |
| 硬策略配置 | [`scripts/evolve_policy.json`](../../scripts/evolve_policy.json) | `agent_cmd_template`、爆炸半径、减熵周期、重门禁模式（默认 `manual`）、`immutable_globs` 与熔断阈值 |
| 控制面单测 | [`scripts/test_evolve_loop.py`](../../scripts/test_evolve_loop.py) | 10 项纯离线确定性单测，覆盖模式优先级、宪法路径保护、减熵校验、重门禁手动门控、Webhook 隔离与流式超时强杀 |
| 定时无人值守 | [`scripts/com.ruyi.evolve.plist.tmpl`](../../scripts/com.ruyi.evolve.plist.tmpl)、[`scripts/install-evolve-launchd.sh`](../../scripts/install-evolve-launchd.sh) | macOS `launchd` 后台定时模板与一键 `install / uninstall / status / run-now / render-check` 管理脚本 |
| 角色提示词 | [`code-self.md`](../../code-self.md)、[`discover-self.md`](../../discover-self.md)、[`shrink-self.md`](../../shrink-self.md) | 执行环、只读发现环、强制减熵环提示词（均受 `immutable_globs` 保护） |
| 状态与待办 | [`EVOLUTION.md`](../../EVOLUTION.md)、[`EVOLVE_TODO.md`](../../EVOLVE_TODO.md) | 持久化演进记忆（基线、不变量、`Open`、`Done`、`Proposals`）与上线清单 |
| 外部压力源 | [`probe/chaos-smoke.sh`](../../probe/chaos-smoke.sh)、[`tests/eval/live/tasks_real_repo.json`](../../tests/eval/live/tasks_real_repo.json)、[`tests/eval/live/suites.json`](../../tests/eval/live/suites.json) | 黑盒混沌冒烟脚本与 9 题 SWE-bench 风格真实仓库评测集（含长上下文压缩、异常恢复、跨语言多文件重构） |
| 关联 ADR | [`docs/adr/0008-unified-routing-and-subagent-audit.md`](../adr/0008-unified-routing-and-subagent-audit.md) | 统一 LLM Routing、熔断与非投影子代理审计事件架构决策（已拆解为 `EV-237`–`EV-239`） |

## 四、日常运行与排障命令速查

```sh
# 1. 验证控制面单测与 launchd 模板（零网络、秒级完成）
make evolve-test

# 2. 查看演进计数、worktree、待审阅提交与最近日志
make evolve-status

# 3. 隔离演练与手动运行（实时流式输出）
python3 scripts/evolve_loop.py --dry-run
python3 scripts/evolve_loop.py --rounds 3
python3 scripts/evolve_loop.py --mode discover --rounds 1
python3 scripts/evolve_loop.py --mode shrink --rounds 1

# 3b. 仅在必要时（如合入 main 前）手动触发高消耗盲测重门禁
python3 scripts/evolve_loop.py --heavy-gate-only
python3 scripts/evolve_loop.py --mode evolve --with-heavy-gate

# 4. 另开终端实时跟踪当前日志
tail -f .git/evolve-logs/latest.log

# 5. 测试 Webhook 推送与熔断复位
EVOLVE_WEBHOOK_URL="https://你的webhook" python3 scripts/evolve_loop.py --test-webhook
python3 scripts/evolve_loop.py --reset-breaker --rounds 1

# 6. 审阅并合回 main
git log --stat main..evolve/auto
git merge --no-ff evolve/auto

# 7. 安装或卸载 macOS 每日定时任务
ROUNDS=3 HOUR=3 MINUTE=0 EVOLVE_WEBHOOK_URL="https://你的webhook" \
  bash scripts/install-evolve-launchd.sh install
bash scripts/install-evolve-launchd.sh status
bash scripts/install-evolve-launchd.sh uninstall
```
