# Ruyi Desktop 缺口复盘（2027-01-02，v0.12.0）

> 基线：`clients/desktop`（Flutter 3.50.3 / Dart 3.14，macOS 15+ arm64，唯一官方客户端），`VERSION=0.12.0`。来源：[未完成项治理清单](../governance/remaining-work.md)（2027-01-01）、[能力对标计分卡](../governance/capability-parity.md)、[路线图](../desktop-roadmap.md)、[视觉验收记录](../plans/desktop-ui-ux-v2-verification.md)、[重构计划](../plans/desktop-workbench-refactor.md)、本机 Gemini 桌面端审计（2027-01-02）与本轮实测。本文是时点快照；权威待办仍以 [remaining-work.md](../governance/remaining-work.md) 为准。

## 修复状态更新（2027-01-02）

下文正文为修复前审计快照；本轮已在代码与文档中关闭以下条目：

| 原条目 | 处理结果 |
| :--- | :--- |
| P0-2 集成测试名不副实 / CI 不跑 | [app_smoke_test.dart](../../clients/desktop/integration_test/app_smoke_test.dart) 已扩展为 **5 条真实 macOS E2E**（隔离临时 `RUYI_HOME`、真实 `ruyi-host` + `ruyi_kernel`、双会话切换/返回/删除、流式输出中切会话与宿主重启去重恢复、真实 `shell` 审批隔离与写盘、长代码块 Markdown 复制、后台 `job` 启动/stdin 回显/kill、全部 5 类 Inspector 标签及新建/关闭、Teams 真实接口、退出零孤儿进程），本机 `-d macos` 5/5 通过并已接入 [macos-ci.yml](../../.github/workflows/macos-ci.yml)（改用 `runner.temp`） |
| P1-4 Teams 未接线 | 新增 [features/teams](../../clients/desktop/lib/features/teams) 与左侧 IconRail 入口（任务/消息/成员/轮询）；修复 `context.watch` 误入回调、`initState` 本地化崩溃、轮询乱序覆盖与 `team_*` 在全部会话/搜索端点的隔离泄漏（附 Go 与 Flutter 测试） |
| P1-5 部分无障碍缺口 | 侧栏会话/工作区、Review 文件折叠/评论/回退变更块（新增 `reviewTabRevertHunk`）、Timeline 子代理轨迹/工具/审计折叠、Composer 弹出菜单触发器与行、Files `@` 引用按钮与 Jobs 选择行已补 `Semantics`（附语义断言测试） |
| P1-6 跨卡片选区 | 时间线改为整个 `ListView` 外层单一 `SelectionArea`（附跨卡共用同一 `SelectionArea` 断言测试） |
| P1-7 Release 无日志可排障 | `AppLogger` 新增脱敏导出（补齐带空格引号密钥与明文 `Authorization:` 头脱敏），诊断复制对剪贴板全文脱敏并附带宿主日志尾与最近 80 条桌面日志（附脱敏与剪贴板测试） |
| P1-8 子代理清单无 CRUD | 后端新增 `PUT/DELETE /subagents/{id}`（仅限用户目录、0600 原子写、拒绝符号链接越界、同 ID 原地更新），桌面设置扩展页支持新建/编辑/删除并加刷新序号守卫；Plan 审批已补独立 `exit_plan` 原语与原子串行化的 `plan.approve` control（附并发与隔离测试） |
| P1-9 DTO 字段级契约缺失 | 新增 Go `TestDTOSampleGoldenMatchesLiveHost` 与 `dto_samples.json` 及 `dto_field_contract_test.dart`（8 类核心 DTO 字段键与解析值断言） |
| P2-10 超大文件拆分（进行中） | 已完成 `extensions_settings_pane.dart`（2,192 → 5 个 part 文件，主文件 818 行）与 `workbench_bloc.dart`（1,899 → 拆分 `window` 349 行 / `actions` 536 行，主文件 1,025 行）拆分，零行为变更 |
| P2-11 refactor Live 验收 | [desktop-workbench-refactor.md](../plans/desktop-workbench-refactor.md) PR-01～PR-06 全部 6 项 Live 验收已核销（见上 `app_smoke_test.dart` 5/5） |
| P2-15 ad-hoc 未签名更新提示 | `update_cubit.dart` 已明确提示未签名构建禁用自动更新并引导下载正式签名包 |
| OCR 代码检测专项加固 | 修复 `RestorePaths` symlink 后 `verifiedDirs` 缓存越界删除、冷快照可执行位 `0o100` 与 `O_NOFOLLOW` 读取、SSE 回放释放单 SQLite 连接后写网络、`RespondApproval` `exit_plan` TOCTOU，并补齐 `EventProjector` 跨分块增量 parity 单测 |
| 文档漂移（路线图 host 断点 / README 集成测试描述 / 治理计分卡） | 已同步 [desktop-roadmap.md](../desktop-roadmap.md)、[clients/desktop/README.md](../../clients/desktop/README.md)、[remaining-work.md](../governance/remaining-work.md) 与 `capability-parity.json/.md` |

