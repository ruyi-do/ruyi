# Ruyi Desktop 视觉与交互竞品差距分析及补齐方案

> **审计基线**：2026-12-29，提交 `7c2e339`（含多会话摘要流、会话 LRU 缓存、`tool/call` 与 `tool/result` 聚合、Markdown 表格/任务列表/基础高亮、ANSI 颜色、Git 分支 chip、通知点击回跳、窗口位置保存、MCP/Skills 状态接口与 config-only 徽标）。
>
> **定位**：本文是 [desktop-competitive-gap-analysis.md](./desktop-competitive-gap-analysis.md) 的视觉与交互专项深化，重点回答三个问题：Ruyi 与 2026 年主流 Agent 桌面端在**看得见的视觉语言**与**用得顺的交互闭环**上还差什么、为什么差、以及最值得怎么补。架构级断链（EHABI、MCP、快照语义等）仍以原审计文档和 [desktop-roadmap.md](../desktop-roadmap.md) 为准。
>
> **调研对象**：OpenAI Codex Desktop、Claude Desktop（Code + Cowork）、ZCode（Z.ai）、Qoder、DeepSeek Harness（DSH）、Cursor 3。资料来自公开官方文档、更新日志与第三方实测文章（文末列出来源），检索日期 2026-12-29；第三方内容均标注为二手参照，具体能力以各产品实机为准。
>
> **方法**：逐文件通读 `clients/desktop/lib/`、`host-go/httpapi/`、`clients/desktop/macos/Runner/` 与相关测试；统计硬编码样式、字号分布、动效数量、语义标签覆盖；对照竞品公开的界面结构、交互范式与近期发布记录，按“现状证据 → 竞品标杆 → 最佳方案 → 验收标准”输出 30 条差距。

---

## 0. 执行摘要

Ruyi 的内核底座在六款产品里最接近“可信赖的本地自主性”：三模式（real / dry-run / replay）、只追加事件日志、Shadow-Git 步前后快照、Capability Token、可回放审计，都是竞品短期难以复制的资产。但当前桌面端在视觉与交互上仍表现为“**高能力内核 + 原型级外壳**”，主要差距集中在五处：

1. **视觉系统未成品化**：仅有 1 个色彩 `RuyiPalette`，没有字体、间距、圆角、阴影、动效、主题对比度令牌；界面中散落 17 种字号、20 处独立硬编码颜色、仅 2 处 `Curves.easeOut` 动画，缺少骨架屏、Toast、复制反馈与 reduced-motion 适配。
2. **核心输入与审阅交互落后一代**：Composer 仍是“文本框 + 几个按钮”，没有 `/` 命令浮层、`@` 文件引用、`#` 会话引用、附件/粘贴/拖拽、推理强度与执行模式控件；Review 面板没有行号、语法高亮、hunk 级操作、内联评论与 IDE 打开；Jobs 仍是 `SelectableText` 伪终端 + 1.2s 轮询。
3. **信任资产没有变成可见体验**：`fs/observed`、`effect/intent`、`effect/outcome`、`control/applied` 在投影层被丢弃；每轮没有“快照 / 缓存命中 / 成本 / 回滚至此 / Fork”信任条；dry-run 与 replay 只在角落以小标签出现，甚至新建会话入口没有 replay。
4. **断链与空态仍会伤信任**：MCP 只展示配置不工作、Skills 只列不注入、无 kernel 时仍“看似在跑”、发送失败先清空输入、后台会话完成/失败仅有 7px 圆点、首次启动没有引导、设置/鉴权/插件三套视觉风格不统一且存在硬编码英文。
5. **视觉与交互没有工程化护栏**：没有 golden/截图回归、没有键盘全流程测试、没有语义标签与焦点管理规范、没有令牌 lint；改一处样式需要手工比对，体验容易继续漂移。

**如果只做三件最能拉开代差的事**：

1. **建立 Ruyi Design Tokens v2 + 动效/反馈基础件**，并把 Turn / Trust Bar / Composer / Review 四个核心组件重做（视觉与气质一次性拉开差距）。
2. **打通 Composer 的上下文交互**（`/`、`@`、`#`、附件、模式、推理强度与前文已就绪的 `/workspace/files`、`/skills` 接口），并补齐消息级“重试 / 回滚至此 / Fork 从此 / 错误恢复”闭环。
3. **把“信任”做成第一眼可见的产品语言**：模式横幅、每轮 Trust Bar、内联审批风险卡、Review 工作台（本轮 / 会话 / HEAD）+ 真终端；同时把 MCP/Skills 与 kernel 就绪状态做成诚实且可操作的闭环。

---

## 1. 竞品范式速览（2026-12）

| 竞品 | 视觉气质 | 关键交互范式 | 对 Ruyi 的直接启发 |
| :--- | :--- | :--- | :--- |
| **OpenAI Codex Desktop** | 冷静、信息密集的三栏工作台；右侧 Review 是主舞台 | 多线程并行 + Local/Worktree/Cloud；Review 面板支持未提交 / 全分支 / 仅上一轮三种范围、行内评论、按文件/改动块暂存或回滚、App 内 commit/PR；`⌘K`/`⌘⇧P` 命令菜单、`⌘J` 终端、`⌘⌥B` Review；Automations + Triage 收件箱；内置浏览器与元素批注 | Review 不是附属 tab，而是“施工验收台”；所有工作流都有明确快捷键与范围切换；自动化结果需要统一收件箱 |
| **Claude Desktop（Code / Cowork）** | 克制、留白多、干净的原生 macOS 质感；强调“过程可见” | Chat/Cowork 统一对话；计划与待办、正在使用的上下文/文件始终显眼；分步进度指示、可随时介入；计划先审阅后执行；Artifacts 与文件夹授权；双击 Option 全局唤起、截屏/窗口附加上下文、语音听写 | 长任务用户最想知道“它打算怎么做、正在看什么、做到哪了”；把计划/待办/上下文做成常驻可视层，而非日志流 |
| **ZCode（Z.ai）** | 深色优先、较强设计系统感；大量快捷入口与面板化 | ADE 侧边面板 + 新标签页（文件/浏览器/终端/审查/部署/辅助对话）；`@` 文件/文件夹/技能/智能体、`#` 历史会话、`/` 命令、`$` 技能；四档执行模式与推理强度；任务列表按项目/分组/最近更新/未读筛选、自定义彩色分组、拖拽、归档管理；`⌘K` 命令中心；内置浏览器点选元素作为上下文；Mermaid/表格/图片/PDF 预览与工具条；后台长命令；一键撤销改动；手机远控与 Bot 渠道 | “输入框就是任务控制台”；上下文引用符号要成为肌肉记忆；任务列表要支持多种组织与筛选；预览与审查是一等能力 |
| **Qoder（Alibaba）** | 清爽、产物导向、三栏任务工作台 | Quest 左任务列表（Running / Action Required / Ready / Error）、中对话、右产物（Spec / Changed Files / Preview）；“My Quests”看板与拖拽分屏；Skill UI 在对话内渲染交互式 HTML；产物区 Add to chat；空态文件树点击引导；提示词一键优化；专家团/子智能体 | 右侧不是“信息杂项”，而是本轮交付物；空态要用点击引导降低第一步成本；对话内组件需要事件回传形成闭环 |
| **DeepSeek Harness（DSH）** | 极客可玩、主题与插件高度可换；基础界面朴素 | “一切皆插件” + Creator Mode 对话内造插件；社区插件市场按 L1–L5 验证与安全扫描分级；`dsh-ui` 围栏在回复内渲染卡片/表格/图表/表单/Mermaid/3D 等交互组件并把用户操作事件回传模型；启动屏/皮肤/字体等界面插件 | 可扩展性需要可视化与信任分级；生成式交互 UI 可以成为差异化，但必须白名单与事件闭环 |
| **Cursor 3** | 精致、克制、面向 Agent 的现代 IDE 气质 | Agents Window（本地/worktree/云端/SSH 并行）；Design Mode 在浏览器中标注/框选 UI 元素（`⌘⇧D`、Shift 拖动、`⌘L` 加入聊天、`⌥` 点击加入输入框）；Diff 视图暂存/提交/PR；文件视图保留 LSP；内置浏览器与插件市场 | Agent-first 不代表丢掉专业深度；可视化上下文选择（点选元素）极大降低沟通成本；Diff 与 Git 收口必须完整 |

### 1.1 2026 年竞品的交互共识

1. **过程透明优先于结果堆砌**：计划、待办、当前文件、当前步骤、进度指示必须可见且可介入（Claude Cowork、Qoder Quest、ZCode Goal）。
2. **输入框是任务控制台**：上下文引用（`@`/`#`/`$`）、命令（`/`）、模式、模型、推理强度、附件、发送/停止都在同一处（ZCode、Codex、Cursor）。
3. **Review 是工作台而非日志**：范围切换、行内评论、按块/文件回滚、提交/PR、跳转编辑器（Codex、Cursor、Qoder）。
4. **键盘优先 + 命令中心**：`⌘K` 覆盖操作/任务/文件搜索，关键面板有稳定快捷键并可自定义（Codex、ZCode）。
5. **终端与预览是真能力**：真 PTY、后台命令、内置浏览器/元素选择、Mermaid/表格/PDF/图片预览（ZCode、Cursor、Claude）。
6. **并行任务需要状态收件箱**：任务状态、未读、待处理、完成、失败、自动化结果统一收口（Codex Triage、Qoder My Quests、ZCode 任务列表）。
7. **微交互与动效服务状态感知**：思考/工具/加载共用一致的微动效并在减少动态效果时静态化（ZCode 插件描述、主流桌面产品实践）。
8. **扩展与组件可编程**：插件市场 + 信任分级 + 生成式交互 UI（DSH、Cursor、Claude Connectors）。
9. **原生速度与系统唤起**：全局热键、系统通知、深链、多窗口、Dock 角标、原生材质（Claude 双击 Option、macOS 原生约定）。

---

## 2. Ruyi 的最佳定位：安静可信的本地自主工作台

Ruyi 不应复制成“更轻的 Electron IDE”，也不应靠花哨启动动画和大面积渐变讨好用户。最佳路线是 **Calm Trustworthy Command Center（安静可信的指挥台）**：视觉上克制、信息密度适中、有 macOS 原生呼吸感；交互上把“预演 → 授权 → 执行 → 快照 → 回滚 / 回放”做成可感知的闭环。

### 2.1 五条视觉与交互原则

1. **Trust Visible（信任可见）**：模式（real / dry-run / replay）、能力边界、审批理由、快照节点、每轮缓存/成本必须持续可见，且可一键行动。
2. **Calm Density（克制的密度）**：界面安静但有信息层次；正文不堆满装饰，机器输出与 Agent 讲述分层；色彩只用于语义与状态。
3. **Progressive Disclosure（渐进披露）**：默认只展示结论与关键状态；参数、diff、原始事件、日志通过展开/抽屉/检查器按需出现。
4. **Keyboard First（键盘优先）**：高频动作全部有快捷键，焦点可见、可预期、可恢复；鼠标与键盘路径等价。
5. **Native Craft（原生质感）**：遵循 macOS 标题栏、材质、菜单、通知、Keychain、签名公证与动效节奏；不引入 WebView 壳与重前端框架。

### 2.2 三个标志性体验（竞品短期难复制）

- **Trust Bar（每轮信任条）**：每轮 Turn 尾部固定显示 `快照 t3s2 · 可回滚 / Fork`、`缓存命中 87% · 系列重置原因`、`耗时 / Token / 成本`、`模式徽标`，点击可展开审计细节。
- **Review Workbench（审阅工作台）**：范围一键切换（本轮 / 本会话 / 未提交 vs HEAD）、行号语法高亮、hunk 级接受/回滚/评论、单文件回滚、在 IDE 打开、一键 commit。
- **Mode Banner + Snapshot Timeline（模式横幅 + 快照时间机器）**：dry-run 的“零副作用预演”和 replay 的“只读回放”在顶部与 Composer 永久可辨；时间线可拖动查看每个快照并对比/回退/分叉。

---

## 3. 差距总表（30 条）

> 优先级：**P0** 立即修（信任/断链/核心闭环）；**P1** 下一代核心手感；**P2** 高阶差异化与生态。复杂度：S（≤1 人日）/ M（2–4 人日）/ L（1–2 周）/ XL（跨端/需协议配合）。

