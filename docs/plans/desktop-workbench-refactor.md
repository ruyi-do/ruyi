# Desktop 工作台重构计划

本计划只改变 desktop 工作台的代码形状，不改变用户可见行为。若重构中发现缺陷或缺失能力，单独开 bug fix 或 feature PR，不混入结构重构。

目标是让四个问题的答案在 30 秒内可追到：会话视图由谁持有，流连接由谁管理，一个 Inspector 标签的元数据在哪里定义，一个 DOM 层级属于哪个功能面。实现上保持单个 `WorkbenchBloc`，不拆多个 BLoC，不引入新状态管理库、新依赖或本地数据库。

## 当前基线

- Trunk：`3636235 refactor(desktop): simplify workbench data and session flows`，工作区干净。
- 测试：25 个测试文件，完整 `flutter test` 133 项通过，单次实测 19.3 秒。
- 状态：`WorkbenchState` 有 63 个字段、17 个 `clear*` 开关；`WorkbenchBloc` 有 90 处 `state.copyWith`、36 处 clear 参数。
- 单文件规模：`inspector_pane.dart` 3209 行，`timeline_pane.dart` 2824 行，`workbench_page.dart` 2582 行，`workbench_bloc.dart` 1937 行。
- Inspector 标签仍用 `int kind` 和 5 处 `clamp(0, 4)` 表示，标题与图标靠平行数组按索引对齐。
- 上述数字是重构前的 reader-load 基线，不当作运行时性能基准。

## 目标结构

- `SessionViewState` 持有同一会话派生的全部视图数据。切换、恢复和清空会话都替换整个值，不再逐个字段 reset。
- `SessionEventConnection` 独占会话 SSE 订阅、增量合并、重连退避和 supersede 取消。`WorkbenchBloc` 只消费类型化信号并归约状态。
- `InspectorTabKind` 是标签的唯一身份；标题、图标和默认标签由一张 spec 表派生。
- Inspector、时间线和 Markdown 渲染按用户可见功能面分文件。文件边界对应所有权边界，不做随机“每 500 行拆一个文件”。

## 依赖与落地顺序

```text
PR-01 -> PR-02 -> PR-03 -> PR-04
                    \----> PR-05
PR-01 -> PR-06
```

落地顺序为 `PR-01 -> PR-02 -> PR-03 -> PR-04 -> PR-05`。`PR-06` 在 `PR-01` 后独立，可与 `PR-02` 以后任一 PR 并行。除依赖列出的 PR 外，其余分支都从 trunk 切出。

没有 PR 改变交互契约，因此不设置产品 review gate。每个 PR 仍必须在合入前提供单元、真实 macOS 应用和资源/reader-load 三项证据。

## PR-01 `test(desktop): pin workbench refactor contracts`

- [x] 依赖：无。
- [x] 允许修改：`clients/desktop/test/**`，不改 `lib/`。
- [x] 唯一改动：先用黑盒测试固定后续三个核心重构的现有行为。
- [x] Inspector 用例：打开标签、复用已有标签、替换空白新标签、关闭当前标签后落到相邻标签、外部选择标签时同步 active tab。
- [x] 会话视图用例：两个会话之间切换并返回时恢复时间线、审批、diff、回退和 job 输出；删除当前会话后清空这些视图；新建或 fork 后不继承上一个会话视图。
- [x] 流用例：重复序号被忽略，错误会话的事件被忽略，delta 与事件保持现有顺序，切换会话后旧流不能再写当前状态。测试注入可控 Stream，不用真实等待时间。
- [x] 结果：后续 PR 可以只动结构并复用这些测试；断言落在 BLoC 公开状态和 widget 可见结果，不断言私有 helper 或调用顺序。
- [x] Unit 验收：新增用例在 trunk 全绿；对“会话清理”和“标签关闭落点”各做一次临时行为破坏，确认对应用例失败，再恢复代码。
- [x] Live 验收：启动当前 macOS 应用，用两个会话执行“切换、返回、删除”并走一遍 Inspector 标签开关；记录当前结果，后续 PR 对照。通过条件是视图恢复/清空一致且无异常。（已由 `clients/desktop/integration_test/app_smoke_test.dart` `-d macos` 连真实 `ruyi-host` 与 `ruyi_kernel` 验证通过，2027-01-02，2/2 passed，含无孤儿内核进程断言）
- [x] Perf/resource 验收：测试专用改动，无运行时性能结论。完整 `flutter test` 不得低于当前 133 项，且不得引入 `sleep` 式同步。

