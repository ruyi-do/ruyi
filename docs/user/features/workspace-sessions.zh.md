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
- 侧栏按工作区分组显示会话，每个工作区分组头部常驻当前会话数量；点击分组可折叠/展开，折叠状态通过桌面本地偏好持久化，重启应用或重建界面后自动恢复。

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

- 请求系列切换（首次请求、模型或推理档位变化、工具声明变化、上下文压缩、推理回放修复或历史回退）以独立分隔线标出，并展示服务商实际上报的首请求输入、缓存读取、未缓存 token 与命中率；系列切换不等于缓存必然冷启动，是否命中以服务商上报为准，未上报时显示“缓存未上报”，不把未知值当成 0% 命中。
- 子代理工具卡在头部直接显示步骤数与工具调用次数摘要（完成/失败时使用状态色），展开后先给出最后状态或完成摘要预览，再可展开结构化的子代理轨迹：开始信息、每一步的模型输出、子工具调用与结果（成功/失败图标区分）以及最终完成摘要，避免只看到一大段原始轨迹文本。
- 后台任务（`job/started` / `job/exited` / `job/killed`）与 `question/asked` 事件使用可读分隔线：启动时显示任务类型与 jobId，结束时按退出码区分“已完成 / 失败（退出码 N）/ 已退出”，终止显示“已停止”，提问显示单行截断摘要并保留原始文本 tooltip。
- 上下文压缩分隔线展示摘要策略（模型摘要或机械兜底）、触发时上下文占用 / 真实窗口、被替换的条目数、耗时与使用的模型；模型摘要失败时直接显示降级原因，不再只给出一个无法解释的 `mechanical`。
- 助手卡片、底部信任栏、会话概览与 metrics 面板显示输入、输出、缓存命中、耗时与费用摘要；上下文详情把会话累计拆为缓存读取、缓存写入、新增输入与模型输出，并显示压缩次数与系列冷启动次数，解释缓存命中率为何变化。缓存命中率按实际上报字段计算，缺失时显示 `Cache n/a` / 未上报，宿主 `cache.cacheReported` 区分“上报了 0”和“未上报”。设置页数据诊断在检查宿主时一并显示平台能力矩阵的 sandbox / pty / browser / computer-use 开关状态。
- 每 24 步写入一次检查点并继续执行，不会因步数额度中断长任务；不设每回合步数硬上限。只有模型完成、用户取消，或显式开启并耗尽 `ruyi.json` 中的 `turnTokenBudget` / `turnTimeBudgetMs` 时回合才结束；预算停止时时间线以可操作卡片说明原因、已完成工作仍会保留，并提示缩小范围或发送“继续”在下一轮接着做。

## 命令面板全文搜索

在桌面端按 `⌘K` 打开命令面板后输入至少 2 个字符，除了会话、工作区文件与操作命令外，还会搜索所有会话的消息正文（用户消息、助手回复、工具结果与工具调用的名称/参数命令）以及会话标题。命中结果按时间倒序出现在「消息命中」（Messages）分组中，匹配片段高亮命中词并展示会话标题；用方向键或点击选中即可切换到对应会话。消息搜索提供「全部 / 用户 / 助手 / 工具 / 标题」筛选，并可通过底部「加载更多消息」继续翻页。

- 搜索由宿主完成，接口为 `GET /sessions/search?q=<query>&limit=20&offset=0&type=all`：`q` 必填（去除首尾空白后不能为空、必须是有效 UTF-8 且不超过 200 字节，否则返回 `400 INVALID_QUERY`）；`limit` 默认 20 并夹取到 1–50，非整数返回 `400 INVALID_LIMIT`；`offset` 默认 0 并夹取到 0–1000，非整数返回 `400 INVALID_OFFSET`；`type` 可选 `all`、`user`、`assistant`、`tool`（工具结果与工具调用）或 `title`，其他值返回 `400 INVALID_TYPE`。
- 匹配不区分大小写，`%`、`_` 等通配符按字面字符匹配。返回 `{results, query, count, limit, offset, nextOffset, hasMore, type}`，每条结果为 `{sessionId, sessionTitle, seq, type, role?, snippet}`；`snippet` 是匹配位置附近约 180 个 Unicode 字符的纯文本片段（超出时带 `…`），不含原始事件 JSON。`hasMore` 表示当前页之后是否还有结果，`nextOffset` 是下一页应传入的偏移量。
- 结果按事件时间倒序、同时间按 `seq` 倒序排列。标题命中锚定到该会话最新的消息事件（没有消息事件时 `seq` 为 `-1`、`type` 为空）；同一事件同时命中标题与正文时只返回一条并优先展示正文片段。