| ID | 维度 | 差距一句话 | 竞品标杆 | 优先级 | 复杂度 |
| :--- | :--- | :--- | :--- | :--- | :--- |
| G01 | 视觉系统 | 设计令牌缺失：字号 17 档、20 处硬编码颜色，无间距/圆角/阴影/动效 token | ZCode Beautiful UI、Claude/Cursor 统一设计系统 | P0 | M |
| G02 | 视觉系统 | 仅明/暗两套配色，无高对比/强调色/减少动效；窗口浅色底色写死纯白、无原生材质 | ZCode 四套主题 + reduced motion；macOS 原生观感 | P1 | S |
| G03 | 视觉层级 | 信息层级扁平：assistant 无轮次头/状态，正文 11.5–12px 偏小，卡片风格拼贴 | Claude 计划/待办/上下文可视；Qoder 产物分区 | P0 | M |
| G04 | 布局 | 三栏宽度写死 48/240/330、不可拖拽/折叠/记忆；检查器仅 4 个固定 tab，无“新标签页” | ZCode 侧边面板 + 新标签页；Qoder 拖拽分屏 | P1 | M |
| G05 | 引导/空态 | 首次启动无引导、无工作区选择/连通性测试；空态只有图标+按钮；缺内核未就绪提示 | Claude 计划/授权流；Qoder/ZCode 空态点击引导 | P0 | M |
| G06 | 设置/插件 | 设置 3 分区 / 全屏插件页 / 鉴权弹窗三套风格；插件页硬编码英文；技能只读 | ZCode 9 组设置；Codex 完整 Settings；DSH 插件分级 | P1 | L |
| G07 | 原生质感 | 无菜单栏常驻、全局唤起、URL Scheme、多窗口、Dock 菜单；标题栏留白靠 74px 魔法数 | Claude 双击 Option 全局唤起；macOS 原生规范 | P1 | L |
| G08 | Composer | 无 `/` 补全、`@`/`#`/`$` 引用、附件/拖拽/粘贴、推理强度、模式/审批控件、草稿与输入历史 | ZCode `@ # / $` + 推理强度 + 四模式；Codex 附件/语音/模式；Qoder 20 图+20 文件 | P0 | XL |
| G09 | 命令面板 | 520×400 纯列表，无分组/方向键/最近/文件搜索/自定义快捷键；提示 1–4 未绑定 | ZCode `⌘K` 命令中心（全部/操作/任务/文件）；Codex `⌘K`/`⌘⇧P` | P0 | M |
| G10 | 消息/工具 | assistant 仅复制；工具卡无耗时/退出码/迷你 diff/重试；turn/end 把运行中工具误标 ok；错误卡不可操作 | Codex 行内评论与重试；ZCode 一键撤销改动/编辑历史；Qoder Add to chat | P0 | L |
| G11 | 提交反馈 | 发送先清空输入，失败只亮全局横幅，无回填/重发/乐观气泡；队列不可见 | Codex/ZCode 运行中补充与排队体验 | P0 | S |
| G12 | 审批/提问 | 仅底部 dock；无快捷键/焦点/批量/超时/风险预览（reason 未渲染、suggestedRule 只读）；多问题只答首个、无多选 | Claude 计划/文件夹授权；ZCode 任务内安全确认；Qoder 交互问询单选/多选/其他 | P0 | M |
| G13 | Diff 审阅 | 默认 first→last 语义错误；无行号/语法高亮/折叠/内联评论/hunk 或单文件回滚/IDE 打开；截断不提示 | Codex Review 三范围 + 行内评论 + 按块/文件回滚 + commit/PR；Cursor 同 | P0 | XL |
| G14 | 终端/Jobs | `SelectableText` 伪终端 + 1.2s 轮询；单行 stdin 强制换行、offset 固定 0、无按键/resize/独立 shell/搜索 | ZCode 真终端 `⌘J` + 后台命令；Codex 每线程终端；Cursor 集成终端 | P1 | L |
| G15 | 多会话 | 后台会话完成/失败无通知、未读/重命名/置顶/分组/筛选/批量归档缺失；summary 流断线不重连；git chip 会过期 | ZCode 四视图 + 彩色分组 + 归档管理；Qoder My Quests；Codex 双击重命名 | P1 | L |
| G16 | 长任务自治 | 无 Goal/计划/待办卡、子代理树、交付清单、Automations/Triage；replay 会话入口缺失 | ZCode `/goal`/子代理/动态工作流；Codex Automations；Claude 计划/进度；Qoder Spec/交付 | P1 | L |
| G17 | 产物/预览 | 无文件树与图片/PDF/HTML/Mermaid/CSV 预览、无 Add to chat、无内置浏览器与元素选择、无生成式交互 UI | ZCode 侧边预览 + 浏览器点选；Qoder Skill UI + Changed Files；DSH `dsh-ui`；Cursor Design Mode | P1 | XL |
| G18 | 信任差异化 | `fs/observed`、`effect/*`、`control/applied` 被丢弃；无每轮 Trust Bar；模式/缓存/快照/能力令牌不可见 | 竞品无可对标的内核级能力，Ruyi 可定义标准 | P0 | L |
| G19 | 反馈/动效 | 全仓仅 2 处 180ms 滚动动画；无面板/弹窗/列表/形变微交互；复制无确认、无 Toast、无骨架屏 | ZCode 统一 shimmer + 减少动态效果；成熟桌面微交互 | P1 | M |
| G20 | 错误恢复 | 全局错误条只能关闭；重连靠字符串匹配 `404`；宿主退出不自动重启；Provider 无连通测试/诊断导出 | DSH 桌面端崩溃恢复页；Claude/Codex 重试与状态提示 | P0 | M |
| G21 | 设置/凭证 | desktop settings 仍写 `~/.local/share/ruyi` 与统一 `~/.ruyi` 冲突；明文 `auth.json` 无 Keychain；无用量看板/测试连接/数据管理 | ZCode 7/30 天用量统计；Codex Settings；DSH 用量插件 | P1 | M |
| G22 | MCP/Skills | MCP runtime 未接线（connected 分支不可达）；Skills 只列不注入；插件页无测试/日志/重连/启停/编辑；无信任分级 | Claude Desktop Extensions 一键安装；Codex Skills Library；DSH 37k 插件 L1–L5；Cursor 市场 | P0 | XL |
| G23 | 键盘/无障碍 | 无 `⌘F`/`⌘J`/`⌘1-4`/`⇧Tab`/方向键列表导航；命令面板无方向键；无 Semantics、焦点环、焦点恢复、live 播报 | ZCode/Codex 完整可自定义快捷键；macOS 无障碍基线 | P1 | M |
| G24 | 文案/i18n | 硬编码英文（`ARGS`/`OUTPUT`/`ERROR`/`Config only`/`steer`/`queue`）与中文混用；术语不统一 | ZCode/Qoder 中英一致；DSH 双语插件 | P0 | S |
| G25 | 更新/分发 | ad-hoc 签名 + 文档要求 `xattr -cr`；无公证；sha256 缺失视为通过；更新失败静默吞掉 | 主流桌面端签名/公证/自动更新体验 | P1 | M |
| G26 | 分享/远程/生态 | 导出仅 JSONL/OTLP（工程化）；无会话报告、移动远控/Bot、团队知识库 | ZCode 手机远控/Bot；Claude Dispatch；Qoder RepoWiki/My Quests | P2 | XL |
| G27 | 长会话性能/选区 | `SelectionArea` 包 `ListView.builder` 回收导致跨屏选区断裂；流式全量重算 Markdown；无性能预算 | Qoder/ZCode 长会话与大 diff 优化记录；Cursor 大 diff 渲染优化 | P1 | M |
| G28 | 新建会话 | 无新建会话面板：工作区/模式/replay/模型/权限/模板不能一次确认；工作区只取 cwd/HOME 且不持久化 | Codex Local/Worktree/Cloud 选择；ZCode 项目/权限/模型/推理同框；Qoder 选目录 | P1 | M |
| G29 | 设计 QA | 无 golden/截图回归、无键盘/拖拽/焦点/无障碍/动效测试、无令牌 lint | 成熟设计系统 CI 实践 | P1 | M |
| G30 | 就绪状态 | 无 kernel 时仍可创建会话并入库 prompt，无任何“未运行”提示，呈“假运行”；二进制缺失给裸构建命令 | DSH 桌面端启动/崩溃恢复；Claude/Codex 离线态 | P0 | S |

> 说明：表中“已完成”的能力不再列为差距——多会话摘要 SSE、12 会话 LRU、tool/result 合并、缓存系列重置卡、Markdown 表格/任务/链接/删除线、基础代码高亮、ANSI 颜色、Git 分支 chip、通知点击回跳、窗口位置保存、MCP/Skills 状态接口与 config-only 徽标已在基线提交中落地。

---

## 4. 逐条差距与最佳补齐方案

### 4.1 视觉系统、布局与原生质感

#### G01 设计令牌层缺失（P0 / M）
- **现状证据**：[ruyi_theme.dart](../../clients/desktop/lib/core/theme/ruyi_theme.dart) 只定义了一套 `RuyiPalette` 颜色与极简 `ThemeData`；业务代码中字号以字面量散落（约 16–17 档、180+ 处 `fontSize:`，46 处硬编码 `Menlo`），超过 20 处 `Color(0x...)` 直接写在业务 widget，间距/圆角/阴影均为逐处手写；`ColorScheme` 只覆盖 primary/secondary/surface/outline/error，`secondaryContainer`/`tertiary` 仍为 M3 默认色，导致 `SegmentedButton`、`ChoiceChip`、`FilledButton.tonal` 出现与主题冲突的薰衣草紫；未设置 `splashFactory`/`focusColor`/`scrollbarTheme`/`tooltipTheme`，仍保留 Material 水波纹；也没有 `textTheme`、图标 token 与 `textScale` 适配。
- **竞品参照**：ZCode 的界面升级（第三方插件描述）明确采用明暗+高对比四套主题令牌、统一字重与胶囊按钮/多层柔影；Claude/Cursor 的克制统一感来源于严格的设计系统。
- **最佳方案**：
  - 新增 `lib/core/theme/tokens.dart`（或拆分 `color_tokens.dart` / `type_tokens.dart` / `motion_tokens.dart`），扩展 `ThemeExtension<RuyiTokens>`：语义色（canvas/surface/raised/overlay/sidebar/code；text-primary/secondary/muted/disabled；accent/trust/warning/danger/info/diff 三色）、字体层级（`display 20/28`, `title 16/24`, `section 14/20`, `body 13.5/22`, `bodySmall 12.5/19`, `caption 11/16`, `micro 10/14`, `mono 12/19`）、4pt 间距阶梯（4/8/12/16/20/24/32）、圆角（4/8/12/16）、3 级 elevation、动效 token（见 G19）。
  - 中文默认字体栈设为 `SF Pro Text / PingFang SC`（正文不要 Menlo），仅代码/路径/ID 使用 `SF Mono / Menlo`；所有字号/颜色/圆角/阴影从 token 取值，消除业务层硬编码。
  - 补全 `ColorScheme` 所有容器/第三色（secondaryContainer、tertiary、surfaceContainer 等）并统一组件主题：关闭 Material 水波纹或改为克制的 hover/pressed 色调；统一 scrollbar、tooltip、menu、chip、segmented 控件主题；为固定高度栏位（44/30/28）设置随字体缩放的最小高度与自适应策略。
  - 用 “设计令牌守卫测试” 禁止业务层出现裸 `fontSize:`、`Color(0x` 与非 token 的 `fontFamily: 'Menlo'`（白名单仅 token 文件、ANSI 映射表）。
- **落点**：`clients/desktop/lib/core/theme/`、全部 presentation widgets、`clients/desktop/test/`。
- **验收**：`rg 'fontSize:|Color\(0x'` 在 token 外为零；light/dark/high-contrast 三套 golden 截图通过。

#### G02 主题、对比度与减少动效（P1 / S）
- **现状证据**：只有 `RuyiPalette.light/dark`；无高对比模式、无强调色选择；全仓无 `MediaQuery.disableAnimations`/`textScale` 处理；[MainFlutterWindow.swift](../../clients/desktop/macos/Runner/MainFlutterWindow.swift) 的 `setAppearance` 把 light 背景写死为纯白、dark 背景写死 RGB，与画布/侧栏色不联动；无 `NSVisualEffectView` 原生材质；部分小字对比度不达标——`warning #D97706` on `warningBg #FFFBEB`、`success #16A34A` on 白约 3:1，低于 AA 小字要求；[ansi_parser.dart](../../clients/desktop/lib/core/utils/ansi_parser.dart) 的 ANSI 16 色不随主题变化，亮色下 `37: #E5E7EB` 近乎白底白字。
- **竞品参照**：ZCode 提供明暗+高对比四套主题，并在减少动态效果下把扫光/动画改为静态文字；DSH 社区大量主题/字体插件说明用户对可调外观有强需求。
- **最佳方案**：
  - 扩展主题模式为 `system / light / dark / high-contrast`（高对比满足 WCAG AA/AAA 正文对比与焦点环可见性），提供 2–3 个克制强调色（Forest 默认、Graphite、Cobalt），设置中提供即时预览卡片。
  - 原生联动：窗口底色改为跟随主题 token 下发；侧栏/检查器可选 `NSVisualEffectView` 半透明材质，标题栏透明但不靠 74px 硬编码。
  - 全局接入减少动效：`MediaQuery.of(context).disableAnimations` 或 macOS 辅助功能字段，关闭 shimmer/列表进入/弹窗缩放，保留瞬时状态切换。
- **落点**：主题 token、`Settings` 外观分区、`MainFlutterWindow.swift`、`app.dart`。
- **验收**：三/四种主题组合下文本与控件对比度脚本通过；开启减少动效后无动画且状态清晰。

#### G03 信息层级与排版节奏（P0 / M）
- **现状证据**：[timeline_pane.dart](../../clients/desktop/lib/features/workbench/presentation/widgets/timeline_pane.dart) 中用户消息为右对齐气泡（max 560），assistant 直接裸排在画布上、无轮次头/模型/耗时/状态；system 事件是分割线；工具卡、推理卡、审批/错误卡、assistant 正文各自一套边框/内边距/字号；正文 `fontSize: 12, height: 1.45`，元信息低至 `9.5`，中文阅读偏紧偏小；turn/start 与 turn/end 也渲染为系统分割线，冲淡真正的系统事件。
- **竞品参照**：Claude Cowork 把“计划与待办、正在使用的上下文和文件”放在显眼位置；Qoder Quest 右侧专门承载 Spec/Changed Files/Preview；ZCode 回复与文件卡片、改动摘要、一键撤销成组出现。
- **最佳方案**：
  - 建立 **Turn 语义容器**：每轮有轻量轮次头（`第 3 轮 · deepseek-flash · 12.4s · 完成` + 模式小徽标），轮内 assistant 正文 13.5–14px / 1.65 行高、最多 760px；元信息最小 11.5px；轮间 24px、轮内 12px 节奏；把 `turn/start`、`turn/end` 收进轮次头与 Trust Bar，不再作为分割线。
  - 机器输出分层：工具/推理/终端的等宽字体仅用于代码/路径/原始输出；Agent 讲述用正文排版；系统 marker 只保留压缩、任务、模式切换等真正全局事件。
  - 每轮尾部固定 **Turn Summary 区**：交付文件、测试/命令结果、下一步建议（P1 合并 G16），与 Trust Bar 紧邻。
- **落点**：`EventProjector` 增加 turn 聚合元数据；`timeline_pane.dart` 重构卡片为 `_TurnBlock`/`_AssistantMessage`/`_ToolCard`/`_TrustBar`；l10n。
- **验收**：100 轮对话可快速扫读；用户能一眼分辨“我的话 / Agent 的话 / 机器输出 / 系统事件 / 需要我做决定”。