**仍需外部条件 / 非目标**：Developer ID 证书签名与公证真机验收（本机无 Developer ID Application 证书）、官方直连三家模型/真实 gopls/pyright/Jaeger 密钥或环境冒烟、5 人可用性测试（需真实参与者）、`timeline_card_item.dart` 单 `build()` 进一步细拆与首次启动向导（非阻断）、多窗口与跨平台客户端（P3/非目标）。

## 结论

- **已到「日常自用 / 内部 Alpha」水准**：核心闭环（会话 CRUD/分叉/归档、流式时间线、审批与提问、Diff/Revert、Jobs/PTY、Provider/Hooks/Extensions/Schedules/Verify Gate）均已落地。
- **距「面向外部 macOS 开发者放心发布 1.0」还差一块**：真实签名包与真机验收、真正跑通宿主/内核的桌面 E2E、三家模型/真实 MCP 的外部冒烟、无障碍与跨卡片选区、Release 可排障性。
- **最明显的「做了一半」是 Teams**：宿主侧团队/成员/跨会话消息/任务板 REST 已完整，桌面端零接线，用户完全用不到。
- 本次实测：`flutter analyze` → No issues found；`flutter test` → **314 项全部通过**（约 42s）；`clients/desktop/lib` 搜索 `TODO/FIXME/XXX/UnimplementedError/coming soon/暂不支持/未实现` **0 命中**。
- 本机 `security find-identity -v -p codesigning` 命中 **Developer ID Application 证书 0 个**（只有 Apple Development / Apple Distribution），因此本机目前无法产出正式签名+公证的发布包。

## 已经补齐、不必再担心的项

- 路线图列出的 host 三个断点均已实现：`POST /providers/reload`、`GET /sessions/{id}/snapshots/diff`、`GET /sessions/summary`（见 [server.go](../../host-go/httpapi/server.go) 与 [summary.go](../../host-go/httpapi/summary.go)）。路线图该条已过时。
- 打包脚本 [package-macos-desktop.sh](../../scripts/package-macos-desktop.sh) 已支持 Developer ID 签名、Hardened Runtime、notarytool 公证、stapler、spctl 验收；[release.yml](../../.github/workflows/release.yml) 在 tag 发布时强制要求签名与公证凭据。
- 更新器替换前校验代码签名与 Developer Team ID（ad-hoc 构建不自动更新是设计使然）。
- 工程护栏：`strict-casts`、i18n 守卫测试、OpenAPI 路径/方法契约测试、`AppLogger` 环形缓冲、`TimelinePane.shouldRebuild` 隔离、大 Diff 异步 Isolate 解析、Review 虚拟化与任意行评论、流式转录。

## P0 · 发布前必须

