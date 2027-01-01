# Desktop 视觉与交互优化方案 v2（v0.10.0 实拍 + 源码逐条核对版）

本方案只基于 `v0.10.0` Debug 构建的 16 张实拍截图（[功能截图画廊](../user/guide/screenshots.zh.md)）、[Wave 1 打磨记录](./desktop-workbench-ux-polish.md)与当前 `clients/desktop` 源码。每条改造都写明：**现状证据（文件:行）→ 改成什么（控件/数值/文案）→ 怎么验收**。行号取自 v0.10.0 工作区，改动后会漂移，以类名/方法名/文案为准。

> 边界与事实校正
> - 截图里的「流超时」来自隔离 `RUYI_HOME` 的演示会话回放，真实发生频率未知；本方案只重构**错误发生时的界面与恢复动作**，不假设它是高频主路径。
> - 左上角紫色胶囊只在窗口非激活截图时出现，属于系统/截图覆盖层，不是 Ruyi 控件，已排除。
> - 本版经过了本机 Gemini App（Task 模式）只读独立审阅（产物 `.gemini-task/20270101-192139-a4ba276425d7474ba564dbb6d7f52fa2/result.md`）。其结论已逐条回源码复核：属实的并入正文，误报的在 §10.3 列出并未采纳。
> - 判定分级：**A 类**＝源码可直接证明的缺陷或确定性修复；**B 类**＝有依据的设计判断（需前后截图对比）；**C 类**＝行为假设（需 5 人任务测试或原型验证，不通过就回退，不作为首期承诺）。

## 0. 一页结论

按「用户可见损失 × 修复确定性 ÷ 成本」排序，先做 5 个可独立合入/回退的切片；C 类原型另行验证。

| 顺序 | 切片 | 核心动作（详见对应章节） | 主要证据 | 级别 | 预估 |
| :---: | :--- | :--- | :--- | :---: | :---: |
| 1 | 时间线去噪与阅读节奏（§1） | 调试分界线 `请求系列 · new series` 移入审计模式并补翻译；中间步骤用量脚注收进轮末汇总；段落行高恢复、段距 8px；新增 `RuyiLayout` 列宽与元信息字号 11.5 | `event_projector.dart:488-500`、`timeline_pane.dart:680-684/2145-2147/2286-2302`、`timeline_markdown.dart:823-830` | A（分界线）/ B（排版） | 0.5–1 天 |
| 2 | 检查器 / 审查 / 命令中心可信度（§2） | 修 `_extractUsedSkills` 子串误报（`✨ ea`）；轮次柱只画真实轮数 + 正确 3 色图例 + 中文 Tooltip；0 后台任务隐藏；环境区折叠；审查空态按范围给标题并让主按钮随差异状态联动；快照 0 静态行；命令中心 32px 底栏 + 去 `ses_*` ID / 重复 `store.go` / 原始 Markdown | `session_overview_panel.dart:159-193/336-343/848-876/920-926`、`review_tab.dart:840/1105-1150`、`workbench_page.dart:2564/2593/2600/2796` | A + B | 1–1.5 天 |
| 3 | 设置与 Hooks 一页一归属（§3） | 删通用页重复「主题外观」；标题「外观与语言」→「设置」；解决模型接入页「配置密钥」+「完成」双实心主按钮；诊断术语去 `Blob`/改「检查」；Hooks 术语统一、去 `priority` 字段名、三张空卡收成一张、`浏览扩展` 真跳转；预览卡 108→72px | `settings_dialog.dart:189-192/452/952/1454/1752`、`hooks_settings_pane.dart:219/522-523/560-640/666-680` | A + B | 0.5–1 天 |
| 4 | 连接状态与错误恢复（§4） | 顶栏删错误胶囊与「本地」；底部状态栏为唯一连接入口；错误改时间线内联卡（技术详情默认折叠）；**修复「重试」只发健康检查、不重连 SSE 的 bug**；模式徽标去琥珀色 | `top_toolbar.dart:60/353-527/448`、`workbench_bloc.dart:1215-1242/2362-2366`、`workbench_page.dart:1569-1690`、`sessions_sidebar.dart:1159-1180` | A（重试 bug）/ B（呈现） | 1.5–2 天 |
| 5 | Composer、底栏口径与侧栏打磨（§5、§6） | 推理 chip 去掉 `accent` 并改「推理：低」；下拉 trigger 统一 28 高；底栏 `累计 N tok` 与上下文口径讲清；侧栏 `⌘N` 不再被下拉按钮吞掉；激活行保留时间戳；全产品统一「预演/Dry-run」术语 | `composer_bar.dart:781-784/1150-1180/1347-1370/1474-1486`、`sessions_sidebar.dart:264-290/735/1021/1159-1180` | A（⌘N）/ B | 0.5–1 天 |

C 类候选（空闲隐藏「即时插入」、移除「完成」按钮、默认折叠运行环境、隐藏 tok/s、模态错误改 popover 等）见 §8.6，未通过任务测试不进入主线。

---

## 1. 时间线：去噪与阅读节奏（最高频主屏）

### 1.1 调试分界线泄漏到普通对话（A 类，首要修复）

**现状证据**
- `clients/desktop/lib/features/workbench/domain/usecases/event_projector.dart:488-500`：`request/header` 事件生成卡片时 `kind: TimelineCardKind.system`、`body: 'cache series reset ($reason)'`（或 `cache series $seriesId (...)`）。
- `timeline_pane.dart:680-684`：`showAuditCards == false` 时只过滤 `TimelineCardKind.audit`，所以这张 `system` 卡在普通对话常驻。
- `timeline_pane.dart:2145-2147` 把它识别为 `isDebugDivider`；`:2286-2302` 的 `switch (reason)` 只有 `route/tools/compaction/repair/revert/initial/change/series` 分支，**漏了 `new series`**，落到 `_ => reason` 原样输出英文。
- 截图 `01/08/09/11` 主屏正中出现「`请求系列 · new series`」与琥珀色胶囊「首请求 1.8k · 未缓存 284 · 命中 84%」。

**改成什么**
1. `event_projector.dart:494` 的卡片类型由 `TimelineCardKind.system` 改为 `TimelineCardKind.audit`（审计数据放审计类型）；同步更新受影响的 projector 单测夹具。
2. `timeline_pane.dart:2286` 的 `switch (reason)` 补 `'new series' => tr(context, en: 'New cache series', zh: '新建缓存序列')`；并在 `:680` 的普通模式过滤里同时排除 `isSeriesDivider` 作为兜底（防历史卡片仍为 `system`）。
3. `isDebugDivider` 分支（`:2316-2350`）缓存胶囊颜色从 `warning/warningBg/warningBorder` 改为审计中性：背景 `palette.bgSubtle`、边框 `palette.borderHairline`、文字 `palette.textMuted`；它只是解释信息，不是警告。

**验收**
- 单测：默认 `showAuditCards == false`、卡片集合含 `body: 'cache series reset (new series)'` 时不渲染 `请求系列`、`new series`、`首请求`；开启审计后出现「请求系列 · 新建缓存序列」，无英文 `new series`。
- 截图：图 01/08/09/11 同位置不再出现调试横线与琥珀胶囊。

### 1.2 中间步骤用量脚注与轮末 `TurnTrustBar` 重复（B 类）

**现状证据**
- `timeline_pane.dart:853-868`：只有「助手消息后面紧跟 `turn/end` 且有 trust 统计」时 `hideAssistantFooter = true`；`:3706` 该分支只渲染正文。
- 因此**中间步骤**（助手先说一句再调工具）仍走主分支，在 `:3770-3795` 打印 `输入 1.8k · 输出 236 · 缓存 84% · 1.2s`（`micro 10.5`）；同轮末尾 `TurnTrustBar`（`:838`）又显示一份轮级用量/缓存/时间。截图 01/08 可见一轮两组用量。

**改成什么**
- 普通模式：中间步骤的 assistant 卡不再显示 `.micro` 用量 meta；单轮用量只在轮末 `TurnTrustBar` 汇总。最终答复保留的 meta 由 `micro (10.5)` 升为 `caption (11.5/16)`、`textMuted`、保留 `tabularFigures`。
- 开启审计模式（`showAuditCards`）时恢复每条助手消息的逐条 meta，供排障。
- 实现提示：`hideAssistantFooter` 语义扩为「本卡所在轮存在 `TurnTrustBar`」即可覆盖中间步骤，不必改投影数据。

**验收**：同一演示会话普通模式一轮只出现 1 组用量（轮末汇总）；审计模式逐条可见；截图对比一轮消息高度下降。

### 1.3 Markdown 排版数值（B 类）

