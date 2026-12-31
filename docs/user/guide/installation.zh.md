# 安装与运行

本指南说明如何在 macOS 上获取、运行或打包 `Ruyi.app`，以及如何附着到手动启动的 `ruyi-host`。

## 前置要求

- **Release DMG**：macOS 15+ Apple Silicon（`arm64`）。当前暂不提供 Intel `x86_64` 安装包。
- **源码运行 / 打包**：macOS 15+ `arm64`、Go `1.26`、Flutter `3.50.3`（Dart `3.14`）、Blood `0.0.28`（若 `.probe-out/ruyi_kernel` 已构建则打包时可省略）。Node/pnpm/TypeScript 工具链已按 [ADR 0006](../../adr/0006-retire-typescript-contract-layer.md) 退役。

## 方式一：Release DMG（推荐）

1. 从 [GitHub Releases](https://github.com/ruyi-do/ruyi/releases) 下载 `Ruyi-<version>-darwin-arm64.dmg` 与对应的 `.sha256` 文件。
2. 校验安装包完整性：

```sh
shasum -a 256 -c Ruyi-<version>-darwin-arm64.dmg.sha256
```

3. 打开 DMG，将 `Ruyi.app` 拖入「应用程序」。`.app` 的 `Contents/Resources/bin/` 内已内嵌 `ruyi-host` 与 `ruyi_kernel`。

> **Gatekeeper**：正式 Release 使用 Developer ID Application 证书签名，并已通过 Apple 公证（Notarization）与票据装订（Stapling），首次打开无需手动移除隔离属性。若提示「无法验证开发者」或「已损坏」，请核对 `.sha256` 并重新从 [GitHub Releases](https://github.com/ruyi-do/ruyi/releases) 下载完整 DMG。

## 方式二：从源码运行或打包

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
bash scripts/package-macos-desktop.sh "$(cat VERSION)"
```

桌面端按以下顺序查找 `ruyi-host` 与 `ruyi_kernel` 二进制：

1. `RUYI_HOST_BIN` / `RUYI_KERNEL_BIN` 环境变量
2. `.app/Contents/Resources/bin/`
3. 工作区或当前目录向上查找 `.probe-out/` 或 `bin/`
4. 系统 `PATH`

## 方式三：附着外部宿主

如需自定义端口或调试宿主，可先手动构建并启动 `ruyi-host`：

```sh
CGO_ENABLED=0 go build -trimpath -o .probe-out/ruyi-host ./host-go/cmd/ruyi-host
.probe-out/ruyi-host --host 127.0.0.1 --port 8787 --workspace "$PWD" --kernel .probe-out/ruyi_kernel
```

随后在桌面端的连接对话框中填写 `http://127.0.0.1:8787`；如宿主启用了 Bearer 认证，同时填写对应的 token。

## 下一步

继续阅读[快速开始](./quick-start.zh.md)完成首次配置并运行第一个任务。
