# 定时任务（Scheduled Tasks）

`ruyi` 宿主内置定时任务：按 cron 表达式在指定时间自动创建一个新的 real 会话，并把配置的 prompt 投递到该会话的持久化输入队列（queue）。调度与存储都在宿主侧完成，宿主进程必须保持运行；桌面端可通过 **设置 → 定时任务** 管理，也可直接调用宿主 HTTP API。

## 持久化与配置格式

定时任务保存在 `$RUYI_HOME/schedules.json`，未设置 `RUYI_HOME` 时默认 `~/.ruyi/schedules.json`。文件权限为 `0600`；目录不存在时以 `0700` 创建；每次写入都在同目录创建临时文件（`0600`）后通过 rename 原子替换，避免写入中途留下半截 JSON。

```json
{
  "schedules": [
    {
      "id": "sch_08e25c931087b732",
      "name": "每日站会摘要",
      "prompt": "总结当前工作区的未提交改动，并列出接下来的三个待办。",
      "workspaceRoot": "/Users/me/project",
      "cron": "0 9 * * 1-5",
      "timezone": "Asia/Shanghai",
      "enabled": true,
      "createdAt": 1798659913758,
      "lastRunAt": null
    }
  ]
}
```

字段说明：

- `id`：宿主生成的唯一标识（`sch_` 前缀）。
- `name`：显示名称，可为空字符串。
- `prompt`：每次触发时投递的提示词，非空且不超过 8 KiB（8192 字节）。
- `workspaceRoot`：新会话的工作区根目录；为空表示使用宿主启动时的默认工作区根目录（main 的 `-workspace`，未指定则为宿主进程 cwd）。非空时必须是已存在的绝对目录路径。
- `cron`：标准 5 字段 cron 表达式，见下一节。
- `timezone`：执行 cron 的 IANA 时区名（例如 `Asia/Shanghai`、`UTC`）；空字符串表示使用宿主本地时区（`time.Local`）。非法时区名会被拒绝。
- `enabled`：是否参与自动调度；创建时省略默认为 `true`。禁用的任务仍可手动 `run-now`。
- `createdAt`：创建时间，Unix 毫秒。
- `lastRunAt`：最近一次成功触发时间，Unix 毫秒；从未触发为 `null`。
- `lastError`：可选字段，仅在最近一次触发失败时出现，记录错误信息；成功触发后清除。
- `nextRunAt`：仅出现在 HTTP 响应中，由宿主按当前时间与 `cron`、`timezone` 计算，Unix 毫秒；禁用或无法计算时为 `null`，不写回磁盘。

加载文件时会安全忽略损坏的 JSON 与非法条目（缺少 id、prompt 为空或超过上限、cron 无效、timezone 非法、workspaceRoot 非绝对路径、重复 id），不会阻止宿主启动。`schedules.json` 由单个宿主进程独占管理，不支持多个宿主进程同时写同一文件。

## cron 字段

使用标准 5 字段：`分钟 小时 日 月 星期`，按任务 `timezone` 指定时区计算（IANA 名称，如 `Asia/Shanghai`；留空使用宿主本地时区 `time.Local`），并正确处理夏令时切换。

| 写法 | 含义 |
| :--- | :--- |
| `*` | 任意值 |
| `*/n` | 从字段最小值开始，每隔 n 取值 |
| `a` | 单个值 |
| `a-b` | 闭区间范围 |
| `a-b/n` | 范围内每隔 n 取值 |
| `a/n` | 从 a 到字段最大值，每隔 n 取值 |
| `a,b,c` | 逗号分隔的列表，每一项可以是以上任意形式 |

字段范围：分钟 `0-59`，小时 `0-23`，日 `1-31`，月 `1-12`，星期 `0-7`，其中 `0` 与 `7` 都表示星期日。日与星期两个字段都非 `*` 开头时，满足任意一个即匹配（例如 `0 9 15 * 1` 表示每月 15 日或每周一 09:00）；若其中任一字段以 `*` 开头，则两个字段需要同时匹配。不支持 `MON`/`JAN` 等名称、`@daily` 等宏以及 6 字段秒级表达式。

下一次触发时间最多向后搜索 5 年；像 `0 0 31 2 *` 这样永远无法匹配的表达式会返回错误（创建时校验失败），已持久化的条目则不会产生触发。

## HTTP API

默认宿主地址为 `http://127.0.0.1:8788`；宿主使用 `-token` 启动时，所有请求需附带 `Authorization: Bearer <token>`。请求与响应均为 JSON；错误响应格式为 `{"error":{"code":"...","message":"..."}}`。

### 列出任务：GET /schedules

```bash
curl http://127.0.0.1:8788/schedules
```

返回 `{"schedules":[...]}`，每个条目包含 `nextRunAt`（启用且可计算时为 Unix 毫秒，否则为 `null`）。

### 创建任务：POST /schedules

```bash
curl -X POST http://127.0.0.1:8788/schedules \
  -H 'Content-Type: application/json' \
  -d '{
    "name": "每日站会摘要",
    "prompt": "总结当前工作区的未提交改动，并列出接下来的三个待办。",
    "workspaceRoot": "/Users/me/project",
    "cron": "0 9 * * 1-5",
    "timezone": "Asia/Shanghai",
    "enabled": true
  }'
```

