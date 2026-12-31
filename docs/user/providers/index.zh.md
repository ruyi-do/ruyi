# 模型与认证

## 使用 Provider Keys 对话框（推荐）

1. 在桌面端打开 **Provider Keys** 对话框。
2. 填入各提供商的 API Key 并保存。
3. 凭证会写入 `~/.ruyi/auth.json`（权限 `0600`，可用环境变量 `RUYI_AUTH_FILE` 覆盖路径）。
4. 保存后桌面端自动调用 `POST /providers/reload` 热加载，无需重启。

## 使用环境变量

也可以在启动桌面端或 `ruyi-host` 前配置环境变量（例如 `DEEPSEEK_API_KEY`、`ANTHROPIC_API_KEY` 等），或直接使用内置 provider 预设。

通过宿主 API `GET /providers` 与 `GET /models` 可以查看非敏感的提供商与模型元数据。

## 在会话内切换模型路由

会话内可通过模式/路由控件切换 `provider/model`，对应宿主接口：

```text
POST /sessions/{id}/mode {"route":"provider/model"}
```

## 推理强度（thinking）

会话内 **推理强度** 下拉对应宿主 `POST /sessions/{id}/mode {"thinking":"…"}`，可选档位：`auto`（按模型默认）、`off`、`on`、`low`、`medium`、`high`、`max`。`off` 关闭思考；`on` 与 `low`/`medium`/`high`/`max` 在 DeepSeek `thinking` 对象上映射为 `{type:"enabled"}`；支持 `reasoning_effort` 的兼容 provider 直接透传档位值。档位会写入 `request/header.config.thinkingMode` 并计入请求哈希，切换档位会产生新的 `request/header`（`reason:"change"`）并按冷启动计账。

## 自定义 provider

`ruyi-host` 启动时读取 `~/.ruyi/ruyi.json`（可用 `RUYI_HOME` 改状态目录）。该文件可在 `providers` 下声明 provider 与模型（默认 OpenAI 兼容；设置 `"protocol": "anthropic"`、`"responses"` 或 `"gemini"` 分别改用 Anthropic Messages API、OpenAI Responses API 或 Google Gemini API），同时承载 `enablePatch`、`enableWebfetch`、`turnTokenBudget`、`turnTimeBudgetMs` 与 `lsp` 等宿主开关（token 与时间预算默认关闭）。桌面端 Provider Keys 对话框只维护内置 provider 的 API Key；自定义 provider 可在桌面设置的自定义 provider 对话框中增删改与测试连接，或直接编辑 `ruyi.json` 后重启宿主。

## 内置模型与多模态图片

内置 provider 包括 `deepseek`、`magpie` 与 `anthropic`。DeepSeek 的三个内置模型（`deepseek-flash`、`deepseek-chat`、`deepseek-v4-pro`）均声明支持图片输入（`vision: true`）：在桌面端 Composer 粘贴或选择图片后，宿主会把附件引用解析为 `image_url` 内容块随请求发送；只有当所选模型未声明视觉能力时才会降级为文本说明。文件类附件仍以 Blob 引用方式保存，可由模型通过 `read` 工具按 `blob://` 句柄分段读取。

## Anthropic 原生协议

内置 `anthropic` provider 直接调用 Anthropic Messages API（`POST {baseUrl}/v1/messages`，流式 SSE），认证使用 `ANTHROPIC_API_KEY`、`~/.ruyi/auth.json` 中的 `anthropic` 条目或配置的 `apiKey`，请求头为 `x-api-key` 与 `anthropic-version: 2023-06-01`。内置模型为 `claude-sonnet-5-6` 与 `claude-opus-5-6`，均声明 `vision`、`toolCall` 与 `reasoning`；支持流式文本、工具调用（`tool_use` / `tool_result`）与 base64 图片输入。内置 provider 使用 `thinkingFormat: "anthropic-budget"`（自定义 Anthropic 网关 provider 需显式设置）：思考档位 `off` 关闭、`low`/`medium`/`high`/`max` 分别映射为 1024/2048/4096/8192 `budget_tokens`（`on` 等同 `high`，`auto` 不下发），并在 `max_tokens` 不超过预算时自动抬高；开启思考时助手历史的 reasoning 块会连同流式返回的 `signature` 原样回放为 `thinking` 块，未签名或关闭思考时不回放。若服务端因 thinking/signature 拒绝历史，宿主归类 `REASONING_REPLAY_REJECTED` 并剥离 reasoning 后重试。部署在网关后的自定义 provider 可在 `ruyi.json` 中设置 `"protocol": "anthropic"` 复用同一协议；未设置该字段时仍走 OpenAI 兼容的 `/chat/completions`。自定义 Anthropic provider 保存且未声明 `models` 时，宿主调用 `GET {baseUrl}/v1/models`（`baseUrl` 已以 `/v1` 结尾时为 `/models`），使用 `x-api-key` 与 `anthropic-version: 2023-06-01`，按 `has_more`/`last_id` 分页并把结果写回 `ruyi.json`；内置 Anthropic 模型仍来自预置的 `models` 定义。

