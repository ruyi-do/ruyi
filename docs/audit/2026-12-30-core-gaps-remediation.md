# 核心缺口待修复清单（2026-12-30）

基线提交为 `3c799bc`（`VERSION` `0.7.0`）。本文档将源码审计确认的 12 个核心缺口拆解为可独立分派、可验收、可并行推进的修复任务。每项任务均基于当前代码核对，已修复的历史问题见文末说明，避免重复派单。

## 任务总览

| ID | 优先级 | 归属层 | 任务摘要 | 依赖 | 状态 |
| :--- | :--- | :--- | :--- | :--- | :--- |
| `GAP-01` | P0 | `host-go/executil` | 补齐沙箱敏感目录读隔离（macOS `~/.ruyi` 与 Linux `bwrap`） | 无 | 已完成 |
| `GAP-02` | P0 | `host-go` / `kernel` | 修复 Thinking 档位契约断裂与 `request/header` 不一致 | 无 | 已完成 |
| `GAP-03` | P0 | `host-go/httpapi` | 修复 `handleForkSession` 丢失 `SurfaceOp` / `SourceEventSeqs` / `Ignorable` | 无 | 已完成 |
| `GAP-04` | P0 | `host-go/httpapi` / `clients/desktop` | 移除桌面端直调 `git apply --reverse`，改为宿主受控接口 | 无 | 已完成 |
| `GAP-05` | P0 | `host-go` | 补齐 `lspMgr.Close()` 优雅关闭与 `SKILL.md` `CreateTemp` 原子写入 | 无 | 已完成 |
| `GAP-06` | P1 | `kernel` / `host-go` | 系统提示词注入项目规则（`AGENTS.md`）、环境信息与 Skill 目录 | 无 | 已完成 |
| `GAP-07` | P1 | `kernel` / `host-go` | 补齐原生只读检索工具（`glob` / `grep` / `list_dir`）与受控联网方案 | `GAP-01` | 已完成（检索工具；`webfetch` 已于迭代 51 落地，默认关闭） |
| `GAP-08` | P1 | `kernel` | 将并行工具调度从“全批次均为 `read`”升级为混合批次只读并发 | 无 | 已完成 |
| `GAP-09` | P1 | `host-go` / `kernel` / `clients/desktop` | 打通多模态附件链路（`prompt` 请求 → 事件日志 → LLM `image_url`） | 无 | 已完成 |
| `GAP-10` | P1 | `host-go` / `clients/desktop` | 支持按会话隔离的 Git Worktree 生命周期与分支展示 | `GAP-04` | 已完成 |
| `GAP-11` | P2 | `host-go` / `kernel` / `protocol` | 落地 Extensions 与 Subagents 运行时执行（或明确收口为只读预览） | `GAP-06` | 已收口（方案 B） |
| `GAP-12` | P2 | `clients/desktop` / CI / `docs` | 桌面 PTY 终端与 Keychain 存储评估、Linux G1 报告、100k 快照基准、在线 Eval 与 OpenAPI 契约测试 | 无 | 部分落地（见执行记录） |

## 派单通用约束

接手任一任务前，必须遵守 [AGENTS.md](../../AGENTS.md) 与 [CONTRIBUTING.md](../../CONTRIBUTING.md) 的硬约束。

- **零 Node 与零新增第三方依赖**：禁止新增 Node、pnpm、TypeScript 文件；未经仓库维护者批准，不新增 Go、Blood 或 Dart 第三方依赖（涉及 `xterm`、Keychain 等方案时优先走平台原生桥接或先确认依赖决策）。
- **包边界守卫**：`host-go/httpapi` 不得引入 `host-go/workspace`（守卫 `A2`）；`host-go/lsp` 保持零内部依赖叶子包；`clients/desktop` 不得引入本地数据库包（守卫 `A1`）。
- **协议与身份规则**：若新增或修改 EHABI 方法、事件类型或参数结构，必须同步更新 `protocol/` 下的 JSON schema 与 `tests/go` 契约测试（守卫 `A3`）。`policyDigest` 归宿主，`requestHash` 归内核（[ADR 0007](../adr/0007-single-writer-identities.md)）。
- **单写者与安全下限**：审批 fail-closed、Capability Token 单次使用、路径收口与敏感目录拒绝、硬上限（64 步、4 后台任务、16 MiB 帧）不可放宽。
- **提交规范**：使用 Conventional Commits；仓库许可为 `MITNC-1.0`，禁止附加 `Co-Authored-By` trailer。
- **快到慢检查链**：改完运行 `cd tests/go && go test -count=1 ./...`，再运行对应子系统测试（`host-go` `-race` + `go vet`、`kernel` `check` + `test`、`clients/desktop` `flutter analyze` + `flutter test`）。

## 并行推进建议

