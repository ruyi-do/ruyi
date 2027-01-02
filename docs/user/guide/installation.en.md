# Installation (macOS)

Ruyi currently ships as a native **macOS 15+ Apple Silicon (`arm64`)** desktop application (`Ruyi.app`). Intel Mac, Windows, and Linux desktop installers are not published yet.

## Option 1: Release DMG (Recommended)

1. Download `Ruyi-0.11.0-darwin-arm64.dmg` and `Ruyi-0.11.0-darwin-arm64.dmg.sha256` from [GitHub Releases](https://github.com/ruyi-do/ruyi/releases).
2. Verify the checksum:
   ```sh
   shasum -a 256 -c Ruyi-0.11.0-darwin-arm64.dmg.sha256
   ```
3. Open the DMG and drag **Ruyi.app** into **Applications**. Official release tags are Developer ID signed and notarized by Apple so Gatekeeper allows launch without extra flags.

`Ruyi.app` bundles both `ruyi-host` and `ruyi_kernel` — you do not need to install Node, Go, or Blood to run it.

## Option 2: Run from Source

Requirements: macOS 15+ `arm64`, Go `1.26`, Flutter `3.50.3` (Dart `3.14`), Blood `0.0.30`.

```sh
bash scripts/install-blood.sh && export PATH="$HOME/.blood/bin:$PATH"
make kernel-build
cd clients/desktop && flutter pub get && flutter run -d macos
```

To build a local DMG:

```sh
bash scripts/package-macos-desktop.sh 0.11.0
```

## Troubleshooting

- If macOS warns about an unsigned local build, right-click `Ruyi.app` → **Open** (only for self-built bundles).
- For host connection or `401` issues, see the [zh-CN troubleshooting guide](./troubleshooting.zh.md).