## OpenAI Responses 协议

自定义 provider 在 `ruyi.json` 中设置 `"protocol": "responses"` 后，宿主调用 `POST {baseUrl}/responses`（`Authorization: Bearer <key>`）。`baseUrl` 需包含版本前缀，例如 `https://api.openai.com/v1`；API Key 来自 `env` 指定的环境变量、`~/.ruyi/auth.json` 中与 provider 同名的条目或配置的 `apiKey`。请求以 `input` 项映射系统消息（role `system`）、用户/助手消息、`function_call` 与 `function_call_output` 工具调用及 base64 或 http(s) 图片；流式解析文本、推理摘要、函数调用参数增量与 `response.completed` / `response.incomplete`。保存且未声明 `models` 时，宿主按 OpenAI 兼容协议发现模型：先请求 `{baseUrl}/models`，404 时回退 `{baseUrl}/v1/models`。

```json
{
  "providers": {
    "openai-responses": {
      "name": "OpenAI Responses",
      "baseUrl": "https://api.openai.com/v1",
      "protocol": "responses",
      "env": ["OPENAI_API_KEY"],
      "models": {
        "your-responses-model": {"name": "Your Responses Model", "contextLimit": 400000, "outputLimit": 128000, "vision": true, "toolCall": true, "reasoning": true}
      }
    }
  }
}
```

## Gemini 原生协议

设置 `"protocol": "gemini"` 后，宿主调用 `POST {baseUrl}/v1beta/models/{model}:streamGenerateContent?alt=sse`，认证请求头为 `x-goog-api-key`。`baseUrl` 使用主机根地址（例如 `https://generativelanguage.googleapis.com`），不要在末尾附加 `/v1beta`；API Key 来源与 OpenAI Responses 相同。系统消息映射为 `systemInstruction`，图片以 base64 `inlineData` 发送（http(s) 图片地址降级为文本提示），工具结果以 `functionResponse` 回传；Gemini 没有工具调用 ID，流式函数调用按顺序分配合成 ID（`call_1`、`call_2`…）以关联后续工具结果。结束原因 `SAFETY` / `RECITATION` 等映射为 `CONTENT_FILTER` 错误，`MAX_TOKENS` 映射为 `length`。

```json
{
  "providers": {
    "gemini": {
      "name": "Google Gemini",
      "baseUrl": "https://generativelanguage.googleapis.com",
      "protocol": "gemini",
      "env": ["GEMINI_API_KEY"],
      "models": {
        "your-gemini-model": {"name": "Your Gemini Model", "contextLimit": 1048576, "outputLimit": 65536, "vision": true, "toolCall": true, "reasoning": true}
      }
    }
  }
}
```

使用 `"gemini"` 协议的自定义 provider 在保存且未声明 `models` 时，宿主调用 `GET {baseUrl}/v1beta/models`（`baseUrl` 已含 `/v1beta` 时为 `/models`），以 `x-goog-api-key` 认证并按 `pageToken` 分页，过滤 `supportedGenerationMethods` 含 `generateContent` 的模型后写回 `ruyi.json`。OpenAI 兼容、Responses、Anthropic 与 Gemini 的自定义 provider 均支持保存时自动发现；发现结果若未提供上下文或输出上限，默认使用 128000 与 16384。