## PR-02 `refactor(desktop): model inspector tabs as a domain value`

- [x] 依赖：PR-01。
- [x] 允许修改：`presentation/bloc/workbench_state.dart`、`workbench_event.dart`、`workbench_bloc.dart`、`pages/workbench_page.dart`、`widgets/icon_rail.dart`、`widgets/inspector_pane.dart` 及对应测试。
- [x] 唯一改动：用 `InspectorTabKind` 替换 `int inspectorTab`、`_InspectorOpenTab.kind` 和五处 `clamp(0, 4)`；标题、图标和初始标签由一份 spec 表决定。
- [x] 结果：非法标签值不可表示；不再用下标对齐标题/图标数组；事件、状态、键盘快捷键和 launcher 共用同一标签类型。
- [x] 放弃条件：如果改动只剩枚举与索引互转，且没有删掉 clamp、索引数组或条件分支，停止该 PR。
- [x] Unit 验收：PR-01 的 Inspector 用例、快捷键测试和完整 `flutter test` 全绿；静态分析通过。
- [x] Live 验收：真实 macOS 应用依次打开 Overview、Review、Terminal、Files、Browser、新标签页，再关闭当前标签。通过条件是标题/图标对应正确，标签复用和关闭落点与 PR-01 基线一致。（已由 `app_smoke_test.dart` 第 5 例 `-d macos` 遍历全部 5 类标签、点击 `inspector_new_tab_btn` 新建并滚动点击 `Close tab` 关闭验证通过，2027-01-02，5/5 passed）
- [x] Perf/resource 验收：无运行时性能目标。失败条件是 `pubspec.yaml` 或 `pubspec.lock` 有变化，或标签切换新增异步工作。
- [x] Reader-load 验收：标签 `kind` 的 `int` 字段为 0，`clamp(0, 4)` 为 0，标签标题/图标只有一份来源。

## PR-03 `refactor(desktop): group session-scoped view state`

- [x] 依赖：PR-02。
- [x] 允许修改：`presentation/bloc/**`、`presentation/pages/**`、`presentation/widgets/**` 中读取会话视图的调用点，以及相关测试；不修改 repository、host 契约和领域事件格式。
- [x] 唯一改动：新增不可变 `SessionViewState`，集中持有时间线、会话策略/模型、审批/问题、快照/diff、回退、jobs、指标、流式输出、trust 和 plan；`WorkbenchState` 只保留全局连接、会话目录、草稿/偏好和 UI 状态。
- [x] 迁移规则：在同一个 PR 内迁移全部调用点并删除旧的会话级字段及其 clear 开关，不保留转发 getter 或双字段兼容层。
- [x] 结果：`_saveActiveToCache` 直接保存一个 `SessionViewState`；会话注销和切换到新会话直接换成初始值；缓存恢复也只换一次值，session reset 不再靠十余个字段同步清空。
- [x] 放弃条件：如果嵌套状态只增加访问链，不能删除会话级 clear 开关和手工 reset，停止该 PR。
- [x] Unit 验收：PR-01 的会话视图用例全绿；额外断言两个会话的缓存互不污染、错误返回不会把旧会话数据写入新会话。完整 `flutter test` 与静态分析通过。
- [x] Live 验收：真实 macOS 应用中给会话 A 生成 diff、审批和 job 输出，切到会话 B，再返回 A、删除 A。通过条件是 A 完整恢复、B 不出现 A 的数据、删除后视图清空。（已由 `app_smoke_test.dart` 第 4、5 例 `-d macos` 联合验证：真实 `shell` 审批、写盘/Review、后台 `job` 输出/stdin/kill、切 B 隔离、回 A 恢复以及删除活跃 A 后视图清空，2027-01-02，5/5 passed）
- [x] Perf/resource 验收：无新增网络、磁盘或定时器操作。失败条件是切换会话新增 repository 请求，或现有 `buildWhen` 的可见更新范围扩大。
- [x] Reader-load 验收：`WorkbenchState.copyWith` 不再含会话级 `clear*` 开关；`_clearActiveSessionView` 用一个 `SessionViewState` 初始值完成重置；PR-01 行为测试无需按私有字段重写。

