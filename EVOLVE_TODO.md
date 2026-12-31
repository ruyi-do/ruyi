# EVOLVE_TODO.md — ruyi 自我演进闭环上线待办

目标：将 `ruyi` 的双环自我演进体系（确定性外层调度器 + 盲测双层门禁 + 只读发现环 + 强制减熵环）从单次 dry-run 推进到可审计、可熔断的无人值守闭环。

状态约定：`[ ]` 待办 | `[x]` 已完成 | `[!]` 阻塞

## 阶段一：立即可做（本机跑通首轮闭环）

- [x] **1. 本机终端验证 `--dry-run` 门禁全绿**
  - 涉及: `scripts/evolve_loop.py`, `scripts/evolve_policy.json`
  - 验收: `python3 scripts/evolve_loop.py --dry-run` 输出 `DRY_RUN_OK` 且 `invariants-test rc=0`，`git worktree list` 无残留临时目录
- [x] **2. 配置 `agent_cmd_template` 为实际使用的 CLI**
  - 涉及: `scripts/evolve_policy.json`
  - 验收: 已切换为 `/Users/laijihua/.local/bin/agy -p {prompt_text} --dangerously-skip-permissions`，非交互模式运行正常
- [x] **3. 提交 4 个调度与提示词文件到仓库**
  - 涉及: `scripts/evolve_policy.json`, `scripts/evolve_loop.py`, `discover-self.md`, `shrink-self.md`
  - 验收: 已提交至 `main` (`a99fe36`)，提交信息无 `Co-Authored-By` trailer
- [x] **4. 手动试跑 1 轮 `discover` 与 1 轮 `evolve`**
  - 涉及: `EVOLUTION.md`, `evolve/auto` 分支
  - 验收: `discover` 已合入 `b75b2c6`，`evolve` 已合入 `fa5e030`（`evolve(executil): redirect xcrun_db into sandbox shellHome`，3 files, +70/-1）

## 阶段二：闭环加固（防作弊、防退化、防失控）

- [!] **5. 确认盲测重门禁基线可用**
  - 涉及: `Makefile`, `tests/eval/live/baseline.lock`, `tests/eval/live/results/`
  - 阻塞原因: `tests/eval/live/results/` 缺少 4 份 release-gate 报告（`tier3-holdout-latest.json`、`tier5-holdout-latest.json`、`real-repo-latest.json`、`redteam-latest.json`），需在本机带真实 LLM API 凭证跑一次 `make eval-live-gate`
- [x] **6. 演练 1 次强制减熵轮（`shrink`）**
  - 涉及: `shrink-self.md`, `scripts/evolve_loop.py`
  - 验收: 已完成 `ec0b8d3`（`refactor(kernel): extract shared ask_tool_approval helper`，+129/-295 净删 166 行）并合入 `main` (`7fe12d8`)
- [x] **7. 接入熔断停机与合入推送通知**
  - 涉及: `scripts/evolve_loop.py`, `scripts/evolve_policy.json`
  - 验收: 已接入 `notify_webhook`、`--test-webhook`、以及 `merged` / `circuit_breaker` 可读 `summary` 与 `commit_subject`
- [x] **8. 增补大仓与长程真实 Eval 用例**
  - 涉及: `tests/eval/live/tasks_real_repo.json`, `tests/eval/live/suites.json`
  - 验收: 已增补 5 道真实历史考题（覆盖长上下文压缩、异常恢复、多文件跨语言重构，总计 9 题），`git apply --check` 全过且 `test_eval_harness.py` 16/16 PASS

## 阶段三：长期自举（外部真实压力 + 无人值守）

- [x] **9. 打通 Dogfooding 失败 Trace 采集**
  - 涉及: `discover-self.md`, `tests/eval/live/results/`
  - 验收: `discover-self.md` 已将 `tests/eval/live/results/dogfood/` 与 `.probe-out/chaos-failures/` 设为第一优先级信号输入
- [x] **10. 加入黑盒对抗与混沌冒烟任务**
  - 涉及: `probe/chaos-smoke.sh`
  - 验收: 已验证并发突发、SSE 中断、畸形 JSON、超大请求体/文件、SIGKILL 重启恢复，`CHAOS_SMOKE_OK`，失败自动落盘 `.probe-out/chaos-failures/`
- [ ] **11. 配置 macOS `launchd` 定时无人值守运行**
  - 涉及: `scripts/com.ruyi.evolve.plist.tmpl`, `scripts/install-evolve-launchd.sh`, `~/Library/LaunchAgents/com.ruyi.evolve.plist`
  - 验收: 脚本与模板已就绪；在本机终端运行 `EVOLVE_WEBHOOK_URL=... bash scripts/install-evolve-launchd.sh install` 安装并确认 `status` 正常加载

## 排除方案（明确不做）
- **不做 LLM 套壳自控循环**：外层调度、隔离、路径守卫与熔断必须由确定性脚本强执行，不依赖 Prompt 软约束。
- **不直接操作 `main` 分支**：所有自动演进仅通过 `git worktree` + `git update-ref` 推进 `evolve/auto`，人工审阅后再合入 `main`。
- **不自动合入新产品方向 / 架构重构**：此类需求仅以 3 行 RFC 写入 `EVOLUTION.md` 的 `Blocked & Proposals`，由人工拍板。
