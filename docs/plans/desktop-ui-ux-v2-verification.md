# Desktop 视觉与交互优化 v2 · 验收记录

本记录对应 [desktop-ui-ux-v2-plan.md](./desktop-ui-ux-v2-plan.md)（PR-1…PR-5）与实现提交 `118942e`。截图与修复均来自本机 `clients/desktop` Debug 构建，使用隔离的 `RUYI_HOME` 与演示会话数据库（`ses_demo_sidebar`、`ses_demo_eventstore`、`ses_demo_dryrun` 加 1 个因刷新目录而新建的空会话），不包含真实用户数据。共 19 张功能截图 + 8 张精确尺寸主题矩阵截图 + 1 张审计分隔线精确补拍。

## 1. 工程门禁

| 门禁 | 命令 | 结果 |
| :--- | :--- | :--- |
| 静态分析 | `cd clients/desktop && flutter analyze` | No issues found |
| Flutter 单测 | `cd clients/desktop && flutter test` | 303 tests passed（含本次新增 1 条滚动回归测试） |
| 契约/架构守护 | `cd tests/go && go test -count=1 ./...` | 通过 |
| 构建 | `cd clients/desktop && flutter build macos --debug` | 通过（嵌 `ruyi-host` / `ruyi_kernel`） |
| 依赖与边界 | 改动范围核对 | 仅 `clients/desktop/**` 与文档/截图；无新增依赖，未改 `protocol/`、`host-go/`、`kernel/` |

## 2. 截图矩阵

### 2.1 视口说明

- 精确矩阵：**1440×900** 与 **1280×800** 两档，窗口由 macOS Accessibility API 实测调整到目标 points 尺寸；均以同一演示会话「预演批量压缩图片」拍摄浅色 / 深色 / 高对比 / 减少动态四组，共 8 张（§2.3）。Retina 2x 原图截取后缩至对应逻辑尺寸，`sips` 核对输出分别为 `1440×900` 与 `1280×800`。
- 补充功能矩阵：**1445×856**（宽视口）与 **980×674**（`minSize` 附近，比 1280×800 更窄）用于逐页面核对 §1–§6 的 19 张功能截图；980 宽下仍无正文遮挡（见 §3 修复后截图）。
- 主题四组：浅色 / 深色 / 高对比 / 减少动态均已切换并实拍；减少动态只影响动画过程，静态画面与标准一致，另附外观页开关状态。
- 1280×800 的高对比截图捕捉到模型响应超时状态，可同时验证高对比边框与内联错误卡在 Composer 上方的完整可见性。
- 审计分隔线补拍：在 1440×900 窗口下打开 `ses_demo_eventstore`、开启审计模式并滚到时间线顶部，实拍「请求系列 · 新建缓存序列」及中文缓存统计，见 §2.2 第 20 项。

### 2.2 对照清单