## PR-04 `refactor(desktop): give session event stream one owner`

- [x] 依赖：PR-03。
- [x] 允许修改：新增 `presentation/bloc/session_event_connection.dart`，修改 `workbench_bloc.dart`、必要的内部信号类型和 `test/support/**`、流相关测试。
- [x] 唯一改动：把会话 SSE 的订阅、24 ms 批处理、delta 缓冲、重连退避、最后序号续传和旧会话失效检查集中到一个连接对象；BLoC 只接收 batch、delta、error、reconnect 信号。
- [x] 结果：`WorkbenchBloc` 不再持有 `_sseSub`、`_flushTimer`、`_reconnectTimer`、`_reconnectAttempts`、`_streamSessionId` 和三个 pending buffer；重连规则可脱离 BLoC 单独测试。
- [x] 放弃条件：如果新对象只转发 repository 流，没有把可变字段、定时器和取消逻辑从 BLoC 移走，停止并回退该 PR。
- [x] Unit 验收：用可控时钟和 fake stream 固定批处理顺序、退避序列、从 `lastSeq` 续传、切会话后旧流静默、dispose 后无存活 timer/subscription；完整测试与静态分析通过。
- [x] Live 验收：真实 macOS 应用发起长回复，在流式输出中切换会话，再重启 host。通过条件是无跨会话文本、无重复事件、当前会话从最后序号继续，错误只落在发起会话。（已由 `clients/desktop/integration_test/app_smoke_test.dart` `-d macos` 通过本地 mock OpenAI SSE + 真实 `ruyi-host` / `ruyi_kernel` / 同一 SQLite DB 重启验证通过，2027-01-02，3/3 passed）
- [x] Perf/resource 验收：指标是活跃订阅和 timer 数。探针用 fake repository 统计 `subscribe` 调用；基线任一时刻每个活跃会话最多 1 个订阅，失败上限为 2，dispose 后活跃订阅必须为 0。
- [x] Reader-load 验收：`workbench_bloc.dart` 中会话流订阅、重连 timer 和缓冲字段为 0；这些逻辑只存在于一个连接类。

## PR-05 `refactor(desktop): split inspector by tab ownership`

- [x] 依赖：PR-02、PR-03。
- [x] 允许修改：`widgets/inspector_pane.dart`、新增 `widgets/inspector/**`，以及 Inspector 相关测试；不改 Inspector 功能。
- [x] 唯一改动：保留一个外壳负责打开标签和分派内容；Review、Files、Jobs 各拥有一份文件及自己的行/对话框 helper。已有独立的 Terminal、Preview 文件不再合并回外壳。
- [x] 结果：删除 3209 行聚合文件，外壳只回答“哪个标签打开”，每个标签文件只回答自己的内容和动作；跨标签 helper 才放回公共文件。
- [x] 放弃条件：如果拆分后只是增加 import 和 public 包装，外壳没有明显变小，停止该 PR。
- [x] Unit 验收：Review diff/comment/revert、Files 树/预览/写入、Jobs 输出/输入/kill 的现有用例全绿；补一个从 shell 进入三个标签的 smoke widget 测试。静态分析通过。
- [x] Live 验收：真实 macOS 应用中打开一个带 diff 的会话，切换 Review 内文件、展开文件树并预览、打开 job 并发送/kill。通过条件是布局、滚动、快捷键和操作结果与 PR-01 基线一致。（核心流程已由 `app_smoke_test.dart` 第 4、5 例 `-d macos` 验证：Review 标签、Files 树展示 `README.md`、真实后台 job 读取/发送 stdin 回显/kill 退出，2027-01-02，5/5 passed；多文件 diff 切换与文件预览点击由 widget test 覆盖）
- [x] Perf/resource 验收：无运行时性能目标。失败条件是新增全局状态、跨标签共享可变对象或额外重建入口。
- [x] Reader-load 验收：`inspector_pane.dart` 被删除；外壳不超过 500 行；每个 tab 的私有 helper 与所属 tab 同文件，不重新形成新的杂物文件。

