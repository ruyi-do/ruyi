# Workspace 代码审查报告（第二轮修复复核 · 2026-12-29）

> **审查时间**：2026-12-29 16:22–16:45（Asia/Shanghai）
> **文档落盘时间**：2026-12-29 16:46（Asia/Shanghai）
> **审查方式**：Open Code Review 委托模式（delegation），主审复核 + 关键点实测验证
> **审查基线**：commit `15fdf23`（`fix(desktop,host-go,ci): Resolve critical and high review findings`，等价于相对 `decaa66` 的 11 个可审文件修复 diff）；问题行号以 `15fdf23` 的文件为准
> **后续说明**：审查完成后仓库继续推进到 `7775efe`（视觉层级润色提交）及新的工作区 UI 改动；那些改动不在本报告范围内，行号可能随之后提交变化
> **相关文档**：[第一轮审查报告](./2026-12-29-workspace-code-review.md)
> **文档状态**：一次性审查快照；只记录问题与行为变化，不包含修复

## 一、覆盖与基线验证

- 审查模式：delegation（OCR 委托模式）
- 范围：workspace（相对 `HEAD` 的增量，即本轮修复改动）
- 预览：`total_files=12`，`reviewable_files=11`，`excluded_files=1`（[security_review_test.go](../../host-go/httpapi/security_review_test.go) 因 `default_path` 排除）
- 覆盖：`reviewed_files=11`，`skipped_files=0`，`coverage_rate=11/12=91.7%`（**可审文件 11/11 = 100%**）
- 结果：**1 high / 1 medium / 7 low**
- 基线验证：`go build ./...`、`go vet ./...`、`go test -count=1 ./...` 全部通过；`flutter analyze lib/ test/review_fixes_test.dart` 无问题；`flutter test` 全部通过（69 项）。
- 关键实测：临时组件探针验证了 pending 状态下 `Flexible` + `Center` 的实际尺寸（探针文件已删除，结果见 medium 项）。

## 二、本轮修复核验（已确认有效）

