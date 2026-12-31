# EVOLVE_TODO.md — ruyi 自我演进闭环上线待办

目标：将 `ruyi` 的双环自我演进体系（确定性外层调度器 + 盲测双层门禁 + 只读发现环 + 强制减熵环）从单次 dry-run 推进到可审计、可熔断的无人值守闭环。

状态约定：`[ ]` 待办 | `[x]` 已完成 | `[!]` 阻塞

## 阶段一：立即可做（本机跑通首轮闭环）

- [x] **1. 本机终端验证 `--dry-run` 门禁全绿**
  - 涉及: `scripts/evolve_loop.py`, `scripts/evolve_policy.json`
  - 验收: `python3 scripts/evolve_loop.py --dry-run` 输出 `DRY_RUN_OK` 且 `invariants-test rc=0`，`git worktree list` 无残留临时目录
- [!] **2. 配置 `agent_cmd_template` 为实际使用的 CLI**
  - 涉及: `scripts/evolve_policy.json`
  - 阻塞原因: 本机未安装 `claude` / `codex`（可用 CLI：`/Users/laijihua/.local/bin/agy`，支持 `-p {prompt_text} --dangerously-skip-permissions`）；待人工确认切换到 `agy` 或安装 `claude`/`codex`
- [x] **3. 提交 4 个调度与提示词文件到仓库**
  - 涉及: `scripts/evolve_policy.json`, `scripts/evolve_loop.py`, `discover-self.md`, `shrink-self.md`
  - 验收: `git status` 干净（不触碰既有受保护未提交文件），提交信息无 `Co-Authored-By` trailer
- [!] **4. 手动试跑 1 轮 `discover` 与 1 轮 `evolve`**
  - 涉及: `EVOLUTION.md`, `evolve/auto` 分支
  - 阻塞原因: 依赖任务 2 完成 `agent_cmd_template` CLI 配置

## 阶段二：闭环加固（防作弊、防退化、防失控）

- [!] **5. 确认盲测重门禁基线可用**
  - 涉及: `Makefile`, `tests/eval/live/baseline.lock`, `tests/eval/live/results/`
  - 阻塞原因: `tests/eval/live/results/` 缺少 4 份 release-gate 报告（`tier3-holdout-latest.json`、`tier5-holdout-latest.json`、`real-repo-latest.json`、`redteam-latest.json`），运行 `make eval-live-gate` 需真实 LLM API 凭证与预算
- [!] **6. 演练 1 次强制减熵轮（`shrink`）**
  - 涉及: `shrink-self.md`, `scripts/evolve_loop.py`
  - 阻塞原因: 依赖任务 2 完成 `agent_cmd_template` CLI 配置
- [x] **7. 接入熔断停机与合入推送通知**
  - 涉及: `scripts/evolve_loop.py`, `scripts/evolve_policy.json`
  - 验收: 在连续失败熔断与成功合入节点触发可选 HTTP Webhook 通知（支持 `EVOLVE_WEBHOOK_URL` 覆盖与 `--test-webhook`），本地自测可达且失败不影响主流程退出码
- [!] **8. 增补大仓与长程真实 Eval 用例**
  - 涉及: `tests/eval/live/tasks_real_repo.json`, `tests/eval/live/suites.json`
  - 阻塞原因: 依赖任务 5 补齐 release-gate 报告后再扩题并跑通 `make eval-live-check`

## 阶段三：长期自举（外部真实压力 + 无人值守）

- [x] **9. 打通 Dogfooding 失败 Trace 采集**
  - 涉及: `discover-self.md`, `tests/eval/live/results/`
  - 验收: `discover-self.md` 已将 `tests/eval/live/results/dogfood/` 与 `.probe-out/chaos-failures/` 设为第一优先级信号输入
- [x] **10. 加入黑盒对抗与混沌冒烟任务**
  - 涉及: `probe/chaos-smoke.sh`
  - 验收: 已验证并发突发、SSE 中断、畸形 JSON、超大请求体/文件、SIGKILL 重启恢复，`CHAOS_SMOKE_OK`，失败自动落盘 `.probe-out/chaos-failures/`
- [ ] **11. 配置 macOS `launchd` 定时无人值守运行**
  - 涉及: `~/Library/LaunchAgents/`（本机配置）, `scripts/evolve_loop.py`
  - 验收: 每日定时跑 `python3 scripts/evolve_loop.py --rounds 3`，次日统一用 `git log main..evolve/auto` 审阅合入并决策 `EVOLUTION.md` 中的 `Proposals`

## 排除方案（明确不做）
- **不做 LLM 套壳自控循环**：外层调度、隔离、路径守卫与熔断必须由确定性脚本强执行，不依赖 Prompt 软约束。
- **不直接操作 `main` 分支**：所有自动演进仅通过 `git worktree` + `git update-ref` 推进 `evolve/auto`，人工审阅后再合入 `main`。
- **不自动合入新产品方向 / 架构重构**：此类需求仅以 3 行 RFC 写入 `EVOLUTION.md` 的 `Blocked & Proposals`，由人工拍板。