#### G04 三栏布局刚性与检查器架构（P1 / M）
- **现状证据**：[icon_rail.dart](../../clients/desktop/lib/features/workbench/presentation/widgets/icon_rail.dart) 固定 48；[sessions_sidebar.dart](../../clients/desktop/lib/features/workbench/presentation/widgets/sessions_sidebar.dart) 固定 240；[inspector_pane.dart](../../clients/desktop/lib/features/workbench/presentation/widgets/inspector_pane.dart) 固定 330；[top_toolbar.dart](../../clients/desktop/lib/features/workbench/presentation/widgets/top_toolbar.dart) 高 44 且左侧留 74px 给红绿灯；最小窗口 980×640 时若三栏全开中心区仅剩 ~362px；多个固定布局在窄宽下存在溢出风险——Overview 四个 `_MiniMetric` 无 `Flexible`（费用位数多会溢出）、Jobs `ListTile` trailing 两个按钮且 jobId 无省略、顶栏 git 分支 chip 无 `maxWidth/ellipsis`、Policy 三段 `SegmentedButton` 在 306px 内容宽中可能挤压；检查器只有 Overview/Diff/Jobs/Policy 四个固定 tab，不能新增标签页；宽度与检查器开关未按工作区持久化。
- **竞品参照**：ZCode 右侧面板支持 `+` 新标签页（文件/浏览器/终端/审查/部署/辅助对话）；Qoder Quest 支持拖拽拆分窗格并行多任务与 My Quests 看板。
- **最佳方案**：
  - 可拖拽分隔条：Sidebar 200–340、Inspector 300–560，双击复位；宽度与开合状态按工作区记忆。
  - 响应式规则：窗口宽 <1180 时 Inspector 以浮层抽屉覆盖；<980 时 Sidebar 也浮层化（保留最小 960×640 可用）。提供“专注模式”（隐藏两侧仅留时间线与 Composer）。
  - Inspector 升级为 **多标签工作区**：固定核心标签（概览/审阅/终端/策略）+ `+` 新标签（文件树、预览、计划/待办、用量、审计日志），标签可关闭、可记忆；后续 P1 支持拖出为独立窗口。
- **落点**：`workbench_page.dart` 布局、`inspector_pane.dart` 重构为 `InspectorTabs`、`workbench_bloc/state` 存宽度与标签；`settings` 存偏好。
- **验收**：最小窗口无溢出且可操作；拖动宽度后重启保持；可从 `+` 打开文件/预览/计划标签。

#### G05 首次启动、空态与引导（P0 / M）
- **现状证据**：[timeline_pane.dart](../../clients/desktop/lib/features/workbench/presentation/widgets/timeline_pane.dart) 无会话空态只有图标、标题、工作区胶囊与“新建会话”按钮；配置缺失只有 [workbench_page.dart](../../clients/desktop/lib/features/workbench/presentation/pages/workbench_page.dart) 中一条细警示条，且文案写“请在 auth.json 中配置”与旁边“配置密钥”按钮语义冲突；默认工作区取 `cwd/HOME` 且不记忆；`ProviderAuthDialog` 无“测试连接”；Host 初始状态在 [top_toolbar.dart](../../clients/desktop/lib/features/workbench/presentation/widgets/top_toolbar.dart) 被画成红色错误点（加载中与失败同色）；未连接时发送按钮仍深色可点但 `_submitPrompt` 静默返回；`ConnectHostDialog` 为 M3 `AlertDialog`，错误硬编码英文、无连接中状态、没有“停止/断开宿主”入口；无 kernel 时不提示（见 G30）；二进制缺失时直接展示构建命令。
- **竞品参照**：Claude Cowork 的文件夹授权与计划审阅；Qoder Quest 空文件窗口新增“文件树点击引导”；ZCode 规则输入 ghost 文字与提示词优化引导。
- **最佳方案**：
  - 首次启动 **Welcome 画布**（或未完成状态时回到此页）：三步进度卡——① 连接模型（Provider 卡片 + Key/OAuth + 测试连接 + 状态）；② 选择工作区（最近工作区、打开文件夹、可选 Worktree）；③ 开始第一个任务（3 个模板卡片：修复失败测试 / 实现一个小功能 / 解释这个代码库），每步完成打勾并持久化。
  - 已有工作区但无会话时：时间线空态升级为“中心输入引导”（大图标 + 3 条可点击建议 + 拖拽文件提示），Composer 内 ghost 文案给出 `/` 与 `@` 提示。
  - 配置缺失改为 **时间线内联引导卡**（说明缺少哪个 Provider、影响什么、主按钮“配置 Key”+ 次按钮“先用本地/其他供应商”），而不是只放一条细横幅。
  - 持久化上次工作区与外部 attach 配置；二进制缺失时给出“重新检测 / 查看安装指引 / 复制诊断”按钮，而非裸命令。
- **落点**：新增 `features/onboarding/` 或 `WelcomeView`；`host_connection` 状态；`provider_auth_dialog.dart` 增加测试连接；设置持久化。
- **验收**：全新用户从打开应用到发出第一条任务 ≤ 2 分钟且无需查阅文档；任何缺失状态都有明确下一步。

#### G06 设置、鉴权与插件视觉/信息架构统一（P1 / L）
- **现状证据**：`SettingsDialog` 仅有 General / Keys / Updates 三个分区；`ProviderAuthDialog` 是 600px 独立弹窗（两张 Provider 卡 + Sync Magpie），无脏状态确认、无 Key 获取链接/格式校验；`PluginsView` 是全屏页面（自带 240 列表栏与“Config only: ruyi-host MCP runtime transport is not attached yet.”硬编码英文横幅），**没有关闭/返回入口**；MCP 保存空值静默无效、开关/保存无成功反馈、删除无确认；技能只读且未选中时右栏以 `skills.first.name` 占位；无快捷键、外观高级、用量、数据与存储、诊断分区；设置入口混用 M3 `AlertDialog`、独立弹窗与全屏页面三种语言。
- **竞品参照**：ZCode 设置分常规/代码预设/模型/技能/MCP/插件/指令文件/索引库/使用统计；Codex Settings 覆盖模型、审批、沙盒、插件、MCP、外观、Git、键盘快捷键；DSH/Cursor 插件市场提供信任与安全信息。
- **最佳方案**：
  - 统一为 macOS 风格 **Preferences 窗口**（⌘, 打开，侧栏 200）：通用、外观、模型与供应商、行为与模式、工具（MCP / Skills / 插件）、快捷键、用量统计、数据与存储、更新与关于；全部使用同一套卡片/行/分段控件与标题层级。
  - 工具页采用统一的“服务卡”：状态胶囊（已连接 N 工具 / 仅配置 / 错误）、启用开关、测试连接/重连、日志抽屉、编辑（允许改名称与参数）、删除二次确认；Skill 卡支持预览、编辑、新建、删除、启停；顶部同步展示宿主运行时是否 attached。
  - Provider 卡增加“测试连接”“模型发现数量”“认证来源（Key/环境变量/OAuth）”“配额/日用量摘要”；所有文案进入 ARB。
  - 将插件页统一到 Preferences 的工具分区（或复用同一套页头/列表/卡片组件），消除三套视觉语言。
- **落点**：`settings_dialog.dart`、`provider_auth_dialog.dart`、`plugins_view.dart`、新增 `settings/` 分页与共享表单组件；l10n。
- **验收**：所有设置项可从 ⌘, 到达；不存在硬编码 UI 英文；每个 MCP/Provider 都有清晰状态与下一步操作。

#### G07 macOS 原生 Chrome、全局唤起与多窗口（P1 / L）
- **现状证据**：[MainFlutterWindow.swift](../../clients/desktop/macos/Runner/MainFlutterWindow.swift) 已支持透明标题栏、窗口位置自动保存（`setFrameAutosaveName`）、通知点击回跳与前台抑制；但 `TopToolbar` 必须手写左侧 74px 避让红绿灯；无 `NSVisualEffectView`；`Info.plist` 无 `CFBundleURLTypes`；无全局快捷键、菜单栏常驻、多窗口、Dock 菜单；通知权限在首次 `postNotification` 才申请。
- **竞品参照**：Claude Desktop 双击 Option 任意位置唤起快速输入框，可拖选截屏/分享窗口内容作为上下文；Codex/Cursor 将快捷键与多窗口/会话并行作为核心体验；ZCode 提供 Remote Control 手机扫码接入。
- **最佳方案**：
  - 用 `NSTitlebarAccessoryViewController` 或 Flutter 侧安全区替代 74px 魔法数；侧栏使用半透明材质，保持 macOS 原生观感。
  - **全局快捷键（默认 ⌥Space，可配置）** 唤起轻量 Quick Composer 浮窗：输入新任务、选择最近会话、截屏/选窗口作为附件、发送后自动隐藏并进入主窗口流式态。
  - 增加 `ruyi://session/{id}`、`ruyi://new?workspace=...` URL Scheme（通知、书签、外部工具可深链）。
  - `File > New Window` 与“在新窗口打开会话”；菜单栏常驻图标显示运行中/待审批数量，可快速跳转；Dock 菜单列出待审批会话；通知权限放到引导页集中申请。
- **落点**：`MainFlutterWindow.swift`、`Info.plist`、`AppDelegate`（菜单栏/热键）、`macos_bridge.dart`、`app.dart` 路由。
- **验收**：任意应用下 ⌥Space <150ms 唤起；`ruyi://` 打开正确会话；多窗口互不串状态；首次通知不突兀申请权限。

### 4.2 核心交互与工作流闭环

#### G08 Composer 现代化（P0 / XL）
- **现状证据**：[composer_bar.dart](../../clients/desktop/lib/features/workbench/presentation/widgets/composer_bar.dart) 是一个圆角容器内 `TextField(minLines: 2, maxLines: 6)`，仅绑定 `⌘Enter` 发送；斜杠命令在 [workbench_page.dart](../../clients/desktop/lib/features/workbench/presentation/pages/workbench_page.dart) 里硬编码为 `/new`、`/dry-run`、`/compact`、`/plan`、`/build` 五个精确匹配字符串（命令不能带参数、输入 `/` 无任何提示）；repository 已实现 `listWorkspaceFiles` 但全仓无 UI 调用；无 `@`/`#`/`$`、无附件/粘贴/拖拽、无推理强度、无模式/审批策略控件、无按会话草稿、无输入历史、无快捷键配置；模型选择浮层无搜索/键盘导航/Esc/自动滚动定位；预设、审批、投递项是原生 `PopupMenuButton` 并直接显示 `build · ask`、`steer` 等原始枚举值加 `✓`；上下文环仅 11px；未连接时发送按钮外观仍可点；无 `DragTarget` 拖拽目标。
- **竞品参照**：ZCode 输入框 `@` 引用文件/文件夹/技能/智能体、`#` 关联历史对话、`/` 调命令（分命令/技能两组）、`$` 调技能，支持图片/文件路径/白板截图上传、四档执行模式、推理强度（快捷键 `Ctrl+T`）、大段文字自动转附件；Codex 输入框周边有模型/权限/附件/语音/工作模式 Local-Worktree-Cloud；Qoder 支持最多 20 图片 + 20 文件。
- **最佳方案**：
  - **解剖结构**：容器顶部可折叠的上下文芯片栏（工作区、模式、附件、引用文件）；中间自适应输入区（2–8 行）；底部工具条左侧 `+ 添加附件`、模式胶囊（Ask/Plan/Build，显示说明与权限后果）、审批策略胶囊；右侧模型选择器（带能力徽标）、推理强度胶囊（Off/High/Max，模型不支持时禁用并解释）、上下文占用环、发送/停止形变按钮。
  - **`/` 命令浮层**：输入 `/` 弹出分组面板（命令 / 技能 / 自定义），带标题、描述、快捷键、参数提示；↑↓ 选择、Tab/Enter 确认、Esc 关闭；支持过滤高亮；技能来自 `/skills` 接口。
  - **`@` 引用浮层**：接 `/workspace/files` 模糊搜索文件（组：文件 / 文件夹 / 会话 / 技能），Tab 补全，选择后成为可删除 chip 并向 prompt 注入引用或上下文摘要；`#` 关联历史会话摘要；`$` 唤起技能。
  - **附件与粘贴**：文件/图片拖入 Composer 任意处显示全屏 drop overlay；粘贴图片自动生成缩略图 chip；大段文本 >2000 字自动转为附件卡；附件可预览/移除；多模态走 Provider 能力检测，纯文本模型给出 OCR/视觉工具提示。
  - **输入细节**：按会话保存草稿（切换会话恢复）；`↑`/`↓` 在合适光标边界回溯发送历史；IME 组合输入期间不误触发发送；Enter 发送 / ⌘Enter 发送可配置，默认 ⌘Enter 保持并提示切换；发送后立即显示“发送中”并保留文本直到成功（见 G11）。
- **落点**：`composer_bar.dart` 重构、新增 `composer/` 子组件（MentionPopover、CommandPopover、AttachmentTray、ControlPills）；`workbench_bloc` 草稿/附件/模式/推理状态；`host-go/httpapi/workspace.go` 文件检索增强 `.gitignore` 支持；l10n。
- **验收**：`@` 两步内选中文件；`/` 可发现全部命令与技能；拖拽图片或文件有反馈；切换会话草稿不丢；推理强度/模式无需离开键盘可切换。

#### G09 命令面板升级为命令中心（P0 / M）
- **现状证据**：[workbench_page.dart](../../clients/desktop/lib/features/workbench/presentation/pages/workbench_page.dart) 的 `_CommandPaletteDialog` 为 520×400 `Dialog` + 过滤 `ListTile`；无分组、无 ↑↓ 选择、只响应输入框 `onSubmitted` 取第一条；条目混合动作与会话且无文件/技能/命令搜索；部分 hint 写着 `1/2/3/4` 但无对应快捷键绑定，"Provider Keys" 标着 `⌘,` 实际打开的是设置；无模糊高亮与最近使用。
- **竞品参照**：ZCode `⌘K` 命令中心支持“全部 / 操作 / 任务 / 文件”范围标签、建议分组与快捷键展示，覆盖新建任务、打开工作区、搜索文件、设置、前后任务、切换主题、MCP 等；Codex `⌘K`/`⌘⇧P` 命令菜单与可搜索/可改键的 Keyboard Shortcuts 面板。
- **最佳方案**：
  - Raycast 风格浮层（640×480，模糊背景+轻微缩放进入）：顶部搜索框与范围标签（全部/操作/会话/文件/命令/技能/最近）；结果按分组展示并高亮匹配片段；↑↓ 选择、Enter 执行、⌥Enter 保留面板、Esc 关闭并恢复焦点。
  - 接入 `listWorkspaceFiles` 实现文件直达；接入会话摘要显示运行/待审批状态；接入命令与技能；展示真实快捷键；支持最近使用与固定。
  - 快捷键面板支持搜索、录制改键、冲突检测、恢复默认；所有菜单与命令中心共用同一命令注册表，避免 hint 与真实绑定不一致。
