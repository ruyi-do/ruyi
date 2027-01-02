# ruyi Desktop（Flutter macOS 工作台）

`clients/desktop/` 是 ruyi 的**唯一官方客户端**（Flutter `3.50` / Dart `3.14`，macOS 优先）。它是无状态视图层：不保存本地会话数据库，只通过 loopback `HTTP + SSE` 与 `ruyi-host` 交互，并负责托管或附着 `ruyi-host` / `ruyi_kernel`。

## 功能

- 工作区与会话管理（`real` / `dry-run` / `replay`，Resume/Fork/Archive/Delete）
- 流式时间线（文本、Reasoning、工具调用卡片）
- 审批与提问（`savedRule` 预览、Allow once / Allow always / Reject）
- Shadow-Git Diff 与 Revert（Stage/Commit/Cancel/Redo）
- 后台 Jobs & PTY 输出查看、stdin 输入与 Kill
- Provider Keys 管理（读写 `~/.ruyi/auth.json`，`0600`）、策略与 Metrics 面板
- 团队协作面板（左侧图标栏 Teams：团队/成员、跨会话消息、共享任务板；自动隔离 `team_*` 内部流）
- 用户级子代理清单 CRUD（设置 → 扩展：写入 `~/.ruyi/subagents` 并即时供并行子代理运行时使用，工作区清单只读）

## 开发与测试

要求 macOS 15+ arm64、Flutter `3.50.3`、Go `1.26`；可先构建 `ruyi-host` 与 `ruyi_kernel`（或依赖仓库 `.probe-out/`）。

```sh
flutter pub get
flutter gen-l10n
flutter analyze
flutter test
flutter test integration_test/app_smoke_test.dart -d macos
flutter run -d macos
```

`app_smoke_test.dart` 是真实桌面集成冒烟：在隔离临时 `RUYI_HOME` 下拉起 `ruyi-host` 与 `ruyi_kernel`，经工作台连接宿主、创建 `dry-run` 会话、打开 Teams 面板，并断言退出后宿主与内核子进程均已退出。需先构建好 `.probe-out/ruyi-host` 与 `.probe-out/ruyi_kernel`（或用 `RUYI_HOST_BIN` / `RUYI_KERNEL_BIN` 指定路径）；`.github/workflows/macos-ci.yml` 的 `desktop-macos` 会在打包前自动运行它。

## 工程约定（由测试与 CI 守卫）

- **国际化（i18n）**：禁止内联 `tr(context, en:, zh:)`，统一维护 `lib/l10n/app_en.arb` 与 `app_zh.arb` 后执行 `flutter gen-l10n`；新增语言只需添加对应 ARB 文件。由 `test/i18n_guard_test.dart` 校验零残留与键/ICU 占位符一致。
- **日志**：统一走 `AppLogger`（`lib/core/utils/app_logger.dart`，500 条内存环形缓冲，仅 `kDebugMode` 打印控制台），避免散落 `print` / `debugPrint`。
- **静态分析与文件拆分**：`analysis_options.yaml` 启用 `strict-casts: true` 与 `strict-raw-types: true`（`.github/workflows/ci.yml` 的 `desktop` 任务在 `ubuntu-24.04` 跑 `analyze` + `test`）。超大 UI 文件按职责拆分为 Dart `part` 文件，不引入额外包装层。
- **跨端文案守卫**：修改扩展/子代理预览声明等受守卫文案后，运行 `cd tests/go && go test -count=1 ./...` 确认契约未漂移。

宿主/内核解析顺序：`RUYI_HOST_BIN` / `RUYI_KERNEL_BIN` → `.app/Contents/Resources/bin/` → 仓库 `.probe-out/` / `bin/` → `PATH`。

## 打包

```sh
# 在仓库根目录执行：产出内嵌 ruyi-host 与 ruyi_kernel 的 Ruyi.app + DMG
bash scripts/package-macos-desktop.sh "$(cat VERSION)"
```

正式 `v*` tag 发布在缺少 Developer ID 证书或 Apple 公证凭据时会直接失败；本地手动打包未提供凭据时仍可生成 ad-hoc 包用于测试。桌面自动更新会在替换 App 前校验新包代码签名与当前 App 的 Developer Team ID，ad-hoc 开发构建不会自动更新。

更多说明见 [Desktop 路线图](../../docs/desktop-roadmap.md)、[ADR 0004](../../docs/adr/0004-flutter-macos-desktop-client.md)、[ADR 0005](../../docs/adr/0005-desktop-only-client-consolidation.md) 与 [用户文档中心](../../docs/user/index.zh.md)。