| 波次 | 任务组合 | 并行理由 |
| :--- | :--- | :--- |
| 第 1 波（立即修复） | `GAP-01`、`GAP-02`、`GAP-03`、`GAP-04`、`GAP-05` | 改动面互不重叠，直接消除安全泄漏、契约失真、数据复活与绕过沙箱风险 |
| 第 2 波（核心体验） | `GAP-06`、`GAP-07`、`GAP-08`、`GAP-09`、`GAP-10` | 补齐日常编码工作台核心能力；`GAP-07` 等 `GAP-01` 完成后再碰 `executil` |
| 第 3 波（生态与闸门） | `GAP-11`、`GAP-12` | 需要产品/依赖拍板或 CI/API 预算支持，独立收口 |

---

## P0 缺陷详情

### GAP-01 · 补齐沙箱敏感目录读隔离

- **归属层**：`host-go/executil`
- **相关文件**：[exec.go](../../host-go/executil/exec.go)（`buildSandboxCmd`）、[exec_test.go](../../host-go/executil/exec_test.go)
- **现状与风险**：macOS Seatbelt 的 `denyReads` 拒绝读取 `.ssh`、`.aws`、`.gnupg`、`.kube`、`.config/gcloud` 和 `/etc/shadow`，但漏掉了 `~/.ruyi/auth.json`（及 `~/.ruyi/`）。沙箱内 `shell.exec` 可直接读取明文 API Key。Linux `bwrap` 分支使用 `--ro-bind / /`，未对上述任何敏感目录做 `--tmpfs` 掩蔽。Windows 分支直接返回 `ErrSandboxUnavailable`。
- **修复要求**：
  1. macOS Seatbelt 在 `denyReads` 中加入 `provider.RuyiHome`（或 `filepath.Join(realHome, ".ruyi")`），至少拒绝读取 `auth.json` 与 `sessions.db`（注意若 `shellHome` 落在 `~/.ruyi` 下，需确保隔离目录与敏感文件不冲突）。
  2. Linux `bwrap` 在 `--ro-bind / /` 之后，对存在的敏感目录（`.ssh`、`.aws`、`.gnupg`、`.kube`、`.config/gcloud`、`~/.ruyi/auth.json` 等）挂载空 `--tmpfs` 或 `--ro-bind /dev/null` 掩蔽。
  3. 对 `shell.exec` 环境变量清洗与敏感路径拒绝保持原有行为，不放宽 `--unshare-net` 与 `(deny network-outbound)`。
  4. Windows 平台支持在本文档中标记为非本次范围，仅需在错误文案或 [approvals-sandbox.zh.md](../user/features/approvals-sandbox.zh.md) 中明确平台支持边界。
- **验收标准**：
  - macOS 下通过 `BuildSandboxCmd` 执行 `cat <realHome>/.ruyi/auth.json` 必须失败且无密钥内容输出。
  - Linux `bwrap` 参数构造测试断言敏感目录均生成掩蔽参数；Linux CI 环境下实测读取被拒。
  - 正常读取工作区文件与写入 `shellHome` 仍成功。
- **验证命令**：`cd host-go && go test -race -count=1 ./executil && go vet ./executil`

### GAP-02 · 修复 Thinking 档位契约断裂与 `request/header` 不一致

- **归属层**：`host-go/httpapi`、`host-go/ehabi`、`host-go/adapter`、`kernel`
- **相关文件**：[server.go](../../host-go/httpapi/server.go)（`handleSetMode`）、[llm.go](../../host-go/ehabi/llm.go)（`handleLlmCall`）、[adapter.go](../../host-go/adapter/adapter.go)（`BuildBody`）、[runtime.blood](../../kernel/runtime.blood)（构造 `config_json` 与 `header_json` 处）、[profile.json](../../protocol/deepseek/profile.json)
- **现状与风险**：`handleSetMode` 校验并接受 `off`、`low`、`medium`、`high`、`max`、`auto`。`handleLlmCall` 静默用宿主策略里的 `thinking` 覆写请求字段。`adapter.BuildBody` 仅识别 `on` 和 `off`，导致 `low`、`medium`、`high`、`max` 全部被静默丢弃。同时内核将 `"thinkingMode":"auto"` 写死在 `request/header`，使 `request/header` 与 `requestHash` 和实际发出的请求不一致。
- **修复要求**：
  1. 统一 `thinking` 枚举与映射契约（单一事实来源）：明确哪些档位映射为 DeepSeek `{type: "enabled"|"disabled"}`，哪些透传给支持 `reasoning_effort` 的兼容 provider，非法或不支持的档位不得静默失效。
  2. 由内核在回合边界通过 `policy.get` 读取当前 `thinking` 配置并写入 `request/header` 的 `config.thinkingMode`，使 `request/header` 与 `requestHash` 真实反映发出参数；宿主侧不再静默篡改内核声明的 `thinkingMode`（如仍需兜底校验，应对不匹配返回明确错误或仅在旧测试兼容路径明确标注）。
  3. 同步 `desktop` 端 `thinkingLevel` 下拉项（若 UI 暴露了档位），确保每个可选值都能生效。
  4. 补充 `policy/set` 切换 `thinking` 时触发新 `request/header`（`reason: "change"`）并计冷启动的测试。
- **验收标准**：
  - 设置 `thinking` 为 `off`、`on`（或约定档位）时，`request/header` 记录值与实际 HTTP 请求体一致。
  - 不存在“接口返回 200 但请求体静默丢失 `thinking` 字段”的路径。