**现状证据**（`timeline_markdown.dart`）：正文段落 `height: 1.55`（`:829`）低于 `RuyiTextStyles.body` 原生 22/13.5≈1.63；段落 `EdgeInsets.symmetric(vertical: 1.5)`（`:823`）；空行 `SizedBox(height: 6)`（`:652`）；H3 `top:6,bottom:2`（`:662`）、H2/H1 `top:8,bottom:4`（`:677/:692`）；行内代码 `mono height: 1.55`（`:427`）。

**改成什么**

| 元素 | 现状 | 改为 |
| :--- | :--- | :--- |
| 正文段落 | `height: 1.55` + 上下各 1.5 | 删除 `height` 覆写（用 `body` 原生 13.5/22）；`padding: EdgeInsets.only(bottom: 8)`（`RuyiSpace.sm`） |
| 空行分隔 | `SizedBox(height: 6)` | `SizedBox(height: 8)` |
| H3 | `top: 6, bottom: 2` | `top: 12, bottom: 4` |
| H2 / H1 | `top: 8, bottom: 4` | `top: 16, bottom: 6` |
| 列表项 | `vertical: 4` | 保持 4 |
| 围栏代码块 | 已有 `margin vertical 8`、`bgCode`、hairline、`radius md` | 保持；`mono` 行高 1.55 保持（代码需要紧凑） |

**验收**：图 01 四步解释段落之间出现可见的 8px 间隔、行距略松；H2/H3 与正文分层清晰；代码块行数不变。

### 1.4 `RuyiLayout` 列宽令牌与元信息字号（B 类）

**现状证据**：`timeline_pane.dart` 有 **4 处** `maxWidth: 820`（`904` 消息容器、`1117` 带 `maxHeight: 190` 可滚动区、`1380` 消息行、`1441` 活动行）；用户气泡 `560` 出现在 `2078` 与 `3815` **两处**；压缩摘要 `720` 在 `2447`；`composer_bar.dart:816` 一处 `820`；助手元信息 `timeline_pane.dart:3778` 附近用 `micro`。源码中没有 `_AssistantCard` 类。

**改成什么**
在 `clients/desktop/lib/core/theme/ruyi_tokens.dart` 新增：
```dart
class RuyiLayout {
  const RuyiLayout._();
  static const double timelineMaxWidth = 760;
  static const double proseMaxWidth = 640;
  static const double userBubbleMaxWidth = 560;
  static const double composerMaxWidth = 760;
}
```
- 全部替换：`timeline_pane.dart` 4 处 820→`timelineMaxWidth`（`1117` 保留 `maxHeight: 190`）；2 处 560→`userBubbleMaxWidth`；`2447` 的 720→`proseMaxWidth`；`composer_bar.dart:816`→`composerMaxWidth`。
- 助手正文在 `timeline_pane.dart` 的 `FormattedMarkdownBody(body: card.body, parseFences: true)` **两处**（`:3706` `hideAssistantFooter` 分支与 `:3755` 主分支）外层包 `ConstrainedBox(constraints: BoxConstraints(maxWidth: RuyiLayout.proseMaxWidth))` 并左对齐；工具调用卡片继续用满 760，避免工具参数无谓折行。
- 13.5px 字号下 820 列约 55 汉字/行，收到 640 后约 45–47 字/行。若截图显示表格/围栏代码横向滚动明显增多，按 §9 停止条件退为「仅段落 640，代码块/表格 760」。

**验收**：1440×900 与 1280×800 下正文列 ≤640、气泡 ≤560、Composer ≤760；长文无横向滚动、不被右侧检查器遮挡；`timeline_pane` 宽度测试断言正文 `RenderBox.size.width <= 640`。

### 1.5 工具卡与审批徽标（B 类）

- 工具组行、工具行统一最小高 32、圆角 `RuyiRadius.md (8)`、水平 padding 10、图标 13、hover 背景 `palette.bgHover`。
- `read_file` / `shell` 等行右侧审批徽标统一高 20、圆角 6、水平 padding 6、`caption (11.5/16)`：已允许 `diffAddedText (#166534)` + `bgDiffAdded` + `success.withValues(alpha: 0.35)` 描边；已拒绝 `diffRemovedText (#991B1B)` + `bgDiffRemoved`；待处理 `warning (#D97706)` + `warningBg`。
- 复制/展开等图标按钮统一 28×28 命中区；`参数`/`输出` 两段结构不变，展开后的参数使用 `mono 12/19`、背景 `bgCode`、最大高 180 可滚动。
- 验收：截图对比审批三种状态颜色与尺寸；键盘 Tab 可达复制按钮并出现 2px `accent` 焦点圈。

---

## 2. 检查器、审查页与命令中心

### 2.1 技能误报 `✨ ea`（A 类）

**现状证据**：`session_overview_panel.dart:159-193` 的 `_extractUsedSkills` 对工具卡用 `title.contains(lower)`（`:186`）做裸子串匹配；短技能名（截图 09 中的 `ea`）会命中 `read_file`、`search`、`create` 等常见词，导致「Skills 与 MCP」凭空显示 `✨ ea`。用户消息里的 `/skill` 匹配（`_skillCmdRe`）是按完整名字精确匹配，问题只在工具卡分支。

