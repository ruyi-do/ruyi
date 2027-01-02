# 扩展与子代理

> 状态：**hook / skill 扩展运行时已启用**；**tool / agent 扩展仍为配置校验预览**；**子代理清单已接入宿主 `subagent.parallel` 运行时（内核内置顺序 `subagent` 工具仍使用固定模板）**。

Ruyi 会读取并校验 `~/.ruyi/extensions`、`~/.ruyi/subagents` 以及工作区 `.ruyi/extensions`、`.ruyi/subagents` 下的 JSON 清单。已启用的 `kind: "hook"` 扩展作为工具生命周期钩子运行，已启用的 `kind: "skill"` 扩展作为技能进入技能索引并可被 `skill` 工具加载；`kind: "tool"` 与 `kind: "agent"` 扩展仍然只做配置校验，不会执行或注入会话。子代理清单由宿主并行子代理运行时（`subagent.parallel` / `POST /sessions/{id}/subagents/run`）在任务通过 `agent` 引用时加载；内核内置顺序 `subagent` 工具仍使用固定模板，不读取这些清单，见 [智能体工具](./agent-tools.zh.md)。

## 扩展清单

`~/.ruyi/extensions/*.json` 与 `<workspace>/.ruyi/extensions/*.json` 的公共字段：`id`、`name`、`version`、`description`、`kind`、`capabilities`、`enabled`、`limits`（`maxSteps` / `maxJobs` / `maxFrameBytes`），以及按 `kind` 必填的专属字段。

校验规则：`id` 需匹配 `^[a-zA-Z0-9][a-zA-Z0-9._-]{0,63}$`；`name` 必填；`kind` 只能是 `skill` / `tool` / `agent` / `hook`；`capabilities` 只能取 `fs.read`、`fs.write`、`shell.exec`、`lsp.query`、`mcp.call`、`question.ask`（禁止通配）；`limits` 超过硬上限（`maxSteps` 64、`maxJobs` 4、`maxFrameBytes` 16 MiB）会被拒绝。

### Hook 扩展（运行时）

`kind: "hook"` 必填：`event`（`preTool`、`postTool`、`userPromptSubmit`、`stop`、`preLLM` 或 `postLLM`）、`command`（非空 Shell 命令）；仅 `preTool` / `postTool` 可选 `tools`（取值 `write` / `edit` / `patch` / `shell` / `read` / `list_dir` / `glob` / `grep` / `skill` 的子集，省略或空数组表示所有受支持工具），其余事件不接受 `tools`。扩展 hook 与 `hooks.json` 中的钩子使用相同的沙箱、stdin JSON 负载、`RUYI_HOOK_EVENT` / `RUYI_HOOK_TOOL` 环境变量和输出截断规则：`preTool` 非零退出以 `HOOK_BLOCKED` 阻断工具，`postTool` 输出汇入 `hookOutput`，`userPromptSubmit` 可阻断提示词或注入上下文，`stop` 非零退出可触发续跑，`preLLM` 可阻断模型调用，`postLLM` 用于观测，详见 [生命周期钩子（Hooks）](./hooks.zh.md)。

```json
{
  "id": "block-rm",
  "name": "Block rm -rf",
  "version": "1.0.0",
  "kind": "hook",
  "enabled": true,
  "event": "preTool",
  "tools": ["shell"],
  "command": "printf 'blocked by extension hook' >&2; exit 1"
}
```

合并顺序固定：先 `$RUYI_HOME/hooks.json`，再 `$RUYI_HOME/extensions` 中已启用的 hook 扩展（按 `id` 排序），最后 `<workspace>/.ruyi/extensions` 中已启用的 hook 扩展（按 `id` 排序）。无效清单、`enabled: false` 的扩展以及非 `hook` 类型会被跳过；每次工具调用前重新读取清单，安装、启用或删除后无需重启宿主。`GET /extensions` 的每项清单带 `editable` 标记：用户级 `~/.ruyi/extensions` 条目为 `true`，可在桌面 **设置 → Hooks** 中直接启停；工作区等只读来源为 `false`。

### Skill 扩展（运行时）