- **critical 已修复**：`stageRevert` 现在把 `paths` 放进请求体（[workbench_repository_impl.dart:307](../../clients/desktop/lib/features/workbench/data/repositories/workbench_repository_impl.dart)），并新增了通过的回归测试（[review_fixes_test.dart:14–38](../../clients/desktop/test/review_fixes_test.dart)）。
- **多选问答契约已修复**：`_selected.join(', ')` 发单个字符串（[interaction_dock.dart:384](../../clients/desktop/lib/features/workbench/presentation/widgets/interaction_dock.dart)）。
- **凭据外发已修复**：`/providers/test` 仅在 `baseUrl` 与配置的 provider base 同源时才注入存储 key/headers，并校验 scheme、限制跨源重定向（[providers_probe.go:36–80](../../host-go/httpapi/providers_probe.go)）。
- **MCP env/headers 泄露已修复**：响应现在只返回 `envKeys`/`headerKeys` 键名，不再返回值（[mcp_status.go:25–26](../../host-go/httpapi/mcp_status.go)、[127–128](../../host-go/httpapi/mcp_status.go)）；`/mcp/reload` 失败现在返回 502 并带 `reloadError`（[171–183](../../host-go/httpapi/mcp_status.go)）。
- **技能编辑/删除主路径已修复**：PUT 支持 `path`/`root`、保留 frontmatter 其它字段并以临时文件+rename 写入；DELETE 支持 `?path=`（[mcp_status.go:558–690](../../host-go/httpapi/mcp_status.go)；[plugins_view.dart:291–292](../../clients/desktop/lib/features/plugins/presentation/widgets/plugins_view.dart)、[319–322](../../clients/desktop/lib/features/plugins/presentation/widgets/plugins_view.dart)）。
- **会话切换 trust/plan 泄漏已修复**：`_CachedSessionView` 现已保存并在切回时恢复 `trustByTurn`/`planSteps`（[workbench_bloc.dart:122](../../clients/desktop/lib/features/workbench/presentation/bloc/workbench_bloc.dart)、[408–409](../../clients/desktop/lib/features/workbench/presentation/bloc/workbench_bloc.dart)）。
- **工作流密钥级别已修复**：签名/公证 secret 已移到所需步骤的 `env:`；已核对 GitHub Actions runner 顺序（step env 在 `if` 之前合并，[StepsRunner.cs](https://github.com/actions/runner/blob/main/src/Runner.Worker/StepsRunner.cs)），因此 [release.yml:63–86](../../.github/workflows/release.yml) 的 `if: env.MACOS_CERT_P12 != ''` 可正常判断。
- **嵌套框架重签已补上**（[package-macos-desktop.sh:73–95](../../scripts/package-macos-desktop.sh)）；流式输出已改为有界可滚动区域（但见 low 项）。

## 三、问题清单

### HIGH

#### [scripts/package-macos-desktop.sh:101–107](../../scripts/package-macos-desktop.sh) — `notarytool` 不支持 `@env:`，Apple ID 公证会恒失败（401）

修复上一轮 argv 密码问题时改成了：

```sh
xcrun notarytool submit "$DMG_OUT" \
  --apple-id "$APPLE_ID" --team-id "$APPLE_TEAM_ID" \
  --password "@env:APPLE_APP_PASSWORD" --wait
```

但 `@env:` 是 `altool` 的前缀，**`notarytool` 不识别**，会把字面量 `@env:APPLE_APP_PASSWORD` 当作密码提交。本地 `xcrun notarytool submit --help` 只接受 `--password <password>`；真实失败案例见 [chromaglass#1482](https://github.com/jstevoh/chromaglass/pull/1482)（2026-12-12，Apple notary 返回 `401 Invalid credentials`，因为 `@env:` 被当字面密码发送）。

- **触发**：CI 配置了 `APPLE_ID`/`APPLE_TEAM_ID`/`APPLE_APP_PASSWORD`（当前 [release.yml:80–86](../../.github/workflows/release.yml) 正是这样传的）→ 打包步骤的公证必定失败，Release 流水线被阻断。
- **修复**：改用 `notarytool store-credentials` 写入临时 keychain + `--keychain-profile`（推荐），或使用 App Store Connect API key（`--key / --key-id / --issuer`）；如果退化为 `--password "$APPLE_APP_PASSWORD"` 至少功能可用，但仍有 argv 暴露问题，需明确权衡。
- `category: bug` · `severity: high` · `start_line: 101` · `end_line: 107`

### MEDIUM

#### [workbench_page.dart:826–830](../../clients/desktop/lib/features/workbench/presentation/pages/workbench_page.dart) — 有待审批/提问时主布局仍被平分，时间线仍只剩半屏

空闲态布局已修好，但 `hasPending == true` 时仍把 [InteractionDock](../../clients/desktop/lib/features/workbench/presentation/widgets/interaction_dock.dart) 包在 `Flexible(fit: FlexFit.loose)` 中。`InteractionDock` 外层的 `Center` 在高度有界时会扩展到可用最大高度（Flutter `RenderPositionedBox` 行为），所以它的 flex 份额仍被完整占用。

- **实测**：用组件探针在 1000px 内容高度、100px 审批卡片下测得 `timeline=475px, dock=475px, card=100px`——审批卡片居中在 475px 的空白区域里，时间线仍只剩一半。
- **修复**：不要用 `Flexible` 包 `InteractionDock`；直接作为 Column 非弹性子项（其内部 Container 已有 `maxHeight: 280 + SingleChildScrollView`，非弹性下会按内容收缩）。若保留 Flexible，把 Dock 外层改成 `Align(heightFactor: 1)` 之类可 shrink-wrap 的结构。
- 现有 `widget_test.dart` 只断言 980x640 无 overflow，没有断言时间线/审批区高度，因此未拦住此问题。
- `category: bug` · `severity: medium` · `start_line: 826` · `end_line: 830`

### LOW

- **[timeline_pane.dart:322–340](../../clients/desktop/lib/features/workbench/presentation/widgets/timeline_pane.dart)** — 流式区改成有界 `SingleChildScrollView` 后没有 `ScrollController`/自动跟随；超过 `maxStreamHeight`（视口 45%，最多 380px）后新 token 出现在视口下方，用户看到的是旧前缀，必须手动滚动，且没有可见滚动条提示。建议在用户位于底部时自动跟随，或把流式卡片放回 ListView 尾部沿用自动滚动。
- **[mcp_status.go:559–563](../../host-go/httpapi/mcp_status.go)**（DELETE 同样在 [656–660](../../host-go/httpapi/mcp_status.go)）— 即使请求已提供 `path`/`?path=`，入口仍先用 `skillNamePattern` 校验 URL 中的 `name`。列表返回的 `name` 来自 frontmatter（无此校验）；frontmatter 名含空格/Unicode 等不符合该正则的合法可读技能，会在读取 path 之前就返回 400 `INVALID_NAME`，无法通过新路径接口编辑/删除。建议提供 `path` 时跳过 URL name 的强制校验。
- **[mcp_status.go:589–597](../../host-go/httpapi/mcp_status.go)**（DELETE 同样在 [668–678](../../host-go/httpapi/mcp_status.go)）— 新路径校验只有词法规格上的 `filepath.Rel`：`body.Root` 未限定为已知 workspace/defaultRoots，且不解析 symlink；如果允许 root 内存在 symlink 中间目录，PUT 的写入或 DELETE 的 `RemoveAll` 可落到 root 之外。API 有 token 保护、实际可达性取决于本地能否植入 symlink，仍建议对 root 做白名单校验并对目标做 `EvalSymlinks`/敏感目录拒绝。
- **[mcp_status.go:520–556](../../host-go/httpapi/mcp_status.go)** — `updateSkillFrontmatter` 按“逐行删除键名”重建 frontmatter；若原文件使用多行 YAML 值（如 `description: |` / `>-`），只删掉首行、续行会留在新 `description:` 后面，编辑保存后 frontmatter 会被破坏或描述被污染。建议用 YAML 解析/序列化，或至少识别并完整保留/替换 block scalar。
- **[providers_probe.go:212–219](../../host-go/httpapi/providers_probe.go)** — `handleRenameSession` 先提交 `SetSessionTitle`，再 Append `session/renamed`；若 Append 失败会返回 500，但 session 表标题已经改掉且事件日志缺失，重命名表现为“失败但部分生效”。应放进同一事务，或用 Append 事件作为唯一事实来源后再更新投影。
- **[plugins_view.dart:154–164](../../clients/desktop/lib/features/plugins/presentation/widgets/plugins_view.dart)** — `_reloadMcpRuntime` 的按钮路径现在能正确显示 502 错误，但配置保存/启停/删除后走的 `_syncRuntimeAfterConfigChange` 仍用 `catch (_) {}` 吞掉 `/mcp/reload` 的失败；此时用户看不到“重载失败”的反馈。
- **[review_fixes_test.dart:14–38](../../clients/desktop/test/review_fixes_test.dart)** — 新增测试仅覆盖 `stageRevert` 的 paths；本轮其它修复缺少回归断言：pending 状态布局高度（现有测试只测无 overflow，未拦住本轮 medium）、会话切换 trust/plan 隔离、技能 DELETE path、`/mcp/reload` 502，以及脚本传给 `notarytool` 的密码参数是否合法。建议补一个 pending 状态布局 widget 测试和一个脚本参数断言/冒烟测试。

## 四、实质性行为变化（非缺陷）

- `/mcp/servers`（以及 `PUT/DELETE /mcp/servers/{name}`、`/mcp/reload`）的响应字段由 `env`/`headers` 改为 `envKeys`/`headerKeys`，只暴露键名；依赖旧 JSON 键的外部调用方会受影响。
- `/mcp/reload` 失败从原来的 HTTP 200 + 丢失 `reloadError` 变为 HTTP 502 且响应体带 `reloadError`；桌面端 `_reloadMcpRuntime` 会走错误 toast。
- `/skills/{name}` PUT 接受 `path`/`root` 并原地更新技能、保留未知 frontmatter 字段；DELETE 接受 `?path=` 以目录路径定位；`source` 可返回 workspace / `~/.agents` / `~/.claude` 等来源。
- 多选问答的 `answer` 从 JSON 数组改为逗号连接的字符串（匹配内核 `Option<str>` 契约）。
- 工作台会话缓存新增 `trustByTurn`/`planSteps`，切回会话时恢复；空闲时不再渲染 `InteractionDock`；流式区增加最大高度和内部滚动。
- 打包脚本改为逐个重签嵌套框架/插件后再签外层 app，并在 `CI=true` 或 `REQUIRE_NOTARIZATION=1` 且缺少公证凭据时 fail-closed；但 Apple ID 路径因 `@env:` 当前不可用（见 high）。
- 上一轮报告中的 critical（stageRevert paths）、多选数组、凭据外发、MCP secrets 暴露、trust/plan 串会话、工作流密钥范围等问题在本轮增量中已确认修复；**未出现在本轮 diff 中的上一轮其它问题未重新逐条复核**。
