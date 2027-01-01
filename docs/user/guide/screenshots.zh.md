# 功能截图画廊

本页收录 Ruyi `v0.10.0` 桌面工作台（Flutter macOS）的功能截图，便于在阅读文档前快速了解界面分区与主要交互。截图来自 `clients/desktop/` 的 Debug 构建，使用隔离的临时 `RUYI_HOME` 与演示会话，不包含真实用户数据。

> 部分截图右上角保留了演示会话回放时出现的「流超时」提示：离线演示环境没有真实模型流，该提示属于演示数据的副产物，不影响所展示的功能界面。

## 工作台与时间线

![图 1 · 主工作台：侧栏会话筛选、流式时间线、工具调用分组与 Composer](../../assets/screenshots/01-workbench-timeline.png)

## 输入与上下文

![图 2 · Composer 斜杠命令：plan / build / compact / dry-run / replay / new](../../assets/screenshots/02-composer-slash-commands.png)

![图 3 · Composer `@` 文件引用补全](../../assets/screenshots/03-composer-file-mentions.png)

![图 4 · 模型选择器：Magpie 网关模型、上下文长度与推理能力标记](../../assets/screenshots/04-model-picker.png)

![图 5 · 上下文窗口面板：用量、缓存命中、输入输出与一键压缩](../../assets/screenshots/05-context-window.png)

## 命令中心与搜索

![图 6 · 命令中心（⌘K）：新建会话、切换面板与常用操作](../../assets/screenshots/06-command-palette.png)

![图 7 · 命令中心聚合搜索：会话、文件与消息命中分组](../../assets/screenshots/07-command-palette-search.png)

## 工具执行与检查器

![图 8 · 工具调用详情：已允许的 shell 调用、参数与输出](../../assets/screenshots/08-tool-call-detail.png)

![图 9 · 检查器主页：审查、文件、终端、浏览器入口与上下文用量](../../assets/screenshots/09-inspector-overview.png)

![图 10 · 审查面板：本轮 / 本会话 / 未提交范围、提交更改与快照历史](../../assets/screenshots/10-review-and-snapshots.png)

![图 11 · 文件面板：文件树检索与 Markdown 预览](../../assets/screenshots/11-file-preview.png)

![图 12 · 终端面板：zsh 会话、任务与子代理标签](../../assets/screenshots/12-terminal-and-jobs.png)

## 设置

![图 13 · 设置 · 通用：主题、语言、更新通道与数据管理](../../assets/screenshots/13-settings-general.png)

![图 14 · 设置 · 外观：实时预览、对比度、减少动态效果与强调色](../../assets/screenshots/14-settings-appearance.png)

![图 15 · 设置 · 模型接入：DeepSeek、Magpie 网关与 Anthropic 状态](../../assets/screenshots/15-settings-providers.png)

![图 16 · 设置 · Hooks：工具调用前后钩子与扩展 hooks](../../assets/screenshots/16-settings-hooks.png)

## 相关文档

- [快速开始](./quick-start.zh.md)
- [工作区与会话](../features/workspace-sessions.zh.md)
- [审批、模式与沙箱](../features/approvals-sandbox.zh.md)
- [设置与运维](../settings/index.zh.md)
