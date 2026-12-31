# 校验闸门（Verify Gate）

校验闸门用于在模型修改工作区文件后、准备结束回合前自动运行一条宿主配置的校验命令（例如测试或类型检查）。命令失败时，宿主把失败输出作为 `[verify]` 提示交还给模型继续修复，最多校验 2 次；全部失败后仍允许结束，但会留下明确的失败提示，供最终摘要如实说明。

## 配置

在 `$RUYI_HOME/ruyi.json`（未设置 `RUYI_HOME` 时默认 `~/.ruyi/ruyi.json`）的顶层添加可选字段 `verifyCommand`，值为由 `/bin/sh -c` 执行的 shell 命令：

```json
{
  "verifyCommand": "go test ./..."
}
```

`verifyCommand` 省略、为空或只有空白时，校验闸门默认关闭，已有会话与测试行为不变。宿主启动时读取该配置并下发给每个会话（初始化结果中的 `verifyEnabled` 告知内核是否启用）。**热更新**：宿主在每次 `policy.get`（含每回合开始与每次模型调用后的步边界）以及每次校验执行前都会重新读取 `ruyi.json` 中的 `verifyCommand`，因此修改配置无需重启宿主或内核——把值改成非空命令后，下一回合（或当前回合的下一个步边界）即启用校验；把它显式设为 `""` 则立即禁用；删除该字段则回退到启动时的值。内核会在步边界刷新持有的 `verifyEnabled`，所以会话中途开启也能按新配置触发校验。

## 何时运行

只有同时满足三个条件时才会在回合结束前触发校验：宿主配置了 `verifyCommand`；本回合内至少有一次成功的 `write`、`edit` 或 `patch` 工具结果（失败的写入、`memory` 工具和只读工具都不计入）；模型以正常的 `stop` 结束回复且没有待执行的工具调用。只读问答、没有改文件的回合不会运行校验命令。

校验发生在模型给出最终回复之后、回合真正结束之前。命令退出码为 0 时回合正常结束；退出码非零或超时视为校验失败。

## 沙箱与限制

校验复用 `shell.exec` 的 `op: "verify"` 通道，由内核携带一次性 `ShellExec` 能力令牌（`op=verify`、`resource=verify`、`write=false`、正常 `policyDigest`）调用宿主，不需要交互式审批，也不依赖 shell 的 savedRule。

- **沙箱**：命令通过与普通 Shell 相同的 Seatbelt（macOS）或 `bwrap`（Linux）沙箱运行，工作目录固定为会话主工作区根目录，`HOME`/`TMPDIR` 指向临时目录。
- **输出上限**：合并 stdout 与 stderr，只保留前 32 KiB，超出部分标记为截断。
- **超时**：默认 120 秒，超时后会终止命令并报告超时。
- **审计**：每次校验都会记录 `effect/intent`（`ShellExec`，能力范围 `op=verify`、`resource=verify`、`write=false`）与 `effect/outcome`，失败时记录 `VERIFY_FAILED` 或 `VERIFY_TIMEOUT`。

## 失败提示与重试

校验失败时，内核向事件日志追加一条 `user/message`（`source.kind = "policy-notice"`）并作为用户消息注入模型上下文，内容形如：

```text
[verify] command failed (exit 7):
failing-out
Fix the failures before finishing.
```

随后内核开启新一步让模型继续修复（命令无输出时显示 `(no output)`；超时提示以 `[verify] command timed out` 开头）。这次续跑不设步数硬上限；每 24 步只触发检查点续跑，不会终止回合。若显式开启并耗尽了时间或 token 预算，则按 `budget` 终止。

每个回合最多进行 2 次校验尝试：第一次失败会注入上述提示并继续；第二次仍失败时，追加 `[verify] verification still fails after 2 attempts (exit N): ...` 策略提示并允许回合以 `completed` 结束，最终摘要需要说明校验仍未通过。重试次数与“本回合是否改过文件”都按回合重置。

若宿主返回配置或能力类设置错误（例如 `VERIFY_DISABLED`、`CAPABILITY_DENIED`、沙箱不可用），闸门按跳过处理，直接允许回合正常结束，不会陷入重试循环。

## 与运行模式的关系

- **real**：真实执行校验命令并按退出码判定。
- **dry-run**：不执行命令，直接模拟 `exitCode: 0` 的通过结果（响应带 `simulated`），因此不会阻塞预览会话。
- **replay**：按 `shell.exec` 的既有 fixture 键回放已记录的校验结果；没有记录时返回 `REPLAY_MISMATCH`。
- **plan 模式**：校验令牌只读（`write=false`），因此即使会话处于 plan 模式，已触发校验时仍可运行校验命令；plan 模式本身仍禁止模型写入。
- **build 模式**：正常工作，模型编辑文件后结束回合前执行校验。

校验不弹出 `permission.ask` 审批，也不阻断模型的常规输出；它只决定失败后是否把输出交还给模型继续修复。相关机制见 [审批、模式与沙箱](./approvals-sandbox.zh.md) 与 [智能体工具](./agent-tools.zh.md)。
