# OTLP Trace 导出（OTel Export）

`ruyi-host` 支持把已完成回合的 trace 持续推送到 OTLP/HTTP JSON 接收端。该能力默认关闭，只在 `ruyi.json` 配置了 `otelEndpoint` 时启动后台导出循环；推送内容与手动导出 `GET /sessions/{id}/export?format=otel`（别名 `otlp`）一致，适合接入 OpenTelemetry Collector、Jaeger、Tempo 或其他兼容 OTLP/HTTP JSON 的可观测性后端。

## 配置

在 `$RUYI_HOME/ruyi.json`（未设置 `RUYI_HOME` 时默认 `~/.ruyi/ruyi.json`）顶层添加可选字段：

```json
{
  "otelEndpoint": "http://127.0.0.1:4318/v1/traces",
  "otelIntervalSeconds": 30,
  "otelHeaders": {
    "Authorization": "Bearer <collector-token>"
  }
}
```

- `otelEndpoint`：OTLP/HTTP JSON 接收端点，必须是 `http://` 或 `https://` URL。缺省或为空时关闭导出，不启动后台循环也不发送任何请求；非 http(s) 地址会被宿主忽略并在 stderr 记录一条提示。
- `otelIntervalSeconds`：正整数，后台轮询间隔秒数；缺省、非正数或无法解析时使用默认值 30。
- `otelHeaders`：可选，字符串到字符串的映射，随每次 POST 请求发送，例如 `Authorization` 或租户标识。`Content-Type` 固定为 `application/json`，无需在映射中重复配置。
- 宿主在启动时读取配置；修改 `ruyi.json` 后需重启 `ruyi-host` 生效。

## 导出语义

- 每个间隔宿主列出全部会话（包括已归档会话），按上次成功导出的序号增量读取事件；只有出现新的 `turn/end` 事件时才导出该会话，未结束的回合不会提前推送。
- 每次导出基于该会话当前完整事件日志重建 OTLP trace（每个 turn 一个 span，step 为 turn 的子 span），因此后续回合的推送会包含此前已导出的历史回合，保证 trace 上下文完整。
- Trace/Span ID 由会话 ID 以及 turn/step 起始事件序号确定性生成，重复推送同一会话会复用相同 ID；支持按 ID 覆盖或去重的后端可幂等处理，不做去重的后端可能看到重复 span。
- 只有收到 2xx 响应才算成功，并推进内存中的已导出序号；网络错误、10 秒请求超时或非 2xx 响应不会推进序号，下一轮会自动重试同一份完整 trace。失败只向 stderr 输出错误日志，不会阻塞宿主启动、会话执行或其他会话导出。
- 已成功导出的序号持久化在 `$RUYI_HOME/otel_export_watermarks.json`（文件权限 `0600`），宿主重启后自动加载该文件，未产生新 `turn/end` 的已导出会话不会重推；只有收到新的 `turn/end` 才重新推送完整 trace（Trace/Span ID 保持不变，支持按 ID 去重的后端幂等处理）。仅在导出从未成功或水位文件不可读时按首次导出处理。
- 外发前与手动导出共用同一脱敏逻辑：当前宿主客户端 token 和常见密钥格式（Bearer、`sk-`、GitHub、AWS、Google、Slack 令牌与私钥块等）会在载荷中替换为 `[REDACTED]`；SQLite 原始事件日志不会被修改。
- 导出循环使用宿主信号上下文，在收到 SIGINT/SIGTERM 时随宿主一起干净退出。

## 示例：本地 Collector

下面是最小 OpenTelemetry Collector 配置，开启 OTLP/HTTP 接收端（JSON 与 protobuf 共用 `/v1/traces` 路径）并用 debug exporter 打印收到的 span：

```yaml
receivers:
  otlp:
    protocols:
      http:
        endpoint: 127.0.0.1:4318
exporters:
  debug:
    verbosity: detailed
service:
  pipelines:
    traces:
      receivers: [otlp]
      exporters: [debug]
```

启动 Collector 后，把上面的 `ruyi.json` 示例写入用户配置目录并重启 `ruyi-host`。完成一个回合后，Collector 应收到包含 `service.name=ruyi-host` 资源属性的 span。

也可以手动查看某个会话将推送的 OTLP JSON 便于对照排障：

```bash
# 未启用客户端 token 时
curl -s "http://127.0.0.1:8788/sessions/<session-id>/export?format=otel"

# 启用客户端 token 时
curl -s -H "Authorization: Bearer $RUYI_CLIENT_TOKEN" \
  "http://127.0.0.1:8788/sessions/<session-id>/export?format=otel"
```

## 排障

- 始终没有请求：确认 `otelEndpoint` 非空、协议为 http(s) 且已重启宿主；查看宿主 stderr 是否有 `otel export disabled: invalid endpoint`。
- 有事件但收不到 span：确认会话中存在 `turn/end` 事件、Collector 返回 2xx；stderr 中的 `otel export session ... failed` 会给出网络错误或 HTTP 状态码。
- 后端出现重复 span：每次回合结束都会重发完整 trace，请确认后端按 trace/span ID 覆盖去重。
- 宿主重启后收到旧回合：内存序号已重置，这是预期行为；确定性 ID 使支持去重的后端不会产生重复 span。