### 1. 签名 Release 包没有真机验收（Hardened Runtime / TCC / 自动更新）
- 证据：[remaining-work.md](../governance/remaining-work.md) 明确「未完成签名包下完整的 Hardened Runtime/TCC 真机自动化」；本机无 Developer ID Application 证书（0 个）。
- 影响：外部用户在 `~/Desktop`、`~/Documents` 工作区读写、Seatbelt 嵌套执行、公证后嵌入的 `ruyi-host`/`ruyi_kernel` 运行、Team ID 校验后的自动更新路径都未经真实签名包验证。
- 验收：在持有 Developer ID 的机器上完成「下载 DMG → 安装 → 首次打开无 Gatekeeper 拦截 → 授权访问 `~/Documents` 测试仓库 → 建会话发消息 → 自动更新 dry-run」，结果归档到 `docs/gates/`。

### 2. 桌面集成冒烟名不副实，CI 不在 macOS 上跑真实应用
- 证据：[app_smoke_test.dart](../../clients/desktop/integration_test/app_smoke_test.dart) 只有 1 个 `testWidgets`，仅验证 `AppLocalizations` 能解析 en/zh，**未启动 `RuyiDesktopApp`、未拉起 `ruyi-host`、未创建会话**。
- 证据：[ci.yml](../../.github/workflows/ci.yml) 的 `desktop` job 跑在 `ubuntu-24.04`，只做 `analyze + test`；[macos-ci.yml](../../.github/workflows/macos-ci.yml) 仅在 nightly schedule / 手动 / `**macos-ci**` 分支触发，且也不跑 `integration_test`。[README](../../clients/desktop/README.md) 却列出了集成测试命令。
- 验收：E2E 覆盖「启动内嵌 host + kernel → 新建会话 → 发消息 → 看时间线/Diff → 退出后无孤儿进程」，并在 macOS 原生 CI 或发布门禁中执行。

### 3. 真实外部服务未做桌面联调冒烟
- 证据：[remaining-work.md](../governance/remaining-work.md)「模型与联网」「可观测性、评测与定时任务」：Anthropic Messages / OpenAI Responses / Gemini 原生协议只用 httptest 验证；MCP 未连真实外部服务器；LSP 未对真实 gopls/pyright 验证；OTLP 未接真实 Collector；websearch 未对真实网络验证。
- 影响：用户首次配置 Provider Key、工具调用、缓存命中显示、MCP 资源/prompt 与审批卡片都可能现场翻车。
- 验收：用真实密钥在桌面端各跑通一次文本 + 工具调用 + 缓存/用量字段 + 错误映射；真实 MCP server 与真实 Collector 各一份记录。

## P1 · 明显影响功能完整性与日常体验

### 4. Teams 功能宿主已完成，桌面端未接线（最典型的半成品）
- 证据：[capability-parity.md](../governance/capability-parity.md) `delegate.teams` 行注明「当前仅宿主 REST API 实现，桌面端 UI 暂未接线」；[host-go/teams/teams.go](../../host-go/teams/teams.go) 与 [httpapi/teams.go](../../host-go/httpapi/teams.go) 存在且带测试；`clients/desktop/lib` 搜索 `team/teams` 仅命中更新器的 `team_mismatch`。
- 影响：多代理团队、成员、跨会话消息与任务板在桌面端完全不可用。
- 验收：桌面端有团队/任务板入口，可创建团队、查看成员与跨会话消息、认领/完成共享任务；失败态与空态完整。

### 5. 无障碍标签不足（VoiceOver / 纯键盘）
- 证据：`clients/desktop/lib` 中 `Semantics(` 仅 15 处；无专门的无障碍测试。
- 影响：时间线卡片操作、Diff 行级评论/回滚、侧栏会话项、设置表单与审查评论对读屏/键盘用户不友好。
- 验收：核心交互控件补齐 `Semantics` 标签与焦点顺序，并加语义断言测试。