- **验证命令**：`cd host-go && go test -race -count=1 ./adapter ./ehabi ./httpapi && cd ../kernel && $BLOOD_BIN check . && $BLOOD_BIN test .`

### GAP-03 · 修复 `handleForkSession` 丢失事件元数据

- **归属层**：`host-go/httpapi`（可选联动 `host-go/eventstore`）
- **相关文件**：[server.go](../../host-go/httpapi/server.go)（`handleForkSession`）、[store.go](../../host-go/eventstore/store.go)（`Event` 与 `EventInput`）、[projection.blood](../../kernel/projection.blood)（`parse_surface_op`）
- **现状与风险**：`handleForkSession` 构造 `copied` 切片时只拷贝了 `Type`、`Data`、`Time`，丢弃了 `Ignorable`、`SurfaceOp` 与 `SourceEventSeqs`。内核 `project_log` 在缺失 `surfaceOp` 时默认将其视为 `SurfaceOp.Append`。如果原会话做过上下文压缩（`compaction/summary` 带有 `replace` 范围），Fork 后的子会话会把 `replace` 退化为 `append`，导致已被压缩遮蔽的历史消息重新进入模型上下文。
- **修复要求**：
  1. `handleForkSession` 拷贝事件时完整保留 `Ignorable`、`SurfaceOp` 和 `SourceEventSeqs`。
  2. 核对 `upToSeq` 截断场景：若截断后某 `compaction/summary` 的 `replace` 或 `sourceEventSeqs` 引用超出范围，或 `revert/committed` 与 `revert/staged` 不成对，需定义明确处理策略并在测试中覆盖。
  3. 同步检查会话导出/导入等其他事件复制路径是否同样丢弃了这三个字段。
- **验收标准**：
  - 新增测试：源会话包含带 `surfaceOp: {op:"replace", startSeq, endSeq}` 与 `sourceEventSeqs` 的 `compaction/summary` 及 `ignorable: true` 事件，执行 `POST /sessions/{id}/fork` 后读取子会话事件，三项字段原样保留。
- **验证命令**：`cd host-go && go test -race -count=1 -run TestServerFork ./httpapi`

### GAP-04 · 移除桌面端直调 `git apply --reverse`

- **归属层**：`host-go/httpapi`、`host-go/snapshot`、`clients/desktop`
- **相关文件**：[inspector_pane.dart](../../clients/desktop/lib/features/workbench/presentation/widgets/inspector_pane.dart)（`_revertHunk`）、[server.go](../../host-go/httpapi/server.go)（snapshot / revert 路由）、[ruyi_api_client.dart](../../clients/desktop/lib/core/network/ruyi_api_client.dart)
- **现状与风险**：`_revertHunk` 在 Flutter 客户端直接调用 `Process.start('git', ['-C', widget.workspaceRoot, 'apply', '--reverse', ...])`。这绕过了 Capability Token、事件日志审计、步前后 Shadow-Git 快照、路径收口与 `DryRun`/`Replay` 三模式，并且在连接远程 `ruyi-host` 时无法访问目标工作区。
- **修复要求**：
  1. 在 `host-go/httpapi` 增加受控的 hunk 回滚接口（例如 `POST /sessions/{id}/diff/revert-hunk`），请求包含目标相对路径与 unified diff patch。
  2. 宿主校验路径收口（拒绝 traversal、symlink 逃逸与敏感目录，注意 `httpapi` 不得直接导入 `workspace`，应经由 `snapshot` 或 `ehabi` 服务层实现），操作前后按需要记录审计事件与快照，并在 `DryRun`/`Replay` 模式下拒绝或模拟副作用。
  3. `inspector_pane.dart` 删除 `Process.start('git', ...)` 调用，改为通过 `RuyiApiClient` / `WorkbenchBloc` 调用新接口，成功后刷新 Diff 与事件流。
  4. 同步检查 `clients/desktop/lib/` 中是否还有其他直接修改工作区的 `Process.start`/`Process.run` 调用。
- **验收标准**：
  - `grep -rn "Process\.start\|Process\.run" clients/desktop/lib/features/workbench` 不再出现对 `git` 的写操作调用。
  - `DryRun` 与 `Replay` 模式下调用 hunk 回滚不会修改磁盘文件。
  - 越权路径或非法 patch 返回明确 4xx 错误。
- **验证命令**：`cd host-go && go test -race -count=1 ./httpapi ./snapshot && cd ../tests/go && go test -count=1 ./... && cd ../clients/desktop && flutter analyze && flutter test`

### GAP-05 · 补齐 `lspMgr.Close()` 与 `SKILL.md` 原子写入