| # | 截图 | 对应画廊 / 计划项 | 核对结论 |
| :-: | :--- | :--- | :--- |
| 01 | [01-timeline-light-wide.jpg](./assets/desktop-ui-ux-v2/01-timeline-light-wide.jpg) | 图 01/08 主时间线 · §1、§4 | 无「请求系列 · new series」调试分界线；内联错误卡含标题、说明、折叠的「技术详情」、实心「重试」；顶栏无错误胶囊 / 本地胶囊 |
| 02 | [02-timeline-light-narrow.jpg](./assets/desktop-ui-ux-v2/02-timeline-light-narrow.jpg) | 同上 · 980 窄视口（修复后重建） | 内联错误卡完整可见、位于 Composer 上方；底栏「累计 1.1K tok · 缓存 ...」在 980 宽以省略号收尾，无溢出 |
| 03 | [03-timeline-dark-narrow.jpg](./assets/desktop-ui-ux-v2/03-timeline-dark-narrow.jpg) | 深色主题 · §5/§6 | 对比度与选中态正常；「预演」徽标为中性色；推理 chip 文案「推理：低」 |
| 04 | [04-timeline-tools-light-narrow.jpg](./assets/desktop-ui-ux-v2/04-timeline-tools-light-narrow.jpg) | 图 08 工具调用 · §1.5 | 工具组行（执行工具 2 次 · read_file · shell · 2.2s）≥32 高；行末操作图标 28×28、间距一致；无重复中间步骤用量 |
| 05 | [05-inspector-overview-light-narrow.jpg](./assets/desktop-ui-ux-v2/05-inspector-overview-light-narrow.jpg) | 图 09 检查器 · §2.1–§2.4 | 「Skills 与 MCP」为「暂无已使用技能或已连接 MCP」（`ea` 误报消失）；「工作区 ruyi · main」默认折叠；「上下文占用 2.4K / 128.0K tokens · 1.9% · 累计 4.9K」；「本轮活动」3 色图例 + 真实柱数；`2 工具 0 技能 1 轮次`；无「暂无后台任务」空块 |
| 06 | [06-review-empty-light-narrow.jpg](./assets/desktop-ui-ux-v2/06-review-empty-light-narrow.jpg) | 图 10 审查 · §2.5 | 空态标题「本轮未修改任何文件」无全角括号；「提交更改」降级/禁用而非实心主按钮；「快照历史 0 暂无快照」为静态单行 |
| 07 | [07-command-palette-light-narrow.jpg](./assets/desktop-ui-ux-v2/07-command-palette-light-narrow.jpg) | 图 06 命令中心 · §2.6 | 固定底栏「↑↓ 选择 · ⏎ 打开 · esc 关闭 / N 项结果」；输入框后缀键位串已移除；末项「打开文件」完整可见；文案「新建预演会话」「设置…」 |
| 08 | [08-command-search-light-narrow.jpg](./assets/desktop-ui-ux-v2/08-command-search-light-narrow.jpg) | 图 07 搜索 · §2.6 | 会话命中显示「ruyi · 15:02」而非 `ses_*`；文件显示完整相对路径 + `go` 扩展名提示（无重复 basename）；消息命中已剥离 Markdown 并高亮关键字 |
| 09 | [09-settings-general-light-narrow.jpg](./assets/desktop-ui-ux-v2/09-settings-general-light-narrow.jpg) | 图 13 设置通用 · §3.1 | 标题「设置」；通用页无「主题外观」、无「Blob」；按钮为「环境自检 / 清理无用缓存 / 复制诊断报告」；左下「更改会自动保存」，无「完成」实心按钮 |
| 10 | [10-settings-appearance-light-narrow.jpg](./assets/desktop-ui-ux-v2/10-settings-appearance-light-narrow.jpg) | 图 14 外观 · §3.1 | 主题、对比度、减少动态、强调色 6 个预设在一屏内可见；预览卡高度缩短；底部仅「更改会自动保存」 |
| 11 | [11-settings-appearance-dark-narrow.jpg](./assets/desktop-ui-ux-v2/11-settings-appearance-dark-narrow.jpg) | 深色外观 · §3.1 | 深色下分段控件、强调色块、边框均正确 |
| 12 | [12-settings-appearance-high-contrast-narrow.jpg](./assets/desktop-ui-ux-v2/12-settings-appearance-high-contrast-narrow.jpg) | 高对比 · §3.1 | 「高对比」选中态生效，边框/开关对比度明显提高 |
| 13 | [13-settings-appearance-reduced-motion-narrow.jpg](./assets/desktop-ui-ux-v2/13-settings-appearance-reduced-motion-narrow.jpg) | 减少动态 · §3.1 | 开关为「开」，文案「禁用非必要的动画与页面切换过渡」 |
| 14 | [14-settings-providers-light-narrow.jpg](./assets/desktop-ui-ux-v2/14-settings-providers-light-narrow.jpg) | 图 15 模型接入 · §3.1 | 页面仅有「配置密钥」一个实心按钮，无底部「完成」；DeepSeek / Magpie / Anthropic 状态完整 |
| 15 | [15-settings-hooks-empty-light-narrow.jpg](./assets/desktop-ui-ux-v2/15-settings-hooks-empty-light-narrow.jpg) | 图 16 Hook · §3.2 | 0 Hook 合并为单卡「尚未配置任何 Hook」+「新建 Hook」/「浏览扩展」+ 一行统计提示；无小写 `hook`/`hooks`、无 `priority` 字段名 |
| 16 | [16-settings-extensions-from-hooks-light-narrow.jpg](./assets/desktop-ui-ux-v2/16-settings-extensions-from-hooks-light-narrow.jpg) | §3.2「浏览扩展」跳转 | 点击后设置选中项切到「扩展」，标题同步变化 |
| 17 | [17-eventstore-light-narrow.jpg](./assets/desktop-ui-ux-v2/17-eventstore-light-narrow.jpg) | 图 01 同会话正文 · §1（普通模式） | `request/header` 卡片在普通模式不出现（页内无「请求系列」「new series」）；代码块 / 表格 / 行内代码渲染正常 |
| 18 | [18-audit-trace-light-narrow.jpg](./assets/desktop-ui-ux-v2/18-audit-trace-light-narrow.jpg) | 审计模式 · §1.1 | 开启「显示审计轨迹」后按钮变为「隐藏审计轨迹」，模式徽标出现；分隔线实拍见第 20 项 |
| 19 | [19-file-search-light-narrow.jpg](./assets/desktop-ui-ux-v2/19-file-search-light-narrow.jpg) | 图 07 文件检索 · §2.6 | 搜索 `store.go` 命中 2 条，均为完整路径 + `go` 提示，无重复 basename |
| 20 | [20-audit-series-divider-1440x900.jpg](./assets/desktop-ui-ux-v2/20-audit-series-divider-1440x900.jpg) | 审计模式分隔线 · §1.1（1440×900 精确补拍） | 显示中性色「请求系列 · 新建缓存序列」与「首请求 3.1k · 未缓存 432 · 命中 86%」，无英文 `new series`；同会话普通模式见第 17 项的隐藏结果 |