- **落点**：重写 `_CommandPaletteDialog` 为 `CommandPalette` 组件 + `CommandRegistry`；设置新增快捷键页；`workbench_bloc` 暴露命令处理器。
- **验收**：不碰鼠标完成新建会话/切换会话/搜索文件/切换主题/打开审阅；每个显示的快捷键都可用。

#### G10 消息、工具与错误卡的闭环操作（P0 / L）
- **现状证据**：[timeline_pane.dart](../../clients/desktop/lib/features/workbench/presentation/widgets/timeline_pane.dart) 的 assistant 卡底部只有 Copy；工具卡合并了 call/result 但无耗时、退出码、文件变更迷你 diff 或重试；[event_projector.dart](../../clients/desktop/lib/features/workbench/domain/usecases/event_projector.dart) 在 `turn/end` 时把所有 `running` 工具统一标成 `ok`（状态失真）；`assistant/attempt` 错误卡仅有复制，无区分限流/鉴权/网络/Replay 哈希不匹配的恢复按钮；`TimelineCard` 不含时间戳，消息无发送/完成时间；代码高亮超过 24000 字符即降级、`#` 注释正则可能误染普通文本；时间线 5 处复制操作直接写剪贴板，均无“已复制”反馈；仅流式输出尚无卡片时“跳到最新”按钮会消失。
- **竞品参照**：Codex Review 行内评论与按文件/块回滚；ZCode “对话与改动”支持一键撤销文件改动、编辑历史对话重新执行；Qoder 产物区 Add to chat 精细修改；Cursor 接受/拒绝/回滚链路完整。
- **最佳方案**：
  - 消息 hover/focus 操作条：复制、重试（仅失败或最近 assistant）、编辑并重跑（最后一条 user）、从此处 Fork、回滚到此步（存在 pre-snapshot 时）；带 tooltip 与快捷键提示；确认类操作使用内联确认而非系统弹窗。
  - 工具卡状态真实化：`turn/end` 时仍未收到 result 的工具标记为 `interrupted`/`unknown`，不得伪造 `ok`；卡片头部展示状态灯、工具名、参数摘要、耗时、退出码（shell）/增删行数（fs.edit）；展开区分 Input / Output / Diff / Meta；失败提供“重试本工具”（仅只读/幂等工具）与“让模型重试”。
  - 错误卡重做：人类可读标题 + 错误码 + 一句原因 + 主操作（重试）+ 次操作（检查 Key / 切换模型 / 复制诊断），依据错误码区分鉴权、限流、网络超时、Replay mismatch；Replay mismatch 展示期望/实际 hash 摘要与前往审计入口。
  - 工具输出过长时默认折叠并显示截断提示与“复制全部/下载”。
- **落点**：`event_projector.dart`、`timeline_pane.dart`、`workbench_entities.dart`（耗时/退出码/状态字段）、`workbench_bloc` 重试/Fork/回滚事件；`host-go` 确保事件含 `callId` 关联与耗时信息（可由 client 记录开始时间兜底）。
- **验收**：工具失败不再被误标成功；错误卡可在 1 次点击内重试或去修 Key；消息级操作完整且不会误触。

#### G11 提交失败不丢输入 + 乐观 UI（P0 / S）
- **现状证据**：[workbench_page.dart](../../clients/desktop/lib/features/workbench/presentation/pages/workbench_page.dart) 的 `_submitPrompt` 在派发 `WorkbenchPromptSubmitted` 前先 `_promptCtrl.clear()`；失败时只更新全局 `errorMessage` 横幅，用户输入永久丢失；`steer`/`queue` 选择只在下拉里，没有排队消息展示。
- **竞品参照**：Codex/ZCode 都支持运行中继续补充，明确当前是转向还是排队；失败时保留输入是桌面端基本预期。
- **最佳方案**：
  - 引入本地临时消息 ID 与发送状态：发送后立即在时间线底部显示乐观 user 气泡（状态 `sending`），收到 `user/message` 事件后转为已确认；失败则标红并提供“重试 / 编辑 / 删除”，同时将文本回填 Composer（若用户已继续输入则提示并保留草稿）。
  - `queue` 模式在 Composer 上方展示排队条（条数、预览、取消）；`steer` 模式显示“将插入当前步骤之间”的轻量标签；取消 queued 输入调用现有 inputs cancel 接口。
  - 全局错误横幅只承担不可归属的瞬时错误，并自动淡出/可关闭。
- **落点**：`workbench_bloc/state/event`（临时消息/队列）、`timeline_pane.dart`、`composer_bar.dart`、`workbench_repository`。
- **验收**：模拟断网/宿主报错时文本保留且可重发；排队消息可见可取消。

#### G12 审批与提问交互升级（P0 / M）
- **现状证据**：[interaction_dock.dart](../../clients/desktop/lib/features/workbench/presentation/widgets/interaction_dock.dart) 仅在 Composer 上方显示一个 280px 高的警示框；`ApprovalEntity.reason` 虽已解析但未渲染；`suggestedRule` 只显示一行文本；无快捷键、无焦点管理、无批量审批、无超时倒计时；问题只有选项按钮 + 输入框 + 提交，无多选；DTO 把多个子问题拼成一段文本，只能回答首个；审批/提问按钮点击后无 loading 或禁用态，网络慢时容易重复提交。
- **竞品参照**：Claude Cowork 先展示计划并请求文件夹授权，用户可批注/修改/拒绝；ZCode 把执行模式与确认请求放在任务界面里，让用户执行前看清操作内容；Qoder 交互式提问支持单选/多选/“其他”自定义输入。
- **最佳方案**：
  - **双呈现**：在时间线对应事件位置渲染内联审批卡（用户滚到哪都能在上下文中看到命令、路径、改动预览与风险），同时底部 dock 保留紧凑的待处理汇总条（`2 项待审批 · 跳转`），两侧保持同步与焦点一致。
  - **风险预览**：Shell 展示完整命令 + 工作目录 + 可能写入路径；文件写入/编辑展示受影响文件与 diff 摘要；渲染 `reason`（模型为什么需要）与风险等级标签；`savedRule` 以可展开“将保存的规则：action/resource（作用域）”显示，允许修改前确认。
  - **键盘与批量**：按钮标注快捷键（如 `⌥A` 允许一次、`⌥⇧A` 总是允许、`⌥D` 拒绝）；Esc 仅聚焦/收起不自动拒绝；多个待审批支持“全部允许（低风险）/逐个处理”；有超时策略时显示倒计时。
  - **提问卡**：结构化渲染每个子问题，支持单选/多选选项、`Other` 输入、回车提交、`1–9` 快捷键选中；答案作为可回看的问答卡留在时间线；避免把多问题拼接成纯文本。
- **落点**：`interaction_dock.dart` 重构 + 新增 `approval_card.dart` / `question_card.dart`；`timeline_pane.dart` 接入；`workbench_dtos.dart` 解析结构化问题；l10n。
- **验收**：不离开键盘可完成审批与提问；审批前能看到命令/改动与原因；多个子问题全部可答且可回看。

#### G13 Diff 审阅工作台（P0 / XL）
- **现状证据**：[inspector_pane.dart](../../clients/desktop/lib/features/workbench/presentation/widgets/inspector_pane.dart) 的 `_DiffInspector` 是 330px 宽的列表：快照列表倒序取 12 条、`Diff from -> to` 直接显示原始 ID、Unified/Split 切换、文件 ChoiceChip、`_DiffLineRow` 只是带背景色的 `Text`（无行号、无语法高亮、无折叠、无操作）；只能对最后一个 pre-snapshot 做整步 Stage/Commit/Cancel Revert；[workbench_bloc.dart](../../clients/desktop/lib/features/workbench/presentation/bloc/workbench_bloc.dart) 默认 Diff 取 `snapshots.first → snapshots.last`，长会话/回滚后语义错误；`truncated` 字段虽被实体解析但 UI 完全未展示；无“在编辑器打开”，只能找 Finder；分栏模式每行独立横向滚动、左右不同步；文件头 `diff --git` / `---` / `+++` 原文混入行列表。
- **竞品参照**：Codex Review 面板默认看未提交改动，可切 All branch changes / Last turn changes，并在 Unstaged/Staged 间切换；支持逐行内联评论、按文件/hunk Stage/Unstage/Revert、App 内 Commit/Push/开 PR、Cmd+点击行号跳编辑器；ZCode 审查面板 + 浏览器预览；Qoder Changed Files 支持 Accept/Reject；Cursor 新 Diff 视图支持暂存/提交/PR。
- **最佳方案**：
  - 将“审阅”提升为一等面板（Inspector 默认或第二主栏），宽度可拖到 460–720；顶部范围切换：**本轮 | 本会话 | 未提交（对比 HEAD）**，可选 staged/unstaged；默认改为“本轮”（上一快照 → 最新快照），会话级与 HEAD 对比由宿主补全（快照对/工作树 diff）。
  - 文件树侧栏显示状态图标与 `+N/-M` 统计，支持过滤（全部/修改/新增/删除）与折叠；主区行号 + 语法高亮 + sticky 文件头 + 上下文折叠；hunk 悬浮操作条（接受 / 回滚 / 评论）；文件级操作（回滚、在 Finder 显示、在 VS Code / Cursor / Zed 打开）。
  - 内联评论：点击行号或行侧 `+` 输入评论，作为约束 chip 送入 Composer（“按这 2 条行内评论修改，范围最小化”）；评论线程保留在该轮审阅中。
  - 底部/顶部 commit 区：提交信息输入 + 暂存选中/全部 + 提交按钮（或至少生成可复制 git 命令），暂存 revert 时用 Snackbar 提供撤销；`truncated` 显示“diff 已截断，打开完整对比”。
  - 快照时间机器：横向快照节点条，可拖选 from/to 与当前对比，点击节点可回退/Fork。
- **落点**：`inspector_pane.dart` 拆分 `ReviewPane`、`diff_parser.dart` 扩展行号/高亮/hunk 结构、`workbench_bloc` Diff 语义与范围状态、`host-go/httpapi/server.go` 快照 diff 默认 `to`、新增 HEAD diff/worktree diff 路由（可与 G28 联动）、l10n。
- **验收**：用户不理解 snapshotId 也能看懂“这一轮改了什么”；可单文件/单 hunk 回滚；可一键在 IDE 打开；默认范围永远是“本轮”。

#### G14 真终端与 Jobs 流式交互（P1 / L）
- **现状证据**：[inspector_pane.dart](../../clients/desktop/lib/features/workbench/presentation/widgets/inspector_pane.dart) 的 `_JobsInspector` 用 `SelectableText.rich(AnsiParser.toTextSpan(...))` 展示最大 280px 输出；stdin 为单行 `TextField` 并强制追加 `\n`；[workbench_bloc.dart](../../clients/desktop/lib/features/workbench/presentation/bloc/workbench_bloc.dart) 以 `Timer.periodic(1200ms)` 轮询；repository 拉输出 `offset=0` 不增量；无 Ctrl+C/Tab/方向键/resize、无自动滚底、无输出搜索/清屏/独立自由 Shell；job 状态直接显示原始英文 `running`/`exited`，退出码未展示；ANSI 仅 16 色且不随主题，亮色下 `37` 号色几乎不可见。
- **竞品参照**：ZCode 右上角终端或 `⌘J` 打开命令行面板，在项目目录运行命令、启动服务、查看日志，支持后台长命令并在回合继续提问；Codex 每线程集成终端 `⌘J`；Cursor/DSH 同样以真终端承载交互式命令。
- **最佳方案**：
  - 用 `xterm`（纯 Dart 终端组件）替换输出卡：解析 ANSI 颜色/光标控制/滚动区，支持复制粘贴、选择、搜索（⌘F）、清屏、下载日志；真实按键透传（Ctrl+C、Tab 补全、方向键、Esc 序列）与 PTY resize（`cols/rows`）。
  - 后台 Job 输出走 SSE/WebSocket 推送（复用 host jobs 输出 blob/增量），彻底移除 1200ms 轮询；提供 `GET /sessions/{id}/jobs/{jobId}/stream` 或在会话流事件内推送 job output delta；支持 cursor/offset 续传。
  - 新建独立 Terminal 标签（按工作区一个自由 shell，`⌘J` 切换，与 Agent 的 `shell.exec` 共享/独立明确标注），Job 列表显示状态胶囊、命令摘要、耗时、退出码、Kill/Restart/Reveal output；输出区域自动滚底，用户上滚后出现“跳到最新”。
- **落点**：`pubspec.yaml` 增加 `xterm`、`inspector_pane.dart` 重构 Jobs/Terminal、`host-go/ehabi/job_hooks.go` + `httpapi` 输出流与 resize/PTY 输入、`workbench_bloc` 移除轮询。
- **验收**：运行 `vim` 或交互式提示符可正常操作；Ctrl+C 中断有效；输出延迟 <150ms 且无轮询请求。

#### G15 多会话与后台任务可见性（P1 / L）
- **现状证据**：已实现 summary SSE、侧栏运行 spinner、待审批数字、错误红点、Dock 总角标、通知点击回跳；但完成/失败没有通知或未读状态，通知只在 `pendingCount` 增量触发；summary 流 `onDone` 不重连；无重命名路由/事件、无置顶、无自定义分组/颜色、无未读筛选、无批量归档、无会话 diff 统计；搜索只匹配 id/title/workspace，无防抖/命中高亮/结果数/全文搜索；会话行 hover 时时间被菜单替换、活动行常显菜单导致横向跳动；无右键菜单、拖拽排序、排序切换；`git branch` chip 只在 host 连接时拉取一次，`turn/end`、Revert、切工作区后不刷新。
- **竞品参照**：ZCode 任务列表支持按项目/分组/最近更新/未读四种视图、彩色自定义分组、拖拽排序、归档管理页（搜索/筛选/排序/取消归档/永久删除/自动归档），任务行显示 `+/-` 变更行数；Qoder My Quests 看板按状态汇总；Codex 支持双击重命名线程。
- **最佳方案**：
  - 侧栏顶部增加视图切换器（工作区 / 最近 / 运行中 / 未读）与内联搜索；会话行双击重命名（宿主新增 rename 路由/事件或本地覆盖并同步）；行 hover 操作（重命名/置顶/复制 ID/Finder/归档）；支持多选批量归档；归档管理放在设置或侧栏底部入口。
  - 状态语义统一：运行中 = 动效进度点；待审批/提问 = 琥珀数字胶囊；完成未读 = 蓝点/微光；失败 = 红点 + 错误计数；会话行显示本轮 diff `+/−` 统计。
  - 系统通知覆盖：待审批（已有）、后台完成、后台失败、长任务结束；汇总避免刷屏；点击通知跳转会话并清除未读；summary 流断线后带指数退避重连，宿主重启后恢复订阅并全量刷新。
  - git 状态在 `turn/end`、`revert`、切换工作区/会话、窗口重新聚焦时刷新（节流）。