- **归属层**：`host-go/cmd/ruyi-host`、`host-go/httpapi`
- **相关文件**：[main.go](../../host-go/cmd/ruyi-host/main.go)（`lspMgr` 初始化处）、[mcp_status.go](../../host-go/httpapi/mcp_status.go)（`SKILL.md` 写入逻辑）
- **现状与风险**：`main.go` 创建 `lspMgr` 后未在退出路径调用 `lspMgr.Close()`，优雅停机（`SIGTERM`）可能遗留温热的 LSP 子进程（对应 `EVOLUTION.md` `[EV-215b]`）。另外 `mcp_status.go` 的 `SKILL.md` 保存分支仍使用固定临时文件名 `skillPath + ".tmp"`，并发保存存在互相覆盖风险（同文件另一处已改为 `os.CreateTemp`）。
- **修复要求**：
  1. 在 `main.go` 中为 `lspMgr` 注册关闭逻辑（`if lspMgr != nil { defer lspMgr.Close() }`），并确认 `sessions.StopAll()` 之后或之前不会出现竞态。
  2. 将 `mcp_status.go` 中的 `skillPath + ".tmp"` 替换为同目录 `os.CreateTemp` + `Chmod(0o600)` + `Write` + `Close` + `Rename`，失败时清理临时文件。
- **验收标准**：
  - `host-go` 收到 `SIGTERM` 时主动清理已启动的 LSP 子进程。
  - `mcp_status.go` 不再出现固定 `.tmp` 文件名拼接。
  - 补一条并发写入或失败清理的单元测试。
- **验证命令**：`cd host-go && go test -race -count=1 ./cmd/ruyi-host ./httpapi && go vet ./...`

---

## P1 核心体验缺口详情

### GAP-06 · 系统提示词注入项目规则与 Skill 目录

- **归属层**：`kernel`、`host-go/ehabi`
- **相关文件**：[runtime.blood](../../kernel/runtime.blood)（`default_system_history_json`）、[sessions.go](../../host-go/ehabi/sessions.go)、[mcp_status.go](../../host-go/httpapi/mcp_status.go)（`skillRoots`、`expandSkillPrompt`）
- **现状与风险**：内核系统提示词写死为 `"You are ruyi."`。没有自动加载工作区 `AGENTS.md` / `CLAUDE.md` 或全局规则，也没有注入操作系统、工作区根路径、当前 git 分支/状态摘要与已启用的 Skill 名称描述清单。模型无法主动发现并使用本地 Skill。
- **修复要求**：
  1. 在宿主初始化会话（`ehabi.initialize`）时返回受体积上限约束的静态上下文片段（工作区根路径、OS/平台、`AGENTS.md` 摘要、已启用 Skill 的 `name` + `description` 索引）。注意遵守单写者原则，由宿主提供内容、由内核将其作为 `system/message` 写入日志。
  2. 定义明确截断上限（例如规则正文总字节上限），并确保不包含 `~/.ruyi/auth.json` 等敏感信息。
  3. 保持前缀缓存友好：仅在新建会话或显式重载规则时重建 `system/message`，不要在每个 `step` 注入动态时间戳或变化字段。
  4. 涉及 `protocol/ehabi/methods.json` 返回字段扩展时，同步更新契约测试。
- **验收标准**：
  - 新会话的 `system/message` 包含工作区 `AGENTS.md` 内容与已启用 Skill 目录。
  - 无 `AGENTS.md` 的工作区行为正常退化且不报错。
  - 连续多轮对话不会重复写入相同的 `system/message` 或意外重置 `seriesId`。
- **验证命令**：`cd host-go && go test -race -count=1 ./ehabi ./httpapi && cd ../kernel && $BLOOD_BIN check . && $BLOOD_BIN test . && cd ../tests/go && go test -count=1 ./...`

### GAP-07 · 原生检索工具与受控联网方案

- **归属层**：`kernel`、`host-go/ehabi`、`host-go/executil`（依赖 `GAP-01`）
- **相关文件**：[runtime.blood](../../kernel/runtime.blood)（`tools_json` 与工具分发）、[tools.go](../../host-go/ehabi/tools.go)、[effects.blood](../../kernel/effects.blood)
- **现状与风险**：内置工具仅有 `read`、`write`、`edit`、`shell`、`question` 及可选 `patch`、`lsp` 和 MCP。缺少原生只读 `list_dir`、`glob`、`grep` 工具，导致模型每次查找文件或搜索代码都要走 `shell` 审批链路。同时 `shell.exec` 强制断网，没有可审批的只读联网工具（`webfetch` / `websearch`）。
- **修复要求**：
  1. 先落地纯只读、路径收口、遵守 `.gitignore` 且结果有字节/条数上限的 `list_dir`、`glob`、`grep` 工具。将其纳入只读工具分类（`is_parallel_read_tool`），支持低摩擦执行与并发。
  2. 若决定提供 `webfetch`，必须独立设计为 `NetFetch` 能力效应，经过 `permission.ask` 审批与单次 Capability Token 校验，禁止私有网段/环回地址（SSRF 防护），并在 `DryRun`/`Replay` 下完整模拟与回放。
  3. 同步更新 `protocol/ehabi/methods.json`、`protocol/rules/effects.json` 与 `tests/go` 契约测试（如保持 EHABI 方法数不变，可通过现有工具分派或先确认 ADR）。
