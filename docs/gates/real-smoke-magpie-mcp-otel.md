# Magpie 模型、MCP 与 OTel Collector 真实冒烟记录

> 日期：2027-01-02。版本：`0.12.0`（[VERSION](../../VERSION)，宿主 `HostVersion` 同步）。性质：真实外部进程/网关/容器端到端冒烟，非 mock 或 httptest。所有运行使用隔离临时 `RUYI_HOME` 与临时工作区，未读写用户真实 `~/.ruyi` 会话库或密钥文件，也未修改真实用户配置。

## 1. 环境与被测对象

| 组件 | 实测形态 |
| :--- | :--- |
| 客户端/宿主/内核 | 仓库当前源码重新构建的 `ruyi-host`（`CGO_ENABLED=0`）与 Blood `ruyi_kernel`，通过 HTTP API + 真实 SSE/`ruyi_kernel serve` 进程驱动，与桌面客户端调用路径一致 |
| Magpie 网关 | 本机运行中的 Magpie（`/Applications/magpie.app` 网关进程）监听 `127.0.0.1:3425`，`GET /v1/models` 返回 13 个模型，`AuthOptional` 免 key 可用；三个模型引用中测试 `magpie/workbuddy/deepseek-v4.1-flash`（chat/tool）与 `opencode-go/deepseek-v4.1-flash`（原生 `/v1/messages`、`/v1/responses`） |
| 真实 MCP 服务器 | 官方 `@modelcontextprotocol/server-everything@2.5.1`（安装于 `/tmp` 临时目录，不进入仓库依赖），分别以 stdio 与 `streamableHttp` 模式启动真实子进程 |
| 真实 OTel Collector | Docker 29.10.2 上运行官方 `otel/opentelemetry-collector-contrib:latest`（digest `sha256:f563e1c93442c64c14b6922c9ec92ef611b74af509987e17014e685d64f2b8d0`），配置 OTLP HTTP receiver（`:4318`）+ `batch` + `debug` 与 `file`（JSON）双 exporter，挂载宿主目录读取落盘结果 |

## 2. 总结果

**Magpie 模型冒烟、真实 MCP 端到端冒烟、真实 OpenTelemetry Collector 冒烟全部通过。** 冒烟过程中额外发现并修复一个真实二进制缺陷：`cmd/ruyi-host/main.go` 未向 `httpapi.Options` 传递 `OTelWatermarkPath`，导致单测手工传路径时水位可持久化、而真实打包二进制重启后水位丢失重推。现已在 [main.go](../../host-go/cmd/ruyi-host/main.go) 接入 `defaultOTelWatermarkPath()`（`$RUYI_HOME/otel_export_watermarks.json`）并附单元测试。

## 3. Magpie 模型冒烟结果

| 场景 | 实测结果 | 关键证据 |
| :--- | :--- | :--- |
| 模型自动发现 | 通过 | `ruyi-host` 启动后 `GET /models` 出现 `providerId=magpie`、`modelId=workbuddy/deepseek-v4.1-flash` |
| OpenAI chat completions 流式对话（内置 `magpie` provider） | 通过 | 回合 `turn/end reason=completed`，助手精确回复 `MAGPIE_CHAT_OK`，无重试失败 |
| 工具调用闭环（`read`） | 通过 | 模型调用 `read` 读取工作区 `smoke_marker.txt`，`tool/result` 非错误，最终回复准确包含文件内测试标记 `RUYI_SMOKE_MAGPIE_7421`，回合 `completed` |
| Usage 与前缀缓存统计 | 通过 | `GET /sessions/{id}/metrics` 返回 `tokens.input=47609`、`output=493`、`total=48102`，`cache.cacheReported=true`、`cacheReadTokens=37376`、`hitRate=0.785`（约 78.5% 命中） |
| 原生 Anthropic `/v1/messages`（`protocol=anthropic`） | 通过 | 经 `PUT /providers/magpieanthropic` 指向 Magpie 根地址，真实流式回合 `completed`，回复 `MAGPIE_MSG_OK — confirmed, no tools were called.` |
| 原生 OpenAI `/v1/responses`（`protocol=responses`） | 通过 | 经 `PUT /providers/magpiersp` 指向 Magpie `/v1`，真实流式回合 `completed`，回复包含 `MAGPIE_RESP_OK` |
| 429 限流错误映射与有界重试 | 通过（负向场景） | 选用 `opencode-go/deepseek-v4.1-flash-free` 时 Magpie 上游返回真实 `HTTP 429 insufficient_quota`（免费模型 API 额度限制）；内核将其归类为 `RATE_LIMITED` 写入 `assistant/attempt`，每回合 3 次尝试后终止并以 `turn/end reason=error` 收尾（实测两回合 6 次失败、2 次干净 `turn/end=error`，无死循环或挂死） |
| 连通性失败映射（`/providers/test`） | 通过 | 探测不可达地址 `127.0.0.1:9` 返回 HTTP 200 且 `ok:false`，带明确错误 `dial tcp 127.0.0.1:9: connect: connection refused`，宿主无异常 |

