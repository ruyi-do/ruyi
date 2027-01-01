# 宿主 HTTP API 集成指南

`ruyi-host` 在 loopback 上提供 Bearer 鉴权的 HTTP 与 SSE API，官方桌面端只是该 API 的一个客户端。外部脚本、IDE 集成或自建前端可以按本文直接调用。完整字段定义以运行中的 `GET /openapi.json` 为准，本文说明鉴权、会话流程与常用端点。

## 启动与鉴权

宿主默认监听 `127.0.0.1:8788`，建议保持 loopback 绑定。启动时可用 `--token` 或环境变量 `RUYI_CLIENT_TOKEN` 设置客户端令牌，用 `--workspace` 设置默认工作区，用 `--model` 或 `RUYI_MODEL` 设置默认模型：

```sh
ruyi-host --host 127.0.0.1 --port 8788 \
  --token "$RUYI_CLIENT_TOKEN" --workspace /path/to/project
```

配置令牌后，除健康检查外所有请求都必须带 `Authorization: Bearer <token>`。浏览器场景如果发送 `Origin` 头，宿主会校验来源，不匹配返回 403；非浏览器客户端不要伪造 `Origin`。`GET /health` 返回宿主版本、内核可用状态与 `capabilities` 能力矩阵（`platform`、`sandbox`、`pty`、`browser`、`credentials`、`computerUse`、`updater`）。每项以 `available` 表示当前平台与宿主进程是否真正接线可用，未实现或缺少运行时依赖时返回 `false` 并附 `reason`；`browser` 只在挂载了可执行后端（如 CDP）时为 `true`，仅发现本机浏览器二进制不算可用。

## 会话与提示词

1. `POST /sessions` 创建会话。请求体可省略字段：`{"workspaceRoots":["/path/to/project"],"mode":"real"}`。`mode` 取 `real`、`dry-run`、`replay`；`worktree: true` 会创建会话隔离的工作树。响应返回的 `sessionId` 是后续所有调用的路径参数。
2. `POST /sessions/{id}/prompt` 投递提示词，请求体 `{"text":"...","delivery":"queue","idempotencyKey":"client-req-1"}`。`delivery` 为 `queue` 时在安全边界开始新回合，为 `steer` 时在工具步骤边界注入；带上幂等键可安全重试，不会重复入队。
3. `GET /sessions/{id}/events?after=-1&limit=200` 按 `seq` 正序读取追加式事件日志，响应为 `{"events":[...],"hasMore":false}`；`after` 是上次看到的最大 `seq`。要直接读取最新尾部而不从显式游标开始，使用 `GET /sessions/{id}/events?tail=200`（响应 `hasMore` 表示前面还有更早事件）；`before=<seq>&limit=200` 可按 `seq` 向前翻页，`tail` 不能与 `after`/`before` 同用。需要实时更新时连接 `GET /sessions/{id}/stream?after=-1`，响应为 `text/event-stream`。

会话消息与工具调用全部落盘，因此客户端可以断线重连后按 `seq` 增量读取，不需要本地数据库。

## 审批与提问

- `GET /sessions/{id}/approvals` 列出待审批动作，每项包含 `approvalId`、`tool`、`action`、`resource` 与可选的 `suggestedRule`。
- `POST /sessions/{id}/approvals/{approvalId}/respond` 处理审批，请求体 `{"decision":"allow"}`、`{"decision":"deny"}` 或 `{"decision":"cancel"}`。要保存规则时使用 `{"decision":"allow","savedRule":{...}}`，`savedRule` 必须与 `suggestedRule` 一致，否则返回 `INVALID_SAVED_RULE`。
- `GET /sessions/{id}/questions` 与 `POST /sessions/{id}/questions/{questionId}/answer` 用于 `question` 工具的交互。宿主的 SSE 流会实时推送 `approval/asked`、`question/asked` 等事件，轮询这些端点也能拿到同一份事实。

## 常用管理与控制端点

| 端点 | 用途 |
| :--- | :--- |
| `GET /sessions` | 会话列表与摘要 |
| `POST /sessions/{id}/interrupt` | 中断当前回合 |
| `POST /sessions/{id}/mode` | 切换 `preset`、`approval`、模型 `route` 与 `thinking` |
| `POST /sessions/{id}/control` | 应用 `compact`、`mode.set` 等控制输入 |
| `GET /sessions/{id}/metrics` | Token、缓存读/写与未缓存输入归因、压缩次数、系列冷启动总数与原因、耗时及按实际模型计价的成本 |
| `GET /metrics` | 跨全部会话聚合的同一组指标与 `sessionCount` |
| `GET /sessions/{id}/snapshots/diff` | Shadow-Git 快照差异 |
| `POST /sessions/{id}/revert/stage`、`/revert/commit`、`/revert/cancel` | 两段式回滚 |
| `POST /sessions/{id}/git/commit` | 提交会话工作树改动 |
| `GET /sessions/{id}/jobs`、`/jobs/{jobId}/output`、`/jobs/{jobId}/input`、`/jobs/{jobId}/kill` | 后台作业查看与控制 |
| `GET /schedules`、`POST /schedules` 等 | 定时任务，见 [定时任务](../features/scheduled-tasks.zh.md) |
| `GET /hooks`、`PUT /hooks` | 读取/校验并原子写入用户级生命周期 hooks，见 [生命周期钩子](../features/hooks.zh.md) |
| `GET /providers`、`POST /providers/reload`、`GET /models` | Provider 与模型元数据，密钥本身不会返回 |

## 最小 Python 示例

```python
import json, os, time, urllib.request

BASE = "http://127.0.0.1:8788"
TOKEN = os.environ["RUYI_CLIENT_TOKEN"]
HEADERS = {"Authorization": f"Bearer {TOKEN}", "Content-Type": "application/json"}

def call(method, path, body=None):
    data = json.dumps(body).encode() if body is not None else None
    req = urllib.request.Request(BASE + path, data=data, headers=HEADERS, method=method)
    with urllib.request.urlopen(req) as resp:
        raw = resp.read()
        return json.loads(raw) if raw else None

ses = call("POST", "/sessions", {"workspaceRoots": ["/path/to/project"]})
sid = ses["sessionId"]
call("POST", f"/sessions/{sid}/prompt", {
    "text": "Run the test suite and summarize failures",
    "delivery": "queue",
    "idempotencyKey": "demo-1",
})

after = -1
deadline = time.time() + 120
while time.time() < deadline:
    page = call("GET", f"/sessions/{sid}/events?after={after}&limit=200")
    for ev in page["events"]:
        after = max(after, ev["seq"])
        if ev["type"] in ("approval/asked", "question/asked"):
            print("needs client action:", ev["type"], ev["data"])
        if ev["type"] == "turn/end":
            print("turn finished:", ev["data"])
            raise SystemExit(0)
    time.sleep(0.5)
raise SystemExit("timed out waiting for turn/end")
```

示例是轮询版；需要更低延迟时把事件读取换成 SSE 流。生产集成应处理 `approval/asked` 与 `question/asked`，否则需要审批的工具调用会等待客户端响应。

## 集成约束

- 宿主只提供一个本地进程的 API，不提供云端多租户；会话事实只在 SQLite 事件日志中，客户端不持有会话数据库。
- 安全下限不随 API 放宽：工作区外的路径、敏感目录、`plan` 模式写操作与 Capability Token 校验都会在宿主拒绝，调用方无法绕过。
- 请求与响应字段以 `/openapi.json` 与 `tests/go` 契约测试为准；接口演进保持向后兼容，破坏性变更会提升版本并同步桌面端。
