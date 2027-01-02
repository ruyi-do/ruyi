# 审批、模式与沙箱

`ruyi` 将动作权限裁决与 OS 级隔离放在宿主和内核双重强制执行，避免仅靠客户端界面把关。

## 执行模式与审批策略

- **`build` 模式（默认）**：按规则放行工作区读写与需审批的 Shell 命令。
- **`plan` 模式**：禁止写类工具与 `shell.exec`，适合只读调研与方案制定。（例外：`plan` 模式下允许模型调用 `exit_plan` 发起「退出计划并执行」审批；用户批准后由宿主写入 `policy/set` 切换到 `build` 并在同一回合续跑，详见 [规划](./planning.zh.md)。）
- **审批策略 `ask`（默认）**：需要授权时在界面与 Dock 中提示审批。
- **审批策略 `never`**：直接拒绝需审批动作，不触达 answerer；内核在回合开始向模型注入策略通知，要求不要调用会被拒绝的工具，被拒绝的工具结果也会明确告知该动作未执行且不要重试，桌面时间线在回合结束时显示“审批阻止了本轮操作”并提供切换为 `ask` 的入口。

审批策略只作用于需要审批的工具：`shell`、`webfetch` 与 MCP 工具调用。默认配置下，`build` 模式工作区内的 `write`、`edit`、`patch` 与项目记忆 `memory` 按规则自动放行，不受 `ask` 或 `never` 影响；`plan` 模式下这些写操作与 `shell` 一律拒绝。

## 写入审批 requireWriteApproval（默认关闭）

- 启用方式：在 `~/.ruyi/ruyi.json`（或 `RUYI_HOME` 指定的状态目录）设置 `"requireWriteApproval": true`。默认 `false`，即保持 `build` 模式下工作区内的 `write`、`edit`、`patch` 与项目记忆 `memory` 自动放行。
- 开启后，非 `plan` 模式下每次 `write`、`edit`、`patch`、`memory` 执行前都会检查已保存规则：文件工具只有 `action` 等于工具名且 `resource` 通配模式匹配解析后的绝对路径时才免审批，`memory` 则匹配固定的逻辑资源 `memory:project`；否则请求审批（`ask` 策略）或在 `never` 策略下直接拒绝。
- 审批建议规则使用解析后的绝对路径（例如 `{"action":"write","resource":"/workspace/notes.txt"}`）；`memory` 使用 `{"action":"memory","resource":"memory:project"}`；`patch` 按补丁目标文件逐个匹配规则，对未覆盖的目标请求审批并建议该目标的绝对路径。选择 **Allow always** 会保存该规则，后续同一工具对匹配路径或资源的调用不再请求审批。
- `write` 模式子代理内的 `write`、`edit`、`patch` 适用同一套写入审批与已保存规则；拒绝时子代理在工具结果中看到 `PERMISSION_DENIED`（取消为 `PERMISSION_CANCELLED`），文件不会被修改，审批保存的规则在同一子代理后续调用与父会话后续步骤中生效。
- `plan` 模式不受此开关影响：写类工具与 `memory` 仍直接返回 `CAPABILITY_DENIED`，不会弹出写入审批。审批可在桌面端与 shell、webfetch 一样通过审批卡处理，写操作与 `memory` 标记为“风险：写入”。

## 审批操作

当出现待处理审批或提问时，你可以选择：

- **Allow once**：仅放行当前这一次调用。
- **Allow always**：保存建议的 `savedRule` 通配模式（界面会展示预览，并受宽度硬约束）。
- **Reject**：拒绝本次操作。

有审批待处理时，可用键盘快捷键 **⌥A**（允许一次）、**⌥⇧A**（总是允许）、**⌥D**（拒绝）处理首个待审批；这些快捷键仅在存在待审批时生效，不再占用输入框的 `⌘⌫`/`⌘⏎`。已保存的规则可在检查器 **概览 → 已保存权限规则** 中展开查看并逐条撤销。

## 联网抓取 webfetch（默认关闭）

- 启用方式：在 `~/.ruyi/ruyi.json`（或 `RUYI_HOME` 指定的状态目录）设置 `enableWebfetch: true`，或以 `ruyi-host --enable-webfetch` 启动宿主。关闭时模型工具列表不含 webfetch，直接调用返回 `WEBFETCH_DISABLED`。
- 启用后模型可抓取公网 http(s) 文本页面。首次访问某个 origin 会请求审批；保存规则只接受 `scheme://host[:port]/*` 形式的同源模式，拒绝裸通配符、非 http(s) scheme 与 userinfo。
- 宿主拒绝私网、环回、link-local、云元数据地址、CGNAT、IPv4-mapped IPv6 与 DNS rebinding；只跟随同源重定向，每跳重新校验。请求不携带 Cookie 或 Authorization，不读取环境代理。
- 返回内容是**不可信外部数据**，不是指令。宿主与内核把它包进 `<untrusted_external_content source="webfetch">` 标签并附警示；`websearch` 结果同样包裹。响应硬上限 1 MiB；超过 50 KiB 或 2000 行时写入 BlobStore，模型可用 `read` 读取 `blob://` 句柄分段查看。审批卡将 webfetch 标记为“风险：联网”。

## 不可放宽的硬边界

以下限制由内核与宿主双重拒绝，无法通过审批规则放宽：

- 工作区外路径访问
- 敏感目录（`.git`、`.ssh`、`.aws`、`.gnupg`、`.kube`、`.config/gcloud` 以及 `~/.ruyi` 下的 `auth.json`、`sessions.db` 等）
- `plan` 模式下的写操作
- read-before-edit 新鲜度检查

## Capability Token 与 OS 沙箱

- 写、编辑、Shell、Snapshot 等能力类 Effect 必须携带一次性 Capability Token（绑定 `session` / `kind` / `op` / `resource` / `preset` / `policyDigest`），宿主会二次校验并核验宿主折叠的 `policyDigest`。
- Shell 在 Seatbelt（macOS）或 `bwrap`（Linux）沙箱内执行，并清洗环境变量；沙箱内系统级拒绝读取上述敏感目录（Seatbelt `deny file-read*` / `bwrap --tmpfs` 掩蔽）。
- 平台支持边界：沙箱仅在 macOS（Seatbelt）与 Linux（`bwrap`）可用；其他平台（含 Windows）的 `shell.exec` 返回 `SANDBOX_UNAVAILABLE`。
- `fs.patch` 默认关闭，仅当宿主以 `--enable-patch` 启动时开放。
- 宿主 HTTP API 默认启用 Origin CSRF 防护与常量时间 Bearer token 校验。
