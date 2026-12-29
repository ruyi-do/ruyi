# 快速开始

本指南假定你已经按[安装与运行](./installation.zh.md)打开了 `Ruyi.app` 桌面端。桌面端默认会托管启动 `ruyi-host` 与 `ruyi_kernel` 子进程，并随机生成 loopback Bearer token。

## 1. 配置模型密钥

1. 打开桌面端的 **Provider Keys** 对话框。
2. 填入你要使用的模型提供商 API Key（例如 DeepSeek、OpenAI 等）。
3. 保存后，密钥会写入 `~/.ruyi/auth.json`（权限 `0600`），桌面端自动调用 `POST /providers/reload` 热加载，无需重启。

更多认证方式（环境变量、覆盖路径、会话内路由切换）见[模型与认证](../providers/index.zh.md)。

## 2. 选择工作区并创建会话

1. 在工作区入口选择一个本地项目目录。
2. 创建一个会话：日常编码选择 `real` 模式；仅验证流程或回放事件时可选择 `dry-run` 或 `replay`。
3. 如需指定模型，通过模式/路由控件选择 `provider/model`。

## 3. 发送第一个任务

在输入框发送一条简单指令，例如：

> 总结当前仓库的目录结构和主要入口文件。

你可以在时间线中实时看到流式文本、折叠的 Reasoning 过程、工具调用卡片及返回结果。

## 4. 审批与查看改动

- 若工具操作需要授权，界面和 Dock 会提示待处理审批，你可以选择 **Allow once**、**Allow always**（会展示 `savedRule` 预览）或 **Reject**。
- 修改文件后，打开 Diff 面板查看 Shadow-Git 快照差异；如需回滚，执行 **Stage** → **Commit Revert**。

## 5. 继续探索

- [工作区与会话](../features/workspace-sessions.zh.md)
- [审批、模式与沙箱](../features/approvals-sandbox.zh.md)
- [Diff 与 Revert](../features/diff-revert.zh.md)
- [后台任务 Jobs & PTY](../features/jobs-pty.zh.md)
- [常见排障](./troubleshooting.zh.md)
