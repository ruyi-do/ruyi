# ruyi（如意）使用指南

> 在线图文版（GitHub Pages 启用后访问）：<https://ruyi-do.github.io/ruyi/>
> 对应版本：`v0.2.1`。所有客户端都是 `ruyi-host` HTTP + SSE API（定义见 `GET /openapi.json`）的无状态视图。

## 1. 快速开始

当前唯一生产宿主是 Go 二进制 `ruyi-host`（`host-go/`），统一 CLI / TUI 是 `ruyi`（`clients/tui/` 编译，亦同源复制为 `ruyi-tui`）。注意两点：

- `ruyi` **没有 `serve` 子命令**；启动服务请直接运行 `ruyi-host`。
- `ruyi-host` 默认端口是 **8788**，而 `ruyi` 客户端默认连接 **http://127.0.0.1:8787**。建议给宿主显式加 `--port 8787`，或给客户端设置 `RUYI_HOST_URL`。

```sh
# 终端 A：配置凭证并启动宿主（--kernel 必填才能真正跑模型 AgentLoop）
ruyi auth login deepseek
ruyi-host --host 127.0.0.1 --port 8787 --workspace "$PWD" \
  --kernel /path/to/ruyi_kernel \
  --model deepseek/deepseek-flash

# 终端 B：健康检查、非交互任务与交互式 TUI
export RUYI_HOST_URL=http://127.0.0.1:8787
ruyi health
ruyi providers
ruyi models
ruyi run "阅读 README 并总结项目结构" --permission-mode plan
ruyi tui --mode build
```

## 2. 获取二进制

- **Release 压缩包**：从 <https://github.com/ruyi-do/ruyi/releases> 下载对应平台归档（`darwin-arm64`、`linux-amd64`、`linux-arm64`）与 `.sha256` 校验后解压。`bin/` 内包含 `ruyi`、`ruyi-tui`、`ruyi-host`；只有当打包机上已存在本机编译好的 `.probe-out/ruyi_kernel` 时才会附带 `ruyi_kernel`，若没有请按源码方式自行编译并用 `--kernel` 指定。
- **从源码构建**（需要 Go 1.26、Node.js 24+、pnpm）：

```sh
bash scripts/install-blood.sh          # 安装固定 SHA-256 的 Blood 0.0.25
export PATH="$HOME/.blood/bin:$PATH"
pnpm install --frozen-lockfile
pnpm kernel:build                      # 生成 .probe-out/ruyi_kernel
(cd host-go && CGO_ENABLED=0 go build -trimpath -o ../.probe-out/ruyi-host ./cmd/ruyi-host)
(cd clients/tui && CGO_ENABLED=0 go build -trimpath -o ../../.probe-out/ruyi .)
```

- **npm 薄启动器**：`@ruyido/ruyi`（要求 Node ≥ 24）只是转发壳，需能找到原生 Go `ruyi`。可通过 `RUYI_BIN=/abs/path/to/ruyi` 显式指定，它会依次查找 `RUYI_BIN`/`RUYI_TUI_BIN` → 包内或仓库 `.probe-out/ruyi` → `PATH`。`ruyi update`（别名 `upgrade`）执行的是 `npm install -g @ruyido/ruyi@<version>`，原生二进制仍需从 Release 或源码更新。

## 3. 认证与模型

默认模型：`deepseek/deepseek-flash`（可用宿主 `--model` 或环境变量 `RUYI_MODEL` 覆盖）。模型引用格式为 `provider/model`。

| Provider | 环境变量 | 说明 |
| :--- | :--- | :--- |
| `deepseek` | `DEEPSEEK_API_KEY` | 默认 Base URL `https://api.deepseek.com`，内置 `deepseek-flash` / `deepseek-chat` / `deepseek-v4-pro` |
| `openai` | `OPENAI_API_KEY` | `gpt-4.1` / `gpt-4.1-mini` / `o3-mini` |
| `openrouter` | `OPENROUTER_API_KEY` | 内置 Claude / DeepSeek 等条目 |
| `moonshot` | `MOONSHOT_API_KEY` | `kimi-k2-0905-preview` |
| `dashscope` | `DASHSCOPE_API_KEY` | `qwen3-coder-plus` |
| `zhipu` | `ZHIPU_API_KEY` | `glm-4.5` |
| `siliconflow` | `SILICONFLOW_API_KEY` | 内置模型表默认为空 |
| `ollama` | `OLLAMA_API_KEY`（可选） | 本地 `http://127.0.0.1:11434/v1`，免 Key |