> 说明：17/18 的实拍早于 §3 的滚动修复，因此图 17 底部可见被 Composer 截断的错误卡顶边；修复后的同状态见 02。

### 2.3 精确尺寸主题矩阵

| 视口 | 浅色 | 深色 | 高对比 | 减少动态 |
| :--- | :--- | :--- | :--- | :--- |
| 1440×900 | [matrix-1440x900-light.jpg](./assets/desktop-ui-ux-v2/matrix-1440x900-light.jpg) | [matrix-1440x900-dark.jpg](./assets/desktop-ui-ux-v2/matrix-1440x900-dark.jpg) | [matrix-1440x900-high-contrast.jpg](./assets/desktop-ui-ux-v2/matrix-1440x900-high-contrast.jpg) | [matrix-1440x900-reduced-motion.jpg](./assets/desktop-ui-ux-v2/matrix-1440x900-reduced-motion.jpg) |
| 1280×800 | [matrix-1280x800-light.jpg](./assets/desktop-ui-ux-v2/matrix-1280x800-light.jpg) | [matrix-1280x800-dark.jpg](./assets/desktop-ui-ux-v2/matrix-1280x800-dark.jpg) | [matrix-1280x800-high-contrast.jpg](./assets/desktop-ui-ux-v2/matrix-1280x800-high-contrast.jpg) | [matrix-1280x800-reduced-motion.jpg](./assets/desktop-ui-ux-v2/matrix-1280x800-reduced-motion.jpg) |

核对结论：两档尺寸下正文列宽、气泡、Composer 与检查器边界均未遮挡或裁切；浅色 / 深色 / 高对比的字号、对比度和语义色正常；减少动态开关生效，静态布局与标准浅色一致；1280×800 高对比下的错误卡完整位于 Composer 上方。

## 3. 实拍发现与修复

### 3.1 已修复：内联错误卡出现时时间线不自动滚动到可见位置（阻断项）

- 现象：在 980×674 最小高度下，会话有新回合后触发 `SSE stream error`，内联错误卡追加到时间线末尾，但列表停留在旧位置，错误卡被 Composer 顶边遮住大半（见修复前 `17-eventstore-light-narrow.jpg` 底部）。
- 根因：`TimelinePane` 的 `BlocConsumer.listenWhen` / 滚动触发条件只监听 `cards.length`、`streamingText`、`streamingReasoning`、`optimisticPrompt`，没有监听 `WorkbenchState.errorMessage`；错误卡是派生 tail widget，不进入 `cards`，因此不会触发 `_scheduleScrollToBottom()`。
- 修复：`clients/desktop/lib/features/workbench/presentation/widgets/timeline_pane.dart`
  - `listenWhen` 增加 `p.errorMessage != n.errorMessage`；
  - 监听器记录 `_lastErrorMessage`，错误新出现（`errorAppeared`）且用户原本贴底（`_pinnedToBottom`）时调度 `_scheduleScrollToBottom()`。
