# 设置与运维

本页对应桌面端与 `ruyi-host` 提供的各项设置、观测与导出入口。

## Provider Keys

管理各模型提供商的 API Key，保存在 `~/.ruyi/auth.json`（权限 `0600`，支持 `RUYI_AUTH_FILE` 覆盖），保存后自动热加载。详情见[模型与认证](../providers/index.zh.md)。

## 宿主连接

- **托管模式（默认）**：桌面端自动启动 `ruyi-host` 与 `ruyi_kernel` 子进程，并生成随机 loopback Bearer token。
- **附着模式**：在连接对话框填入外部宿主地址（例如 `http://127.0.0.1:8787`）与可选的 Bearer token。

## Policy 面板

查看和删除通过 **Allow always** 保存的 `savedRule` 权限规则。硬边界规则不可放宽或删除，详情见[审批、模式与沙箱](../features/approvals-sandbox.zh.md)。

## Metrics 面板

查看当前会话或全局的 turns、steps、tokens、缓存命中率、系列冷启动归因与费用估算（对应 `GET /metrics` 与 `GET /sessions/{id}/metrics`）。

## 数据诊断

**设置 → 通用 → 数据管理** 的「检查」会读取宿主 `/health`、`/blobs`、`/sessions/summary` 与 `/providers/health`：显示宿主版本、内核可用性、会话与 Blob 数量、平台能力矩阵（sandbox / pty / browser / computer-use），以及模型路由健康摘要（模型熔断状态、成功/失败计数、最近错误码、重试次数、熔断阈值/冷却与 fallback 数量）。「复制诊断信息」会把上述摘要写入剪贴板（不含密钥）。

## Hooks

**设置 → Hooks** 管理用户级 `~/.ruyi/hooks.json`：添加/编辑/删除 `preTool`/`postTool`/`userPromptSubmit`/`stop`/`preLLM`/`postLLM` 钩子；仅工具类事件可选择工具（留空表示全部工具），全部事件都支持 `priority` 与 Shell 命令；保存后宿主下次生命周期事件即生效。页面顶部展示当前宿主进程的 hook 运行统计（总执行、成功、非零退出、错误、最近失败事件与摘要及按事件拆分），重启后清零；页面下方同时展示 `kind: "hook"` 扩展清单，用户级条目可直接启停，工作区条目只读。对应 HTTP API 为 `GET /hooks`（含 `runtime` 统计）、`PUT /hooks` 与 `GET /extensions`（返回 `editable` 标记），行为与限制见[生命周期钩子](../features/hooks.zh.md)。

## Extensions

**设置 → 扩展** 管理用户级 `~/.ruyi/extensions/*.json`：支持按类型筛选（全部 / hooks / skills / tools / agents）、对当前筛选下的可编辑条目批量全部启用或全部禁用，以及新增、编辑、启停与删除 `hook` / `skill` / `tool` / `agent` 清单，并校验 ID、能力列表与 limits。`hook` 与 `skill` 保存后立即进入运行时；`tool` / `agent` 仍为配置校验预览。工作区 `.ruyi/extensions` 条目在该区域只读展示；同页下方的子代理清单支持对用户级 `~/.ruyi/subagents/*.json` 新建、编辑与删除（对应 `GET /subagents`、`PUT /subagents/{id}`、`DELETE /subagents/{id}`，`editable` 标记区分可写项），工作区 `.ruyi/subagents` 条目只读展示。扩展 HTTP API 为 `GET /extensions`、`PUT /extensions/{id}`、`POST /extensions/{id}/enabled` 与 `DELETE /extensions/{id}`；子代理运行时由 `subagent.parallel` 与 `POST /sessions/{id}/subagents/run` 消费清单，行为见[扩展与子代理](../features/extensions-subagents.zh.md)。

## Schedules

**设置 → 定时任务** 管理用户级 `~/.ruyi/schedules.json`：支持创建、编辑、启停、立即运行与删除 cron 任务，展示下次运行时间、上次运行时间、工作区与最近错误。任务由运行中的宿主进程触发；桌面端断开不会停止调度。对应 HTTP API 为 `GET/POST /schedules`、`PUT/PATCH/DELETE /schedules/{id}` 与 `POST /schedules/{id}/run-now`，行为见[定时任务](../features/scheduled-tasks.zh.md)。

## 数据导出与 API

- 导出会话日志、快照或 OTLP JSON spans：`GET /sessions/{id}/export?format=jsonl|json|otlp`
- 查看完整无头 HTTP + SSE 路由定义：`GET /openapi.json`
- 隐私与本地存储路径说明：[隐私与数据流](../../privacy.zh.md)
- hook / skill 扩展清单运行时已启用；tool / agent 扩展清单仍只有配置校验预览；子代理清单已接入宿主 `subagent.parallel` 运行时（内核内置 `subagent` 工具仍使用固定模板），见[扩展与子代理](../features/extensions-subagents.zh.md)。