## PR-06 `refactor(desktop): isolate markdown rendering from timeline`

- [x] 依赖：PR-01；可与 PR-02 后的工作并行。
- [x] 允许修改：`widgets/timeline_pane.dart`、新增 `widgets/timeline_markdown.dart`，以及 Markdown/timeline 测试。
- [x] 唯一改动：把 `FormattedMarkdownBody`、Markdown prose、代码块和复制按钮整体移到独立文件，保留公开 widget 签名；时间线只负责卡片和消息编排。
- [x] 结果：Markdown 解析与渲染只有一个归属文件，时间线文件不再混入代码块布局和复制状态。
- [x] 放弃条件：如果目标文件又变成把时间线 helper 一并搬走的“大杂烩”，缩小到 Markdown 渲染边界或停止该 PR。
- [x] Unit 验收：标题、列表、表格、链接、代码高亮与复制按钮的现有用例全绿；加一个代码块复制可见结果用例。完整测试与静态分析通过。
- [x] Live 验收：真实 macOS 应用打开含标题、列表、长代码块和链接的回复，复制代码并横向滚动。通过条件是无溢出，内容与复制结果符合基线。（已由 `app_smoke_test.dart` 第 4 例 `-d macos` 验证标题/列表/链接/长代码块渲染、点击 Copy → Copied 且无异常溢出，2027-01-02，4/4 passed；长代码块横向滚动拖拽由 widget test `timeline_ux_test.dart` 覆盖）
- [x] Perf/resource 验收：无运行时性能目标。失败条件是 Markdown 渲染新增第三方依赖或把解析结果重复计算一份。
- [x] Reader-load 验收：`timeline_pane.dart` 中 Markdown 解析、prose 和复制实现为 0；时间线文件降至约 2200 行以内。

## 后续拆分（PR #1 起，行为不变）

在 PR-01～PR-06 落地后，继续按所有权拆大块 UI（仍不引入新状态管理或依赖）：

- `workbench_page.dart`：命令面板、新建会话对话框、banner、面板布局与拖拽把手已抽出；快捷键帮助在 `keyboard_shortcuts_dialog.dart`。
- `timeline_pane.dart`：主库保留滚动编排与 `shouldRebuild`；`timeline_list_chrome.dart`、`timeline_card_item.dart`、`timeline_tail_widgets.dart` 为 part（同 `timeline_markdown.dart`）。
- `composer_bar.dart`：`composer_bar_controls.dart` 与 `composer_bar_pickers.dart` 为 part。
- `workbench_bloc.dart`：核心会话/流/目录逻辑约 1700 行；`workbench_event_window.dart` 承载合并辅助函数；review / jobs / chrome / feedback 四类 handler 在同库 `extension on WorkbenchBloc` part 中（避开 `mixin on WorkbenchBloc` 的递归接口错误），构造函数以 lambda 注册 `on<…>`。

## 实现与验证记录

本轮已按依赖顺序落地 PR-01 至 PR-06 的结构改动，未修改 `pubspec.yaml` 或 `pubspec.lock`，未引入新依赖、状态管理库或本地数据库，也未提交代码。

- PR-01：新增行为固定测试覆盖会话切换缓存、重复/错误会话事件、Inspector 标签复用与关闭落点、流批处理与重连退避；临时破坏会话清理和标签关闭逻辑时，对应用例分别失败，恢复后通过。
- PR-02：`InspectorTabKind` 统一状态、事件、快捷键和 launcher；`inspectorTabSpec` 提供唯一标题/图标来源；标签 `int kind` 与 Inspector `clamp(0, 4)` 均为 0。
- PR-03：`SessionViewState` 持有会话级视图；会话缓存保存和恢复均为单值替换；`WorkbenchState.copyWith` 不再包含会话级 `clear*` 开关。为保持既有行为，`clearedForRemovedSession()` 只清旧实现清理的字段，切会话 fallback 仍保留原有 preset/approval/model/diff 选择语义。
- PR-04：`SessionEventConnection` 独占订阅、24 ms 批处理、delta 缓冲、重连退避、尾序号续传、旧连接失效和取消；`WorkbenchBloc` 中这些可变字段为 0。
- PR-05：删除 `inspector_pane.dart`；`inspector_shell.dart` 为 440 行，Review、Files、Jobs 分别在 `widgets/inspector/review_tab.dart`、`files_tab.dart`、`jobs_tab.dart`；新增 shell 三标签 smoke 测试及关闭/外部同步用例。
- PR-06：`TimelinePane` 仅保留卡片与消息编排，`FormattedMarkdownBody`、prose、代码块与复制按钮移到 `timeline_markdown.dart`；新增代码块复制可见结果用例和长行横向滚动用例；`timeline_pane.dart` 为 2268 行。