## 4. MCP 真实服务器冒烟结果

### 4.1 宿主 REST 与真实模型桥（真 `ruyi-host` 二进制）

- `POST /mcp/reload` + `GET /mcp/servers`：`everything_stdio` 与 `everything_http` 两个真实服务器均 `status=connected`、无 `error`，`toolCount=20`（16 个原始工具 + 按 capabilities 暴露的 4 个合成工具）。
- `POST /mcp/servers/{name}/test`：两个服务器分别返回 HTTP 200、`ok=true`、16 个原始工具。
- **真实 Magpie 模型调用真实 MCP 工具**：模型收到指令后主动发起工具调用 `everything_stdio__echo`（参数 message=`MAGPIE_MCP_BRIDGE_OK`）→ 内核经 `permission.ask` 挂起审批 → 测试客户端调用桌面同款 `POST /sessions/{id}/approvals/{aid}/respond`（`decision=allow`）放行 → 真实 MCP 子进程执行 echo → 工具结果非错误且包含标记 → 模型回合以 `completed` 结束并回复 `BRIDGE_DONE`。

### 4.2 确定性内核 `mcp.call` 矩阵（脚本化 LLM + 真 Blood 内核 + 真 MCP 服务器）

仓库新增两个默认跳过、通过环境变量开启的外部 MCP 冒烟测试：[mcp_external_smoke_test.go](../../host-go/ehabi/mcp_external_smoke_test.go) 与 [mcp_external_smoke_modes_test.go](../../host-go/ehabi/mcp_external_smoke_modes_test.go)。两者使用脚本化 LLM 让真实 `ruyi_kernel` 按指定参数调用工具（避免依赖模型自由选参），全部走真实的 `kernel → permission.ask / capability token → EHABI mcp.call → host verifier → mcpclient.Manager → 真实 MCP 子进程` 链路：

| 子项 | 结果 |
| :--- | :--- |
| stdio 传输工具 `echo` 调用 | 通过，`tool/result` 包含 `MCP_REAL_STDIO_OK`，期间真实产生并经宿主处理了 7 次 `permission.ask` 审批放行 |
| 合成工具 `list_resources` → `read_resource` | 通过；先从真实 `list_resources` 结果中动态提取到真实资源 URI `demo://resource/static/document/architecture.md`，再以其为参数调用 `read_resource` 成功 |
| 合成工具 `list_prompts` → `get_prompt` | 通过；`list_prompts` 成功，`get_prompt` 调用官方内置 `simple-prompt` 成功 |
| Streamable HTTP 传输工具调用 | 通过；通过真实 Streamable HTTP 端点调用 `httpSrv__echo` 返回 `MCP_REAL_HTTP_OK` |
| 远端 `isError` 传播 | 通过；对 `echo` 传非法参数 `{}`，真实服务器返回 `isError: true` 输入校验错误，内核映射为 `MCP_TOOL_ERROR` 且 `tool/result` `isError=true` |
| 审批拒绝 | 通过；用户在审批中拒绝 MCP 工具时返回 `PERMISSION_DENIED`，不执行远端 MCP 调用 |
| `plan` 只读预设拦截 MCP | 通过；即使审批放行，内核为 MCP 铸造的 `NetFetch` 写令牌在 `plan` 预设下被宿主 capability 校验器拒绝并返回 `CAPABILITY_DENIED`（真实验证 `plan` 模式禁止 MCP 副作用的安全边界） |

