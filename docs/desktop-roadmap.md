# Desktop 端产品与技术路线图（Flutter macOS-First）

> 关联决策：[ADR 0004: Flutter macOS-First Desktop Client](./adr/0004-flutter-macos-desktop-client.md) · [ADR 0002: macOS arm64 优先](./adr/0002-macos-first-gate.md)

本文档记录 `ruyi` Desktop 端的行业调研结论、产品定位、技术架构、已知风险与分阶段实施路线，作为后续桌面端开发的基线规划。

> **2026-12-29 决策更新（[ADR 0005](./adr/0005-desktop-only-client-consolidation.md)）**：`clients/desktop/` 为唯一官方客户端；`clients/tui/`、`clients/cli/`、`clients/web-ide/` 与 CLI/npm 分发已移除，CI/发布/文档同步收口到桌面端。

---

## 一、目标与产品定位

### 1.1 核心目标
- 提供**真正可双击运行的原生桌面客户端**（先打磨 macOS `.app` / `.dmg`，非套壳 Web 页面），作为 `ruyi` 面向普通开发者与早期用户的唯一官方客户端。
- **技术栈收口**：按 ADR 0005/0006/0007，非桌面客户端、TypeScript/Node/pnpm 契约测试层与跨语言 canonical JSON 黄金向量均已退役；保留语言无关 `protocol/*.json` 契约与 Go 测试（`tests/go` + `Makefile`），把研发重心集中在 `host-go` 与 Flutter macOS 桌面端。

### 1.2 产品定位边界
- **定位**：**Effect 驱动的 Agent 桌面工作台**（多工作区/多会话管理、流式对话与工具卡片、权限审批与提问、Shadow-Git Diff 审查与 Undo/Redo/Commit 回滚、后台 PTY 终端查看、Provider/Auth/Metrics 面板）。
- **非目标**：不做成替代 VS Code / Cursor 的重度全功能多光标代码编辑器；重度代码编辑仍留在用户习惯的 IDE 中完成。

---

## 二、同类产品调研与技术选型结论

### 2.1 同类产品演进参考
- **OpenCode（`anomalyco/opencode`）**：经历了 `Tauri v2 + SolidJS`（受制于系统 WebKit 跨端差异与 sidecar 摩擦）→ `Electron + SolidJS`（统一 Chromium 渲染）→ `Rust + 自研 Rune GPU 引擎`（压低内存与提高帧率，但自研 UI 引擎成本极高）。
- **Claude Code Desktop / OpenAI Codex Desktop**：采用 Electron + 原生/CLI 后端守护进程，UI 迭代快但安装包体积与常驻内存偏高。
- **Blood 原生 GUI（`pkg/ui` / `ui.app` / `ui.desktop`）**：`anomalyco/blood` 自带原生窗口与系统集成能力，能极简收口为 `Blood + Go` 双栈，但控件生态、中文 IME 与富文本选区能力尚早期，研发风险高。

### 2.2 为什么最终选择 Flutter（macOS-First）
1. **最契合 `ruyi` 的轻量原生气质**：ARM64 AOT 原生编译 + Metal Impeller 120Hz 渲染，无 Chromium 百兆内存与慢冷启动开销。
2. **直连 Go 宿主更干净**：Dart `dart:io` 直接管理 `ruyi-host` 子进程并通过 `127.0.0.1` 请求 HTTP+SSE，不经过浏览器，天然绕开 [`host-go/httpapi/server.go`](../host-go/httpapi/server.go) 的 `Origin` 限制。
3. **能力与生态匹配工作台定位**：`macos_ui`、官方 `file_selector`、`PlatformMenuBar`、纯 Dart `xterm` 终端组件及中文 IME 支持均已成熟；仅 macOS 少量原生增强（Dock 角标、系统通知等）通过精简 Swift `MethodChannel` 补齐。
4. **本地工具链已完备**：Flutter 3.50.3 + Dart 3.14.3 + Xcode 27.3 + CocoaPods。

---

## 三、总体架构（遵守无状态客户端不变量）

```text
clients/desktop/                     # 无状态 Flutter Desktop 客户端（Feature 整洁架构 + flutter_bloc + get_it，零本地 SQLite）
├── pubspec.yaml                     # 依赖：flutter_bloc / get_it / equatable / path
├── macos/                           # macOS Runner（app-sandbox=false，配置 docs/assets/brand 图标与 Swift MethodChannel）
├── lib/
│   ├── main.dart                    # 初始化 GetIt 依赖注入并启动 RuyiDesktopApp
│   ├── app/
│   │   ├── app.dart                 # MultiBlocProvider 与 Host -> Workbench 状态联动
│   │   └── di/injection.dart        # GetIt 服务定位与分层注册
│   ├── core/                        # 基础设施层：DaemonManager / RuyiApiClient / MacosBridge
│   └── features/                    # 按 Feature 拆分的整洁架构（domain -> data -> presentation）
│       ├── host_connection/         # HostBloc + HostRepository（托管/附着 ruyi-host）
│       ├── auth/                    # AuthCubit + AuthLocalDataSource（0600 auth.json 与热重载）
│       └── workbench/               # WorkbenchBloc + EventProjector + 三栏工作台 UI
└── test/                            # bloc_test / GetIt / EventProjector / Widget 测试
```

---

## 四、关键技术风险与应对措施

