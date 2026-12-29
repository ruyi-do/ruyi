# Unified Go CLI & TUI (`clients/tui/`)

零第三方依赖的 **Go `1.24`（纯 stdlib）** 统一单二进制入口，同时构建为 `bin/ruyi` 与 `bin/ruyi-tui`（MVU 终端 UI）。通过 `HTTP + SSE` 连接宿主，不持有任何本地会话状态。

## 文件结构

| 文件 | 职责 |
| :--- | :--- |
| `main.go` | 统一入口：子命令分发与 MVU 终端事件循环 |
| `cli.go` | CLI 子命令（`headless`/`run`/`sessions`/`metrics`/`export`/`providers`/`models`/`jobs`/`health`/`tui`） |
| `auth.go` | API Key 管理（`~/.local/share/ruyi/auth.json`，权限 `0600`） |
| `update.go` | `update` / `upgrade` 自更新检查与下载 |
| `client.go` | 宿主 HTTP + SSE 客户端封装 |
| `model.go` | MVU 状态机、视口与斜杠命令处理 |
| `cli_test.go` / `model_test.go` | 18 项单元测试（CLI 参数、auth、MVU 状态转移） |

## 常用用法

```sh
ruyi tui [--url URL] [--token TOKEN] [--session-id ID] [--mode build|plan]
# 环境变量默认值：RUYI_HOST_URL、RUYI_CLIENT_TOKEN
```

## TUI 交互命令

| 命令 | 说明 |
| :--- | :--- |
| `/help` | 切换命令速查面板 |
| `/mode build\|plan` | 切换权限预设 |
| `/models` / `/model <provider/model>` | 查看可用模型或切换当前会话模型 |
| `/queue <text>` | 排队到下一轮边界（直接输入文本为立即 steer） |
| `/sessions` / `/switch <sessionId>` / `/fork [childId]` | 查看、切换或分叉会话 |
| `/compact` / `/interrupt` | 触发上下文压缩或取消待处理输入 |
| `/jobs` / `/output <jobId>` / `/input <jobId> <text>` / `/kill <jobId>` | 查看、读写与终止后台任务 |
| `/rules` / `/unrule <ruleId>` | 查看或移除已保存审批规则 |
| `/answer <text>` | 回复待处理的 `question.ask` 提问 |
| `/undo` / `/redo` / `/commit-revert` | 暂存、取消或提交快照回滚 |
| `/clear` / `/quit` | 清空视口或退出 |

## 验证

```sh
cd clients/tui
go test -v ./... && go vet ./...
CGO_ENABLED=0 go build -trimpath -o ../../.probe-out/ruyi .
```