- **验收标准**：
  - 搜索仓库文件与正则匹配不再需要触发 `shell.exec`。
  - 所有检索工具拒绝 traversal、symlink 逃逸和敏感目录（`.git`、`.ssh`、`~/.ruyi` 等）。
  - 若实现 `webfetch`，必须包含 SSRF 负例测试、审批拒绝测试与 Replay 确定性测试。
- **验证命令**：`cd tests/go && go test -count=1 ./... && cd ../host-go && go test -race -count=1 ./ehabi ./workspace && cd ../kernel && $BLOOD_BIN check . && $BLOOD_BIN test .`

### GAP-08 · 并行工具调度支持混合批次只读并发

- **归属层**：`kernel`
- **相关文件**：[runtime.blood](../../kernel/runtime.blood)（`all_parallel_reads` 与 `collect_read_batch`）、[effects.blood](../../kernel/effects.blood)（`is_parallel_read_tool`）
- **现状与风险**：当前只有当同轮全部工具调用都是 `read` 且参数全部解码成功时，才会走并发批处理。只要混入一个 `write`、`edit`、`shell` 或只读 `lsp` 调用，整批调用就会全部串行。
- **修复要求**：
  1. 将调度拆分为连续段批处理：连续的只读无冲突调用（至少涵盖 `read`；如 `GAP-07` 完成则纳入 `glob`/`grep`/`list_dir` 以及只读 `lsp`）合并为一个并发批；遇到写/变更/交互工具（`write`、`edit`、`patch`、`shell`、`question`、`mcp`）时先收敛前序只读批，再严格串行执行变更工具。
  2. 保持不变量 `I9`（冲突写绝不并发）以及 `tool/result` 按原始 `callId` 顺序确定性写入日志。
  3. 对批内触发防死循环 L1 阻断的单项单独返回 `LOOP_TRIPPED`，不拖垮同批其他合法只读调用。
- **验收标准**：
  - 模拟 `[read, read, edit, read, read]` 工具调用时，前两个 `read` 并发、中间 `edit` 串行、后两个 `read` 并发，且日志 `tool/result` 顺序与调用顺序一致。
  - 所有现有 `kernel` 单元测试与宿主实时集成测试通过。
- **验证命令**：`cd kernel && $BLOOD_BIN check . && $BLOOD_BIN test . && cd ../ && make kernel-integration`

### GAP-09 · 打通多模态附件链路

- **归属层**：`clients/desktop`、`host-go/httpapi`、`host-go/ehabi`、`kernel`
- **相关文件**：[composer_bar.dart](../../clients/desktop/lib/features/workbench/presentation/widgets/composer_bar.dart)、[server.go](../../host-go/httpapi/server.go)（`handleAdmitPrompt`）、[extensions.go](../../host-go/httpapi/extensions.go)（`handleValidateAttachment`）、[attachments.go](../../host-go/extensions/attachments.go)、[adapter.go](../../host-go/adapter/adapter.go)（`normalizeMessages`）
- **现状与风险**：桌面端目前只将选中的附件拼接为 `@路径` 纯文本。`POST /sessions/{id}/prompt` 只接受 `text`、`delivery`、`idempotencyKey`。虽然 `extensions.ValidateAttachment` 和 `adapter.go` 的 `image_url`/`file` 序列化已写好，但两者与 prompt 入队、事件日志、内核投影完全断链。
- **修复要求**：
  1. 扩展 `POST /sessions/{id}/prompt` 接收可选 `attachments` 数组（通过 `extensions.ValidateAttachment` 校验 MIME、体积与路径，二进制内容存入 `BlobStore` 并写入 `blob_ref`，禁止在事件 JSON 中塞入大体积 base64）。
  2. 扩展 `user/message` 内容块以保存引用（如 `{type:"image_url", blobHash, mimeType}` 或 `{type:"file", ...}`），并保持 `kernel/projection.blood` 正常投影。
  3. 宿主 `ehabi/llm.go` 在发送给具备视觉能力的 provider 前，按 `blobHash` 从 `BlobStore` 解析为 `data:` URL 或适配器支持的格式；对不支持视觉的模型返回清晰提示或降级文本说明。
  4. 桌面端 `composer_bar.dart` 支持文件选择、拖拽及剪贴板图片粘贴，并以真实附件载荷提交；时间线渲染已上传图片缩略图。
- **验收标准**：
  - 上传 PNG/JPEG 后，`BlobStore` 中存在对应对象、`user/message` 仅存轻引用、实际 LLM 请求体包含合法 `image_url` 内容块。
  - 删除会话时关联的 `blob_ref` 同步清理，GC 行为正确。
  - 非法 MIME 或超限文件被 400 拒绝。
- **验证命令**：`cd host-go && go test -race -count=1 ./extensions ./blob ./adapter ./ehabi ./httpapi && cd ../clients/desktop && flutter analyze && flutter test`

### GAP-10 · Git Worktree 会话隔离

