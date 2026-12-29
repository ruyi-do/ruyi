# Diff 与 Revert

`ruyi` 使用 Shadow-Git 快照记录文件变更，并与追加式事件日志配合实现可追溯的回滚。

## 查看差异

在桌面端 Diff 面板中可以查看 Shadow-Git 快照的 unified diff（对应接口 `GET /sessions/{id}/snapshots/diff`）。

## 执行 Revert / Redo

1. **Stage Revert**：暂存需要回滚的区间。
2. **Commit Revert**：正式提交回滚。提交新的 prompt 也会自动 commit 已暂存的 revert。
3. **Cancel Revert**：取消尚未提交的暂存回滚。
4. **Redo**：恢复已回滚的更改。

## 投影语义

已提交的 Revert 会在**模型历史投影**中隐藏对应区间，从而让模型基于回滚后的上下文继续工作；原始 SQLite 事件日志保持不可改写。