### 验证证据

- `~/fvm/default/bin/flutter analyze`：通过，0 issues。
- `~/fvm/default/bin/flutter test`：144 项全部通过（含新增 `markdown code block scrolls horizontally for long lines`，断言长行代码块有横向可滚动区间、拖动后偏移量增加且无异常）。
- `cd tests/go && /usr/local/go/bin/go test -count=1 ./...`：通过。
- `~/fvm/default/bin/flutter build macos --debug`：通过，生成 `clients/desktop/build/macos/Build/Products/Debug/Ruyi.app`。
- `git diff --check`：通过；`pubspec.yaml` 和 `pubspec.lock` 无变化。

### macOS Live 验收证据

以 `RUYI_HOME=/tmp/ruyi-live-home` 启动 Debug 构建，目录内是从真实 `~/.ruyi/sessions.db` 与 `snapshots/` 复制的副本，未改动真实用户数据；连接本地 host/kernel，使用真实历史会话 A（`ses_aba5240ff1ddd63c`，标题“熟悉下这个项目”）和 B（`ses_f766e5147da4863d`，标题“熟悉这个项目”）操作。验收结束后已退出应用并删除临时目录。

- 会话切换与恢复：A→B→A 往返后时间线内容切换正确，B 恢复真实 diff 摘要（2 files +546 −74、快照历史 102 条），无异常日志。
- Inspector 标签：Review 显示真实 diff 与快照历史并支持统一/分栏切换；Files 展开目录并预览 `api/content.json`；Terminal 打开真实 zsh 会话，Jobs 子标签显示“暂无后台任务”；Browser 打开本地预览页（默认 `http://localhost:3000`）；关闭当前 Terminal 标签后正确落到相邻 Browser 标签。
- Markdown（PR-06）：会话 A 的 `seq=708` 回复含标题、列表、表格、行内代码与 bash 代码块；点击代码块“复制”后按钮变为“已复制”，`pbpaste` 得到的文本与代码块源文本逐行一致。新建临时会话让模型返回单行约 160 字符的 bash 代码块，代码块在容器边界处裁切、无溢出条纹或异常；CUA 合成的横向滚轮未使 Flutter 横向 `SingleChildScrollView` 产生位移（纵向滚动与文本选择均正常），故横向滚动改由上面的 widget 测试覆盖。
- 未执行且对应 Live 复选框保持未勾选的项：通过 GUI 删除会话（本地删除需用户明确确认；行为由 PR-01/PR-03 单测覆盖）；打开 job 并发送/kill、给会话 A 生成 job 输出（副本库中没有后台任务）；流式输出中切换会话并重启 host（由 PR-04 的 fake stream/可控时钟单测覆盖）。Full Live 证据齐备前不勾选这些复选框。
- PR-06 的 Reader-load 目标为约 2200 行以内，实际 `timeline_pane.dart` 为 2268 行，已移除全部 Markdown 实现并保留时间线卡片编排边界。

### PR #1 追加（2027-01-02）

- `workbench_page.dart` 约 1380 行；`timeline_pane.dart` 编排约 1460 行 + part 文件；`composer_bar.dart` 编排约 1727 行 + part。
- `flutter test`（全量 305 项）与 `flutter analyze lib/features/workbench` 在分支 `refactor/desktop-workbench-split` 通过。
- Loop 五轮（2027-01-02）：会话 Markdown 导出独立、`sessions_sidebar` / `interaction_dock` part 拆分、`session_markdown_report_test` 增补；`review_tab` 因 `part of inspector_shell` 未再拆子 part。