`kind: "skill"` 必填 `skillPath`：指向包含 `SKILL.md` 的技能目录，可写相对清单所在目录的路径或绝对路径。安全规则：相对路径不得逃出清单所在目录；绝对路径经符号链接解析后同样必须位于清单所在目录内；禁止 `.git`、`.ssh`、`.aws`、`.gnupg`、`.kube` 路径段；目录不存在或不含 `SKILL.md` 时该扩展被跳过。

```json
{
  "id": "release-notes",
  "name": "Release Notes Skill",
  "version": "1.0.0",
  "kind": "skill",
  "enabled": true,
  "skillPath": "release-notes-skill"
}
```

技能目录与清单同目录布局示例：`~/.ruyi/extensions/release-notes.json` + `~/.ruyi/extensions/release-notes-skill/SKILL.md`。已启用的 skill 扩展会进入系统上下文技能索引、`GET /skills` 列表，并可通过 `skill` 工具按技能名加载，来源标签为 `extension:<id>`。技能根顺序为：工作区既有技能目录、用户既有技能目录、工作区 `.ruyi/extensions` 中的 skill 扩展（按 `id` 排序）、`$RUYI_HOME/extensions` 中的 skill 扩展（按 `id` 排序）；同名技能以先出现的根为准。

### Tool / Agent 扩展（仅配置校验）

`kind: "tool"` 与 `kind: "agent"` 仍为保留类型，只校验公共字段，不要求专属字段，也不会执行或注入会话。

## 子代理清单（宿主并行运行时）

宿主并行子代理在每次 `subagent.parallel` 或 `POST /sessions/{id}/subagents/run` 调用时读取 `$RUYI_HOME/subagents/*.json` 与 `<workspace>/.ruyi/subagents/*.json`，同 ID 以先读取的用户目录条目为准。可用字段：`id`、`name`、`description`、`model`、`maxSteps`、`readonly`、`systemPrompt`、`allowedTools`。

校验规则：`systemPrompt` 必填；`maxSteps` 取值 0..64；`allowedTools` 只能是 `read`、`write`、`edit`、`patch`、`shell`、`lsp`、`question`；`readonly: true` 时只允许 `read`、`lsp`、`question`。

任务通过 `tasks[].agent` 引用清单 ID。命中后，`systemPrompt` 覆盖默认系统提示词；`allowedTools` 同时过滤模型可见的工具 schema 并在执行时二次拒绝未允许工具（`CAPABILITY_DENIED`），其中 `read` 同时允许 `list_dir`；`model` 非空时覆盖批次默认模型；`maxSteps` 作为上限，任务 `maxSteps` 可进一步收紧，最终仍受运行时 16 步硬上限约束；`readonly: true` 时指定 `mode: "write"` 会直接返回 `CAPABILITY_DENIED`，未指定则按 `read` 运行。宿主并行运行时当前实际提供 `read`、`list_dir`、`write`、`edit` 四种工具，清单中的 `shell`、`lsp`、`question` 不会暴露给该运行时。未知 ID 返回 `AGENT_NOT_FOUND` 且不调用模型；结果与 `subagent/completed` 审计事件带 `agent` 字段。内核内置顺序 `subagent` 工具仍使用固定模板，不读取这些清单。

## 接口

