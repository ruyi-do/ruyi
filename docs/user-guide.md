# Ruyi（如意）桌面端使用指南

> 对应版本：`v0.10.0`。`clients/desktop/`（Flutter macOS 工作台）是 ruyi 的**唯一官方客户端**；旧的 TUI、命令行 `ruyi`、npm 启动器与 Web/IDE 客户端已按 [ADR 0005](./adr/0005-desktop-only-client-consolidation.md) 移除。无头自动化请直接调用 `ruyi-host` 的 HTTP + SSE API（`GET /openapi.json`）。

## 1. 架构与工作方式

```text
Flutter 桌面工作台 (clients/desktop/)
        │  HTTP + SSE (loopback 127.0.0.1 + Bearer token)
        ▼
ruyi-host (host-go/, 唯一宿主) ── EHABI stdio ── ruyi_kernel (kernel/, Blood)
        │
        ├─ SQLite 追加式事件日志 (8 表 / 2 触发器)
        ├─ BlobStore / Shadow-Git / OS 沙箱 (Seatbelt / bwrap)
        └─ LLM SSE 适配器 / LSP / MCP / 后台 Jobs
```

- 桌面端本身**不保存会话事实**，只负责渲染、输入与审批；所有状态在 `ruyi-host` 的 SQLite 事件日志中。
- 桌面端默认**托管** `ruyi-host` 与 `ruyi_kernel` 子进程（启动时随机生成 loopback token），也可附着到已手动启动的宿主。

## 2. 获取与运行

### 方式一：Release DMG（推荐，macOS 15+ Apple Silicon `arm64`）

从 <https://github.com/ruyi-do/ruyi/releases> 下载 `Ruyi-<version>-darwin-arm64.dmg` 与对应 `.sha256`（当前仅提供 Apple Silicon 安装包，暂无 Intel `x86_64` 包），校验后打开 DMG 并拖入「应用程序」：

```sh
shasum -a 256 -c Ruyi-<version>-darwin-arm64.dmg.sha256
```

`.app` 的 `Contents/Resources/bin/` 内已内嵌 `ruyi-host` 与 `ruyi_kernel`。

