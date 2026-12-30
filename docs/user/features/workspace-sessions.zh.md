# 工作区与会话

## 工作区

工作区定义当前会话允许访问的根目录。选择工作区后，读写与 Shell 操作均受该目录的硬边界约束（工作区外路径会被内核与宿主双重拒绝）。

## 会话模式

创建会话时可选择以下三种运行模式之一：

| 模式 | 用途 |
| :--- | :--- |
| `real` | 正常调用模型并受控执行工具与副作用 |
| `dry-run` | 演练流程，不执行真实外部副作用 |
| `replay` | 基于已有事件日志进行回放 |

## 会话生命周期

- 支持 **Resume**（恢复）、**Fork**（分叉）、**Archive**（归档）与 **Delete**（删除），以及多会话切换。
- 宿主/内核异常退出后，执行 Resume 会触发幂等恢复：闭合中断的 turn、对账未结算 Effect，且不自动重派副作用。

## Worktree 会话隔离

新建会话弹窗打开「Worktree isolation」开关后，宿主在 `~/.ruyi/worktrees/<sessionId>` 为该会话创建独立 Git Worktree 与分支（`ruyi/wt-<sessionId>`，可用 `worktreeBase` 指定基线）。每个 Worktree 有独立索引与 Shadow-Git 快照，同一仓库的多个会话因此可以并行修改同名文件而互不影响；侧栏与顶栏显示分支与 dirty 徽标。

- `GET /sessions/{id}/worktree` 查询分支、未提交变更数与 ahead/behind；`GET /worktrees` 列出全部受管 Worktree。
- `POST /sessions/{id}/worktree/remove` 安全移除，有未提交变更时返回 409 `WORKTREE_DIRTY`，需显式 `{"force": true}`。
- `DELETE /sessions/{id}?cleanupWorktree=true` 与 `POST /sessions/{id}/archive` 的 `cleanupWorktree` 字段可在归档/删除会话时顺带清理 Worktree（未提交变更同样被拒绝）。

## Worktree 合并回基线（Handoff）

在 Worktree 会话的 Diff 面板提交更改后，当分支领先基线提交时会出现 **合并回 <基线分支>** 按钮（对应 `POST /sessions/{id}/worktree/merge`，可选 `{"message": "..."}`）。

- 合并由宿主执行，采用 `--no-ff` 合并提交，并写入审计事件 `git/merged`；桌面端不直接运行 `git`。
- 前置条件：Worktree 与主仓库都必须没有未提交改动（分别返回 409 `WORKTREE_DIRTY` / `MAIN_WORKTREE_DIRTY`），主仓库需检出在创建 Worktree 时记录的基线分支（否则 409 `NOT_ON_BASE_BRANCH`），且分支相对基线有领先提交（否则 409 `NOTHING_TO_MERGE`）。
- 宿主在触碰主工作区前用 `git merge-tree` 预检冲突；存在冲突返回 409 `MERGE_CONFLICT` 且主仓库保持原状。
- 合并成功不会自动删除 Worktree；确认不再需要后可再安全移除。`dry-run`/`replay` 会话禁止执行 Git 写操作。

## 会话时间线

时间线展示流式文本、可折叠的 Reasoning 块、工具调用卡片与执行结果。所有历史内容均由 `ruyi-host` 的 SQLite 追加式事件日志投影而来，桌面端不持久化副本。