### 6. 每条时间线卡片各包 `SelectionArea`，阻断跨卡片划选复制
- 证据：[timeline_pane.dart](../../clients/desktop/lib/features/workbench/presentation/widgets/timeline_pane.dart) 在 `ListView.builder` 的每个 item 内独立包裹 `SelectionArea`。
- 影响：无法跨消息/跨工具卡拖选一整段内容；每个可见项还各维护一套选择状态。
- 验收：评估把 `SelectionArea` 上移到列表外层，或提供更顺手的「复制整轮 / 导出 Markdown」（当前已有会话 Markdown 导出，可增强按轮复制）。

### 7. Release 构建出问题后缺少可上交的日志证据
- 证据：[app_logger.dart](../../clients/desktop/lib/core/utils/app_logger.dart) 仅内存 500 条环形缓冲，`kDebugMode` 才打印控制台；[settings_diagnostics_card.dart](../../clients/desktop/lib/features/settings/presentation/widgets/settings_diagnostics_card.dart) 的「复制诊断报告」只含版本、设置路径、health、provider 摘要、summary，**不含 AppLogger.dump() 与宿主日志**。
- 影响：用户反馈「打不开 / 连不上宿主 / 更新失败 / 流超时」时，Release 崩溃或重启后没有可排查的证据。
- 验收：诊断报告包含脱敏后的桌面最近日志 + 宿主日志尾部，或写入 `~/.ruyi/logs/` 按大小轮转。

### 8. Plan 审批非内核原语；子代理清单无桌面 CRUD
- 证据：[remaining-work.md](../governance/remaining-work.md)「子代理、规划、验证与目标」：Plan 卡「批准并构建」是写 `policy/set=build` 再发续跑消息模拟，不是独立 `ExitPlanMode` 工具/事件，模型仍可能停下；子代理清单在设置页仅只读展示，无 CRUD。
- 验收：内核增加独立 Plan 审批原语（或模型确定性续跑）；桌面端可创建/编辑/校验自定义子代理清单。

### 9. 契约测试只校验路径/方法，不校验响应字段级 DTO 漂移
- 证据：[openapi_contract_test.dart](../../clients/desktop/test/openapi_contract_test.dart) 用正则提取请求路径与方法对照 `openapi.json`；没有针对 `SessionSummary`、`EventEntity`、Diff、Policy、ProviderHealth 等核心 DTO 的字段级 golden。
- 验收：为高频核心 DTO 增加真实 Go 序列化样本的 golden JSON 反序列化测试。

## P2 · 打磨与防漂移

### 10. 多个手写文件仍逼近 2,000 行
- `timeline_card_item.dart` ~1,986、`workbench_bloc.dart` ~1,764、`extensions_settings_pane.dart` ~1,672、`composer_bar.dart` ~1,670、`review_tab.dart` ~1,649、`event_projector.dart` ~1,544、`timeline_pane.dart` ~1,431、`session_overview_panel.dart` ~1,427、`plugins_view.dart` ~1,420。
- 验收：按职责继续拆 part，先处理 `timeline_card_item.dart` 与 `workbench_bloc.dart`；目标单文件 < 800 行。

### 11. 验证与视觉回归缺口
- 无视觉 golden：`clients/desktop/test` 中 `matchesGoldenFile` 0 处；新增写审批、Plan 行动、goal 续跑提示没有专门视觉回归。
- 交互验证：[desktop-ui-ux-v2-verification.md](../plans/desktop-ui-ux-v2-verification.md) 的 5 人任务测试未执行；PR-4 内联错误卡方案与 §8.6 实验仍待数据决策。
- [desktop-workbench-refactor.md](../plans/desktop-workbench-refactor.md) 里 3 项 Live 验收仍未勾选：GUI 删除会话、打开 job 发 stdin/kill、流式输出中切会话再重启 host。
- 验收：补审批/Plan/Goal 卡的关键态 golden 或 widget 快照；完成 5 人任务测试记录；其余 3 项 Live 验收各留证据。

