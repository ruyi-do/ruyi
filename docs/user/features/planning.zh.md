# 规划：计划步骤（Plan）与计划模式

`ruyi` 用 `plan` 工具把多步工作的**结构化方案**发布为事件日志中的 `plan/updated`，由桌面端渲染为 Plan 卡片；它与 `todo` 执行清单、只读的 `plan` 模式配合完成规划闭环。

## `todo` 与 `plan` 的区别

- **`todo`（执行清单）**：记录要做的具体事项及进度，模型边执行边更新状态，详见 [智能体工具：任务规划（`todo`）](./agent-tools.zh.md)。
- **`plan`（结构化计划）**：表达处理问题的整体方法、阶段与步骤顺序；每次调用替换整份计划，可选 `explanation` 说明取舍理由。

两者都可以在多步任务中使用：先用 `plan` 发布方案，再用 `todo` 跟踪执行进度，并随进展更新各自状态。

## `plan` 工具

`plan` 工具参数是一个对象：`steps` 为必填数组，每项包含 `content`（步骤说明）与 `status`（`pending`、`in_progress`、`completed`）；`explanation` 为可选字符串。每次调用都会整体替换上一份计划，传入空数组 `steps: []` 表示清除计划。

内核校验以下限制，非法参数返回 `INVALID_ARGS` 工具错误且不写入 `plan/updated` 事件：

- `steps` 最多 30 项；
- 每项 `content` 去除首尾空白后非空，且不超过 2000 字节；
- 每项 `status` 只能是 `pending`、`in_progress` 或 `completed`；
- `explanation` 可选，去除首尾空白后不超过 4000 字节；空白可视为未提供。

## 事件与桌面端渲染

校验通过后，内核写入非 surface 的 `plan/updated` 事件，数据包含 `steps`（每项为 `content` 与 `status`）、可选的 `explanation` 以及当前 `turn`。该工具不需要 Capability Token，也不会发起任何 EHABI 文件或 Shell 效果，只追加事件日志。

模型在工具结果中收到简洁的勾选清单，例如 `Plan updated (1/3 completed):` 后跟 `- [x] ...`、`- [>] ...`、`- [ ] ...`；清空计划时返回 `Plan cleared (0 steps).`。

桌面端 `EventProjector` 监听 `plan/updated`（与 `todo/updated` 共用 Plan 卡片），按 `steps` 中的 `content` 与 `status` 渲染标题为 `Plan (已完成/总数)` 的列表，并随最新事件就地更新卡片。步骤状态会显示为已完成、进行中或待处理图标，`explanation` 作为方案说明展示在步骤上方。

## 在计划模式（`plan` 模式）中使用

`plan` 模式是只读预设：禁止写类工具与 `shell.exec`，用于调研和方案制定，细节见 [审批、模式与沙箱](./approvals-sandbox.zh.md)。在该模式下模型仍可调用 `plan` 工具发布或修订计划，把结构化步骤写入会话时间线供审阅。

推荐流程：切换到 `plan` 模式 → 调研并用 `plan` 发布步骤与 `explanation` → 用户在 Plan 卡片上点击 **批准并构建 / Approve & build** → 桌面端先调用 `/sessions/{id}/mode` 写入 `policy/set` 并切换到 `build`，再自动发送继续执行的消息 → 执行时用 `todo` 跟踪进度，并按实际进展更新 `plan` 的步骤状态。

仍可手动通过模式菜单或 `/build` 切换到 `build` 后再输入消息。若自动续跑消息提交失败，错误会保留在输入区以便重试，不会在 `plan` 模式下执行写入。