凭证解析优先级：环境变量 > `~/.local/share/ruyi/auth.json`（`0600` 权限，可用 `RUYI_AUTH_FILE` 改路径）。

- `ruyi auth list [--json]`：查看认证状态与来源（不输出明文 Key）。
- `ruyi auth login <provider> [--key KEY] [--json]`：保存凭证。
- `ruyi auth logout <provider> [--json]`：移除凭证。

> 自定义 `providers` 配置文件（`ApplyConfigFile`）目前只在 `provider.Registry` 代码层提供，`cmd/ruyi-host` 启动时不会自动读取 `ruyi.json` / `~/.config/ruyi/providers.json`；日常运行请使用内置 provider、环境变量与 `--model`。

## 4. CLI 参考

全局参数：`--url URL`（默认读 `RUYI_HOST_URL`）、`--token TOKEN`（默认读 `RUYI_CLIENT_TOKEN`）、`-h/--help`、`-v/--version`。不带子命令运行 `ruyi` 等价于 `ruyi tui`。

| 命令 | 说明 |
| :--- | :--- |
| `ruyi tui [--session-id ID] [--mode build\|plan]` | 启动终端 TUI |
| `ruyi run "task"`（别名 `headless`） | 非交互执行任务；支持 `--session-id`、`--json`（NDJSON 事件流）、`--permission-mode build\|plan`、`--approval-policy ask\|never`、`--delivery steer\|queue`（默认 steer）、`--timeout-ms N`（默认 120000） |
| `ruyi providers [--json]` / `ruyi models [--provider ID] [--json]` | 查看提供商与可用模型 |
| `ruyi sessions` / `ruyi health`（别名 `status`） | 列出会话 / 健康检查 |
| `ruyi metrics --session-id ID [--format json\|jsonl\|otel]` | 会话指标（Token、缓存命中率、费用、步数等）；非 `json` 格式等价导出会话记录 |
| `ruyi export --session-id ID [--format jsonl\|json\|otel]` | 导出会话记录（默认 `jsonl`） |
| `ruyi jobs --session-id ID` | 列出后台任务 |
| `ruyi job-output --session-id ID --job-id J [--offset N] [--limit N] [--json]` | 读取任务输出 |
| `ruyi job-input --session-id ID --job-id J --data TEXT` | 向任务 stdin 写入文本 |
| `ruyi job-kill --session-id ID --job-id J` | 终止后台任务 |
| `ruyi approvals --session-id ID` / `ruyi questions --session-id ID` | 查看待处理审批 / 提问 |
| `ruyi approve --session-id ID --approval-id A --decision allow\|deny\|cancel [--save-rule]` | 回应审批；`--save-rule` 使用建议的 savedRule |
| `ruyi answer --session-id ID --question-id Q --answer TEXT` | 回答模型提问 |
| `ruyi snapshots --session-id ID` / `ruyi reverts --session-id ID` | 查看快照 / 回滚记录 |
| `ruyi revert-stage --session-id ID --target-seq N [--snapshot-id S]` | 暂存回滚（自动捕获 redo 快照并恢复文件） |
| `ruyi revert-commit\|revert-cancel --session-id ID --target-seq N` | 提交或取消暂存回滚（取消会恢复 redo 快照） |
| `ruyi update [--check] [--tag TAG]`（别名 `upgrade`） | 检查或执行 npm 包更新 |
| `ruyi help [command]` / `ruyi version` | 帮助 / 版本 |

`ruyi run` 退出码：`0` = `turn/end` 原因为 `completed`；`1` = 请求错误或非正常结束；`2` = 参数错误；`124` = 超时。

## 5. TUI 交互