### 12. 首次启动引导仍很弱
- 证据：设置页有环境自检/诊断，但无首次启动向导；仅有时间线里的 `_OnboardHint`（提示键位）。
- 影响：新用户不知道要配 Key、工作区如何选、宿主是否就绪、内嵌 host 是否启动。
- 验收：首次启动（或宿主未就绪时）有最小 3 步引导：选工作区 → 配 Provider Key → 发第一条消息；可跳过。

### 13. 多会话细节与子代理审计视图
- 活动会话详情仍是单 SSE 订阅（摘要流已覆盖所有会话的运行/待审批/待提问）；子代理更细的中间步骤独立审计视图仍待补；100k 事件桌面端渲染内存未测。

### 14. 文档与评测基线漂移
- `docs/user/features/` 仅中文，英文只有安装/快速开始/隐私入口。
- 根 README 在线评测数据仍基于 0.8.0（当前 0.12.0）。
- 桌面 README 的集成测试描述与实际内容不符（见 P0-2）。

### 15. ad-hoc 本地构建不可自动更新，UI 提示需核对
- 自行打包 ad-hoc 包不会自动更新属设计预期；需确认设置/更新处有清晰说明「请下载正式签名包」，避免误判更新器坏了。

## P3 · 远期 / 明确非目标

- **独立多窗口、项目级视图/排序/设置**（`ui.multi` 部分，权重 1）：当前是单窗口 + 侧栏工作区分组/折叠持久化。
- **跨平台桌面（Linux/Windows/Intel Mac）**（`ui.platform` 缺失，权重 1）：当前仅 macOS 15+ arm64；按 ADR 0005 不得恢复旧 TUI/CLI/Web-IDE。先打磨好 macOS。
- **扩展/子代理市场与签名分发**：`tool`/`agent` 类型 manifest 仍为校验预留；无市场、无签名分发。
- **明确不做**：重度多光标代码编辑器（留在 IDE）、盲目的性能微优化（先用 Profile 数据）、在 macOS 体验稳定前扩张 Windows/Intel。

## 文档与实现不一致清单

| 项 | 文档说法 | 实际 | 处理 |
| :--- | :--- | :--- | :--- |
| host 三个断点 | [desktop-roadmap.md](../desktop-roadmap.md) 列为待补风险 | 三个接口已存在且有测试 | 在路线图标记已关闭 |
| 桌面集成测试 | [clients/desktop/README.md](../../clients/desktop/README.md) 给出运行命令 | 仅验证本地化两个字符串 | 改写为语言冒烟，或补真实 E2E |
| 工作台重构 Live 验收 | 文档有未勾选项 | 推翻重构记录已说明部分项因无 GUI/无 job 未做 | 保持未勾选，后续补证据 |
| 5 人任务测试 | 计划要求 | 记录表全部「待测」 | 补测或明确取消该决策门 |
| 英文功能文档 | 有英文安装/FAQ 入口 | features 仅 zh | 按需补英文摘要 |

## 如果只做 3 件事

1. **发布可靠性**：拿到 Developer ID 凭据后做一次签名+公证 DMG 真机验收，并把 `integration_test/app_smoke_test.dart` 补成真正拉起内嵌 `ruyi-host`/`ruyi_kernel` 的 E2E（含退出无孤儿进程）。
2. **把「已完成一半」的功能接线**：桌面端 Teams UI（宿主 REST 已就绪，ROI 最高）+ 子代理清单 CRUD。
3. **高频体验与支持**：核心控件 `Semantics` 补齐 + 跨卡片选区/复制整轮 + 诊断包纳入脱敏日志。

随后再做：三家模型/真实 MCP 冒烟、字段级 DTO golden、审批/Plan/Goal 视觉回归、5 人任务测试。

---

## 本轮实测命令（2027-01-02）

```sh
cd clients/desktop && ~/fvm/default/bin/flutter analyze   # No issues found
cd clients/desktop && ~/fvm/default/bin/flutter test       # 314 tests passed
security find-identity -v -p codesigning | grep -c 'Developer ID Application'  # 0
```

未修改任何源码、配置或既有文档；仅新增本审计快照。