- **归属层**：`host-go/snapshot`、`host-go/httpapi`、`clients/desktop`
- **相关文件**：[shadow_git.go](../../host-go/snapshot/shadow_git.go)、[server.go](../../host-go/httpapi/server.go)（`handleOpenSession` 等）、[sessions_sidebar.dart](../../clients/desktop/lib/features/workbench/presentation/widgets/sessions_sidebar.dart)
- **现状与风险**：多个会话指向同一个 Git 仓库时共享同一工作目录，并发写入会互相覆盖，导致 `STALE_READ` 冲突和 Shadow-Git 恢复基准混乱。
- **修复要求**：
  1. 在 `host-go` 封装 `git worktree add/list/remove`（路径统一收口在受控目录，如 `~/.ruyi/worktrees/<sessionId>` 或仓库约定路径，创建前校验基线是有效 Git 仓库且做好清理与异常回滚）。
  2. `POST /sessions` 支持可选参数决定「使用当前工作区」或「创建独立 Worktree + 分支」。提供查询 worktree 状态（分支、dirty、ahead/behind）与安全移除接口。
  3. 桌面端新建会话弹窗支持切换 Worktree 模式，侧栏与顶栏显示分支徽标与 dirty 状态。
  4. 归档或删除会话时提供可选清理 worktree（有未提交变更时拒绝静默删除）。
- **验收标准**：
  - 两个会话基于同一仓库以 Worktree 模式并行修改同名文件互不干扰，各自 Shadow-Git 快照与 Diff 独立准确。
  - 删除含未提交变更的 worktree 会被拒绝并返回明确状态码。
- **验证命令**：`cd host-go && go test -race -count=1 ./snapshot ./httpapi && cd ../clients/desktop && flutter analyze && flutter test`

---

## P2 生态扩展与发布闸门

### GAP-11 · Extensions 与 Subagents 运行时闭环

- **归属层**：`host-go/extensions`、`host-go/ehabi`、`host-go/httpapi`、`kernel`（依赖 `GAP-06`）
- **相关文件**：[registry.go](../../host-go/extensions/registry.go)、[subagents.go](../../host-go/extensions/subagents.go)、[extensions.go](../../host-go/httpapi/extensions.go)
- **现状与风险**：`GET /extensions` 和 `GET /subagents` 仅做清单扫描与校验，没有任何运行时调用路径。用户在 `~/.ruyi/extensions` 或 `~/.ruyi/subagents` 放置配置后不会产生任何实际效果。
- **修复要求（二选一，需产品负责人先拍板）**：
  - **方案 A（推荐分期实现）**：优先落地只读 `subagent` 工具。子代理独立运行在受限 `MaxSteps`（<= 64）、受限只读工具集（`read`、`lsp`、`glob`/`grep`）下，复用现有 `SessionManager` 与事件日志记录父子会话关联，并在桌面端以可折叠卡片展示进度。`hook` 与自定义 `tool` 扩展留待后续阶段。
  - **方案 B（最小止血）**：若近期不投入子代理运行时，则在相关文档与桌面端 UI 中明确标注为「配置校验预览，运行时暂未启用」，避免用户误以为配置已生效。
- **执行结论（2026-12-30，方案 B）**：按方案 B 收口。新增 [扩展与子代理（配置校验预览）](../user/features/extensions-subagents.zh.md) 并在文档与桌面端插件页明确标注「配置校验预览，运行时暂未启用」；`GET /extensions`、`GET /subagents` 返回 `runtimeEnabled: false`；无任何运行时执行路径。守护测试见 `host-go/httpapi/extensions_preview_test.go` 与 `tests/go/gap11_extensions_preview_test.go`。
- **验收标准**：
  - 选择方案 A 时：父会话能调用只读子代理完成调研并返回摘要，子代理无法越权调用 `write`/`edit`/`shell`，也不得突破硬上限。
  - 选择方案 B 时：文档和 UI 无任何暗示扩展已执行的表述。
- **验证命令**：按所选方案补充 `host-go/extensions`、`host-go/ehabi` 与 `kernel` 集成测试。

### GAP-12 · 桌面原生增强与发布验证闸门