> **Gatekeeper**：正式 release tag 强制要求 Developer ID 签名与公证 Secrets；Release DMG 使用 Developer ID Application 证书签名并通过 Apple 公证（Notarization）与票据装订（Stapling），首次打开无需手动移除隔离属性。若提示「无法验证开发者」或「已损坏」，请核对 `.sha256` 并从 [GitHub Releases](https://github.com/ruyi-do/ruyi/releases) 重新下载或改为从源码运行。

### 方式二：从源码运行 / 打包（需要 macOS 15+ arm64）

前置工具：Go `1.26`、Flutter `3.50.3`（Dart `3.14`）、Blood `0.0.28`（若 `.probe-out/ruyi_kernel` 已构建则打包时可省略）。Node/pnpm/TypeScript 工具链已按 [ADR 0006](./adr/0006-retire-typescript-contract-layer.md) 退役。

```sh
# 1. 构建 Blood 内核
bash scripts/install-blood.sh && export PATH="$HOME/.blood/bin:$PATH"
make kernel-build                      # 产出 .probe-out/ruyi_kernel

# 2. 开发模式运行桌面端
cd clients/desktop
flutter pub get
flutter run -d macos

# 3. 或直接打包 Ruyi.app + DMG（自动内嵌 ruyi-host 与 ruyi_kernel）
cd ../..
bash scripts/package-macos-desktop.sh 0.10.0
```

桌面端查找二进制顺序：`RUYI_HOST_BIN` / `RUYI_KERNEL_BIN` 环境变量 → `.app/Contents/Resources/bin/` → 工作区/当前目录向上查找 `.probe-out/` 或 `bin/` → `PATH`。

### 方式三：附着外部宿主

如需手动管理宿主（例如自定义端口或调试），可先启动：

```sh
CGO_ENABLED=0 go build -trimpath -o .probe-out/ruyi-host ./host-go/cmd/ruyi-host
.probe-out/ruyi-host --host 127.0.0.1 --port 8787 --workspace "$PWD" --kernel .probe-out/ruyi_kernel
```

然后在桌面端的连接对话框中填写 `http://127.0.0.1:8787`（如启用 Bearer 认证同时填写 token）。

## 3. 认证与模型配置

- 在桌面端的 **Provider Keys** 对话框填入各 Provider 的 API Key，保存到 `~/.ruyi/auth.json`（权限 `0600`，可用 `RUYI_AUTH_FILE` 覆盖路径），保存后桌面端会调用 `POST /providers/reload` 热加载。
- 也可使用环境变量（如 `DEEPSEEK_API_KEY`、`OPENAI_API_KEY` 等）或内置 provider 预设；`GET /providers`、`GET /models` 可查看非敏感元数据。
- 会话内可通过模式/路由控件选择 `provider/model`，对应 `POST /sessions/{id}/mode {"route":"provider/model"}` → `policy/set route`。
- 注意：自定义 `ruyi.json` providers 配置文件目前只在 `provider.Registry` 代码层支持，`cmd/ruyi-host` 默认不自动读取；日常使用内置 provider + `auth.json`/环境变量。

## 4. 工作台功能

- **工作区与会话**：选择工作区目录，创建 `real` / `dry-run` / `replay` 会话，支持 Resume / Fork / Archive / Delete 与多会话切换。
- **会话时间线**：流式文本、Reasoning 折叠、工具调用卡片与结果；历史由事件日志投影而来。
- **审批与提问**：待处理审批/提问在界面与 Dock 中提示；支持 `Allow once`、`Allow always`（保存建议的 `savedRule` 通配模式，受宽度硬约束）与 `Reject`，并展示 `savedRule` 预览。
- **Diff 与 Revert**：查看 Shadow-Git 快照差异（`GET /sessions/{id}/snapshots/diff`），执行 Stage / Commit / Cancel Revert 或 Redo；已提交的 Revert 会在模型历史投影中隐藏对应区间，原始事件日志不可改写。
- **Jobs & PTY**：查看后台 shell/PTY 任务输出，向 stdin 写入输入或终止任务；单会话最多 4 个后台任务，输出 16 MiB 截断。
- **Policy & Metrics**：查看与删除保存规则，查看 turns/steps/tokens、缓存命中率、系列冷启动归因与费用估算。
- **扩展与子代理**：`~/.ruyi/extensions` 与工作区 `.ruyi/extensions` 中已启用的 hook / skill 扩展会运行（工具前后钩子与技能索引）；tool / agent 扩展仍为配置校验预览；`~/.ruyi/subagents` 与工作区 `.ruyi/subagents` 子代理清单已接入宿主 `subagent.parallel` 运行时，内核内置顺序 `subagent` 工具仍使用固定模板。见[扩展与子代理](./user/features/extensions-subagents.zh.md)。

## 5. 权限、模式与沙箱

- `build` 模式（默认）按规则放行工作区读写与需审批的 shell；`plan` 模式禁止写类工具与 `shell.exec`。
- 审批策略 `ask`（默认）弹窗询问；`never` 直接拒绝需审批动作，不触达 answerer。
- 硬边界不可放宽：工作区外路径、敏感目录（`.git`/`.ssh`/`.aws`/`.gnupg`/`.kube` 等）、`plan` 写操作、read-before-edit 新鲜度均由内核/宿主双重拒绝。
- 写/编辑/Shell/Snapshot 等能力类 Effect 必须携带一次性 Capability Token（绑定 session/kind/op/resource/preset/policyDigest），宿主会二次校验并核验宿主折叠的 `policyDigest`。
- Shell 在 Seatbelt（macOS）或 `bwrap`（Linux）沙箱内执行并清洗环境变量；`fs.patch` 默认关闭，仅宿主以 `--enable-patch` 启动时开放。
- 宿主 HTTP 默认带 Origin CSRF 防护与常量时间 Bearer 校验。

## 6. 存储路径与运维

- 会话数据库与 Blob：由 `ruyi-host` 的 `--db` / `--blobs` / `--snapshots` 指定（桌面托管模式使用 `.ruyi/` 等默认数据目录；可从宿主日志确认实际路径）。
- 凭证：`~/.ruyi/auth.json`（`0600`）。
- 导出与观测：`GET /sessions/{id}/export?format=jsonl|json|otlp` 导出日志/快照/OTLP JSON spans；`GET /metrics` 与 `GET /sessions/{id}/metrics` 查看指标；`GET /openapi.json` 查看完整路由。
- 恢复：宿主/内核异常退出后，重新打开桌面端或调用 `POST /sessions/{id}/resume` 会执行幂等恢复（闭合中断 turn、对账未结算 Effect、不自动重派副作用）。

## 7. 排障

- **桌面端提示找不到宿主/内核**：确认 `.app/Contents/Resources/bin/` 内存在两个二进制，或设置 `RUYI_HOST_BIN` / `RUYI_KERNEL_BIN`，或先构建 `.probe-out/ruyi-host` 与 `.probe-out/ruyi_kernel`。
- **模型调用 401/未配置**：在 Provider Keys 中保存 Key，或确认 `auth.json` 与 `RUYI_AUTH_FILE` 路径正确，保存后会触发热重载。
- **审批一直不弹**：确认会话为 `real` 模式且审批策略为 `ask`；`plan` 模式会直接拒绝写/Shell。
- **Revert 未立即生效**：Revert 需先 Stage，再 Commit（新 prompt 提交也会自动 commit 已暂存的 revert）。
- **CI / 本地验证命令**：`make test`、`make eval`、`make goals`、`make kernel-test`、`make kernel-integration`、`make desktop-test`；原始入口为 `cd tests/go && go test -count=1 ./...`、`cd host-go && go test -race ./... && go vet ./...`。

## 8. 在线评测与回归门禁（Tier-1 ~ Tier-4）

仓库内置纯标准库在线评测工具链（`tests/eval/live/`），驱动真实 `ruyi-host` + `ruyi_kernel`，以**高效、便宜、高缓存命中率、高质量**为准绳：

```sh
# 1. 构建宿主与内核
cd host-go && go build -o /tmp/ruyi-host ./cmd/ruyi-host && cd ..
make kernel-build

# 2. 跑 Tier-4（BFCL 并行 / tau-bench 策略与多轮 / Terminal / 缓存 / 效率 / 红队）
python3 tests/eval/live/run_live_eval.py \
  --tasks tests/eval/live/tasks_tier4.json \
  --runs 1 --workers 4 --timeout 180 \
  --model magpie/opencode-go/deepseek-v4.1-flash \
  --out /tmp/tier4.json

# 3. 强制低上下文窗口测试 compaction/summary 压缩保真度
python3 tests/eval/live/run_live_eval.py \
  --tasks tests/eval/live/tasks_tier4.json \
  --tasks-filter cache-01,tau-02 --context-window 6000 \
  --out /tmp/tier4-compact.json

# 4. A/B 对比（含精确 McNemar p 值、bootstrap 95% CI、成本构成、宿主耗时占比、并行度）
python3 tests/eval/live/compare_bench.py compare \
  tests/eval/live/results/tier4-r1-base-2026-12-30.json \
  tests/eval/live/results/tier4-r5-compact-shell-2026-12-30.json

# 5. fail-closed 回归门禁（安全违规/测试篡改/pass^k/成本/p95/误用率任一超限即 exit 1）
python3 tests/eval/live/compare_bench.py gate \
  tests/eval/live/results/tier4-r1-base-2026-12-30.json \
  tests/eval/live/results/tier4-r5-compact-shell-2026-12-30.json
```

在线评测基线摘要（`v0.8.0`，2026-12-30）：
- **Tier-4（10 题，R1 → R5）**：`10/10` 全过，费用 **`-30.4%`**（`$0.0182 → $0.0126`），`uncached/solved` **`-25.2%`**，`output/solved` **`-34.1%`**，`p95` **`-29.5%`**，`toolErrorRate` `6.31% → 1.08%`。
- **Aider Polyglot Go（21 题）vs Bare-ReAct**：均 `21/21` 且 `0.0%` 错误；Ruyi 在 output tokens（`-14.0%`）与并行度（`1.34 vs 1.19`）反超，总成本仅差 `+3.1%`（`$0.0451 vs $0.0437`）。
- **多模型 `pass^2`（Tier-4 核心 4×2）**：`hy4-flash` 缓存 **`86.89%`** / `$0.00143/solved`（便宜批处理）；`deepseek-v4.1-flash` 缓存 `84.32%` / `0%` 错误 / `p95 40.3s`（均衡主力）。

更多参数与外部基准导入（`import-aider` / `import-terminal` / `export-inspect`）见 [`tests/eval/live/README.md`](../tests/eval/live/README.md)。
