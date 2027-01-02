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

`plan` 模式是只读预设：禁止写类工具与 `shell.exec`，用于调研和方案制定，细节见 [审批、模式与沙箱](./approvals-sandbox.zh.md)。在该模式下模型可调用 `plan` 工具发布或修订计划，并在方案就绪时调用 `exit_plan` 请求用户批准退出 `plan` 模式。

## `exit_plan` 内核原语

`exit_plan` 是模型可调用的独立工具（不是伪造的用户续跑消息）。参数为可选对象：`summary`（可选字符串，去除首尾空白后最长 4000 字节）作为本次提交的实现范围说明。工具参数不是合法 JSON 对象或 `summary` 超长时返回 `INVALID_ARGS` 工具错误；非 `plan` 预设调用时直接返回 `NOT_IN_PLAN_MODE` 工具错误，**不会**发起审批。

执行流程（模型主动提交）：

1. 内核通过现有 `permission.ask` 发起审批（`toolName` 为 `exit_plan`、`action` 为 `plan.exit`、`resource` 为 `plan`，不带 `suggestedRule`，因此不会写入项目允许规则）；EHABI 方法总数不变。
2. 桌面审批 Dock 将其渲染为 **批准计划并开始构建** 卡片，提供 **Allow Once** 与拒绝/取消操作，不展示保存规则按钮。
3. 用户批准时，宿主 `RespondApproval` 在**同一批次**事件写入中同时追加 `approval/decided` 与 `policy/set`（`key=preset`、`value=build`），并返回更新后的 `policyDigest`；`DryRun` 模拟批准同样写入策略变更，`Replay` 按录制的审批结果复现策略切换。在审批尚未回应期间，内核仍保持 `plan` 只读约束。
4. 内核收到 `allowed-once` 后调用 `policy.get` 复核 `preset` 已切换为 `build` 并刷新 `policyDigest`，随后返回工具成功结果，**在当前 `run_turn` 回合内继续执行**实现步骤（不开启新 turn、不追加任何 `user/message`）；后续写工具的能力令牌立即使用新 preset 与匹配的 `policyDigest`。若宿主策略未切换到 `build`，工具返回 `PRESET_TRANSITION_FAILED` 并保持只读。
5. 用户拒绝或取消时，宿主不写 `policy/set`，内核返回 `PLAN_APPROVAL_REJECTED` 或 `PLAN_APPROVAL_CANCELLED` 工具错误，预设保持 `plan`，模型在同一回合内收到反馈后用 `plan` 修订方案并可再次调用 `exit_plan`（重复无进展调用仍受防循环护栏约束）。

## 回合结束后的手动批准按钮

若模型在 `plan` 模式下只发布了 Plan 卡片就结束回合（没有调用 `exit_plan`），桌面 Plan 卡片仍提供 **批准并构建 / Approve & build** 按钮。点击后桌面调用 `POST /sessions/{id}/control`（`control` 为 `plan.approve`），由宿主统一完成：确认内核二进制可用且当前预设为 `plan`（否则返回 503 `KERNEL_UNAVAILABLE` 或 409 `NOT_IN_PLAN_MODE`）；若已有待处理的 `exit_plan` 审批则返回 409 `PLAN_APPROVAL_PENDING`，避免与审批卡并发双击。前端在已有待审批项期间也会隐藏该按钮。

检查通过后，宿主（必要时先拉起会话内核）先写入 `policy/set` 切换到 `build`，再以 `source.kind = "plan-approve"` 的内部输入入队续跑指令。内核把它标记为 `source.kind = "plan-approve"` 的 `user/message` 供模型上下文读取，但桌面 `EventProjector` 将其渲染为系统提示「已批准计划 · 已切换到构建」，不显示为伪造的用户气泡。该控制接口失败时桌面恢复 `planApprovalPending=false` 并显示错误提示，不会清空输入框草稿。

仍可手动通过模式菜单或 `/build` 切换到 `build` 后再输入消息。