- 回归测试：`clients/desktop/test/error_state_test.dart` 新增「inline error card scrolls into view when transcript overflows」：在 980×674 下构造 14 条溢出卡片，推送 `errorMessage` 后断言 `scrollController.offset == maxScrollExtent`。修复前失败（差 135px），修复后通过。
- 复验：重建 Debug 包后重拍 `02-timeline-light-narrow.jpg`，错误卡完整显示在 Composer 上方。

### 3.2 观察项（非阻断，留待 5 人任务测试）

1. **命令中心的文件结果语义**：选中文件结果会把 `@host-go/eventstore/store.go` 插入 Composer，而不是打开文件预览页（文件预览仍通过检查器「文件」Tab 或 `⌘4`「打开文件」进入）。任务测试需确认用户对「找到某个文件并打开」的预期；如需直接打开文件，应另开小改动。
2. **980 最窄宽度底栏省略**：底栏 `累计 1.1K tok · 缓存 ...` 与分支名在 980 宽被省略号截断；1445 宽完整显示。属可接受的降级，计划目标宽度 1280 不在该档。
3. **演示环境启动瞬间会话列表为空**：隔离 `RUYI_HOME` 首次启动偶发侧栏「暂无会话」但宿主已连接（`ruyi_kernel serve` 已启动）；触发一次目录刷新（新建会话）后 3 个演示会话恢复显示。与本次 UI 改动无直接代码关联，记录以便后续排查启动竞态。

## 4. 仍待人工完成（计划 §9.2）

- **5 人任务测试未执行**：需要 5 位真实参与者完成「找到最近一次失败并重试」「把主题改为深色并确认设置在哪生效」「在命令中心找到某个文件并打开」「查看本轮改动并切到未提交变更」「在 Hooks 页新建第一个 Hook / 从 Hooks 跳到扩展页」，记录完成率、耗时、求助次数、误点次数。当前没有这些数据，因此：
  - 不将 PR-4 的内联错误卡与 §8.6 的 popover 方案做最终取舍；
  - 不推进 §8.6 的任何 C 类实验（空闲隐藏「即时插入」、移除「完成」、默认折叠运行环境、隐藏 tok/s、合并调用卡等）；
  - 不在缺少任务测试证据时宣称 PR-4 交互优于旧模态。

### 4.1 任务测试记录表（待填）

测试前将应用重置为浅色 / 标准对比度 / 减少动态关闭 / 审计模式关闭，并使用隔离 `RUYI_HOME` 的演示数据；主持人只读任务，不提示菜单路径或控件位置。任务原文见 [desktop-ui-ux-v2-plan.md](./desktop-ui-ux-v2-plan.md) §9.2。

| 参与者 | T1 最近失败并重试 | T2 深色主题与生效位置 | T3 命令中心找文件 | T4 本轮改动→未提交 | T5 新建 Hook / 跳转扩展 | 主持人备注 |
| :--- | :--- | :--- | :--- | :--- | :--- | :--- |
| P1 | 待测 | 待测 | 待测 | 待测 | 待测 | |
| P2 | 待测 | 待测 | 待测 | 待测 | 待测 | |
| P3 | 待测 | 待测 | 待测 | 待测 | 待测 | |
| P4 | 待测 | 待测 | 待测 | 待测 | 待测 | |
| P5 | 待测 | 待测 | 待测 | 待测 | 待测 | |

单元格格式：`完成/未完成 · 用时秒 · 求助次数 · 误点次数`，如 `完成 · 18.4s · 求助 0 · 误点 1`。完成后按任务汇总完成率与中位用时，并填写：PR-4 决策（保留内联错误卡 / 切换 popover / 原因）；§8.6 是否推进任一实验（是 / 否 / 原因）。

## 5. 结论

- PR-1…PR-5 的代码实现、单测与工程门禁均已通过；截图实拍核对未发现字号回退或图标缺失，唯一阻断项（内联错误卡被遮）已修复并补回归测试。
- 自动可验证部分已完成，包括 1440×900 与 1280×800 精确窗口、四主题矩阵与审计分隔线的全量实拍；剩余 5 人任务测试属于外部条件未满足的验收项，状态保持「待人工验证」。
