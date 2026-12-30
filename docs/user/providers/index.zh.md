# 模型与认证

## 使用 Provider Keys 对话框（推荐）

1. 在桌面端打开 **Provider Keys** 对话框。
2. 填入各提供商的 API Key 并保存。
3. 凭证会写入 `~/.ruyi/auth.json`（权限 `0600`，可用环境变量 `RUYI_AUTH_FILE` 覆盖路径）。
4. 保存后桌面端自动调用 `POST /providers/reload` 热加载，无需重启。

## 使用环境变量

也可以在启动桌面端或 `ruyi-host` 前配置环境变量（例如 `DEEPSEEK_API_KEY`、`OPENAI_API_KEY` 等），或直接使用内置 provider 预设。

通过宿主 API `GET /providers` 与 `GET /models` 可以查看非敏感的提供商与模型元数据。

## 在会话内切换模型路由

会话内可通过模式/路由控件切换 `provider/model`，对应宿主接口：

```text
POST /sessions/{id}/mode {"route":"provider/model"}
```

## 推理强度（thinking）

会话内 **推理强度** 下拉对应宿主 `POST /sessions/{id}/mode {"thinking":"…"}`，可选档位：`auto`（按模型默认）、`off`、`on`、`low`、`medium`、`high`、`max`。`off` 关闭思考；`on` 与 `low`/`medium`/`high`/`max` 在 DeepSeek `thinking` 对象上映射为 `{type:"enabled"}`；支持 `reasoning_effort` 的兼容 provider 直接透传档位值。档位会写入 `request/header.config.thinkingMode` 并计入请求哈希，切换档位会产生新的 `request/header`（`reason:"change"`）并按冷启动计账。

## 自定义 provider

`ruyi-host` 启动时读取 `~/.ruyi/ruyi.json`（可用 `RUYI_HOME` 改状态目录）。该文件可在 `providers` 下声明 OpenAI 兼容的 provider 与模型，同时承载 `enablePatch`、`enableWebfetch` 与 `lsp` 等宿主开关。桌面端 Provider Keys 对话框只维护内置 provider 的 API Key；自定义 provider 需编辑 `ruyi.json` 后重启宿主。

## 内置模型与多模态图片

内置 provider 保持 `deepseek` 与 `magpie` 两个。DeepSeek 的三个内置模型（`deepseek-flash`、`deepseek-chat`、`deepseek-v4-pro`）均声明支持图片输入（`vision: true`）：在桌面端 Composer 粘贴或选择图片后，宿主会把附件引用解析为 `image_url` 内容块随请求发送；只有当所选模型未声明视觉能力时才会降级为文本说明。文件类附件仍以 Blob 引用方式保存，可由模型通过 `read` 工具按 `blob://` 句柄分段读取。