- `GET /extensions`：每次请求重新读取并通过校验的扩展清单。响应带 `runtimeEnabled: true`、`runtimeStatus: "hook-skill-runtime"`、`runtimeNotice: "扩展运行时已启用：已启用的 hook 扩展在工具调用前后执行，skill 扩展进入技能索引；tool / agent 扩展仍为配置校验预览"`。
- `PUT /extensions/{id}`：安装或替换用户级扩展清单，请求体为扩展清单 JSON。路径 `id` 必须匹配扩展 ID 规则；请求体省略 `id` 时自动补为路径值，提供且不一致时返回 `400 ID_MISMATCH`；校验失败返回 `400 INVALID_EXTENSION_SPEC`（超出硬上限为 `400 HARD_LIMIT_OVERRIDE`）。写入 `$RUYI_HOME/extensions/<id>.json`（文件权限 `0600`，目录权限 `0700`，临时文件 + rename 原子替换）。
- `POST /extensions/{id}/enabled`：请求体 `{"enabled": true|false}`，更新该用户级扩展的 `enabled` 字段并校验后原子写回；扩展不存在返回 `404 NOT_FOUND`。
- `DELETE /extensions/{id}`：删除 `$RUYI_HOME/extensions/<id>.json`；不存在返回 `404 NOT_FOUND`。
- `GET /subagents`：返回通过校验的子代理清单 `subagents`，每项附加 `editable` 布尔值（对应清单解析到 `$RUYI_HOME/subagents` 内直属有效 `.json` 文件时为 `true`，仅来自工作区或其他来源时为 `false`；同 ID 用户目录优先），响应同时带 `runtimeEnabled: true`、`runtimeStatus: "parallel-runtime"`、`runtimeNotice: "子代理清单已接入 subagent.parallel 运行时；内核内置 subagent 工具仍使用固定模板"`。
- `PUT /subagents/{id}`：新建或覆盖用户级子代理清单，仅写入 `$RUYI_HOME/subagents/<id>.json`（文件权限 `0600`，目录权限 `0700`，临时文件 + rename 原子写入，请求体上限 256 KiB）。路径 `id` 非法返回 `400 INVALID_SUBAGENT_ID`；请求体 `id` 为空时补为路径值，不一致返回 `400 ID_MISMATCH`；未通过 `ValidateSubagent` 返回 `400 INVALID_SUBAGENT_SPEC`（`maxSteps` 超出 0..64 为 `400 HARD_LIMIT_OVERRIDE`）。成功返回 `{ok: true, subagent: {..., "editable": true}}`，下一次并行子代理调用即读取到新清单，无需重启宿主。
- `DELETE /subagents/{id}`：仅删除 `$RUYI_HOME/subagents` 目录直属的对应 `.json` 清单（校验路径 `id`，拒绝跟随指向目录外的符号链接，绝不删除工作区 `.ruyi/subagents` 文件）；用户目录下不存在该清单时返回 `404 NOT_FOUND`，成功返回 `{ok: true}`。
- `GET /sessions/{id}/subagents`：从会话事件日志（`subagent/started`、`subagent/step`、`subagent/completed`）只读投影本会话的子代理运行状态列表（桌面端右侧边栏 **终端 → 子代理 / Agents** 分段消费）。

安装示例：

```bash
curl -X PUT http://127.0.0.1:<port>/extensions/block-rm \
  -H "Authorization: Bearer $RUYI_TOKEN" \
  -H 'Content-Type: application/json' \
  -d '{"name":"Block rm -rf","version":"1.0.0","kind":"hook","enabled":true,"event":"preTool","tools":["shell"],"command":"echo blocked >&2; exit 1"}'
```

## 桌面端

**设置 → 扩展** 可管理用户级扩展清单：查看运行时状态与提示，按 `all` / `hooks` / `skills` / `tools` / `agents` 类型筛选，对当前筛选下可编辑条目执行「全部启用 / 全部禁用」（只读来源会跳过），新增/编辑/删除 `hook` / `skill` / `tool` / `agent` 清单，切换启停，并编辑 `kind` 专属字段、能力列表与 limits。工作区 `.ruyi/extensions` 与内置清单同页只读展示，避免误删工作区文件；同页子代理区块列出 `GET /subagents` 返回的清单（名称、ID、模型、步数上限、读写模式、工具与系统提示词摘要）及运行时提示，并支持通过「新建子代理」按钮或用户级条目的编辑/删除按钮调用 `PUT/DELETE /subagents/{id}` 维护 `~/.ruyi/subagents` 下的用户清单（表单校验 ID、名称、非空系统提示词、0–64 `maxSteps` 与 `readonly` 工具约束，保存/删除前删除需二次确认，后端错误直接展示在对话框内）；`editable: false` 的工作区清单保持只读并显示「工作区清单只读」标记。插件页顶部提示为「扩展：hook / skill 运行时已启用，tool / agent 仅配置校验预览；子代理清单已接入 subagent.parallel 运行时；内核内置 subagent 工具仍使用固定模板」，与 `GET /extensions`、`GET /subagents` 的运行时状态一致。