**改成什么**
- 工具卡分支不再对 `card.title` 做裸 `contains`。只认两种信号：① 工具入参/标题里显式的 `SKILL.md` 路径包含 `/<skillName>/SKILL.md` 或 `/skills/<skillName>`（按路径段边界匹配，大小写不敏感）；② 标题等于 `skill` / `use_skill` 等明确技能调用工具且参数含完整技能名。
- 回退匹配须满足：技能名长度 ≥3 且使用词边界正则 `RegExp('(?:^|[\\s/:"\'`])${RegExp.escape(name)}(?:$|[\\s/:"\'`.,])', caseSensitive: false)`；`ea` 这类 2 字符名只允许精确路径段命中。
- 纯 UI 派生逻辑，不改事件协议、不引入依赖。

**验收**：新增 `clients/desktop/test/widgets/session_overview_panel_test.dart`，夹具含技能 `ea` 与工具卡 `read_file`，断言 `usedSkills` 不含 `ea`；含 `skills/ea/SKILL.md` 工具卡时包含 `ea`；图 09 不再出现 `✨ ea`。

### 2.2 轮次活动迷你柱与 Tooltip（A + B 类）

**现状证据**：`session_overview_panel.dart:848-876` 固定渲染 16 个槽位，仅 1 轮对话时其余 15 根为灰空柱；`:900-950` `_TurnMiniBar` 实际只有 **3 种颜色**（`o` 输出→`palette.success`，`i` 非缓存输入→`palette.blue`，`c` 缓存读取→`palette.accent`），**没有缓存写入色**（`TurnTrustStats` 无该字段）；`:920-926` 的 Tooltip 硬编码英文 `T${turnIndex} · N tok · cache … · in … · out …`，中文界面也不翻译；`:817` 标题为「增量」；`:953-981` 底部图例 `_ContextFootStat` 已是 `caption` + `tabularFigures`，无需改字号。

**改成什么**
1. 槽位数改为 `recentKeys.length.clamp(1, 16)`，只画真实轮次；单柱最大宽 20、间距 4、圆角 `RuyiRadius.xs (4)`；无数据时整块不渲染。
2. Tooltip 走 `tr(context, ...)`：zh `第 ${turnIndex} 轮 · ${total} token · 缓存 ${c} · 输入 ${i} · 输出 ${o}`（值为 0 的分段省略）；en 保持 `T${turnIndex} · ${total} tok · cache … · in … · out …`。不新增数据字段。
3. 有柱体时柱图下方加一行 3 色图例（`micro 10.5`、`textMuted`、6px 圆点）：`缓存读取`（`palette.accent`）/ `新增输入`（`palette.blue`）/ `输出`（`palette.success`）。不要写第四种「缓存写入」色，源码无此数据。
4. 标题「增量」→「本轮活动」；标题旁加 12px `RuyiIcons.info` + Tooltip：zh `每根柱代表一轮；柱高为该轮 token 用量，颜色区分缓存读取、新增输入与输出。` / en `Each bar is one turn; height is token usage; colors split cache read, new input, and output.`。

**验收**：1 轮对话只出现 1 根柱 + 3 色图例；中文界面 hover 显示中文 Tooltip；底部 `1 工具 1 技能 1 轮次` 保持现状。

### 2.3 后台任务与环境区（B 类）

**现状证据**：`session_overview_panel.dart:336-343` 在 `state.session.jobs.isEmpty` 时仍渲染「后台任务」分区标题与 `l10n.noBackgroundJobs`（「暂无后台任务」）；`:508-630` 的 `运行环境` 逐行列出工作区 `ruyi`、分支 `main · 1`、宿主 `本地`、模型 `deepseek-flash`，4 项均已在侧栏/顶栏/Composer/底栏出现。

**改成什么**
- `jobs.isEmpty` 时整块（含标题与底部分割线）返回 `SizedBox.shrink()`；有任务时按现有逻辑展示（最多 3 条）。
- `运行环境` 改为默认折叠的单行手风琴（高 36，`caption`）：摘要 `📁 ruyi · main · 1`（有分支时）右侧 chevron；展开后保留现有 4 行与「在 Finder 中显示」按钮。折叠状态记在本地 State，不持久化。
- 验收：0 任务截图无「暂无后台任务」；概览首屏高度下降；点开环境行可见完整工作区路径与宿主/模型；有任务时任务区正常出现。

### 2.4 上下文区的标题与口径（B 类）

**现状证据**：`:721` 标题是「上下文」；`:730-760` 整行 `InkWell` 已打开 `_showContextBreakdownDialog`（`showDialog` + `AlertDialog`，`:996/:1044`），并非 popover。底栏与检查器的 token 口径冲突见 §5.3。

**改成什么**：标题 `上下文` → `上下文占用`（en `Context usage`）；整行加 `Key('inspector_context_row')`；点击保持现有 `_showContextBreakdownDialog`。主行文案改为 `2.4K / 128.0K tokens · 1.9%`（百分比并入同一行，`tabularFigures`），尾部追加 `· 累计 4.9K`（取 `metrics.totalTokens`，与底栏一致；取不到时省略）。不新建 popover 组件。

**验收**：点击上下文行与点击底栏上下文胶囊打开同一个「上下文详情」对话框；两处当前上下文值一致，底栏累计值与概览「累计」一致。

### 2.5 审查页空态、主次按钮与快照 0（A + B 类）

**现状证据**
- `review_tab.dart:837-840`：`canCommit = activeSessionId != null && isRealSession && (knownDirty == null || knownDirty)`，只看工作区是否脏，不看当前 Tab；所以「本轮」Tab 显示「（无文件差异）」时，顶部 `提交更改` 仍是实心主按钮（截图 10）。
- `:537-575` `_buildEmptyDiffState`：标题取 `l10n.noFileDifferences = （无文件差异）`（带全角括号），描述「可切换上方范围或选择其他快照进行对比。」，唯一操作是 `OutlinedButton` 在 `worktree`/`session` 间切换（`:562`）。
- 范围 Tab 只有三个：`turn`（本轮）/ `session`（本会话）/ `worktree`（未提交），见 `:1013-1015`。
- `:1105-1150`：`快照历史` 在 `state.session.snapshots.isEmpty` 时仍渲染可展开表头与 `0` 徽标，展开后只有 `l10n.noSnapshotsRecorded`。

**改成什么**
1. **按范围给空态标题**（去掉全角括号，新增 l10n key）：`turn` → `本轮未修改任何文件` / `No files changed in this turn`；`session` → `本会话暂无文件变更` / `No file changes in this session`；`worktree` → `工作区没有未提交变更` / `No uncommitted changes`。描述改陈述式：`可切换上方范围，或查看其他范围的改动。`
2. **主按钮联动**：定义 `currentScopeHasDiff = visibleSections.isNotEmpty || untrackedPaths.isNotEmpty`（沿用 `:1371` 空态判定与 `:873` `flatEntries` 同一口径）；`worktreeDirtyCount = state.gitStatus?.changedCount ?? 0`（仅当 `gitStatus.isRepo && dirty`）。
   - `currentScopeHasDiff == true`：顶部 `提交更改` 保持 `FilledButton`。
   - `currentScopeHasDiff == false && scope != worktree && worktreeDirtyCount > 0`：顶部 `提交更改` 降级为 `OutlinedButton`；空态中心按钮升为 `FilledButton`，文案 `查看未提交变更 ($worktreeDirtyCount)`，点击切到 `worktree`；本屏只有这一个实心按钮。
   - `currentScopeHasDiff == false && worktreeDirtyCount == 0`：顶部 `提交更改` 禁用（`onPressed: null`）；空态不显示切换按钮，只留标题与描述。
   - 顶部 `canCommit` 增加 `currentScopeHasDiff || scope == worktree` 条件。
3. **快照 0 静态行**：`snapshots.isEmpty` 时不渲染 chevron、不响应展开，渲染 36px 单行：左 `快照历史`（`caption w600 textSecondary`）+ `0` 徽标，右 `暂无快照`（`caption textMuted`）；`>= 1` 时恢复现有折叠交互。

**验收**：新增 `review_tab_empty_state_test.dart` 覆盖上述三种组合 + 快照 0；截图 10 顶部不再双主按钮、空态标题无括号、底部快照为单行静态。

### 2.6 命令中心：底栏、文案与搜索结果净化（A + B 类）

**现状证据**（`workbench_page.dart` `_CommandPaletteDialog`）
- `:2796-2798` 固定 `width: 580, height: 460`，`ListView` 无底栏无渐隐；截图 06 最后一项 `打开浏览器 ⌘5` 被底边拦腰截断。
- 键盘导航**已实现**：`_handleKey` 处理 `arrowUp/arrowDown/enter/escape`（`:2623+`），输入框 `suffixIcon` 已显示 `↑↓ · ⏎ · esc`（`:2832-2842`）——不要重复实现。
- 动作文案：`:2422` 用 `l10n.newRealSession = 新建真实会话`；`:2426` 用 `l10n.newDryRunSession = 新建演练会话 (Dry-Run)`；`:2528` 用 `l10n.preferencesMenu = 外观与语言…`；回放会话是硬编码 zh `新建回放会话`。
- 搜索结果：`:2564` 会话 `hint: s.sessionId`（截图 07 直接露出 `ses_demo_eventstore`）；`:2593` 文件 `label: f.path, hint: f.name`（右侧把已在路径末尾的 `store.go` 再打印一遍）；`:2600-2601` 消息直接渲染 `m.snippet`（未剥离的 ```` ```go ```` 与反引号）。

**改成什么**
1. **固定 32px 底栏**：弹窗改为 `Column([输入区, Divider, Expanded(列表), Divider, 底栏])`，总高保持 460（或 `maxHeight: 480`）；底栏高 32、背景 `bgSidebar`、上边框 `borderHairline`、`caption 11.5 textMuted`：左 `↑↓ 选择 · ⏎ 打开 · esc 关闭`，右 `N 项结果`；输入框 `suffixIcon` 移除键位串；列表底部加 8px padding，确保最后一项完整可见。
2. **文案**：`newRealSession` zh `新建真实会话`→`新建会话`（en `New session`）；`newDryRunSession` zh `新建演练会话 (Dry-Run)`→`新建预演会话`（en `New dry-run session`）；回放 `新建回放会话`（en `New replay session`）；`preferencesMenu` 随 §3 改 `设置…`。
3. **会话结果** `hint` 不再用 `sessionId`，改为工作区名 + 更新时间（`SessionSummaryEntity` 已有 `updatedAt`；工作区名取当前 `wsName` 或省略），例如 `ruyi · 17:54`。
4. **文件结果** `label` 仍为完整相对路径；`hint` 改为扩展名标签或留空（如 `go`、`dart`），不再重复 basename。
5. **消息结果**：新增纯函数 `_stripMarkdownForPreview(String raw)`，去掉围栏行 ```` ```lang ````、行内反引号、`**`/`__`/`#`/`>` 标记并把连续空白折叠为单空格，再截断；命中关键词用 `accentSoft` 背景高亮。纯函数放 `clients/desktop/lib/features/workbench/domain/usecases/` 或页面私有顶层函数，不引依赖。

**验收**：新增 `command_palette_test.dart`：搜索结果不含 `ses_` 前缀、文件行不重复 basename、`_stripMarkdownForPreview('```go\nfunc main() {}\n```')` 不含反引号；底栏存在且最后一项 `RenderBox` 完整位于列表视口内。

---

## 3. 设置与 Hooks：一页一归属

### 3.1 设置弹窗壳层与通用页（A + B 类）

**现状证据**（`settings_dialog.dart`、`app_zh.arb` / `app_en.arb`）
- `settingsTitle` zh `外观与语言` / en `Appearance & Language`（`app_zh.arb:136`），被 7 个分页共用的弹窗标题直接引用，切到 Hooks/定时任务/模型接入时名不副实；`preferencesMenu` 同为 `外观与语言…`。
- `_GeneralPane`（`:427`）的 `_SettingsCard` 第一行 `title: l10n.themeSection`（`:452`，`_CompactSegments<ThemeMode>` 调 `cubit.setThemeMode`）与 `_AppearancePane`（`:1328`，`:1454` 同一 `themeSection` + 同一 `cubit.setThemeMode`）完全重复。
- 底部固定栏 `:189-192` 是 `FilledButton(child: Text(l10n.done))`（「完成」）；而 `_KeysPane` 内 `:952` 已有 `FilledButton.icon(l10n.configureKey)`（「配置密钥」），切到模型接入页时上下出现两个实心主按钮（截图 15）。所有设置项本来即时生效。
- `_DataDiagnosticsCard`（`:500+`）三个按钮：`:713` `Check / 检查`、`:724` `clearUnusedBlobs / 清理未引用 Blob`、`:735` `Copy diagnostics / 复制诊断信息`；确认框 `:605` 也写 `~/.ruyi/blobs` 与「Blob」。
- `_ThemePreviewCard` 固定 `height: 108`（`:1752`），加上标题与重复主题设置把强调色/字体挤到折叠线以下（截图 14）。

**改成什么**
1. **标题与菜单**：`settingsTitle` zh `设置` / en `Settings`；`preferencesMenu` zh `设置…` / en `Settings…`。弹窗左上角显示「设置」，右侧内容区顶栏显示当前分组名（`section` 16 w600）。
2. **删除通用页重复主题**：删除 `:452-465` 整行 `_SettingsRow(title: l10n.themeSection)` 及其 `_CompactSegments<ThemeMode>`；通用页从 `界面语言` 开始。外观页 `:1454` 保留为唯一主题入口。给主题分段、对比度分段、减少动态开关分别加 `ValueKey('settings_theme_mode')`、`ValueKey('settings_contrast')`、`ValueKey('settings_reduce_motion')`。
3. **底部「完成」按钮**（B 类，有 C 类风险）：把 `:189-192` 的 `FilledButton` 改为 `TextButton`（或移除整条底栏，在左侧导航底部放一行 `caption textMuted`：`更改会自动保存` / `Changes are saved automatically`），保留右上角 32×32 关闭按钮与 `Esc`。改动后模型接入页只剩「配置密钥」一个实心主按钮。若 5 人测试出现「改完不确定是否保存」，保留底栏但固定为 `TextButton`。
4. **诊断区文案**：`检查`→`环境自检` / `Run health check`；`清理未引用 Blob`→`清理无用缓存` / `Clean unused cache`；`复制诊断信息`→`复制诊断报告` / `Copy diagnostics`；确认框正文把「Blob 文件」改为「缓存文件（blobs 目录）」但保留路径 `~/.ruyi/blobs`；恢复提示「已清理 N 个未引用 Blob」→「已清理 N 个无用缓存文件」。对应 l10n key `clearUnusedBlobs` 等一并更新。
5. **外观预览卡**（B 类）：`_ThemePreviewCard` 高度 108 → 72：保留 1 行用户气泡 + 1 行助手文本 + 1 个强调色样本，去掉底部留白；截图确认 6 个强调色预设进入 540px 首屏（不达成就再调布局，不靠压字号）。

**验收**
- 更新 `clients/desktop/test/widget_test.dart:298`：原 `expect(find.text('主题外观'), findsOneWidget)` 改为「通用页 0 次、切到外观页 1 次」。
- 新增 `settings_dialog_test.dart`：标题为「设置」；通用页不含「主题外观」「Blob」；外观页唯一；模型接入页仅「配置密钥」一个 `FilledButton`。
- 截图 13/14/15/16：标题不再写「外观与语言」；图 15 不再上下双主按钮。

### 3.2 Hooks 页：术语、字段名与空态收敛（A + B 类）

**现状证据**（`hooks_settings_pane.dart`、截图 16）
- 大小写混用：导航 `Hooks`（`settings_dialog.dart:213/286`）、统计标题 `Hook 运行统计`（`:716`）、按钮/空态 `添加 hook`（`:548/1098`）、`尚未配置 hook`（`:574`）、`扩展 hooks`（`:612`）、`尚未安装扩展 hook。`（`:638`）、提示 `Hooks 已保存`（`:334`）、`扩展 hook 已更新`（`:370`）。
- 直接暴露配置字段：`:522-523` 说明写「`priority 越大越先执行`」；删除确认 `:400-404`、连接提示 `:442-443`、加载失败 `:479-480`、编辑/删除 tooltip `:900-909` 同样含小写 `hook`/`hooks`。
- 0 条 Hook 时页面上下堆叠 **3 个空卡片**：`_HookRuntimeBanner` 空态「宿主启动后尚未执行 hook。」（`:666-680` 区间）、用户 Hook 空卡 `RuyiSettingsCard`（`:560-598`，只有 24px 图标 + 标题 + 描述，无按钮）、扩展 Hook 空卡（`:628-640`）；「在扩展页管理」只是文字，`HooksSettingsPane` 构造器（`:219`）没有跳转回调。

**改成什么**
1. **术语统一**：中文界面把 `Hook` 作为产品名词（与 Git / MCP / Skill 同类），统一首字母大写 `Hook`，不再出现小写 `hook`/`hooks` 或「钩子」混排；英文保持自然单复数。逐条替换：

| 位置 | 现状 | 改为 |
| :--- | :--- | :--- |
| `settings_dialog.dart:213/286` | `Hooks` | `Hook`（中英统一） |
| `hooks_settings_pane.dart:334` | `Hooks 已保存` | `Hook 已保存` |
| `:370` | `扩展 hook 已更新` | `扩展 Hook 已更新` |
| `:400-404` | `删除 hook？` / `移除该 hook` | `删除 Hook？` / `移除该 Hook` |
| `:442-443` | `管理 ~/.ruyi/hooks.json 中的生命周期 hooks` | `管理 ~/.ruyi/hooks.json 中的生命周期 Hook` |
| `:522-523` | `在工具调用前后执行 Shell 命令；priority 越大越先执行，未选择工具表示对全部工具生效。` | `在工具调用前后执行 Shell 命令；优先级数值越大越先执行，未选择工具表示对全部工具生效。` |
| `:548/1098-1099`、`:900-909` | `添加 hook` / `编辑 hook` / `删除 hook` | `新建 Hook` / `编辑 Hook` / `删除 Hook` |
| `:574/583-584` | `尚未配置 hook` / `添加 hook，用于拦截提示词…` | `尚未配置任何 Hook` / `创建 Hook，用于拦截提示词、补充工具调用结果或阻止回合提前结束。` |
| `:612/622-623` | `扩展 hooks` / `hook 类型扩展清单` | `扩展 Hook` / `Hook 类型扩展清单`（路径 `~/.ruyi/extensions` 等不改） |
| `:638` | `尚未安装扩展 hook。` | `尚未安装扩展 Hook。` |
| `:666-680` 运行统计空态 | `宿主启动后尚未执行 hook。` | `首次触发 Hook 后，这里会显示运行统计（仅统计当前宿主进程）。` |
| `:716` | `Hook 运行统计` | `运行统计`（页面标题已是 Hook） |
| `:749-750` 最近失败 | 兜底 `hook` | 兜底 `Hook` |

事件名 `hook.*`、配置键 `priority`、文件名 `hooks.json` 与目录名不改；只改面向用户的字符串。
2. **0 条 Hook 收敛为单卡**：当 `_hooks.isEmpty && _extensionHooks.isEmpty` 且运行统计为空（`totals.total == 0`，字段名以现有 `HookRuntimeStats` 为准）时，只渲染一张 `RuyiSettingsCard`：顶部 40×40 `accentSoft` 圆角图标座 + `RuyiIcons.shell` 20px `accent`（向 `InspectorEmptyState` 视觉看齐，但不复用该检查器专用组件）；标题 `尚未配置任何 Hook`（`bodySmall w600`）；描述按上表；下方居中两个按钮——`FilledButton("新建 Hook")`（高 28、accent 实心、白字 `caption w600`、圆角 8、`onPressed: _saving ? null : () => _editHook()`，与现顶部 `:541` 同一私有方法）+ `OutlinedButton("浏览扩展")`（高 28、描边、文字 `accent`）；空态时隐藏右上角顶部 `新建 Hook` 按钮，避免双主按钮。卡片下方一行 36px `bgSubtle` 提示条放上表运行统计空态文案。
3. **有数据时**才渲染 `_HookRuntimeBanner` 与「Hook 列表 / 扩展 Hook」两块；扩展区说明末尾的「在扩展页管理」改为 `TextButton` `浏览扩展`（或复用上方同名按钮），点击切页。
4. **`onOpenExtensions` 真正落地**：`HooksSettingsPane` 构造器（`:219`）增加可选 `VoidCallback? onOpenExtensions`；`settings_dialog.dart:148` 由 `const HooksSettingsPane()` 改为 `HooksSettingsPane(onOpenExtensions: () => setState(() => _active = _SettingsSection.extensions))`（`_active` 为 `SettingsDialog` State 字段 `:56`）。不新增路由、不新增依赖。

**验收**：新增 `hooks_settings_pane_test.dart`：0 条 Hook 时只有 1 张空态卡 + 1 行统计提示、无小写 `hook`/`hooks`、无 `priority`；点击「新建 Hook」打开现有新建对话框；点击「浏览扩展」后设置弹窗选中「扩展」；截图 16 三层空盒消失。

---

## 4. 连接状态、错误恢复与模式徽标

### 4.1 现状证据（含一个真 bug）

1. `top_toolbar.dart:60-62`：顶栏实际高 **52**（背景 `bgSidebar`），不是 48。
2. `top_toolbar.dart:353-527`：右侧同时渲染错误胶囊（`connShortLabel`：超时「流超时」、否则「流异常」/「连接异常」，琥珀或错误色）与 `_HostStatusPill`（`:563`）；存在 `connError` 时 `statusColor = palette.error`，于是超时场景并排出现「琥珀色 流超时 ×」和「红点 本地」——两个信号互相矛盾。
3. 点击错误胶囊弹 `AlertDialog`（`:407`），`SelectableText(connError)` 直接显示 `SSE stream error: TimeoutException after 0:00:10.000000: Future not completed`；按钮平铺「复制 / 重试 / 宿主连接 / 关闭」，其中唯一的 `FilledButton` 是「关闭」。
4. **重试 bug**：`:444-449` 的「重试」只派发 `WorkbenchKernelHealthRequested()`；`workbench_bloc.dart:2362-2366` 该事件只调用 `_refreshKernelHealthInto(emit)`，**不重连 SSE 会话流**。真正的重连方法是 `_sessionEvents.scheduleReconnect(sessionId)`（`:1239` 在 `_onStreamError` 中对非 404/401 错误自动调度）；用户手动点重试实际无效。
5. 底栏 `composer_bar.dart:1474-1486` 又显示一次 `本地/远程/离线`（不可点击）；检查器 `运行环境` 再显示一次「宿主 本地」。
6. 模式徽标有两处且都占用警告橙：`workbench_page.dart:1569-1690` 的 `_ModeBanner`（`:1599-1602` `dry-run → warning`、`replay → blue`；`:1603-1607` zh `预演模式/回放模式/真实执行`、en `DRY-RUN/REPLAY/REAL`；`:1208` 在非 real 等条件时显示）；`sessions_sidebar.dart:1159-1180` 会话行第二行 `if (session.mode != 'real')` 用 `session.mode.toUpperCase()`（显示 `DRY-RUN`/`REPLAY`）配 `warningBg/warningBorder/warning`。
7. `top_toolbar.dart:67`、`workbench_page.dart:1124/1258` 硬编码 `Duration(milliseconds: 220)`。

### 4.2 目标：一个连接入口 + 时间线内联错误卡（B 类，含 A 类 bug 修复）

**设计选择说明**：本计划采用「底栏单一连接入口 + 时间线末尾内联错误卡」，不把 Gemini 的「右上角单一胶囊 + 320px popover」作为首选；原因是连接状态属于持续性系统状态，放底栏符合桌面端惯例且常驻可见，错误恢复动作应出现在未完成请求所在的对话流末尾，用户不必先找到并点击右上胶囊。两种方案都移除顶栏噪音与原始异常弹窗；若 5 人测试显示内联卡发现率不足，再切换到 popover（§9 停止条件）。

**目标布局**
```text
顶栏 52px： [☰ 侧栏] [‹] [›]   会话标题                         [检查器开关]
                                               （不再有错误胶囊 / 本地胶囊）
时间线末尾（Composer 之前，作为最后一张卡随滚动）：
┌──────────────────────────────────────────────────────────┐
│ ⚠  模型响应超时                                技术详情 ⌄ │
│    模型流长时间没有响应，当前会话内容已保留。              │
│    [重试]   切换模型   检查宿主连接                        │
└──────────────────────────────────────────────────────────┘
底部状态栏左侧（唯一连接入口，Key('status_connection_button')）：
  ● 本地 · 已连接   📁 ruyi   ⎇ main · 1
```

**底栏连接入口状态映射**

| 状态 | 判定 | 显示 | 颜色 | 点击 |
| :--- | :--- | :--- | :--- | :--- |
| 已连接（托管） | `hostState.isConnected && endpoint?.managed != false` | `● 本地 · 已连接` | 圆点 `success`，文字 `textSecondary` | 打开现有宿主连接对话框 |
| 已连接（远程） | `isConnected && endpoint?.managed == false` | `● 远程 · host:port` | 圆点 `success` | 同上 |
| 启动/连接中 | `isConnecting`（未连接） | `◐ 正在启动宿主…` | 圆点 `warning` | 禁用，Tooltip「正在启动本地宿主」 |
| 宿主离线 | `!isConnected && !isConnecting` | `● 宿主离线` | 圆点 `error`，文字 `error` | 打开宿主连接对话框 |
| 流超时 | `sseError` 含 `timeout`（不区分大小写） | `● 本地 · 响应超时` | 圆点 `warning`，文字 `warning` | 滚动到错误卡并聚焦「重试」 |
| 其他流/宿主错误 | `sseError != null` 或 `hostError != null` | `● 本地 · 连接异常` | 圆点 `error`，文字 `error` | 同上 |

**内联错误卡规格**（新文件 `clients/desktop/lib/features/workbench/presentation/widgets/session_error_card.dart`，挂在时间线列表末尾、Composer 之上）
- 容器 `maxWidth: RuyiLayout.proseMaxWidth (640)`，`padding: fromLTRB(14,12,14,12)`，圆角 `RuyiRadius.lg (12)`；超时用 `warningBg` + 1px `warningBorder`，宿主离线/其他错误用 `errorBg` + 1px `errorBorder`；不加左侧色条。
- 标题 `bodySmall (12.5/19) w600 textPrimary` + 16px 图标（超时 `RuyiIcons.timer`，其余 `RuyiIcons.error`）；说明 `bodySmall textSecondary`，最多 2 行。
- 操作行高 28：唯一实心 `FilledButton`「重试」（高 28、背景 `accent`、白字、圆角 8、水平 padding 12）；次操作 `TextButton`「切换模型」（回调打开现有模型选择，由 `workbench_page` 传入，不新建选择器）与「检查宿主连接」（`onOpenHost`）；超时不显示第二个实心按钮。
- 右侧 `技术详情 ⌄`：`caption 11.5/16 textMuted` 文字按钮，默认折叠；展开显示原始 `connError` 于 `SelectableText`（`mono 12/19`、背景 `bgCode`、圆角 `md`、padding 10），右上角 28×28 复制按钮（复制后 1.4s 变 `RuyiIcons.check`）。
- 仅当 `sseError != null || hostError != null` 时渲染；同一时间只显示一张。错误不再使用 `AlertDialog`。

**错误分类纯函数** `SessionErrorView.from(sseError, hostError)`（放 `session_error_view.dart`，不改 bloc 状态结构）：

| kind | 判定 | 标题 zh / en | 说明 zh / en | 主操作 |
| :--- | :--- | :--- | :--- | :--- |
| timeout | sseError 含 `timeout` | 模型响应超时 / Model response timed out | 模型流长时间没有响应，当前会话内容已保留。 / The model stream stopped responding. Your conversation is preserved. | 重试 |
| host | hostError != null 或 `!isConnected` | 宿主连接已断开 / Host connection lost | 桌面端暂时无法访问 ruyi-host，请检查宿主是否正在运行。 / The desktop app cannot reach ruyi-host. Check that the host is running. | 重试 + 检查宿主连接 |
| generic | 其他 SSE 错误 | 连接异常 / Connection issue | 本次请求未能完成，你可以重试或切换模型。 / This request could not finish. Retry or switch models. | 重试 + 切换模型 |

**重试真正生效（A 类修复）**
- `workbench_event.dart` 新增 `WorkbenchStreamReconnectRequested`；`workbench_bloc.dart` 注册 handler：清空 `errorMessage` 与 `errorCode`（复用现有清除语义），若 `activeSessionId != null && connected` 则调用 `_sessionEvents.scheduleReconnect(state.activeSessionId!)`，并 `_refreshKernelHealthInto(emit)`。
- 错误卡「重试」派发该事件；「检查宿主连接」继续走现有 `onOpenHost`；不改变 SSE 驱动与 host 协议。

**顶栏与底栏代码落点**
- `top_toolbar.dart`：删除错误胶囊、错误 `AlertDialog`、`_HostStatusPill` 及其引用；顶栏右侧只保留 `toggle_inspector_btn`。
- `composer_bar.dart`：把 `:1474-1486` 的只读本地/远程/离线文本改成上表可点击的 `InkWell(key: ValueKey('status_connection_button'))`，新增 `onOpenHost` 与 `onErrorStatusTap` 回调参数；保留右侧遥测与 `_ContextWindowButton`；`:1492-1505` 的工作区名 chip 是「切换工作区」入口（`MacosBridge.pickDirectory`），保留但加 Tooltip「切换工作区」。
- `timeline_pane.dart` 或父页面在列表末尾插入 `SessionErrorCard`；滚动到末尾用现有滚动控制器。

**模式徽标中性化**
- `workbench_page.dart:1599-1602`：`dry-run` 与 `replay` 不再用 `palette.warning` / `palette.blue`；统一 `textSecondary` 文字 + `bgSubtle` 背景 + `borderHairline` 描边（替换现 `modeColor.withValues(alpha: 0.08)` 的 pill 底色）；`:1603-1607` 标签 zh `预演` / `回放` / `真实执行`，en `Dry-run` / `Replay` / `Real`；左侧加 12px 图标：预演 `RuyiIcons.test`（`strokeRoundedTestTube01`）、回放 `RuyiIcons.retry`（`strokeRoundedRepeat`）——两者已存在于 `ruyi_icons.dart`，不要引用不存在的 `RuyiIcons.science` / `RuyiIcons.replay`。同一 banner 上的 `kernelMissing`（`palette.error`）与 `Reconnecting`（`palette.warning`）保持语义色。
- `sessions_sidebar.dart:1159-1180`：会话行第二行模式 pill 改为 `bgSubtle` + `borderHairline` + `textSecondary`，文案不直接用 `mode.toUpperCase()`：`dry-run → 预演`（en `Dry-run`）、`replay → 回放`（en `Replay`），`micro (10.5) w600`，圆角 `RuyiRadius.xs (4)`，padding `horizontal 5, vertical 1`。
- 动效：`top_toolbar.dart:67` 的 220ms 改 `RuyiMotion.effective(context, RuyiMotion.panel)`（180ms）；`workbench_page.dart:1124/1258` 同步替换（先确认两处语义是面板过渡）。

**验收**
- 新增 `error_state_test.dart`：超时态首屏 `find.textContaining('TimeoutException')` 为 0，展开「技术详情」后出现；错误卡只有一个 `FilledButton`（「重试」）；顶栏不存在「本地」与错误胶囊；底栏 `status_connection_button` 存在且可点击；点「重试」后 bloc 收到 `WorkbenchStreamReconnectRequested` 并调用 `scheduleReconnect`（用假 session events 断言）；宿主离线用 error 色卡。
- 新增 `mode_badge_test.dart`：`dry-run` 会话的 banner 与侧栏 pill 均为中性色，文案为「预演」，无 `DRY-RUN`/`warning` 背景。
- 截图：顶栏仅标题/历史/检查器；错误卡在时间线末尾；底部连接入口可点击。

---

## 5. Composer 与底部状态栏

### 5.1 现状证据

- `composer_bar.dart:1040-1435` 底行依次：`+`（`addCircle`，**已 28 高**）、`构建 · 需确认`（`_ComposerPopoverMenu`：模式 构建/规划 + 审批策略 需确认/自动拒绝）、`即时插入`（`_ComposerPopoverMenu`：`发送方式` 在 `即时插入 Steer` 与 `排队 Queue` 二选一，**不是开关**）、模型 `_ModelPickerButton`（`maxWidth: 220`，无状态点）、推理强度 `_ComposerPopoverMenu`（6 档 自动/关闭/低/中/高/最高；trigger 图标、文字、chevron **全部 `palette.accent`**，`:1347-1370`）、发送按钮。
- 发送按钮**已达标**：`:1395-1435` `32×32`、圆角 `RuyiRadius.md`、`canSend` 时 `accent` + `elevationLow`、禁用时 `bgSubtle` + `borderHairline`、Tooltip 由 `sendBlockedReason`（`:792-800`）给出具体原因（宿主未连接 / 内核缺失 / 请选择或新建会话 / 发送快捷键）。仅缺 hover 态。
- 三个 popover trigger（`:1150-1180` 预设、`:1205-1235` 投递、`:1337-1370` 推理）与模型 chip 均为 `padding: h6 v4` + 13px 图标 + `label (12/18)` + 14px chevron，实际高约 26、无 hover 背景。
- 右侧遥测（`:1600-1660`）：`_ContextWindowButton` 单独显示上下文 `2%`；旁边的数据库行用 `l10n.tokensAndCache(totalTokensText, cacheHitPct)` 显示 `4.9K tok · 缓存 88%`，其中 `totalTokensText = metrics.totalTokens`（会话累计，`:783`），但界面未标「累计」，与检查器 `2.4K / 128.0K`（当前上下文）看起来像同一指标的两个矛盾数字；Tooltip（`:1584-1589`）已同时列出两者。

### 5.2 本轮落地（不改变交互语义）

- **下拉 trigger 统一**：三个 popover 与模型 chip 统一 `minHeight: 28`、`padding: horizontal 8, vertical 5`、圆角 `RuyiRadius.md (8)`、图标 13、文字 `label (12/18) w500`、chevron 13；hover 背景 `palette.bgHover`。
- **模型 chip**：`maxWidth` 220→180（超出 ellipsis）；左侧新增 6px 状态点（`state.models.where((m) => m.configured)` 非空则 `success`，否则 `textMuted`）；chevron 13 `textMuted`；加 `Key('composer_model_chip')`。不改 `_ModelPickerButton` 的 `OverlayPortal` 下拉逻辑。
- **推理强度 chip**：三处 `accent` 改中性——图标 `textSecondary`、文字 `textSecondary`、chevron `textMuted`；文案加前缀 `推理：自动 / 推理：关闭 / 推理：低 / 推理：中 / 推理：高 / 推理：最高`（en `Reasoning: Auto/Off/Low/…`）；Tooltip 改「推理强度：越高越慢，通常更稳定」；Composer 内宽 `< 520` 时只显示值（`自动/关闭/低/中/高/最高`），Tooltip 不变。
- **即时插入**：保持 `_ComposerPopoverMenu` 与 `Steer/Queue` 两选项不变，只统一 trigger 外壳；当前值 `textSecondary`、打开时 `textPrimary + bgHover`；Tooltip 由现有 `l10n.promptDelivery`（「发送方式」）说明。不改成开关（会改变语义）。
- **发送按钮**：保持现状尺寸/颜色/禁用 Tooltip；仅 `canSend` 时增加 hover 背景 `Color.lerp(palette.accent, palette.textPrimary, 0.08)`。

### 5.3 底栏指标口径（B 类）

- 底栏左侧连接入口按 §4.2；工作区 chip 保留为切换工作区入口。
- 数据库行文案改为带「累计」：`累计 4.9K tok · 缓存 88%` / `Total 4.9K tok · Cache 88%`（l10n `tokensAndCache` 增加 `累计 ` 前缀或拆 key），与检查器概览的 `累计 4.9K`、`2.4K / 128.0K tokens` 对得上；不删除 `212 tok/s`（隐藏属 C 类，见 §8.6）。
- 点击 `_ContextWindowButton` 保持现有详情弹窗（含「当前上下文 / 缓存命中 / 输入输出 / 费用 / 压缩」）。

### 5.4 验收

- 底行可点击元素高度均为 28（`+`、三个 popover、模型 chip）或 32（发送/停止）；Composer 总高 ≤ 132（2 行输入 + 控件行 + 状态栏）。
- 选「推理：中」时 chip 文案 `推理：中` 且颜色非 `accent`；窄宽只显示 `中`；`即时插入` 仍能打开 `发送方式` 并切换 `即时插入/排队`；底栏显示 `累计 4.9K tok · 缓存 88%`，详情弹窗中的当前上下文与概览一致。

---

## 6. 侧栏与全局术语

### 6.1 侧栏会话行与动作（A + B 类）

**现状证据**
- `sessions_sidebar.dart:264-290`：`新建会话` 的 `_SidebarActionRow` 同时传 `shortcut: '⌘N'` 与 `trailing: SizedBox(20×20, PopupMenuButton...)`；`:735` 的条件 `if (shortcut != null && trailing == null)` 导致 `⌘N` 永远不渲染。
- `:1021`：`showMenu = _hovered || widget.active`，激活行常驻 `…` 菜单、时间戳被替换（截图 01/08 激活行无时间）。
- `:341-348`：侧栏「搜索」行只在搜索进行中显示 `esc`，本身无快捷键提示；全局命令中心是 `⌘K`（搜索会话/文件/消息）。二者定位不同但同名易混。
- `:509-535`：`已归档` 开关已有 `hoverColor: bgHover.withValues(alpha: 0.55)`、激活时 `bgSubtle` + `borderHairline`（所以「完全没有 hover/底色」不成立）；真实差距是无图标、未激活时与普通标签无异、`micro 10.5` 偏小。

**改成什么**
1. `_SidebarActionRow` 同时渲染快捷键与 trailing：`Row([Icon, 8, Expanded(label), if (shortcut != null) ShortcutHint, if (trailing != null) 4, trailing])`；`新建会话` 显示 `＋ 新建会话   ⌘N  ⌄`。
2. `_SessionRow`：`showMenu = _hovered || _menuOpen`，激活行非 hover 时正常显示时间戳；hover 后右侧平滑切换为 `…`（`AnimatedSwitcher` 140ms），点击 `…` 仍出原菜单；`_menuOpen` 保持菜单打开期间不闪烁。
3. 侧栏搜索行文案 `搜索` → `筛选会话`（en `Filter sessions`），Tooltip 说明「仅筛选左侧会话列表；全局搜索用 ⌘K」。只有真正绑定 `⌘F` 加速键时才在行尾显示 `⌘F`，不显示假快捷键。
4. `已归档` 开关加 12px `RuyiIcons.archive` + 文字，padding `horizontal 6, vertical 2`，圆角 6，未激活文字 `textSecondary`，激活 `accentSoft` 底 + `accent` 字；保留现有 hover。

**验收**：新增 `sessions_sidebar_test.dart`：`新建会话` 行同时出现 `⌘N` 与下拉按钮；激活行非 hover 时有时间戳；`已归档` 有图标。截图对比。

### 6.2 全局术语表（B 类）

产品同时用「预演 / 演练 / DRY-RUN / Dry-Run」指同一 `dry-run` 模式。统一选择 **中文「预演」/ 英文「Dry-run」**（「预演」更直观表达“模拟但不执行”）：

| 位置 | 现状 | 改为 |
| :--- | :--- | :--- |
| `workbench_page.dart:1603-1607` banner | zh `预演模式` / `回放模式`；en `DRY-RUN` / `REPLAY` | zh `预演` / `回放`；en `Dry-run` / `Replay` |
| `sessions_sidebar.dart:1167` pill | `mode.toUpperCase()` → `DRY-RUN` / `REPLAY` | zh `预演` / `回放`；en `Dry-run` / `Replay` |
| `app_zh.arb:7` `newDryRunSession` | `新建演练会话 (Dry-Run)` | `新建预演会话`；en `New dry-run session` |
| `app_zh.arb:6` `newRealSession` | `新建真实会话` | `新建会话`；en `New session` |
| `composer_bar.dart:985-995` 菜单 | `新建回放会话`、`新建预演会话`（值 `dry-run`） | 保持（与术语一致即可） |
| slash 描述 `:260` | `Create a dry-run session` / `创建预演会话` | 保持 |

`replay` 在 `/replay` 命令、`replay` 事件字段、`event_projector` 内部枚举不改；只改用户可见标签。验收：中文界面任意位置不再出现 `DRY-RUN`/`演练`；英文界面不出现 `DRY-RUN` 全大写徽标。

---

## 7. 视觉纪律（只列可检查项）

| 项目 | 规则 |
| :--- | :--- |
| 主色/操作 | `palette.accent`（浅 `#2B5B60` / 深 `#4F9A9E`）只用于主按钮、选中态、链接、进度与品牌标记；同一屏最多 1 个实心 accent 主按钮（错误卡「重试」、审查空态「查看未提交变更」、Composer 发送、设置页「配置密钥」/「新建 Hook」各自屏内唯一）；不改既有 token 值 |
| 语义色 | 成功/已允许 `#16A34A` / `diffAddedText #166534`；警告/待审批/超时/重连中 `#D97706`；错误/拒绝/破坏性/内核缺失 `#DC2626` / `diffRemovedText #991B1B`；信息 `blue #2563EB`；预演/回放/审计分界线：中性 `textSecondary/textMuted + bgSubtle + borderHairline` |
| 字号 | 交互文字 ≥ `label 12`；正文 `body 13.5/22`；助手元信息 `caption 11.5/16`；`micro 10.5/14` 只用于非交互时间戳、计数、密度徽标；代码 `mono 12/19` |
| 间距/圆角 | 间距只用 `RuyiSpace`（4/8/12/16/20/24/32）；chip 圆角 8、卡片 12、popover 12、小徽标 4–6；pill 仅用于状态点/计数 |
| 命中区 | 图标按钮与可点击 chip ≥28×28；发送/停止 32×32；列表行 ≥32 高；相邻可点击目标间距 ≥4 |
| 焦点/悬停 | 键盘焦点 2px `accent` 外圈 offset 2；hover `bgHover`；pressed 再深一档；禁用前景 `textMuted` 且提供 Tooltip 原因 |
| 动效 | 只用 `RuyiMotion`（instant 90 / micro 140 / panel 180 / modal 200 / ambient 1000），经 `RuyiMotion.effective(context, …)` 使减少动态模式返回 0；本轮替换 `top_toolbar.dart:67`、`workbench_page.dart:1124/1258` 的 220ms；复制确认 1.4s；流式输出期间不整体重排 |
| 禁止项 | 不引用不存在的图标/类（`RuyiIcons.science`、`RuyiIcons.replay`、`_AssistantCard` 均不存在）；不新增包依赖；不改 `protocol/`、`host-go/`、`kernel/`；不引入本地 DB |

---

## 8. 实施切片（5 个可独立合入/回退的 PR + 原型）

每片合并前：`cd clients/desktop && ~/fvm/default/bin/flutter analyze && ~/fvm/default/bin/flutter test`（至少跑受影响测试）；l10n 改动先 `~/fvm/default/bin/flutter gen-l10n`。若 `flutter` 已在 PATH 可等义替换。

### PR-1 · 时间线去噪与阅读节奏（0.5–1 天）
- 范围：§1.1–§1.5。
- 文件：`clients/desktop/lib/features/workbench/domain/usecases/event_projector.dart`（卡片 kind）、`.../presentation/widgets/timeline_pane.dart`、`.../widgets/timeline_markdown.dart`、`core/theme/ruyi_tokens.dart`、`.../widgets/composer_bar.dart`（仅 816 行宽）、`l10n/app_zh.arb` / `app_en.arb` 及生成文件。
- 测试：`test/widgets/timeline_noise_reduction_test.dart`（默认隐藏调试分界线、审计模式显示且翻译、中间步骤不重复 meta、正文宽度 ≤640）；更新受影响的 `event_projector` 单测。
- 截图验收：图 01/08/09/11 同位置无「请求系列 · new series」与橙色缓存胶囊；段落有 8px 间隔；正文列变窄但无裁切。

### PR-2 · 检查器 / 审查 / 命令中心可信度（1–1.5 天）
- 范围：§2.1–§2.6。
- 文件：`.../presentation/widgets/session_overview_panel.dart`、`.../widgets/inspector/review_tab.dart`、`.../pages/workbench_page.dart`（仅 `_CommandPaletteDialog` 区域与 l10n 引用）、`l10n/*.arb`。
- 测试：`test/widgets/session_overview_panel_test.dart`、`test/widgets/review_tab_empty_state_test.dart`、`test/widgets/command_palette_test.dart`。
- 截图验收：图 09 无 `✨ ea`、1 轮只 1 根柱 + 3 色图例、无「暂无后台任务」；图 10 顶部不双主按钮、标题无括号、快照 0 静态；图 06 底栏可见且 `打开浏览器 ⌘5` 完整；图 07 无 `ses_demo_eventstore`、无重复 `store.go`、无 ```` ```go ````。

### PR-3 · 设置与 Hooks（0.5–1 天）
- 范围：§3.1、§3.2。
- 文件：`.../features/settings/presentation/widgets/settings_dialog.dart`、`.../hooks_settings_pane.dart`、`l10n/*.arb`。
- 测试：`test/widgets/settings_dialog_test.dart`、`test/widgets/hooks_settings_pane_test.dart`；更新 `test/widget_test.dart:298`。
- 截图验收：图 13 无重复主题、无 `Blob`；图 14 强调色进入首屏；图 15 仅 1 个实心按钮；图 16 单卡空态 + 统一 `Hook` + 「浏览扩展」可点。

### PR-4 · 连接状态与错误恢复（1.5–2 天）
- 范围：§4.1–§4.2。
- 文件：`top_toolbar.dart`、`composer_bar.dart`（底栏连接入口）、`timeline_pane.dart` 或 `workbench_page.dart`（挂载错误卡）、新增 `session_error_card.dart` 与 `session_error_view.dart`、`workbench_event.dart`、`workbench_bloc.dart`（新增重连事件 handler）、`workbench_page.dart`（`_ModeBanner`、传入切换模型回调）、`sessions_sidebar.dart`（模式 pill）、`l10n/*.arb`。
- 测试：`test/widgets/error_state_test.dart`、`test/widgets/mode_badge_test.dart`。
- 截图验收：顶栏无错误胶囊/本地胶囊；超时错误卡默认折叠技术详情、唯一实心按钮「重试」；点重试后错误清除并触发 `scheduleReconnect`；预演/回放徽标中性色。

### PR-5 · Composer、底栏口径与侧栏打磨（0.5–1 天）
- 范围：§5、§6。
- 文件：`composer_bar.dart`、`sessions_sidebar.dart`、`l10n/*.arb`。
- 测试：`test/widgets/composer_bar_hierarchy_test.dart`、`test/widgets/sessions_sidebar_test.dart`。
- 截图验收：底行统一 28/32 高；推理 chip 非 accent；底栏 `累计 4.9K tok`；侧栏 `⌘N` 可见、激活行有时间戳、`已归档` 带图标；全界面统一 `预演`。

### 8.6 原型验证后再决定（C 类，不进入首期承诺）
1. **空闲态隐藏「即时插入」**（Gemini 建议）：仅 `turnRunning == true` 时显示，空闲态减为 5 控件。需 5 人测试观察是否有人在空闲时预设「排队」；不通过则保持常驻。
2. **移除设置底部「完成」**：若测试出现“不确定是否保存”，保留 `TextButton` 底栏。
3. **默认折叠运行环境**（§2.3）：若测试发现用户常在概览里找工作区路径/宿主地址，恢复展开或调整摘要。
4. **隐藏 `212 tok/s` 到 Tooltip**（Gemini 建议）：观察本地模型用户是否常驻盯速度；默认保留。
5. **错误卡改右上角 popover**（Gemini 方案）：若内联卡「重试」定位时间比现模态框更慢或发现率不足，切换为右上单胶囊 popover（保留 §4.2 的重连事件与折叠技术详情）。
6. **检查器「本会话调用」合并卡、侧栏筛选计数等**：先做可点击原型，无显著收益不做。

---

## 9. 验证与停止条件

1. **截图矩阵**：每个 PR 前后在 1440×900 与 1280×800 下，按相同演示会话拍浅色 / 深色 / 高对比 / 减少动态四组；验收以画廊同一编号的前后对比为准。出现正文被遮挡、裁切、字号回退、图标缺失 → 阻断合入。
2. **5 人任务测试**（PR-4 与 §8.6 必做）：任务含「找到最近一次失败并重试」「把主题改为深色并确认设置在哪生效」「在命令中心找到某个文件并打开」「查看本轮改动并切到未提交变更」「在 Hooks 页新建第一个 Hook / 从 Hooks 跳到扩展页」。记录完成率、耗时、求助次数、误点次数。若 PR-4 错误卡使「重试」定位时间慢于当前模态框，切到 §8.6 第 5 条 popover 方案。
3. **工程门禁**：`flutter analyze` 0 issue、`flutter test` 全绿；`cd tests/go && go test -count=1 ./...` 通过（文档/契约守护）；不新增依赖，不改 `protocol/`、`host-go/`、`kernel/` 行为与架构守护测试。
4. **停止条件**：C 类实验若使可发现性下降或耗时改善 <20%，停止推进并回退该实验；A 类确定性修复（调试分界线、`ea` 误报、`⌘N`、命令中心泄漏、重试不重连）无论实验结果如何都保留。

> 本轮实拍截图、工程门禁与修复记录见 [desktop-ui-ux-v2-verification.md](./desktop-ui-ux-v2-verification.md)。

---

## 10. 置信度、反证与对独立审查的取舍

### 10.1 置信度分层

- **A 类（90–95%，源码与截图逐条核对，可为决定负责）**：`_GeneralPane` 与 `_AppearancePane` 重复 `themeSection`；`settingsTitle = 外观与语言` 被所有分页共用；模型接入页「配置密钥」与底部「完成」同为 `FilledButton`；`（无文件差异）` 带全角括号且 `canCommit` 只看 `knownDirty`；`_extractUsedSkills` 用 `title.contains(lower)` 造成短名技能误报；命令中心固定 460 高、`hint: sessionId`、`hint: f.name`、`m.snippet` 原样渲染；`新建会话` 的 `⌘N` 被 `trailing != null` 条件吞掉；`即时插入` 是 `Steer/Queue` popover 而非开关；发送按钮已 32×32 且禁用态/Tooltip 达标；`request/header` 卡片是 `system` 且 `new series` 未翻译；错误「重试」只调 `WorkbenchKernelHealthRequested` 不重连 SSE；`session_overview_panel` 16 槽位、3 色柱、英文 Tooltip、空任务文案。
- **B 类（65–85%，设计判断，需前后截图与任务测试确认）**：正文 640 列比 820 更易读；段落行高恢复 1.63 + 段距 8px；错误卡放时间线末尾而非 popover；预演/回放徽标中性化；`_ThemePreviewCard` 108→72；运行环境默认折叠、空任务区隐藏；设置「完成」降级为次要按钮。
- **C 类（≤55%，仅假设）**：空闲隐藏「即时插入」；隐藏 tok/s；彻底移除底部完成按钮；概览进一步合并「本会话调用」卡；侧栏筛选计数。

### 10.2 会改变结论的证据

- 若 640 列宽导致表格/代码块横向滚动明显增多 → 退为仅段落 640，代码块/表格 760。
- 若 5 人测试显示内联错误卡「重试」更慢或多数人注意不到 → 切到右上单胶囊 popover，仍保留 `WorkbenchStreamReconnectRequested` 与折叠技术详情。
- 若多人把「完成」当作保存动作 → 保留底栏但改 `TextButton`，不彻底移除。
- 若本地模型/性能用户依赖常驻 `tok/s` → 保留现状。
- 若 projector 单测或其他模块依赖 `request/header` 卡片在普通模式可见 → 保留 `system` 类型，在 `timeline_pane` 过滤层排除 `isSeriesDivider`。

### 10.3 Gemini 独立审查的采纳与纠错

**已复核并采纳**：重试不重连 SSE（`top_toolbar.dart:448` → `bloc:2362-2366`，`scheduleReconnect` 在 `:1239`）；`canCommit`/空态/快照 0；`_extractUsedSkills` 子串误报；`_ModeBanner` 与侧栏 pill 双处琥珀色；设置底部「完成」与「配置密钥」双主按钮、`Blob`/`检查`、预览卡 108px；Hooks 大小写混用 + `priority` 字段名 + 三层空卡；命令中心 460 截断、`ses_*`、重复 `store.go`、raw Markdown；`⌘N` 被吞；激活行时间戳被 `…` 替代；调试分界线类型错误与 `new series` 漏翻译；段落 `1.55 / 1.5px`；`已归档` 缺图标；`220ms` 硬编码。

**复核后不采纳或修正的 Gemini 结论**：
1. `top_toolbar.dart:159` 的 `DRY-RUN` 不存在——顶栏无模式徽标，实际在 `workbench_page.dart` 的 `_ModeBanner`（`:1208` 挂载，`:1599-1607` 着色与文案）与 `sessions_sidebar.dart:1159-1180` 的会话行 pill。
2. `_TurnMiniBar` 只有 3 色（`success`/`blue`/`accent`），`TurnTrustStats` 无缓存写入字段，不存在 `warning` 色的「缓存写入」柱；图例按 3 色写。
3. 「`已归档` 开关无 hover/底色」不成立：`sessions_sidebar.dart:509-535` 已有 `hoverColor` 与激活态 `bgSubtle + borderHairline`；真实差距是无图标、未激活文字偏暗、字号 `micro`。
4. 「中间消息用量脚标重复」需收窄：末尾助手消息在存在轮末统计时已通过 `hideAssistantFooter` 隐藏（`:853-868`），重复只发生在中间步骤消息。
5. 行号偏差：Gemini 引 `settings_dialog.dart:368/833`（实际 `_GeneralPane` 在 `:427`、`themeSection` 在 `:452`；`_AppearancePane` 在 `:1328`、`themeSection` 在 `:1454`）、`review_tab.dart:683`（实际 `canCommit` 在 `:840`）、`hooks_settings_pane.dart:406`（`priority` 说明实际在 `:522-523`）；本方案以复核后的源码位置为准。
6. Gemini 对旧版计划的若干批评（如「计划建议 Composer 合并模式审批」「要求给命令中心补上下键与 Esc」）针对的是更早草稿；当前源码里这些功能早已存在，不重复列入。

### 10.4 对「是否愿意为这些决定冒生命危险」的回答

- 对 **A 类**事实与 bug 修复（重复设置项、原始异常弹窗、`ea` 误报、`⌘N` 被吞、调试分界线、重试不重连、命令中心泄漏内部 ID）：确信度 90–95%，愿意把它们当作可署名的工程决定承担后果，并在合入前用测试与截图逐条证明；若出现 §10.2 的反证，立即按停止条件修正。
- 对 **B 类**审美与信息架构判断（640 列宽、行高、错误卡放时间线、徽标中性、折叠环境）：确信度 65–85%，只愿意以「小步、可回退、可截图对比」的方式下注，不愿意押上不可逆的代价；每条都有明确回退路径。
- 对 **C 类**交互假设（空闲隐藏即时插入、隐藏 tok/s 等）：确信度 ≤55%，不为它们冒任何「生命危险」，先做原型和 5 人任务测试，数据不支持就放弃。任何审美偏好都不能凌驾于用户可测量收益之上。
