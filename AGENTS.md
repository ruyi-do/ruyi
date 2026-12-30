# AGENTS.md

文档写作规范见 [docs/AGENTS.md](docs/AGENTS.md)；架构硬规则见 [CONTRIBUTING.md](CONTRIBUTING.md)；设计原则见 [docs/governance/design-principles.md](docs/governance/design-principles.md)。

## 工具链与命令
- 三工具链、零 Node：Blood 内核 `kernel/`，Go 宿主 `host-go/` + 守卫 `tests/go/`，Flutter 桌面端 `clients/desktop/`。禁止新增 Node/pnpm/TypeScript 文件或清单。
- 检查链（快 → 慢）：`cd tests/go && go test -count=1 ./...` → 定向包测试 → `make test` / `make desktop-test` / `make eval` / `make goals`。
- 本机工具：Go `go`（非交互 shell 常在 `/usr/local/go/bin/go`），Blood `BLOOD_BIN`（默认 `blood`，本机 `~/.blood/bin/blood`），Flutter `flutter`（本机 `~/fvm/default/bin/flutter`）；`github.com` 若遇 HTTP/2 或空响应，可设 `https_proxy=http://127.0.0.1:7890 http_proxy=http://127.0.0.1:7890 all_proxy=http://127.0.0.1:7890`。

## File-Scoped Commands
| 任务 | 命令 |
| :--- | :--- |
| Go 单包测试 | `cd host-go && go test -race -count=1 -run TestName ./httpapi` |
| Go vet | `cd host-go && go vet ./httpapi` |
| 契约/不变量/架构/原则测试 | `cd tests/go && go test -count=1 -run TestName ./...` |
| Blood 检查与测试 | `cd kernel && $BLOOD_BIN check . && $BLOOD_BIN test .` |
| Flutter 静态分析 | `cd clients/desktop && flutter analyze lib/features/workbench` |
| Flutter 单测文件 | `cd clients/desktop && flutter test test/widget_test.dart` |

## 仓库硬约束
- 唯一官方客户端是 `clients/desktop/`；不得恢复 `host/`、`clients/tui`、`clients/cli`、`clients/web-ide` 或 npm 分发（ADR 0005/0006）。
- 会话事实仅存于 `host-go` 的 SQLite 追加式事件日志；客户端无本地会话数据库，仅通过 loopback HTTP + SSE 读取，且不新增 `sqflite`/`drift`/`isar`/`hive`。
- 状态机与策略在 `kernel/`，OS/沙箱/落盘在 `host-go/`，仅通过 EHABI v1（21 方法）stdio NDJSON 通信；核心不得含模式分支（Real/DryRun/Replay 靠宿主切换绑定），不得直连 OS。
- `policyDigest` 归宿主、`requestHash` 归内核（ADR 0007）；不引入跨语言 canonical JSON 契约。
- 安全下限不可放宽：审批 fail-closed、Capability Token 单次使用、路径收口与敏感目录（`.git`/`.ssh`/`.aws`/`.gnupg`/`.kube`）拒绝、硬上限（64 步、4 后台任务、16 MiB 帧等）不可被配置或插件覆写。
- 不新增第三方依赖；改动行为时同步拥有该事实的文档（One Home Per Fact）并运行对应守护测试；涉及协议/事件目录/EHABI schema 时同步 `protocol/` 与 `tests/go` 契约测试。
- 环境变量与路径统一 `~/.ruyi/`（凭证 `auth.json` 权限 `0600`）；版本以根目录 `VERSION` 为准。
- macOS Seatbelt 写白名单路径必须经 `filepath.EvalSymlinks` 归一化（如 `/private/var/folders/...`），非 PTY shell 也需放行 `(literal "/dev/null")` 与可写 `TMPDIR`（避免 Go 构建缓存/工具报错）。
- 文件写工具（`fs.write`、`fs.edit`）在 `AtomicWrite` 成功后必须刷新 `fs/observed`，避免紧随其后的 `fs.edit` 误报 `STALE_READ`。
- 在线评测与优化以**高效、高质量、低费用**为准绳（用法见 `tests/eval/live/README.md`）：改动内核/宿主/prompt 后优先用 `compare_bench.py compare|gate` 验证 `pass^k`、`toolErrorRate`、成本与 `p95` 延迟无退化。

## Commit Attribution
- 使用 Conventional Commits（如 `feat(desktop): ...`、`fix(host-go): ...`、`docs: ...`）。
- 仓库许可 `MITNC-1.0`，参考 [EVOLUTION.md](EVOLUTION.md)：AI 提交不得附加 `Co-Authored-By`（尤其 Claude）trailer。

## Release & CI
- `release.yml` 使用 `runs-on: macos-latest`（避免拥堵的 `macos-15`；`macos-14` 已退役）；`macos-ci.yml` 不监听 `v*.*.*` 标签，避免重复排队。
- `scripts/package-macos-desktop.sh` 在未配置公证 Secrets 时自动跳过公证并继续打包发布（仅当显式设置 `REQUIRE_NOTARIZATION=1` 时强制要求）。
- 发版需同步更新 `VERSION`、`docs/README.md`、`docs/index.html`、`docs/user-guide.md`、`host-go/adapter/adapter.go`、`host-go/ehabi/server.go`、`host-go/httpapi/server.go`，然后打 `vX.Y.Z` 标签推送 `origin main vX.Y.Z`。
