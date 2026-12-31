# 持久目标（Goal）

模型调用 `goal` 工具为长任务设置持久目标，内核写入非 surface 的 `goal/updated` 事件。会话恢复与后续回合会从日志折叠出目标状态，无需重复声明。

## 工具参数

- `action: "set"`：需要 `text`（去除首尾空白后非空，最长 4000 字节）与可选 `maxRounds`（1–20，默认 5）。设置后目标生效、轮次归零。
- `action: "complete"`：把目标标记为完成，保留目标文本与当前轮次；之后的结束请求不再触发自动续跑。
- `action: "clear"`：放弃目标，清空目标文本并保留当前轮次。
- 非法参数返回 `INVALID_ARGS` 工具错误，不写入 `goal/updated` 事件。

`goal/updated` 数据包含 `goal`、`active`、`rounds`、`maxRounds` 与 `turn`。

## 自动续跑

当模型以 `stop` 准备结束回合且目标仍为 active、`rounds < maxRounds` 时，若校验闸门已通过或无需校验，内核把 `rounds` 加 1、写入新的 `goal/updated`，并追加一条 `[goal] Continue working toward the goal: ...` 策略提示后继续推理。续跑沿用长度截断续写的状态迁移路径，不设步数硬上限；仅当显式开启的时间或 token 预算耗尽时以 `budget` 结束回合。达到 `maxRounds` 后允许正常结束。模型调用 `complete` 或 `clear` 后目标失效，下一次 `stop` 正常结束。

## 用户停止目标

桌面端目标条在 active 目标旁提供 **停止目标 / Stop goal** 操作。点击后客户端调用 `POST /sessions/{id}/control` 并发送 `{"control":"goal.clear"}`，宿主立即追加一条 `goal/updated`（目标文本清空、`active: false`，保留当前轮次与上限）使界面和日志同步，同时把控制输入排入内核队列。内核在每次判断是否自动续跑前会重读事件日志中的目标状态，因此即使当前回合正在运行，也会在本次 `stop` 后结束，而不会继续跑满 `maxRounds`。重复停止请求是幂等的，不会追加重复的清除事件。

## 暂停与恢复目标

桌面端目标条对进行中的目标还提供 **暂停目标 / Pause goal**（`{"control":"goal.pause"}`）与 **恢复目标 / Resume goal**（`{"control":"goal.resume"}`）。暂停时宿主追加 `goal/updated`（`active: true`、`paused: true`，保留目标文本与轮次），事件日志与界面同步显示“目标已暂停”；`paused` 为真时内核在回合结束时不会自动插入续跑提示，当前回合正常收尾。恢复时写入 `paused: false`，下一次回合结束若轮次未达上限则恢复自动续跑。暂停/恢复同样在续跑判断前由内核重读日志生效，重复请求幂等；`complete`、`clear` 与新的 `set` 都会把 `paused` 复位为 false。

## 系统提示

系统提示会引导模型：对长多步目标使用 `goal` 工具持久化目标，并在完成时标记完成。
