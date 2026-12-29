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

## 当前限制

自定义 `ruyi.json` providers 配置文件目前仅在 `provider.Registry` 代码层支持，`cmd/ruyi-host` 默认不自动读取；日常使用内置 provider + `~/.ruyi/auth.json` 或环境变量即可。