尚未由本轮外部冒烟覆盖的 MCP 边角：二进制 blob 资源载荷在真实服务器上的 2048 字节预览表现（仍由 `synthetic_test.go` 单测覆盖）与 MCP 审批卡的桌面视觉 golden 回归。

## 5. OTel 真实 Collector 冒烟结果

| 场景 | 结果与证据 |
| :--- | :--- |
| 真实 Collector 接收 OTLP/HTTP JSON | 通过；宿主导出的 JSON（`Content-Type: application/json`，直接 POST 至配置的 `/v1/traces` 完整地址）被官方 Collector `otlp` receiver 接受，宿主 stderr 中 `otel export` 失败日志为 **0 条**（证明载荷通过了真实 Collector 的格式校验，而非只收 HTTP 请求不校验内容） |
| 会话 trace/span 完整性 | 通过；`file` exporter 落盘的 `traces.json` 中包含全部 3 个被测会话的资源块，`service.name=ruyi-host`，span 名称含 `turn.1`…`turn.3` 与对应 `turn.N.step.M`（含工具调用的第 2、3 回合有多个 step span），所有 span 的 `traceId` 与 `spanId` 非空且确定性一致 |
| 水位文件持久化（修复后） | 通过；导出后 `$RUYI_HOME/otel_export_watermarks.json` 存在，权限 `0600`，内容包含会话 A 的已导出序号 |
| 宿主重启不重复导出 | 通过；优雅停止 `ruyi-host`（SIGTERM/stdin EOF）后使用**同一 `RUYI_HOME`、同一 `sessions.db`** 重启，在超过 4 个导出周期（4.5s，间隔配置 1s）内观测会话 A 的导出次数保持为 3 次不变（重启前即 3 次，重启后空等仍为 3 次） |
| 重启后新回合推进水位增量导出 | 通过；重启后再发 1 个 Magpie 回合并 `completed` 后，会话 A 导出次数从 3 增至 4，Collector 落盘的新批次包含完整历史 trace 及新 span `turn.4`（`postRestartTurnOk=true`） |

说明：`cmd/ruyi-host` 的 `OTelWatermarkPath` 修复前，水位仅留在内存（单元测试手工传 `Options.OTelWatermarkPath` 掩盖了真实二进制漏传）。修复后同步更新了用户文档 [otel-export.zh.md](../user/features/otel-export.zh.md) 的水位语义。OTLP 导出本身仍为 HTTP JSON（非 gRPC OTLP），Jaeger/Tempo 专用 UI 未另行启动，真实 Collector 已代表 OTLP/HTTP 协议端验证通过。

## 6. 原始产物与复现方式

- 本轮保留的原始文件（系统临时目录，可能被系统清理）：`/tmp/ruyi-smoke-v2-82383/summary.json`（结构化结果）、`/tmp/ruyi-smoke-v2-82383/otel_out/traces.json`（Collector `file` exporter 原始输出）、`/tmp/ruyi-smoke-v2-82383/collector.log`（`debug` exporter 与 Collector 启动日志）。
- MCP 外部冒烟测试已作为可复跑测试保留在仓库（默认 `t.Skip`，不影响常规测试与 CI）：

```sh
# 先在临时目录安装官方 server-everything（不写入仓库 package.json），并启动 Streamable HTTP 实例：
# PORT=18139 node <entry>/dist/index.js streamableHttp &
cd host-go
RUYI_MCP_SMOKE_NODE=<node路径> \
RUYI_MCP_SMOKE_ENTRY=<server-everything dist/index.js 绝对路径> \
RUYI_MCP_SMOKE_HTTP_URL=http://127.0.0.1:18139/mcp \
go test -count=1 -v -run 'TestRealMCPServerExternalSmoke|TestRealMCPServerApprovalDenyAndPlanPreset' ./ehabi

# OTel 水位默认路径单测（常规测试自动运行）：
go test -count=1 ./cmd/ruyi-host -run TestDefaultOTelWatermarkPathUsesRuyiHome
```

> 注：本地冒烟安装官方 MCP server 与拉取官方 Collector 镜像属于本机验证行为，不引入仓库 Node/TypeScript 工具链依赖，符合 ADR 0006 / 0005。