| 风险 | 具体表现 | 缓解与前置设计 |
| :--- | :--- | :--- |
| **1. 三层孤儿进程与 DB 冲突** | Flutter 强退/崩溃时来不及发 `SIGTERM`，`ruyi-host`、`ruyi_kernel` 与后台 Job 滞留并占用 `sessions.db` 或端口 | `ruyi-host` 增加父进程失联退出机制（stdin pipe EOF / watchdog），并引入单实例发现/锁文件优先复用已有宿主 |
| **2. macOS Hardened Runtime 签名与 TCC 权限** | 关闭 `app-sandbox` 后，内嵌 `ruyi-host` 与 Blood 编译的 `ruyi_kernel` 需独立签名；`~/Desktop`、`~/Documents` 访问受 TCC 归责 | Phase 1 即用已签名 Release `.app` 实测 `sandbox-exec` 嵌套执行及 TCC 目录权限，配置必要 `Info.plist` 权限说明 |
| **3. `host-go` 三个接口断点（已关闭）** | 原评估的 `auth.json` 热重载、Snapshot Diff、多会话全局摘要三项断点 | 均已实现并接入桌面：`POST /providers/reload`、`GET /sessions/{id}/snapshots/diff`、`GET /sessions/summary` 与 `GET /sessions/summary/stream`（2027-01-02 核对 [server.go](../host-go/httpapi/server.go)） |
| **4. 高频 SSE 流式重绘与选区断裂** | 每条 delta 全量重算 Markdown 导致掉帧；`ListView.builder` 回收节点导致长文本 `SelectionArea` 选区被截断 | 16–33ms 帧级批处理合并 delta；已结束 Turn 缓存冻结；长对话提供单条/代码块快捷复制并实测滚动锚定 |
| **5. Dart/TS 模型漂移** | `protocol/` 变更时 Dart DTO 编译期无法自动感知 | 在测试中用 `protocol/` 黄金 JSON 向量与 `GET /openapi.json` 校验 Dart 反序列化 |
| **6. 社区桌面插件碎片化** | 第三方桌面插件易随 Flutter/Xcode 升级失效 | 坚持“极简插件”原则：优先官方包 + 自维护几十行 Swift `MethodChannel` |

---

## 五、分阶段实施路线

> **状态更新（2027-01-02）**：下文 Phase 1–3 的 Go Host 补强与桌面主体能力均已落地（含 xterm 终端、Diff/Revert、Provider 向导、Teams 面板与子代理清单 CRUD）。尚未关闭的治理项以 [未完成项清单](./governance/remaining-work.md) 为唯一权威来源，路线图历史任务条目保留作设计背景。

### Phase 1：宿主补齐与 Flutter macOS 骨架（可运行最小验证）
- **Go Host 补强**：
  - `ruyi-host` 增加父进程存活监控退出参数（避免桌面异常退出留孤儿进程）；
  - 新增 `GET /sessions/{id}/snapshots/diff?from=...&to=...`（基于 [`host-go/snapshot/shadow_git.go`](../host-go/snapshot/shadow_git.go) 输出 unified diff）；
  - 新增 `POST /providers/reload`（线程安全重载 `auth.json`）。
- **Desktop 骨架**：
  - 在 `clients/desktop/` 创建仅含 `macos` 平台的 Flutter 工程，配置 `app-sandbox = false`、应用图标（来源 [`docs/assets/brand/icon-512.png`](./assets/brand/icon-512.png)）；
  - 完成 `HostDaemonManager` + `RuyiApiClient`（HTTP+SSE 断线续传），并在 Release 签名包环境下实测拉起 `ruyi-host` + `ruyi_kernel` 与 Seatbelt 读写。

### Phase 2：核心产品闭环（让开发者与早期用户顺手用起来）
- 三栏 macOS 原生工作台布局（`macos_ui` + `PlatformMenuBar` + 快捷键 `⌘N`/`⌘O`/`⌘K`/`⌘Enter`/`⌘.`）；
- 会话生命周期全管理（选择工作区目录、新建 `real`/`dry-run`/`replay` 会话、Resume/Fork/Archive/Delete）；
- 流式时间线（节流合并 delta、Markdown + 代码高亮复制、Reasoning 折叠、Tool Card）；
- 强交互审批 & 提问（弹窗/Dock + `suggestedRule` 预览 + macOS 后台通知 + Dock 未决审批角标）；
- 图形化 Provider/API Key 向导（读写 `0600 auth.json` 并调用热加载）。

### Phase 3：差异化高价值面板（Diff / Revert / PTY / Metrics）
- **Shadow-Git Diff & Revert 面板**：快照树 + Unified Diff 审查 + Stage/Undo/Redo/Commit 一键闭环；
- **Jobs & PTY 面板**：集成 `xterm` 渲染后台 Job 输出，支持直接键入 stdin 与 Kill；
- **Policy & Metrics 面板**：规则可视化删除、Token/Cache Hit Rate/`startsSeriesByReason`/费用实时展示。

### Phase 4：打包分发与 CI 集成
- 将 `darwin-arm64` 版 `ruyi-host` + `ruyi_kernel` 打入 `ruyi.app/Contents/Resources/bin/`，产出标准 `.dmg`/`.zip`；
- 接入 [`.github/workflows/macos-ci.yml`](../.github/workflows/macos-ci.yml) 运行 `flutter analyze`、`flutter test` 与 Release 构建验证；
- **已执行（ADR 0005 + ADR 0006）**：非桌面客户端与 CLI/npm 分发已移除（守护 `A7`）；TypeScript 契约/测试层已退役，契约 JSON 保留在 `protocol/`，Go 契约/守护/评估/记分卡/探针工具位于 `tests/go`，通过 `make` 目标执行；Dart DTO 契约测试为后续可选增强。