- **落点**：`sessions_sidebar.dart`、`workbench_bloc/state/event`、`host-go/httpapi/summary.go`/`server.go`（rename、unread? 本地即可）、`ruyi_api_client.dart`（重连）、`top_toolbar.dart`（git 刷新）。
- **验收**：后台会话完成/失败立刻有通知、未读与角标；重命名/置顶/归档生效；summary 断线自动恢复；git chip 不过期。

#### G16 长任务自治过程可见（P1 / L）
- **现状证据**：时间线只有消息/工具/系统卡，没有 Session Goal、计划/待办清单、当前步骤进度、子代理树、交付物清单、Automations/Triage 收件箱；新建会话与侧栏模式菜单只有 `real` 与 `dry-run`，replay 入口缺失；会话无目标状态展示。
- **竞品参照**：Claude Cowork 持续展示计划/待办、上下文文件与进度，可随时介入；Codex 提供 Plan、Automations 定时任务与 Triage 收件箱；Qoder Quest 用 Running / Action Required / Ready / Error 状态与 Spec/Changed Files/Preview；ZCode 支持 `/goal`、子代理实时状态、动态工作流、闲时任务与编辑历史。
- **最佳方案**：
  - **MVP（P1）**：会话头部 Goal Bar（目标文本、状态、轮次/步数、耗时），下方可折叠 Todo 卡（从计划/步骤事件投影，至少显示当前步骤、已完成、待办）；每轮结束渲染 Delivery 卡（修改/新建文件、执行过的验证命令与结果、下一步建议、可一键撤销本轮改动）。
  - **会话模式选择**（与 G28 联动）：新建会话对话框 / Composer 模式菜单明确展示 Real / Dry-run / Replay 三模式及解释，Replay 可在 UI 中选择。
  - **P2**：子代理/并行任务树（Inspector 新标签“Agents”显示每个子代理状态、耗时、输出）；Automations + Triage 收件箱（本地 ruyi-host 调度，结果进入统一列表，无结果自动归档）。
- **落点**：`host-go`/`kernel` 事件补齐（计划/待办/步骤；如已有事件扩展投影）、`event_projector.dart`、`timeline_pane.dart`、`inspector_pane.dart`、`workbench_bloc`、l10n。
- **验收**：长任务执行期间用户能回答“现在做到哪一步、接下来做什么”；dry-run/replay 创建路径可发现；交付清单可直接操作。

#### G17 文件、产物与预览生态（P1 / XL）
- **现状证据**：桌面端无文件树、无通用预览；Markdown 文本支持表格/任务列表/链接/删除线/基础正则高亮，但不支持图片、Mermaid、HTML、PDF、CSV，代码高亮只是通用正则；无 `Add to chat`/引用选区；无内置浏览器与元素选择；无生成式交互 UI 组件。
- **竞品参照**：ZCode 侧边面板文件预览支持 PDF 翻页/缩放、HTML 用内置浏览器打开、Mermaid 渲染、图片图集缩放/下载、Markdown 表格复制 Markdown/下载 CSV/放大且表头吸顶；内置浏览器可切换设备尺寸、点选页面元素作为上下文、查看元素属性面板；Qoder Skill UI 在对话内实时渲染交互 HTML 组件，产物区 `Add to chat`；DSH `dsh-ui` 围栏渲染 30+ 交互组件并把用户操作事件回传模型；Cursor Design Mode 点选/框选元素加入聊天。
- **最佳方案**：
  - **P1 文件与产物预览**：Inspector 新增“文件/产物”标签：左侧文件树（复用 `/workspace/files`，显示 git 状态），右侧按扩展名渲染 Markdown（含表格工具条：复制 Markdown / 导出 CSV / 放大）、代码（语法高亮 + 行号 + 复制）、图片（缩放/适应窗口/下载）、PDF（翻页/缩放，只读）、CSV（表格视图）、HTML（本地安全渲染）；Mermaid 代码块在时间线与预览中渲染成图（流式期间先显示源码，闭合后切换）。
  - 对话中图片/文件产物生成可点击 Artifact 卡（文件名、类型、大小、+/-、打开预览、在 Finder/IDE 打开、引用到 Composer）。
  - 选区引用：在助手回复或预览中选中文本后浮现小工具条“引用到输入框 / 复制 / 添加到上下文”，生成带来源的引用 chip。
  - **P2**：白名单生成式交互 UI（JSON schema + 组件白名单 + 操作事件回传，参考 DSH/Qoder，但必须受 CSP/沙箱约束）；内置浏览器预览与元素点选（WebView 仅作为沙箱化预览标签，不做整页浏览器壳，不违背轻量原则）。
- **落点**：新增 `inspector/files_tab.dart`、`preview/` 渲染器、`timeline_pane.dart` Artifact/Mermaid、`composer_bar.dart` 引用 chip；可能新增轻量依赖（markdown/渲染器/安全 WebView），需在 ADR 中记录边界。
- **验收**：从时间线一键打开产物并预览；表格可导出 CSV；Mermaid 可放大；选区可引用回 Composer。

#### G18 把“信任层”产品化为 Ruyi 的视觉签名（P0 / L）
- **现状证据**：`EventProjector` 只投影了事件子集：`fs/observed`（读前新鲜度）、`effect/intent`/`effect/outcome`（能力令牌与副作用对账）、`control/applied` 仍被丢弃；`request/header` 仅在 `startsSeries` 时变成一行 system 卡，不展示每轮 cache hit 或原因详情；Modal 模式仅在顶栏有极小的 `DRY-RUN`/`REPLAY` 标签；指标只在 Overview 四个数字与 Composer 悬浮 tooltip；快照/回滚入口藏在 330px 检查器底部；没有“回滚到此/Fork 从此”。
- **竞品参照**：竞品没有等价的内核级 dry-run/确定性回放/能力令牌对账；Claude 以计划和授权透明建立信任，Codex 以 Review + Worktree + 审计建立信任——Ruyi 可以把“可预演、可回滚、可审计、可回放”做成独有的视觉与交互签名。
- **最佳方案**：
  - **Mode Banner**：当会话为 dry-run 时，在顶栏与会话区顶部显示持续可见的琥珀/青色横幅：“零副作用预演 · 不会写入磁盘或执行真实 Shell · 真实执行请切回 Real”，Composer 边框与发送按钮同步换色并显示“预演运行”；replay 使用蓝紫横幅“只读回放 · 恢复历史请求与效果”；Real 使用低干扰绿点。三模式在新建会话对话框与模式切换菜单中配一句说明与风险图示。
  - **每轮 Trust Bar**：Turn 尾部一行紧凑芯片：`快照 t3s2`（点击展开快照详情：回滚至此 / Fork 从此 / 与上一步对比）、`缓存命中 87%`（悬停/点开显示 series id、startsSeries 原因、成本明细）、`12.4s · 1.2k tok · $0.002`、工具/审批摘要；失败时显示重试状态。
  - **审计可视化**：Inspector 新增“审计/用量”标签：按事件流展示 `fs/observed` 新鲜度记录、`effect/intent → outcome` 对账状态（ok / not_applied / unknown / simulated / replayed）、审批记录与 savedRule 作用域、Tool 调用耗时/退出码；将 `startsSeriesByReason` 以堆叠条/列表展示“为何发生新系列”。
  - **能力令牌可视化**：工具卡/审批卡上以盾牌小徽标显示所需能力与资源范围（如 `write: src/app.dart`），解释“为什么被允许/拒绝”；DryRun 下写入/Shell 以预览卡展示将发生的变化。
- **落点**：`event_projector.dart` 投影缺失事件、`workbench_entities.dart`（TrustMeta/EffectSummary）、`timeline_pane.dart`（`_TrustBar`/`_ModeBanner`）、`inspector_pane.dart`（Audit/Metrics 标签）、`top_toolbar.dart`、`workbench_page.dart`、l10n；必要时 `host-go/httpapi` 补每轮指标聚合。
- **验收**：用户无需打开指标面板即可回答“这一轮能回滚吗、改了什么、花了多少、缓存为何重建”；dry-run/replay 一眼可辨且不会误操作为真实运行。

#### G19 反馈与动效体系（P1 / M）
- **现状证据**：全仓仅 [timeline_pane.dart](../../clients/desktop/lib/features/workbench/presentation/widgets/timeline_pane.dart) 与 `workbench_page.dart` 两处 `animateTo(180ms, Curves.easeOut)`；无任何 `Animated*`/`AnimationController`/`Tween`；且流式期间每 24ms 批次都会重新发起 180ms `animateTo`，动画互相打断、出现滚动“追赶”；加载、思考、工具运行都用 `CircularProgressIndicator`；全项目仅复制会话 ID 有 1 个 SnackBar，其余 5 处复制无“已复制”反馈；导出/归档/删除/模型切换/审批成功均无成功反馈；无统一 Toast、无骨架屏；多处 `InkWell` 位于不透明 `Container` 内（发送按钮、图标轨、顶栏、检查器 tab），hover/pressed 被遮挡；删除会话有确认，但归档/取消回滚/Kill 等缺少一致的确认或撤销模式。
- **竞品参照**：ZCode 处理状态文字扫光（思考、工具执行、加载共用，取消旋转图形与秒表），在减少动态效果下显示静态文字；成熟桌面产品普遍用微动效表达“接收/完成/切换”。
- **最佳方案**：
  - 建立 `RuyiMotion`：hover/press 90ms、popover/dialog 140ms（opacity + scale 0.98→1）、panel 180ms `easeOutCubic`、列表新增 180ms fade+4px slide、turn 切换 200ms crossfade；统一 `MotionDurations` 并尊重减少动效。
  - 状态动效：思考/等待首个 token 使用低幅文字扫光或呼吸点（减少动态效果时静态“思考中…”）；流式文本末尾 1s 闪烁光标；发送按钮 morph 为停止方块（带进度环）；复制/保存图标 morph 为对勾保持 1.2s；连接状态呼吸点。
  - 反馈组件：统一 `ToastHost`（底部居中，支持 action 如撤销）；归档/回滚取消等可逆操作优先“执行 + 撤销”而不是弹窗；Kill job 内联确认；所有 loading 区域用骨架屏（列表 3 行 shimmer、检查器卡片）替代居中 spinner。
- **落点**：新增 `core/ui/motion.dart`、`core/ui/toast.dart`、`Skeleton`/`EmptyState` 共享组件；替换各 widget 的 spinner 与复制反馈；`app.dart` 挂载 overlay。
- **验收**：流式/工具/复制/发送/切换都有恰当微反馈；开启减少动效无动画；无“点了没反应”。

#### G20 错误恢复与诊断体验（P0 / M）
- **现状证据**：[workbench_page.dart](../../clients/desktop/lib/features/workbench/presentation/pages/workbench_page.dart) 的 `_ErrorBanner` 只有可关闭的错误条；[workbench_bloc.dart](../../clients/desktop/lib/features/workbench/presentation/bloc/workbench_bloc.dart) 重连判定依赖 `msg.contains('RuyiApiException(404')` 字符串匹配；宿主退出只提示不自动重启；`update_cubit`/更新检查静默吞失败；无日志查看与诊断导出。
- **竞品参照**：DSH 桌面封装有启动页、服务崩溃恢复页与日志落盘；Claude/Cursor 连接/模型错误有明确状态与重试；Codex 失败可重试或切换模型。
- **最佳方案**：
  - 统一结构化错误模型（code / title / cause / actions / severity），由 HTTP 状态与业务 code 映射，不再拼接字符串判断；错误以卡片呈现在相关上下文（Composer、会话、Inspector、更新页）。
  - 宿主托管模式掉线自动重启（指数退避，显示“正在重启宿主（第 2 次）…”并可取消/手动重连/附着其他宿主）；附着模式给出“检查地址/Token/复制日志”。
  - 诊断中心：设置或帮助菜单提供运行状态（宿主地址/版本、内核版本、工作区、数据目录、二进制解析路径）、最近日志尾、复制诊断信息、导出诊断包、重新检测依赖。
- **落点**：`core/network/ruyi_api_client.dart` 错误类型、`workbench_bloc`、`host_bloc`/`daemon_manager.dart`、`workbench_page.dart`、设置新增“诊断”区。
- **验收**：杀掉宿主后自动恢复且状态可见；任何错误都能一键重试或定位原因；无字符串匹配。

#### G21 设置路径、凭证与用量体验（P1 / M）
- **现状证据**：`settings_local_datasource.dart` 仍写入 `~/.local/share/ruyi/`，与提交 `c41df57` 统一到 `~/.ruyi/` 的约定不一致；凭证为 `~/.ruyi/auth.json`（0600 明文）；外部 attach 的地址/Token 不持久化；Provider 仅有保存+reload 与 Sync Magpie，无连通性测试、无 OAuth、无用量/配额看板；无数据清理入口（会话/Blob/快照 GC 虽后端具备）。
- **竞品参照**：ZCode 设置含模型额度与 7/30 天 Token 用量统计；Codex Settings 集中管理模型/审批/外观/快捷键；DSH 社区提供余额/用量插件；macOS 用户期望凭证进入 Keychain。
- **最佳方案**：
  - 路径统一迁移到 `~/.ruyi/settings.json`（读取旧路径自动迁移并提示）；凭证迁移到 macOS Keychain（`security` API 或安全存储），保留 `auth.json`/环境变量兼容读取与显式导入/导出；attach 地址与 Token 持久化（Token 进 Keychain）。
  - Settings 增加 **用量统计** 页：今日/7 天/30 天的 Token、缓存命中率、费用、按模型/会话分布的轻量图表（可由 `/metrics` 与本地会话元数据聚合），每轮 Trust Bar 可跳转此处。
  - Provider 卡增加“测试连接”按钮（调用 `/models`/健康检查）与明确的成功/失败原因；支持时提供 OAuth 登录入口；展示订阅/配额（若有接口）。
  - **数据与存储** 页：数据目录、会话/Blob/快照占用、清理（GC）、导出/备份提示、打开数据目录。
