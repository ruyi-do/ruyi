# Diff 与 Revert

`ruyi` 使用 Shadow-Git 快照记录文件变更，并与追加式事件日志配合实现可追溯的回滚。

## 查看差异

在桌面端 Diff 面板中可以查看 Shadow-Git 快照的 unified diff（对应接口 `GET /sessions/{id}/snapshots/diff`）。

## 单 Hunk 回滚

在 Diff 面板的 hunk 上点击回滚会调用宿主接口 `POST /sessions/{id}/diff/revert-hunk`（请求体 `{path, patch}`），由宿主校验相对路径收口（拒绝 traversal、symlink 逃逸与 `.git`/`.ssh` 等敏感目录）、记录审计事件并执行反向补丁；`dry-run` 与 `replay` 模式只做校验不写盘。桌面端不再自行调用 `git apply --reverse`。

## 执行 Revert / Redo

1. **Stage Revert**：暂存需要回滚的区间。
2. **Commit Revert**：正式提交回滚。提交新的 prompt 也会自动 commit 已暂存的 revert。
3. **Cancel Revert**：取消尚未提交的暂存回滚。
4. **Redo**：恢复已回滚的更改。

## 投影语义

已提交的 Revert 会在**模型历史投影**中隐藏对应区间，从而让模型基于回滚后的上下文继续工作；原始 SQLite 事件日志保持不可改写。

## 提交工作区更改

验收通过后，可在 Diff 面板底部点击 **提交更改**（`Commit changes`）填写提交信息；提交由宿主执行，桌面端不再自行调用 `git`。

- `POST /sessions/{id}/git/commit`（请求体 `{"message": "...", "paths": ["a.txt"]}`；`paths` 省略时提交该会话工作区内的全部未提交改动，指定时只提交列出的工作区相对路径）。
- 宿主使用受控 Git 调用，禁用仓库 hooks，拒绝越界路径（`PATH_DENIED`），无改动时返回 409 `NOTHING_TO_COMMIT`；`dry-run`/`replay` 会话返回 409 `SESSION_READ_ONLY`，不会改动工作区。
- 成功后写入审计事件 `git/committed`，返回 `{commit, branch, message, files}`。

如果当前会话位于 [Worktree 会话隔离](./workspace-sessions.zh.md#worktree-会话隔离)，可先完成提交，再在 Diff 面板点击 **合并回 <基线分支>**（`POST /sessions/{id}/worktree/merge`），由宿主把 `ruyi/wt-<sessionId>` 分支合并回创建时的基线分支，并写入审计事件 `git/merged`。