- **归属层**：`clients/desktop`、`.github/workflows`、`docs/gates`、`tests/go`
- **相关文件**：[inspector_pane.dart](../../clients/desktop/lib/features/workbench/presentation/widgets/inspector_pane.dart)、[auth_local_datasource.dart](../../clients/desktop/lib/features/auth/data/datasources/auth_local_datasource.dart)、[pubspec.yaml](../../clients/desktop/pubspec.yaml)、[G1.md](../../docs/gates/G1.md)、[perf.md](../../docs/gates/perf.md)、[project-goals.md](../../docs/governance/project-goals.md)
- **拆分子项（可各自独立认领）**：
  1. **真 PTY 终端**：当前 `_JobsInspector` 使用 280px 高 `SelectableText.rich` + 单行 `TextField` 模拟交互。需先决定是否批准引入纯 Dart `xterm` 依赖；若允许，替换为真终端组件并透传窗口 resize 与按键序列。
  2. **macOS Keychain 凭证存储**：目前 `~/.ruyi/auth.json` 为明文 JSON（`0600`）。建议通过 `MainFlutterWindow.swift` 原生 MethodChannel 接入 Keychain（避免新增第三方依赖），并提供从 `auth.json` 到 Keychain 的兼容读取与迁移策略（同时注意 `ruyi-host` 独立运行时如何读取凭证）。
  3. **Linux G1 探针报告归档**：在 Linux x86-64/arm64 CI 跑通 `probe/run-p0.sh`（配合 `GAP-01` 的 `bwrap` 掩蔽），将生成报告归档到 `docs/gates/`，关闭 [ADR 0002](../adr/0002-macos-first-gate.md) 中的待办。
  4. **性能基准补全**：在 [perf.md](../../docs/gates/perf.md) 补齐 10 万文件 Shadow-Git 步前快照基准，以及 `host-go` 多会话（如 10 个活跃会话）RSS 增量实测，替换历史 Node 24 数据。
  5. **在线 LLM Eval 校准**：在获得 API 预算后执行 24×5 在线评测，更新 `tests/eval/baseline.lock` 与 [project-goals.md](../../docs/governance/project-goals.md)。
  6. **桌面契约测试**：在 `clients/desktop/test/` 新增针对 `host-go` `/openapi.json` 或关键请求/响应 DTO 的自动化契约测试，防止双端字段静默漂移。
- **验收标准**：各子项独立 PR 提交，附带实测输出或 CI 运行链接；若涉及新增依赖（如 `xterm`），需在 PR 说明中获得维护者确认。

---

## 执行记录（2026-12-30）

全部 12 项已处理（11 项完成或按约定收口；GAP-12 仅落地无需外部预算/依赖批准的子项）。验证链：`cd tests/go && go test -count=1 ./...`、`cd host-go && go test -race -count=1 ./...` + `go vet ./...`、`cd kernel && blood check . && blood test .`（51 passed）、`cd clients/desktop && flutter analyze && flutter test`（89 passed）均通过。