成功返回 `201` 与创建后的任务对象（含 `id`、`createdAt`、`lastRunAt:null`、`nextRunAt`）。`name`、`workspaceRoot`、`timezone`、`enabled` 可省略；`timezone` 省略为空字符串（宿主本地时区），`enabled` 省略为 `true`。校验失败返回 `400`：`INVALID_PROMPT`（prompt 为空或超过 8 KiB）、`INVALID_CRON`（cron 非法）、`INVALID_TIMEZONE`（时区名不是合法 IANA 名称）、`INVALID_WORKSPACE_ROOT`（非绝对路径、不存在或不是目录）、`INVALID_BODY`（JSON 非法）。持久化写入失败返回 `500 SCHEDULE_STORE_ERROR`。

### 更新任务：PUT / PATCH /schedules/{id}

```bash
curl -X PATCH http://127.0.0.1:8788/schedules/sch_08e25c931087b732 \
  -H 'Content-Type: application/json' \
  -d '{"enabled": false, "cron": "30 8 * * 1-5"}'
```

PUT 与 PATCH 行为一致：只更新请求体中出现的字段（`name`、`prompt`、`workspaceRoot`、`cron`、`timezone`、`enabled`），未出现的字段保持不变；`workspaceRoot` 可显式设为空字符串以恢复使用默认工作区根目录，`timezone` 可显式设为空字符串以恢复使用宿主本地时区。校验规则与创建相同，校验失败返回 `400` 且不修改已保存的任务；未知 id 返回 `404 SCHEDULE_NOT_FOUND`。成功返回 `200` 与更新后的任务对象。

### 删除任务：DELETE /schedules/{id}

```bash
curl -X DELETE http://127.0.0.1:8788/schedules/sch_08e25c931087b732
```

成功返回 `204`（无响应体）；未知 id 返回 `404 SCHEDULE_NOT_FOUND`。删除任务不会删除它此前创建的会话。

### 立即触发：POST /schedules/{id}/run-now

```bash
curl -X POST http://127.0.0.1:8788/schedules/sch_08e25c931087b732/run-now
```

忽略 `cron` 与 `enabled`，立即按正常触发语义创建一个新会话并投递 prompt。成功返回 `200`：`{"ok":true,"sessionId":"ses_...","schedule":{...}}`，并更新 `lastRunAt`。触发失败返回 `500 SCHEDULE_FIRE_FAILED` 并记录 `lastError`；未知 id 返回 `404`。

## 触发语义

宿主启动后（`ruyi-host` 在监听前完成 HTTP handler 构造）会运行一个调度循环，默认每 15 秒检查一次（`httpapi.SchedulerTickInterval`），宿主收到 SIGINT/SIGTERM 或父进程 stdin 关闭时随上下文取消而停止。

每次检查对每个启用任务计算到期时间：以 `lastRunAt` 为基准（从未成功触发时以 `createdAt` 为基准）求 cron 的下一次触发时间；该时间不晚于当前时间即视为到期。到期后：

1. 在任务的 `workspaceRoot`（为空时取 `defaultRoots[0]`）中创建一个新的 real 会话，会话 ID 由宿主随机生成，不会复用旧会话。
2. 若宿主配置了内核（`-kernel`），先通过内核会话管理器启动该会话；若未配置内核（或测试中未注入 SessionManager），仍会创建会话并写入队列输入。
3. 通过 `AdmitInput` 以 `delivery="queue"`、`kind="prompt"` 投递 prompt，幂等键为 `schedule:<scheduleID>:<dueUnix>`（`dueUnix` 为该次到期时间的 Unix 秒）。后续由内核按正常队列流程驱动会话。
4. 成功后把 `lastRunAt` 更新为本次触发时的宿主时间（Unix 毫秒），清除 `lastError` 并持久化。

每次检查每个任务最多触发一次；同一到期时刻不会重复触发。成功后 `lastRunAt` 推进到当前时间，因此宿主停机期间错过的多次触发不会补跑，恢复后每个任务最多补触发一次然后继续等待下一个计划时间。`run-now` 使用当前时间秒级时间戳作为幂等键后缀。

触发失败（例如工作区目录已被删除、事件库不可用、内核启动失败）时，宿主把错误写入该任务的 `lastError` 并持久化，同时把错误打印到标准错误；`lastRunAt` 不推进，其他任务继续触发，宿主不会退出。

## 限制与已知边界

- 桌面端 **设置 → 定时任务** 支持创建、编辑（含时区）、启停、立即运行与删除，任务行显示下次 / 上次时间、时区与最近错误；任务仍由宿主进程执行，关闭桌面端不会停止调度。
- 宿主必须处于运行状态才会触发；本功能不安装系统级守护进程或 launchd/systemd 服务。
- 不支持秒级粒度、cron 月份/星期英文缩写及 `@daily` 等宏。
- 每个任务每次触发都会新建一个 real 会话，不会自动归档或删除历史会话，也不会复用已有会话。
- prompt 以纯文本投递，不支持按任务配置附件、模型路由、thinking 或审批策略；新会话使用宿主当时的默认配置。
- 错过的时间点不会逐个补跑；宿主恢复后每个到期任务最多触发一次。
- `schedules.json` 为单宿主本地文件，不支持多进程并发写入；所有 API 操作由当前宿主进程串行持久化。
