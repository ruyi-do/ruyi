# 隐私与数据流

本文说明 `ruyi`（如意）桌面端与宿主的数据存储位置、凭证权限、安全边界以及哪些数据会发送到外部服务。

## 本地存储

`clients/desktop/` 桌面端是无状态视图层，**不在客户端本地保存会话历史数据库**。所有会话状态由 `ruyi-host`（Go 宿主）管理：

| 数据 | 默认位置 / 覆盖方式 | 权限与说明 |
| :--- | :--- | :--- |
| Provider API Keys | `~/.ruyi/auth.json`（可用环境变量 `RUYI_AUTH_FILE` 覆盖） | 文件权限 `0600`，仅本机用户可读 |
| SQLite 追加式事件日志 | 由 `ruyi-host` 的 `--db` 指定（桌面托管模式默认在数据目录 `.ruyi/` 下，可在宿主日志中查看） | 8 表 / 2 触发器，原始事件不可改写 |
| BlobStore 与快照 | 由 `ruyi-host` 的 `--blobs` 与 `--snapshots` 指定 | 用于大内容去重与 Shadow-Git Diff/Revert |

## 网络与外部请求

- **桌面端 ↔ 宿主**：仅在回环地址 `127.0.0.1` 上通过 HTTP + SSE 通信，桌面端启动宿主时会随机生成 Bearer token；宿主默认启用 Origin CSRF 防护与常量时间 token 校验。
- **宿主 ↔ 模型提供商**：只有在你发起会话请求时，宿主才会将当前投影后的对话上下文与工具定义发送给你所选的 `provider/model` 端点。
- **宿主 ↔ 外部网页（webfetch，默认关闭）**：启用后，模型发起的 `webfetch` 会把目标 URL 发往对应站点。首次访问 origin 需用户审批；请求不发送 Cookie/Authorization，不跟随跨源重定向，并阻断私网、环回、link-local 与云元数据地址。抓取内容视为不可信外部数据进入会话，超过 50 KiB 时写入本地 BlobStore。
- **导出与观测**：调用 `GET /sessions/{id}/export?format=jsonl|json|otlp` 或查看 `/metrics` 时，数据仅在本地返回，由你自行决定是否保存或分享。

## 执行隔离与硬边界

- **OS 沙箱**：Shell 命令在 Seatbelt（macOS）或 `bwrap`（Linux）沙箱内执行，并清洗环境变量。
- **硬边界不可放宽**：工作区外路径、敏感目录（`.git`、`.ssh`、`.aws`、`.gnupg`、`.kube` 等）、`plan` 模式写操作以及 read-before-edit 新鲜度检查由内核与宿主双重拒绝。
- **一次性 Capability Token**：写、编辑、Shell、Snapshot 等能力类 Effect 必须携带一次性 Capability Token，宿主二次校验并核验折叠后的 `policyDigest`。
- **补丁开关**：`fs.patch` 默认关闭，仅宿主以 `--enable-patch` 启动时开放。

## 异常恢复

宿主或内核异常退出后，重新打开桌面端或调用 `POST /sessions/{id}/resume` 会执行幂等恢复：闭合中断的 turn、对账未结算 Effect，且**不会自动重派副作用**。

如发现安全漏洞，请按 [SECURITY.md](../SECURITY.md) 私密报告。