- **GAP-01**：`executil` 新增 `SensitiveReadDirs`（`.ssh/.aws/.gnupg/.kube/.config/gcloud` + Ruyi 状态目录 `~/.ruyi`，含 `EvalSymlinks` 规范路径）；macOS Seatbelt `deny file-read*` 覆盖 `~/.ruyi`（若 shellHome 嵌套其中则仅 literal 拒绝 `auth.json`/`sessions.db`）；Linux `bwrap` 在根/工作区 bind 后对存在的敏感目录追加 `--tmpfs` 掩蔽。平台边界写入 [approvals-sandbox.zh.md](../user/features/approvals-sandbox.zh.md)。实测试 `cat <HOME>/.ruyi/auth.json` 被拒且无内容泄漏。
- **GAP-02**：`provider/thinking.go` 为单一事实来源（`auto,off,on,low,medium,high,max`）；`adapter.BuildBody` 经 `ResolveThinking` 映射 `off→disabled`、`on/low/medium/high/max→enabled`、`auto→省略`，支持 `reasoning_effort` 的 provider 透传，不再静默丢档位；`ehabi.llm` 删除宿主静默覆写，仅校验内核声明枚举；内核通过 `policy.get` 在回合边界读取 `thinking` 写入 `request/header.config.thinkingMode`；`policy.get` 协议与契约测试同步；真内核 e2e 验证 `policy/set thinking=high` 触发 `request/header reason=change startsSeries=true` 且实发 HTTP body 含 `thinking:{type:"enabled"}`。
- **GAP-03**：`handleForkSession` 保留 `Ignorable/SurfaceOp/SourceEventSeqs`；`upToSeq` 截断若切开 `compaction/summary` 的 `replace` 区间返回 `409 FORK_CUT_CONFLICT`；孤立 `revert/staged` 无害已测试固定；导出等其它复制路径核对无丢字段。
- **GAP-04**：新增 `POST /sessions/{id}/diff/revert-hunk`（`snapshot.RevertHunk`：`safeRelPath` + 敏感目录/符号链接/traversal 拒绝，`git apply --reverse`，DryRun/Replay 仅 `--check` 不写盘），追加新事件 `revert/hunk`（`protocol/events/catalog.json` 同步）；`inspector_pane.dart` 删除 `Process.start('git', ...)` 改走 `WorkbenchBloc` → `RuyiApiClient`；workbench 内已无 git 的 `Process.start/run`。
- **GAP-05**：`main.go` 注册 `defer lspMgr.Close()`（SIGTERM 后向 LSP 子进程发送 shutdown/exit 并回收）；`mcp_status.go` 的 `skillPath + ".tmp"` 改为 `writeSkillFileAtomic`（同目录 `os.CreateTemp` + `Chmod(0600)` + `Write` + `Close` + `Rename`，失败清理）；补并发写入与 SIGTERM 端到端测试。
- **GAP-06**：`ehabi.initialize` 返回 `systemContext`（8 KiB 上限：workspaceRoot、OS/ARCH、`AGENTS.md`/`CLAUDE.md` ≤4 KiB 且拒绝 symlink、enabled Skill 的 name+description ≤2 KiB，无时间戳）；内核在会话首回合写入含该上下文的 `system/message`，后续回合与前缀缓存稳定；`protocol/ehabi/methods.json` 与契约测试同步。未新增显式规则重载控制（重建需新会话）。
- **GAP-07**：新增只读 `list_dir`/`glob`/`grep` 工具（`workspace/search.go` 实现，遵守 `.gitignore` 与字节/条数上限，跳过 `.git`/`.ssh` 等敏感目录与 symlink 逃逸；经 `fs.read` 多路复用 `op` 分派，`effects.blood` 归为并行只读工具并接入混合批次）。`webfetch` 已于迭代 51 落地：NetFetch 效应、一次性 token、审批与 savedRule、SSRF 防护、DryRun/Replay 与 Blob spill，默认通过 `enableWebfetch` / `--enable-webfetch` 关闭。
- **GAP-08**：`runtime.blood` 用 `parallel_run_end` 规划连续只读段并发执行、写/变更/交互工具严格串行边界，保持 `I9` 与 `callId` 顺序，L1 触发项单独返回 `LOOP_TRIPPED` 不拖垮同批；新增 4 个 planner 单测与真内核混合批次 e2e。
- **GAP-09**：`POST /sessions/{id}/prompt` 接受 `attachments`（经 `extensions.ValidateAttachment` 校验 MIME/大小/路径，二进制入 `BlobStore`，事件日志只存 `blobHash` 轻引用）；`user/message` 内容块携带 `image_url`/`file` 引用，内核投影保留；`ehabi.llm` 发送前按 `blobHash` 解析为 `data:` URL（不支持视觉的模型降级说明）；桌面端 composer 支持选择/粘贴图片并提交真实载荷、时间线渲染缩略图；删会话时 blob 清理已覆盖。
- **GAP-10**：`snapshot/worktree.go` 封装 `git worktree add/list/remove`（受控目录 `~/.ruyi/worktrees/<sessionId>`，基线校验与异常回滚）；`POST /sessions` 支持 `worktree`/`worktreeBase`，新增 `GET /worktrees`、`GET /sessions/{id}/worktree`、`POST /sessions/{id}/worktree/remove`；归档/删除会话可 `cleanupWorktree`，有未提交变更时拒绝；桌面端新建会话弹窗支持 Worktree 模式，侧栏/顶栏显示分支徽标与 dirty 状态；两会话隔离与各自 Shadow-Git 独立已测试。
- **GAP-11**：按方案 B 收口，见上方执行结论。
- **GAP-12**：
  - 已落地：桌面 OpenAPI 契约测试（`clients/desktop/test/openapi_contract_test.dart` + 固定 fixture，`host-go/httpapi/openapi_contract_test.go` 校验 fixture 与当前服务一致）；100k 文件 Shadow-Git 步前快照基准（`host-go/snapshot/shadow_git_100k_test.go`，opt-in `RUYI_BENCH_100K=1`；实测 warm p50 313 ms / p95 1203 ms、cold 172.5 s，已如实写入 [perf.md](../gates/perf.md) 并标注超出 150 ms 预算为后续性能项）；host-go 10 会话 RSS 实测（`host-go/httpapi/rss_bench_test.go`，opt-in `RUYI_BENCH_RSS=1`；+0.336 MB/会话，远低于 50 MB/会话预算）；Linux G1 probe 脚本补充 `bwrap --tmpfs` 掩蔽断言，并在 [G1.md](../gates/G1.md) 如实写明需 Linux runner 产出 `G1-linux-*.md`（workflow `p0-probes.yml` 已就绪，本机 macOS 无法生成）。
  - 未做（需外部条件，已在文档标注）：真 PTY 终端（需批准引入 `xterm` 依赖）、macOS Keychain 原生桥接迁移（未获依赖/产品决策）、在线 24×5 LLM Eval（需 API 预算）、Linux CI 实跑报告（需 Linux runner）。

## 基线核对说明（已修复，无需重复派单）

以下问题曾出现在早期审计文档（如 [desktop-competitive-gap-analysis.md](./desktop-competitive-gap-analysis.md) 或 [2026-12-29-workspace-code-review-round2.md](./2026-12-29-workspace-code-review-round2.md)）中，但在当前 HEAD `3c799bc` 已核实修复。

- [MainFlutterWindow.swift](../../clients/desktop/macos/Runner/MainFlutterWindow.swift) 已实现 `UNUserNotificationCenterDelegate`、前台抑制通知、点击通知回跳会话、`setFrameAutosaveName` 窗口尺寸持久化、全局热键与 `ruyi://` 深链。
- [package-macos-desktop.sh](../../scripts/package-macos-desktop.sh) 已改为临时 keychain + `notarytool store-credentials`，不再使用失效的 `@env:` 前缀。
- [main.go](../../host-go/cmd/ruyi-host/main.go) 已接入 `mcpMgr` 与 `lspMgr`（仅剩 `GAP-05` 的 `lspMgr.Close()`）。
- [timeline_pane.dart](../../clients/desktop/lib/features/workbench/presentation/widgets/timeline_pane.dart) 已支持 GFM 表格、Mermaid 流程图子集与基础 `_highlightCode` 语法着色。
