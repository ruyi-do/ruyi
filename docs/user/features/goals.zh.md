# 持久目标（Goal）

模型调用 `goal` 工具为长任务设置持久目标，内核写入非 surface 的 `goal/updated` 事件。会话恢复与后续回合会从日志折叠出目标状态，无需重复声明。

## 工具参数

- `action: "set"`：需要 `text`（去除首尾空白后非空，最长 4000 字节）与可选 `maxRounds`（1–20，默认 5）。设置后目标生效、轮次归零。
- `action: "complete"`：把目标标记为完成，保留目标文本与当前轮次；之后的结束请求不再触发自动续跑。
- `action: "clear"`：放弃目标，清空目标文本并保留当前轮次。
- 非法参数返回 `INVALID_ARGS` 工具错误，不写入 `goal/updated` 事件。

`goal/updated` 数据包含 `goal`、`active`、`rounds`、`maxRounds` 与 `turn`。

## 自动续跑

当模型以 `stop` 准备结束回合且目标仍为 active、`rounds < maxRounds` 时，若校验闸门已通过或无需校验，内核把 `rounds` 加 1、写入新的 `goal/updated`，并追加一条 `[goal] Continue working toward the goal: ...` 策略提示后继续推理。续跑沿用长度截断续写的状态迁移路径，并继续遵守步数硬上限，以及已启用的时间与 token 预算；硬上限或已启用预算耗尽时以 `budget` 结束回合。达到 `maxRounds` 后允许正常结束。模型调用 `complete` 或 `clear` 后目标失效，下一次 `stop` 正常结束。

## 系统提示

系统提示会引导模型：对长多步目标使用 `goal` 工具持久化目标，并在完成时标记完成。