- **落点**：`settings/data/datasources/settings_local_datasource.dart`、`auth_local_datasource.dart`、`provider_auth_dialog.dart`、`settings_dialog.dart`、`macos_bridge.dart`（Keychain 方法）、`host-go/provider`/`httpapi` 用量聚合。
- **验收**：升级后旧设置自动迁移；新输入的密钥不再明文落盘；测试连接可见结果；用量图表可解释每轮成本。

#### G22 MCP / Skills / 插件闭环（P0 / XL）
- **现状证据**：[mcp_status.go](../../host-go/httpapi/mcp_status.go) 只根据 `~/.ruyi/mcp.json` 与 `s.runtimeAttached` 生成状态；[mcp.go](../../host-go/ehabi/mcp.go) 只有 `McpClient` 接口；[main.go](../../host-go/cmd/ruyi-host/main.go) 创建 `SessionManager` 时从未注入 `MCP`，`runtimeAttached` 恒为 false，UI 的 `connected (N tools)` 分支永远不可达；Skills 仅 `/skills` 扫描与桌面端本地重复扫描，宿主无 `SKILL.md` 注入逻辑；插件页无测试/日志/重连/启停/编辑，技能只读；无信任分级/市场。
- **竞品参照**：Claude Desktop 的 Extensions（`.dxt`）一键安装 MCP 连接器；Codex Skills Library 与 Plugins/Connectors；DSH 插件市场收录近 3.8 万插件，按 L1–L5 验证、安全扫描与实测分级，一键安装；Cursor Marketplace 一键安装 MCP/Skills/Subagents。
- **最佳方案**：
  - **P0 运行时闭环**：在 host 实现 stdio 与 Streamable HTTP MCP 客户端（握手、工具发现、调用、超时、错误、重连），按会话/全局注入 `SessionManager.MCP` 与工具前缀；启动时自动加载 `~/.ruyi/mcp.json`，暴露 `POST /mcp/reload`、`POST /mcp/servers/{name}/test`、`GET /mcp/servers` 真实状态（connected/configured/error + toolCount + lastError + 日志尾）。
  - **Skills**：实现 `SKILL.md` 解析与注入策略（用户级/工作区级，支持 frontmatter 名称/描述/触发方式），会话按需加载（显式 `/skill` 或在上下文注入可用技能目录），桌面端 `/` 命令浮层展示技能并触发；避免桌面端与宿主重复扫描，统一走 `/skills`。
  - **插件页体验**：统一服务卡（见 G06）：状态、启用、测试/重连、日志抽屉、编辑名称/参数、删除确认；Skill 卡支持预览/编辑/新建/删除/启停；顶部明确 runtime 状态，未接通时禁用而非假徽标。
  - **P2 生态**：本地/导入（GitHub URL/文件）插件与 Skill 的“已验证/社区/未验证”徽标与安全摘要（不要先做云端账号锁定）。
- **落点**：`host-go/ehabi/mcp.go` 实现与 `sessions.go` 注入、`cmd/ruyi-host/main.go` 装配、`httpapi/mcp_status.go`/`skills.go`、`clients/desktop/lib/features/plugins/`、`workbench_repository`、l10n。
- **验收**：配置一个真实 MCP server 并重启/重载后，工具可列出并被 Agent 调用；`/` 调用 SKILL 影响会话行为；页面状态总是诚实。