当前 TUI 通过 stdin 按行读取并刷新视图：**输入文字或斜杠命令后按 `Enter` 提交**。审批时输入 `o` / `a` / `r` 再按 `Enter`。

- 投递：直接输入文本 = `steer`（当前轮边界插入）；`/queue <text>` = 排队到下一轮。
- 审批：`o` 允许一次，`a` 允许并保存建议规则（`savedRule`），`r` 拒绝。模型提问用 `/answer <text>`。
- 常用命令：`/help`、`/mode [build|plan]`、`/models`、`/model <provider/model>`、`/sessions`、`/switch <id>`、`/fork [childId]`、`/compact`、`/interrupt`（别名 `/stop`）。
- 规则与任务：`/rules`、`/unrule <ruleId>`、`/jobs`、`/output <jobId>`、`/input <jobId> <text>`、`/kill <jobId>`。
- 快照回滚：`/undo`（暂存最近 pre 快照回滚）、`/redo`（取消暂存）、`/commit-revert`（正式提交回滚）。
- 视图与退出：`/clear`（只清视图，不改事件日志）、`/quit` / `/exit` / `Ctrl+C`。

## 6. 权限、模式与沙箱

- `build`（默认）：允许申请写效应；`plan`：在 Capability Token 层硬禁写效应（只读规划）。
- `--approval-policy ask`（默认）：待审批请求挂起等待人工响应。`--approval-policy never`：**非交互无人值守策略，会把待审批请求直接确定性拒绝（fail-closed），绝不是自动批准**。
- `savedRule`：可将匹配的 `ask` 升级为 `allow`（通配 `*` / `?`），但不能推翻硬保护（路径约束、敏感目录拒绝、裸 `shell *` 全放行拒绝等）。
- Shell 沙箱：macOS 用 Seatbelt（`/usr/bin/sandbox-exec`），Linux 用 Bubblewrap（`bwrap`，需安装 `bubblewrap` 包）。
- `fs.patch` 默认关闭，宿主启动时加 `--enable-patch` 才开放。
- 浏览器跨域保护：带 `Origin` 的请求其主机名必须是 `127.0.0.1`、`localhost` 或 `::1`，否则返回 `403 ORIGIN_DENIED`。除 `GET /health` 外，宿主设置 `--token` 后所有请求都要求 Bearer Token。

## 7. Web / IDE 客户端

- 本地 Web 单页：在仓库根目录运行 `python3 -m http.server 4173 --bind 127.0.0.1`，浏览器打开 `http://127.0.0.1:4173/clients/web-ide/index.html`（勿用局域网 IP 打开，避免 Origin 403）。页面默认 Host URL 是 `http://127.0.0.1:8787`，按实际宿主地址修改后点击 Connect。
- TypeScript SDK：`import { RuyiWebIdeClient } from "@ruyido/ruyi/web-ide"`，构造参数为 `new RuyiWebIdeClient(baseUrl, { clientToken })`，提供 `createSession`、`prompt`、`setMode`、`subscribe(sessionId, onEvent, { afterSeq, signal })`、`respondApproval`、`stageRevert` / `commitRevert` / `cancelRevert`、`getMetrics` 等方法。

## 8. 存储路径与运维

| 数据 | 默认路径 | 覆盖方式 |
| :--- | :--- | :--- |
| API Key 凭证 | `~/.local/share/ruyi/auth.json` | `RUYI_AUTH_FILE` |
| SQLite 事件库 | `~/.local/share/ruyi/sessions.db` | `--db`（支持 `:memory:`） |
| SHA-256 BlobStore | `~/.local/state/ruyi/blobs` | `--blobs` |
| Shadow-Git 快照 | `~/.local/state/ruyi/snapshots` | `--snapshots` |

后台任务限制：每会话最多 4 个活跃任务、单任务输出上限 16 MiB、单次 stdin 写入上限 64 KiB，已退出任务按 FIFO 保留 32 条。宿主收到 `SIGINT` / `SIGTERM` 会停止会话并优雅关闭。

更多细节与排障案例见在线使用指南（`docs/index.html`）。
