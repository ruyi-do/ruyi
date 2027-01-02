# AGENTS.md

文档规范见 [docs/AGENTS.md](docs/AGENTS.md)；架构硬规则见 [CONTRIBUTING.md](CONTRIBUTING.md)；设计原则见 [docs/governance/design-principles.md](docs/governance/design-principles.md)。

## 工具链与命令
- 本机路径：Go `/usr/local/go/bin/go`（非交互 shell 备用），Blood `BLOOD_BIN`（默认 `blood`，本机 `~/.blood/bin/blood`），Flutter `~/fvm/default/bin/flutter`。
- 若 `github.com` 遇 HTTP/2 或空响应，设 `https_proxy=http://127.0.0.1:7890 http_proxy=http://127.0.0.1:7890 all_proxy=http://127.0.0.1:7890`。

| 任务 | 命令 |
| :--- | :--- |
| 契约/架构/规则守护 | `cd tests/go && go test -count=1 ./...` |
| Go 单包测试 | `cd host-go && go test -race -count=1 -run TestName ./httpapi` |
| Go vet | `cd host-go && go vet ./httpapi` |
| Blood 检查与测试 | `cd kernel && $BLOOD_BIN check . && $BLOOD_BIN test .` |
| Flutter 分析 / 单测 | `cd clients/desktop && flutter analyze lib/features/workbench && flutter test test/widget_test.dart` |

## 仅人工判断的规则
- 架构、零 Node、无本地 DB、EHABI、安全下限、Seatbelt、版本同步与 CI runner 规则已由 `tests/go/` 和 `host-go/` 测试守卫，勿删改或放宽。
- 改动行为时同步拥有该事实的文档（One Home Per Fact）；改动内核/宿主/prompt 后优先用 `tests/eval/live/compare_bench.py compare|gate` 验证 `pass^k`、`toolErrorRate`、成本与 `p95` 无退化。
- 发版流程：更新 `VERSION` 与 `TestDocsVersionMatchesVERSION` 覆盖的全部文件（含用户文档与 `openapi.json`）；跑 `git grep "<旧版本>"` 确认无残留、`UPDATE_OPENAPI_GOLDEN=1 go test -run TestOpenAPIGoldenMatchesDesktopFixture ./httpapi`（在 `host-go/`）刷新 golden，并通过 `cd tests/go && go test -count=1 ./...` 后，再打 `vX.Y.Z` 标签推送 `origin main vX.Y.Z`。

## Commit Attribution
- 使用 Conventional Commits（如 `feat(desktop): ...`、`fix(host-go): ...`、`docs: ...`）。
- 禁止附加 `Co-Authored-By`（尤其 Claude）trailer（许可 `MITNC-1.0`）。