#### G23 键盘体系与可访问性（P1 / M）
- **现状证据**：仅菜单快捷键 `⌘N/⌘O/⌘,/⌘K/⌘./⌘\/⇧⌘I`；无 `⌘F` 会话内查找、`⌘J` 终端、`⌘1-4` 检查器标签、`⇧Tab` 模式循环、`↑/↓` 会话导航、`Esc` 关闭浮层等；命令面板无方向键；`PlatformMenuBar` 只有 File/Session 两组菜单，缺 Edit/Window/Help 角色菜单（标准编辑快捷键与 About/全屏等系统菜单存在回归风险），偏好设置放在 File 而非 macOS 惯例的 App 菜单，`⌘.` 中断也非系统惯例；全库 `Semantics` 与 `FocusNode` 均为 0（图标按钮只有 Tooltip），纯色状态点（待审批数字、错误红点、git dirty）无读屏文本；无 Tab 顺序管理、无焦点环样式、无焦点恢复或 live 播报；多处可点击目标仅 20–30px；固定高度 44/30/28 在大字号下会裁切且无 `textScale` 适配。
- **竞品参照**：ZCode 快捷键表覆盖 `⌘N/⌘B/⌘J/⌘K/⌘M/⇧Tab/⌘T/⌘[/]/⌘F`；Codex 高亮 `⌘K`/`⌘⇧P`/`⌘J`/`⌘⌥B`/`⌘O`/`⌘F`/`⌘,` 并可查改；macOS 无障碍是桌面端基本盘。
- **最佳方案**：
  - 全局快捷键规范（可在 Settings > 快捷键搜索/改键/冲突检测/恢复默认）：`⌘N` 新建会话、`⌘O` 打开工作区、`⌘K`/`⌘⇧P` 命令中心、`⌘,` 设置、`⌘\` 切换侧栏、`⇧⌘I` 切换检查器、`⌘J` 终端/Jobs、`⌘F` 会话内查找、`⌘.` 中断当前轮次、`⌘1-4` 切换检查器标签、`⇧Tab` 在 Composer 中循环执行模式、`⌘T` 推理强度（模型支持时）、`Esc` 关闭浮层/弹窗、`↑/↓` 在命令面板与空输入时回溯导航、`⌘/` 快捷键速查。
  - 焦点管理：弹窗初始聚焦输入、关闭后恢复触发元素；完整 Tab 顺序；可见 2px accent 焦点环；`⌘F` 会话查找高亮并跳转；提供“跳到输入框”快捷键。
  - 无障碍语义：所有 icon-only 按钮与状态胶囊补 `Semantics(label/tooltip/liveRegion)`；审批/提问/流式完成通过 live region 播报；最小命中目标桌面 32×32（主操作 40×40，避免 20px 小图标）；对比度随 G02 高对比主题校正；接入减少动效。
- **落点**：`workbench_page.dart`、`composer_bar.dart`、`timeline_pane.dart`、`interaction_dock.dart`、全局 `ShortcutRegistry`、`settings` 快捷键页、测试。
- **验收**：全流程无鼠标可达；键盘焦点始终可见且可预测；辅助功能树含明确名称与状态播报。

#### G24 文案、术语与 i18n 一致性（P0 / S）
- **现状证据**：中英混杂随处可见：时间线 `ARGS` / `OUTPUT` / `ERROR`、插件页 `Config only: ruyi-host MCP runtime transport is not attached yet...`、Composer `steer` / `queue`、模式 `real` / `dry-run`、Diff `Diff <from> -> <to>`、`t1 · s2 (pre)`；错误信息多为原始异常字符串（`RuyiApiException(...)`、`Exception:`）；Host 异常退出、系统通知、ConnectHostDialog 错误等硬编码英文；术语在“审批策略/权限/模式/回滚/撤销/Redo”之间不统一；中文 ARB 也有瑕疵——`minutesAgo/hoursAgo/daysAgo` 缺少“前”、`archivedOn` 为“已归档：显示”、分区标题与内容不符、`providersDialogSubtitle` 写死“仅支持 DeepSeek 官方与 Magpie 本地网关”。
- **竞品参照**：ZCode/Qoder 中英界面一致且文案 polished；DSH 插件双语文案；Claude/Codex 的错误与空态均有明确下一步。
- **最佳方案**：
  - 100% 走 ARB：清除所有可见硬编码英文与拼接 ID；增加静态检查（测试扫描 presentation 层字符串字面量/ARB key 覆盖率）；提供中英伪本地化回归。
  - 建立术语表：Session=会话、Workspace=工作区、Turn=轮次、Step=步骤、Snapshot=快照、Revert=回滚、Stage/Commit/Cancel=暂存/提交/取消、Approval=审批、Question=提问、Job=后台任务、Skill=技能、Plugin=插件；模式名给中文副标题（Real 真实执行 / Dry-run 零副作用预演 / Replay 只读回放）。
  - 文案公式：发生了什么 + 为什么 + 下一步；错误给出可操作按钮；空态给下一步与快捷键提示；破坏性操作明确后果。
- **落点**：`lib/l10n/app_en.arb`、`app_zh.arb`、各 presentation 文件、新增 i18n lint 测试。
- **验收**：中文界面无裸英文（除专有名词与快捷键）；英文界面无中文；术语一致。

#### G25 更新、签名公证与分发信任（P1 / M）
- **现状证据**：[app_update_service.dart](../../clients/desktop/lib/features/updater/data/services/app_update_service.dart) 在缺少 `.sha256` 时把校验视为通过；更新失败/静默检查错误被吞；仅 Darwin arm64 DMG；[release.yml](../../.github/workflows/release.yml) 未见 Developer ID 签名与 Notarization 步骤；[user-guide.md](../user-guide.md) 与 [daemon_manager.dart](../../clients/desktop/lib/core/host/daemon_manager.dart) 仍指导用户执行 `xattr -cr`。
- **竞品参照**：主流 macOS 桌面产品均提供 Developer ID 签名 + 公证 + 后台更新与失败提示；签名/首启体验直接影响信任。
- **最佳方案**：
  - CI 引入 Developer ID Application 签名、`notarytool` 公证与 stapler，发布前用 `spctl --assess` 验证；移除所有 `xattr -cr` 用户指引；DMG 增加卷标/背景/应用图标与首次启动引导页。
  - 更新器：校验缺失即失败、同时验证签名；Settings > 更新提供通道（stable/beta）、自动检查/自动下载开关、版本与变更说明、错误可见与重试；关于页显示版本/commit/build 日期。
  - 固定门禁：更新包校验测试覆盖缺校验/签名不匹配/网络失败。
- **落点**：`.github/workflows/release.yml`、`scripts/package-macos-desktop.sh`、`updater/`、`settings_dialog.dart`、文档。
- **验收**：全新 Mac 双击 DMG 无障碍打开；篡改更新包被拒绝；更新失败用户可见并能重试。

#### G26 分享、远程与生态延展（P2 / XL，部分明确不做）
- **现状证据**：会话导出仅 `GET /sessions/{id}/export` 的 JSONL/OTLP，经保存对话框落盘；无面向人的会话报告、无移动远控/IM Bot、无团队知识库/RepoWiki、无云任务队列。
- **竞品参照**：ZCode 手机网页 Remote Control、微信/飞书 Bot、SSH/WSL/Docker 远程开发；Claude Dispatch 手机接续；Qoder RepoWiki、My Quests 团队看板与知识卡片；Codex Cloud。
- **最佳方案**：
  - P2 先做**本地可分享的会话报告**：Markdown/HTML 导出，包含摘要、关键决策、文件 diff 统计、审批与回滚轨迹、成本/缓存摘要，自动脱敏密钥与敏感路径；支持复制为 Markdown。
  - P2 评估**局域网只读伴侣**（手机扫码查看进度、审批、Steer），只复用 host 现有 HTTP/SSE、默认关闭、一次性配对码、仅局域网；不做强制云端账号。
  - 明确暂不做：微信/飞书 Bot、RepoWiki 大仓索引、云任务队列（守住 Local-first 与轻量边界，写入 Scope Guard）。
- **落点**：`host-go/httpapi` 导出报告、桌面导出菜单、后续独立 companion 规划。
- **验收**：导出的报告可独立打开、无密钥泄露；远程能力若做必须默认关闭且可审计。

#### G27 长会话性能与选区稳定性（P1 / M）
- **现状证据**：[timeline_pane.dart](../../clients/desktop/lib/features/workbench/presentation/widgets/timeline_pane.dart) 用一个大 `SelectionArea` 包裹 `ListView.builder`；路线图已标注节点回收导致跨屏选区断裂风险；已完成 turn 的 Markdown 每次重建/流式 delta 触发重算；job 侧 1.2s 轮询；无性能基准测试。
- **竞品参照**：Qoder 更新记录提到优化长会话和大量文件修改性能、减少卡顿崩溃；Cursor 提到大 diff 渲染更快更省内存；ZCode 针对长对话做性能优化。
- **最佳方案**：
  - 按 Turn 切片虚拟化：每个 Turn 稳定 key + `RepaintBoundary`；已完成 Turn 的 Markdown 解析结果缓存（`_MarkdownProse` 结果复用 / stateful memo）；仅活跃 streaming Turn 重建；限制单条消息内长文本分块渲染。
  - 选区策略：将 SelectionArea 下沉到单条消息/单轮，提供“复制本轮/复制代码/复制全部”按钮，保证长会话跨屏复制可预期；或使用支持保活的 sliver 方案并实测。
  - 性能预算与基准：1000 条卡片滚动 60fps、首屏 <150ms、流式帧率 ≥55fps；Diff 解析按文件懒加载、虚拟化大 diff 行；建立 benchmark widget test。
- **落点**：`timeline_pane.dart`、`event_projector.dart`、测试基准。
- **验收**：大会话无卡顿、选区行为稳定、流式不再导致已完成内容重绘。

#### G28 新建会话、工作区与 Worktree 交互（P1 / M）
- **现状证据**：侧栏“新建会话”直接以当前 `workspaceRoot` 创建 `real` 会话；更多菜单只提供 `real` / `dry-run`；无 replay 入口；工作区只能通过“打开工作区”切换，默认取 `cwd/HOME` 且不记住；无最近工作区列表、无 Worktree、无模板/默认模型/权限确认；顶栏会话标题不可重命名；`Fork` 不支持选点（后端支持 `upToSeq`，UI 未传）。
- **竞品参照**：Codex 新建时选择 Local/Worktree/Cloud，输入框下方选项目/模式/分支/权限/模型/推理强度；ZCode 输入框工具条包含项目/上下文/执行模式/模型/推理强度；Qoder 选择项目目录启动 Quest；Claude 文件夹授权流程。
- **最佳方案**：
  - **新建会话面板**（⌘N 或 Composer 左上项目 chip 触发）：最近工作区 + 浏览目录；模式分段 Real / Dry-run / Replay（每个带一句解释）；权限预设（Ask / Plan / Build? 与后端对齐）；模型与推理强度默认；可选任务模板；开始按钮。记住每个工作区上次选择。
  - **Worktree**：选 Git 仓库时提供“在当前目录 / 创建 Worktree（自动命名，可编辑）”；会话顶栏显示分支/Worktree 与主工作区关系，支持“合并/Handoff 回主目录”（P2，但先把创建入口与状态做好）。
  - 会话重命名（双击或顶栏菜单，配宿主 rename 接口）；Fork 支持“从此条消息 Fork”（选点传入 `upToSeq`）。
- **落点**：`workbench_page.dart`、`sessions_sidebar.dart`、`composer_bar.dart`、`host-go/httpapi`（rename、worktree 可选）、`workbench_bloc`。
- **验收**：新建会话可一次选定工作区/模式/权限/模型；Replay 可发现；Fork 可选点；重命名生效。

#### G29 设计 QA、截图回归与交互测试（P1 / M）
- **现状证据**：现有测试覆盖基础渲染、980×640 溢出、主题语言切换、鉴权对话框与部分投影，但没有 golden/截图回归、键盘全流程、拖拽/粘贴、焦点/Tab 顺序、Semantics、减少动效与性能基准；样式无 lint。
- **竞品参照**：成熟桌面设计系统以视觉回归与交互测试作为质量闸门（行业实践，非竞品文档明示）。
- **最佳方案**：
  - Golden 测试矩阵：1360×860 / 980×640 × light/dark/high-contrast 覆盖 Welcome、空会话、流式、工具聚合、审批、Diff、终端、设置、命令面板、插件页。
  - 交互测试：键盘完成发送/切模式/审批/命令面板选择；拖拽附件；分栏拖拽与持久化；失败保留输入；MCP 状态徽标；减少动效下无动画。
  - 守门测试：禁裸 `fontSize`/`Color(0x`；ARB 覆盖率与无硬编码可见字符串；Semantics 标签存在性；性能基准阈值。
- **落点**：`clients/desktop/test/` 新增 `goldens/`、`interaction/`、`guards/`；CI（`macos-ci.yml`）运行 `flutter test` 与 golden 比较。
- **验收**：样式/文案回归会被 CI 拦截；核心交互有自动化覆盖。

#### G30 宿主/内核就绪状态与“假运行”治理（P0 / S）
- **现状证据**：`cmd/ruyi-host/main.go` 仅在传入 `--kernel` 时创建 `SessionManager`；未传时创建会话只 `OpenSession`，prompt 只 `AdmitInput` 入库，界面没有任何“内核未启动”提示，看起来像在运行；`host_bloc` 对宿主中途退出只提示不自动重启；桌面端对二进制解析结果没有可见诊断。
- **竞品参照**：DSH 桌面端有启动页、服务等待与崩溃恢复页；Claude/Codex 在网络/服务异常时明确告知并给出重试；用户不会把“未执行”误认为“执行中”。
- **最佳方案**：
  - 增加 readiness 状态机（`starting / ready / degraded / kernelMissing / hostOffline`）：顶栏常驻状态胶囊（可点开诊断）；`kernelMissing` 时在 Composer 上方显示阻塞卡：“内核未启动，当前仅可记录指令 / 一键启动或选择内核 / 查看日志”，并禁用“假装运行”的发送或明确标注“仅入队”。
  - 托管模式异常退出自动重启 + 退避提示；诊断中心展示宿主/内核版本、端口、二进制路径、数据目录与日志尾；Welcome 页自动检测并给出修复按钮。
  - 所有状态转换有测试（含宿主被杀/内核缺失/端口占用）。
- **落点**：`host-go/cmd/ruyi-host/main.go`、`httpapi/server.go`（返回 capabilities/kernelReady）、`host_bloc/state`、`host_connection` UI、`workbench_page.dart`。
- **验收**：无内核场景绝不显示为正常运行；状态恢复路径 ≤ 2 次点击。

---

## 5. 视觉系统 v2 规格（可直接实施）

### 5.1 色彩与主题

| 语义 | Light | Dark | 高对比建议 | 用途 |
| :--- | :--- | :--- | :--- | :--- |
| canvas | `#FCFCFD` | `#111316` | 纯白 / 纯黑 | 主画布 |
| sidebar | `#F6F7F9` | `#17191E` | `#F1F2F4` / `#0B0C0F` | 侧栏/检查器 |
| raised | `#FFFFFF` | `#1C1F25` | `#FFFFFF` / `#16181D` | 卡片/弹窗 |
| code | `#F7F8FA` | `#181A20` | `#F4F5F7` / `#0E1013` | 代码/工具输出 |
| accent / trust | `#285943`（Forest） | `#3E8E68` | `#0F5132` / `#7EE2B8` | 主按钮、可信/允许 |
| warning | `#D97706` | `#FBBF24` | `#92400E` / `#FDE047` | 审批/预演/风险 |
| danger | `#DC2626` | `#F87171` | `#B91C1C` / `#FCA5A5` | 错误/拒绝/停止 |
| info/preview | `#2563EB` | `#60A5FA` | `#1D4ED8` / `#93C5FD` | 链接/预览/回放 |

- 文本：primary / secondary / muted / disabled 四级；muted 在 body 字号下必须 ≥ 4.5:1；代码元信息禁止用低对比灰。
- 语义色仅用于状态与操作，不用于大面积装饰；dry-run 使用 warning 色系固定映射，replay 使用 info 色系，real 使用 accent/绿点，避免每次换色。
- 侧栏/标题栏支持 macOS 半透明材质选项（减少视觉重量），但内容卡片保持不透明确保可读性。

### 5.2 字体与层级

| Token | 字号/行高 | 字重 | 用途 |
| :--- | :--- | :--- | :--- |
| `display` | 20 / 28 | 600 | Welcome 标题、空态主标题 |
| `title` | 16 / 24 | 600 | 对话框标题、设置分区标题 |
| `section` | 14 / 20 | 600 | 卡片标题、轮次头 |
| `body` | 13.5 / 22 | 400 | 助手正文、设置说明（中文默认） |
| `bodySmall` | 12.5 / 19 | 400 | 次要说明、表单辅助 |
| `caption` | 11 / 16 | 500 | 时间、状态、标签 |
| `micro` | 10 / 14 | 600 | 仅用于角标/快捷键提示（尽量少） |
| `mono` | 12 / 19 | 400 | 代码、路径、ID、终端输出 |

- 系统字体：`-apple-system, SF Pro Text, PingFang SC`；等宽：`SF Mono, Menlo`；字间距正文 0，标题可 -0.2；中文行高不低于 1.6。
- 任何正文不得低于 12.5px（中文）；交互可点击文本不低于 12px。

### 5.3 间距、圆角、层级

- 间距：4pt 基准，常用 4 / 8 / 12 / 16 / 20 / 24 / 32；消息轮间 24、轮内 12、卡片内边距 12–16。
- 圆角：chip 6、按钮/输入 8、卡片/代码块 10、弹窗/Composer 16、胶囊 999。
- 层级：`level0` 画布无阴影；`level1` 卡片 1px 边框（暗色可无阴影）；`level2` 浮层 `0 8px 24px rgba(0,0,0,.12)` + 1px 边框；`level3` 模态 `0 16px 48px rgba(0,0,0,.18)`；禁止业务层随手新增阴影。

### 5.4 动效规范

| Token | 时长 | 曲线 | 场景 |
| :--- | :--- | :--- | :--- |
| `instant` | 90ms | linear/easeOut | hover、press、图标切换 |
| `micro` | 140ms | `easeOutCubic` | tooltip、popover、复制对勾、按钮形变 |
| `panel` | 180ms | `easeOutCubic` | 侧栏/检查器开合、列表插入、滚动到底 |
| `modal` | 200ms | `easeOutCubic` | 对话框/命令面板 opacity + scale 0.98→1 |
| `ambient` | 1s 循环 | easeInOut | 流式光标、连接呼吸点（减少动效时静态） |

- 禁止对大块内容做位移/缩放动画；列表批量插入只对新增项做 fade+4px slide；减少动效开启时全部降为 0ms 或仅保留 opacity 瞬时切换。
- 思考中/等待首 token 使用文字微动效或点阵，不再使用转圈 spinner 作为主要状态；工具运行动效用状态灯脉冲而非旋转。

### 5.5 核心组件规格（最佳实践直达）

- **TurnBlock**：轮次头（可选）+ 消息流 + 工具/审批内联卡 + Delivery 摘要 + Trust Bar；hover 出现操作条；折叠本轮时保留轮次头与 Trust Bar。
- **Composer**：见 G08；视觉上保持 1 个主容器，内部 3 层（上下文芯片 / 输入 / 工具条）；focus 时边框 accent 1.5px + 外发光极弱；发送按钮默认 32×32 圆形/圆角 accent，运行中 morph 为 stop 且带进度环；拖拽悬停显示虚线 drop overlay 与“松开添加附件”。
- **ApprovalCard**：左侧 3px 语义色条；标题（风险等级+动作）+ `reason` 一句；主体是等宽资源/命令/改动摘要（可展开 diff）；底部按钮带快捷键提示，主操作 Filled（低风险“允许一次”），次操作 Outlined（“总是允许：保存规则预览”），拒绝为 Text/危险色；多卡堆叠时顶部摘要“还有 N 项”。
- **ReviewPane**：顶部范围分段 + 文件统计；左文件树 180–220px；主 diff 行号栏 44px（hover 显示 `+` 评论按钮与行号跳转）；hunk 头斜纹/淡蓝底 + 操作按钮组；文件头 sticky 显示路径 + `+N/-M` + 回滚/打开；底部内联评论输入条。
- **CommandPalette**：居中浮层，宽 640，最大高 480；搜索框 44px + 范围 tab；分组标题 11px 大写字距；选中行 accentSoft 背景 + 左侧 2px accent；右侧显示真实快捷键；空查询展示最近/建议。
- **Settings**：侧栏 200 + 内容区最多 720；分区卡片化；表单项 label 左、控件右或上下堆叠自适应；危险操作单独分组。
- **Toast**：底部居中、最多同时 2 条、带图标的短句，可含 1 个 action；4s 自动消失，hover 暂停；错误不只用 Toast（需可操作卡片）。

---

## 6. 交互规范与快捷键地图

### 6.1 快捷键（建议默认值，可在 Settings > 快捷键修改）

| 快捷键 | 动作 | 现状 |
| :--- | :--- | :--- |
| `⌘N` | 新建会话 | 已有（将改为新建会话面板） |
| `⌘O` | 打开工作区 | 已有 |
| `⌘K` / `⌘⇧P` | 命令中心 | 部分（需升级） |
| `⌘,` | 设置 | 已有 |
| `⌘\` | 展开/收起侧栏 | 已有 |
| `⇧⌘I` | 展开/收起检查器 | 已有 |
| `⌘J` | 终端 / Jobs 面板 | 新增 |
| `⌘1`–`⌘4` | 切换检查器标签（概览/审阅/终端/策略） | 新增 |
| `⌘F` | 会话内查找 | 新增 |
| `⌘.` | 中断当前轮次 | 已有 |
| `⇧Tab` | Composer 中循环执行模式 | 新增（对齐 ZCode） |
| `⌘T` | 推理强度（模型支持时） | 新增（对齐 ZCode） |
| `⌘Enter` | 发送（始终） | 已有 |
| `Esc` | 关闭浮层/弹窗/取消搜索；不自动拒绝审批 | 部分 |
| `↑` / `↓` | 命令面板/引用浮层选择；空输入时回溯历史 | 新增 |
| `⌘/` | 快捷键速查浮层 | 新增 |
| `⌥Space` | 全局唤起 Quick Composer（可配置） | 新增（macOS 原生） |

### 6.2 交互铁律

1. 任何异步动作都必须有四种状态之一的可视反馈：未开始 / 进行中 / 成功 / 失败（可操作）；不能只靠转圈或静默。
2. 任何输入框失败不得丢失已输入内容；任何破坏性/可逆操作优先提供撤销。
3. 任何“配置”都必须能在一个地方完成并有“测试/验证”入口；禁止“保存成功但实际不生效”的假闭环。
4. 任何列表/入口的快捷键提示必须真实可执行；命令注册表是唯一事实来源。
5. 所有弹窗/浮层初始焦点在输入框或主操作；Esc 关闭后焦点回到触发点；键盘完整可达。
6. 机器输出与 Agent 讲述视觉分层；每轮必须可在“不读原始事件”的情况下理解结果并采取下一步动作。
7. 任何视图/面板不超过两级层级；更多细节通过展开、抽屉或检查器标签承载。
8. 模式（Real / Dry-run / Replay）与审批状态在任何滚动位置都可辨，且颜色/图标语义固定。

---

## 7. 实施路线图（按价值/依赖排序）

### Wave 0 · 信任止血（建议 1–2 周，P0）
- 目标：消灭“假运行、假生效、丢输入、不可恢复”四类信任伤害。
- 范围：G30 就绪状态 + G11 提交失败保留 + G24 文案清理 + G22 MCP/ Skills 运行时打通或明确禁用入口 + G10 错误卡/工具状态 + G05 首次启动引导（可先做简化版）+ G20 错误结构化与重连。
- 验收：无内核/无 Key/MCP 断链/断网场景都能看到真实状态与下一步；发送失败文本不丢；工具状态不造假。

### Wave 1 · 视觉与核心手感底座（2–4 周，P0–P1）
- 目标：让界面“像成熟 macOS 产品”，同时把最高频的输入与审阅做顺手。
- 范围：G01 设计令牌 + G03 TurnBlock/排版 + G19 动效/Toast/骨架 + G04 可拖拽布局 + G06 设置统一 + G09 命令中心 + G08 Composer MVP（`/`、`@`、附件、模式、推理强度）+ G23 快捷键/焦点/语义 + G29 黄金测试与守卫。
- 前置：设计令牌与组件样式先定稿，避免边改边漂移。
- 验收：主要界面在 light/dark/high-contrast 下一致；`@`/`/`/命令中心/审批/发送均可不碰鼠标完成；golden 测试进入 CI。

### Wave 2 · 核心工作流代差（3–6 周，P0–P1）
- 目标：在 Review、审批、终端、多会话、信任层上拉开与竞品的实质差距。
- 范围：G13 审阅工作台 + G12 审批/提问 + G14 真终端 + G15 多会话视图/通知/重连 + G18 Trust Layer 完整版 + G27 长会话性能/选区 + G28 新建会话面板与 Fork 选点 + G02 高对比/减少动效/原生材质。
- 验收：用户能在 Ruyi 内完成“发起 → 观察 → 审批 → Review → 回滚/Fork/提交”的完整闭环，无需切回终端；长会话流畅。

### Wave 3 · 差异化与生态（4–8 周，P1–P2）
- 目标：把内核独有能力转成产品护城河，并补齐生态交互。
- 范围：G16 计划/待办/子代理/自动化收尾（先 MVP）+ G17 文件/产物预览 + Mermaid/CSV/图片 + 选区引用 +（评估）生成式交互 UI + G21 Keychain/用量/数据管理 + G07 全局唤起/多窗口/URL Scheme + G25 公证与更新体验 + G26 分享报告。
- 验收：Ruyi 的“可预演/可回滚/可审计/可回放”成为用户能脱口而出的卖点；插件生态有可信入口。

### 持续质量门禁
- 每个 PR 必须通过：令牌守卫、ARB 守卫、golden 对比（若涉及 UI）、键盘/焦点测试、无障碍语义检查、性能预算检查。
- 每个新交互先写“空/加载/失败/成功/键盘/减少动效”六态清单再实现。

---

## 8. 明确不做 / 防止跑偏

1. **不做全功能代码编辑器**：不追求多光标、完整 LSP、断点调试；代码编辑留在 VS Code/Cursor/Zed，我们用“在 IDE 打开”衔接。
2. **不嵌入 Chromium 整页浏览器壳**：预览能力用沙箱化局部 WebView/原生渲染按需提供，不牺牲冷启动与内存优势。
3. **不复制影视化启动动画/皮肤市场为主路径**：Ruyi 的差异化是安静的信任与速度，皮肤/主题只做克制的明暗/高对比/强调色。
4. **不先做云端账号与远程 Bot 生态**：Local-first、BYOK、无强制登录是定位；先做本地分享报告，远程只做可选、默认关闭、可审计的局域网伴侣。
5. **不为了“像竞品”堆功能**：每条交互都必须回答“是否让信任/效率/可恢复性更好”；否则拒绝进入路线图。

---

## 9. 参考来源

### 竞品公开资料（检索于 2026-12-29）
- Codex 桌面应用功能与审查面板：<https://aizws.net/course/codex/codex-app>、<https://www.runoob.com/codex/codex-app.html>、<https://cloud.tencent.com/developer/article/2690044>、<https://www.mysecretrainbow.com/blog/35617.html>、<https://cloud.tencent.com/developer/article/2700743>、<https://golangstar.cn/vibe_coding_series/tools/codex/codex_quickstart.html>
- Codex 更新日志（桌面端/线程/审查面板/快捷键等）：<https://learn.chatgpt.com/zh-Hans/docs/changelog>
- Claude Cowork 开始使用与进度透明：<https://support.claude.com/zh-CN/articles/13345190-%E5%BC%80%E5%A7%8B%E4%BD%BF%E7%94%A8-cowork>、<https://claudecowork.io/zh>、<https://claude.com/docs/cowork/changelog>
- Claude 发布说明（Cowork/Research/Computer Use/Dispatch 等）：<https://support.claude.com/zh-CN/articles/12138966-%E5%8F%91%E5%B8%83%E8%AF%B4%E6%98%8E>
- Claude Desktop 交互（双击 Option、截屏/窗口分享、语音、快捷键）：<https://bigolab.com/guides/1568-claude-desktop-app>
- Claude Cowork 设计理念（计划/待办/上下文文件优先）二手报道：<https://m.toutiao.com/article/7704142901365719562/>
- ZCode ADE 工具与面板（官方文档）：<https://zcode.z.ai/cn/docs/ADE-tools>、<https://zcode.z.ai/cn/docs/agents>、<https://zcode.z.ai/cn/docs/keyboard-shortcuts>
- ZCode 功能实测与界面/输入/快捷键/分组/预览（二手评测）：<https://ai-tool.cn/tool/2180>、<https://adg.csdn.net/6a79c50110ee7a33f29922dc.html>、<https://www.bilibili.com/read/mobile?id=50602615>
- ZCode 视觉/主题/减少动态效果描述（第三方 VSCode 插件说明，仅作参照）：<https://marketplace.visualstudio.com/items?itemName=huangbing.zcode-vscode>
- Qoder Quest 三栏布局与产物区（第三方教程）：<https://m.runoob.com/ai-agent/qoder-quest-mode.html>
- Qoder 更新日志（My Quests、Skill UI、Add to chat、空态引导、HTML 预览）：<https://docs.qoder.cn/product-overview/qoder-cn-ide-update-log>、<https://qoder.com/zh/changelog?type=ide>
- Qoder Skill UI 说明：<https://www.alibabacloud.com/help/zh/qwenwork/skills>
- DeepSeek Harness 教程与 Creator Mode/插件（二手与官方入口）：<https://www.runoob.com/deepseek-harness/deepseek-harness-tutorial.html>、<https://m.163.com/news/article/LAQDF3HB0556703U.html>、<https://zhuanlan.zhihu.com/p/2100797016007878381>
- DSH 插件市场与验证分级、dsh-genui 内联交互 UI：<https://www.dsh.so/zh/dsh-plugins/>、<https://github.com/omdsh-dev/dsh-genui>
- Cursor 3 更新日志（Agents Window、Design Mode、Diff、浏览器、市场）：<https://cursor.com/cn/changelog/page/1>、<https://cursor.ac.cn/blog/cursor-3>

### 仓库内证据基线
- 主题：[ruyi_theme.dart](../../clients/desktop/lib/core/theme/ruyi_theme.dart)
- 工作台页面与命令面板：[workbench_page.dart](../../clients/desktop/lib/features/workbench/presentation/pages/workbench_page.dart)
- 时间线与 Markdown/卡片：[timeline_pane.dart](../../clients/desktop/lib/features/workbench/presentation/widgets/timeline_pane.dart)
- Composer：[composer_bar.dart](../../clients/desktop/lib/features/workbench/presentation/widgets/composer_bar.dart)
- 检查器（Overview/Diff/Jobs/Policy）：[inspector_pane.dart](../../clients/desktop/lib/features/workbench/presentation/widgets/inspector_pane.dart)
- 审批/提问 Dock：[interaction_dock.dart](../../clients/desktop/lib/features/workbench/presentation/widgets/interaction_dock.dart)
- 侧栏与图标栏：[sessions_sidebar.dart](../../clients/desktop/lib/features/workbench/presentation/widgets/sessions_sidebar.dart)、[icon_rail.dart](../../clients/desktop/lib/features/workbench/presentation/widgets/icon_rail.dart)
- 顶栏与 Git chip：[top_toolbar.dart](../../clients/desktop/lib/features/workbench/presentation/widgets/top_toolbar.dart)
- 事件投影与状态机：[event_projector.dart](../../clients/desktop/lib/features/workbench/domain/usecases/event_projector.dart)、[workbench_bloc.dart](../../clients/desktop/lib/features/workbench/presentation/bloc/workbench_bloc.dart)
- macOS 原生窗口与通知：[MainFlutterWindow.swift](../../clients/desktop/macos/Runner/MainFlutterWindow.swift)、[Info.plist](../../clients/desktop/macos/Runner/Info.plist)
- 宿主接口与装配：[server.go](../../host-go/httpapi/server.go)、[mcp_status.go](../../host-go/httpapi/mcp_status.go)、[mcp.go](../../host-go/ehabi/mcp.go)、[main.go](../../host-go/cmd/ruyi-host/main.go)
- 设置/鉴权/插件/更新：[settings_dialog.dart](../../clients/desktop/lib/features/settings/presentation/widgets/settings_dialog.dart)、[provider_auth_dialog.dart](../../clients/desktop/lib/features/auth/presentation/widgets/provider_auth_dialog.dart)、[plugins_view.dart](../../clients/desktop/lib/features/plugins/presentation/widgets/plugins_view.dart)、[app_update_service.dart](../../clients/desktop/lib/features/updater/data/services/app_update_service.dart)
- 文档基线：[desktop-competitive-gap-analysis.md](./desktop-competitive-gap-analysis.md)、[desktop-roadmap.md](../desktop-roadmap.md)、[remaining-deliverables.md](./remaining-deliverables.md)

## 8. 实现状态与验证证据（2026-12-29）

本轮已按 Wave 0 / Wave 1 为主落地以下改动，均带有自动化验证证据（`cd host-go && go test ./...` 全绿；`cd clients/desktop && flutter analyze` 零问题；`flutter test` 47 项全绿；`swiftc -parse` 通过）。

- **设计系统与视觉基础（G01、G02、G03、G19、G24）**：新增 `RuyiTokens` / `RuyiTextStyles` / `RuyiSpace` / `RuyiRadius` / `RuyiMotion`（`lib/core/theme/ruyi_tokens.dart`），补全 `ColorScheme`（修复 M3 紫色泄漏、SegmentedButton/Chip/Scrollbar/Tooltip/Focus 主题、高对比度调色板与 reduceMotion 支持），中文时间/归档/Provider 文案修正并重新生成 l10n，ANSI 解析支持明暗主题对比度保护与 256 色/真彩，新增 `RuyiToast` 与 `showRuyiConfirmDialog`。
- **信任与就绪防呆（G30、G10、G11、G18、G20）**：宿主 `handleAdmitPrompt` 在内核不可用时返回 `503 KERNEL_UNAVAILABLE` 且不落库；`/health` 返回 `kernelAvailable` / `mcpAttached` / `mcpToolCount`；`EventProjector` 不再把未完成工具误标为 `ok`（改为 `interrupted`），`user/message` 优先 `displayText`，合并 effect 审计卡并产出 `TurnTrustStats`；Workbench 状态/Bloc 新增失败草稿保留、结构化错误码、内核健康、每轮信任指标、草稿/历史/置顶/未读、摘要流指数退避重连、git 刷新计数、`Fork upToSeq`、回滚、重命名；UI 新增 Mode Banner、每轮 Trust Bar、结构化错误横幅与重试、审计轨迹开关、审批/提问防重复提交/风险说明/多选、宿主自动重启指数退避与脱敏诊断。
- **Composer 与命令中心（G08、G09、G28、G32 等）**：Composer 支持按会话草稿、发送失败自动恢复与提示、↑↓ 历史、`/` 应用命令与启用技能补全、`@` 工作区文件补全、附件选择与引用、推理强度选择、发送禁用与内核原因提示；命令中心支持分组、方向键/回车/Esc、真实快捷键提示（修正 Provider Keys 为 `⇧⌘K`）、会话/技能/文件结果与 Markdown 报告导出；新增新建会话对话框（最近工作区、文件夹选择、Real/Dry-run/Replay、预设/审批、模型、推理强度、初始提示词）；全局快捷键 `⌘1-4`、`⌘F`、`⌘J`、`⌘T`、`⌘/` 与 App/Window 系统菜单项。
- **时间线、Review 与预览（G10、G12、G13、G16、G17、G19、G27）**：时间线支持 user/assistant 重试、分叉、复制反馈、工具 `interrupted` 状态、Plan/Audit 卡、每轮 Trust Bar（摘要/复制/分叉/回滚/打开 Diff）、流式卡片固定在列表外部避免懒加载离屏、RepaintBoundary 与滚动动画修复、空状态引导；Review 工作台支持本轮/本会话/未提交（worktree）范围、未提交 diff 后端端点、行号、折叠文件、复制文件 Diff、引用到输入框、在编辑器打开、Finder 显示、截断提示、同步分栏宽度；新增文件预览弹窗（图片、CSV/TSV 表格、文本/Markdown、PDF/HTML 外部打开、Add to chat）；Jobs 面板增加 Ctrl+C/Tab/↑/↓/Esc 快捷输入、换行开关、自动滚动与 600ms 刷新；Overview 增加 Trust & Runtime 与计划步骤摘要。
- **多会话、插件与设置/安全（G15、G06、G21、G22、G25）**：会话侧栏支持置顶、未读提示、重命名、搜索/归档/上下文菜单与安全排序；Plugins 页面新增返回工作台、MCP 运行时重载、新建/编辑（名称可改）/启停/删除确认/连接测试、真实每服务器状态与错误、工具数；Skills 支持启停、编辑、删除（仅 `~/.ruyi`）；设置路径迁移到 `~/.ruyi/desktop_settings.json`（默认路径一次性迁移旧 `~/.local/share/ruyi`，自定义测试路径不迁移），设置中新增更新通道选择与数据管理/诊断面板（检查宿主、清理未引用 Blob、复制脱敏诊断）；Provider 认证弹窗新增测试连接按钮；更新校验缺失 `.sha256` 时 fail-closed。
- **宿主后端与 macOS 原生（G22、G07、G20）**：新增纯 Go 标准库 `mcpclient`（stdio JSON-RPC 与 Streamable HTTP、工具命名空间路由、每服务器状态/错误/工具列表、热重载与配置增删改）；Skills CRUD/启停端点与 `/skill-name args` 提示词展开（保留 `displayText`）；会话重命名与自动标题、Provider 连通性测试、`.gitignore` 感知的工作区文件列表、摘要增量缓存、worktree Diff；macOS `Info.plist` 注册 `ruyi://` URL Scheme，`AppDelegate` 支持 URL 打开与 Dock 菜单（New Session / Quick Composer），`MainFlutterWindow` 支持 Carbon 全局热键 `Option+Space`、Dock 弹跳与桥接事件流；`MacosBridge` 新增 `nativeEvents`、`openInEditor`、`openExternalUrl`、`flashDock`、`getSystemDiagnostics`。

### 尚未完全覆盖（后续 Wave 2/3 继续）

- G04 可拖拽/持久化面板宽度与检查器 `+` 自定义标签页尚未实现（当前仍为固定 48/240/330，但已解决 980×640 最小窗口溢出）。
- G13 hunk/文件级自动回滚与持久化行内评审线程尚未实现（当前提供整轮回滚、复制/打开/引用到输入框与预览）。
- G14 未引入 `xterm`/PTY 实时流终端，仍为输出轮询（已缩短至 600ms 并增加终端快捷输入/自动滚动）。
- G16 子代理卡片、Automations/Triage 与 G17 Mermaid 渲染、G25 Developer ID 签名/公证与通道真实过滤、G29 golden/Semantics 快照测试尚未完成。
