#!/usr/bin/env bash
# Package Ruyi.app and a macOS .dmg with embedded ruyi-host and ruyi_kernel binaries.
# Usage: bash scripts/package-macos-desktop.sh [version]
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

RAW_VERSION="${1:-$(cat "$ROOT/VERSION" 2>/dev/null || echo 0.0.0)}"
VERSION="${RAW_VERSION#v}"
IDENTITY="${CODESIGN_IDENTITY:--}"
FLUTTER_BIN="${FLUTTER_BIN:-$(command -v flutter || echo "$HOME/fvm/default/bin/flutter")}"

BUILD_NUMBER="${BUILD_NUMBER:-1}"

if [ ! -x "$FLUTTER_BIN" ]; then
  echo "error: flutter binary not found (set FLUTTER_BIN)" >&2
  exit 1
fi

DIST="$ROOT/.dist"
STAGE="$DIST/Ruyi-dmg-stage"
APP_OUT="$DIST/Ruyi.app"
DMG_OUT="$DIST/Ruyi-${VERSION}-darwin-arm64.dmg"
BIN_STAGE="$DIST/desktop-bin"

rm -rf "$STAGE" "$APP_OUT" "$DMG_OUT" "$BIN_STAGE"
mkdir -p "$STAGE" "$BIN_STAGE"

echo "Building darwin/arm64 ruyi-host..."
(
  cd "$ROOT/host-go"
  CGO_ENABLED=0 GOOS=darwin GOARCH=arm64 go build -trimpath -o "$BIN_STAGE/ruyi-host" ./cmd/ruyi-host
)

if [ -x "$ROOT/.probe-out/ruyi_kernel" ]; then
  cp "$ROOT/.probe-out/ruyi_kernel" "$BIN_STAGE/ruyi_kernel"
elif command -v "${BLOOD_BIN:-blood}" >/dev/null 2>&1; then
  echo "Building Blood ruyi_kernel..."
  (cd "$ROOT/kernel" && "${BLOOD_BIN:-blood}" build . -o "$BIN_STAGE/ruyi_kernel")
else
  echo "warning: ruyi_kernel not found; packaging desktop app without embedded kernel" >&2
fi

echo "Building Flutter macOS Release app..."
(
  cd "$ROOT/clients/desktop"
  "$FLUTTER_BIN" pub get
  "$FLUTTER_BIN" build macos --release --build-name "$VERSION" --build-number "$BUILD_NUMBER"
)

BUILT_APP="$ROOT/clients/desktop/build/macos/Build/Products/Release/Ruyi.app"
if [ ! -d "$BUILT_APP" ]; then
  echo "error: built Ruyi.app not found at $BUILT_APP" >&2
  exit 1
fi

cp -R "$BUILT_APP" "$APP_OUT"
mkdir -p "$APP_OUT/Contents/Resources/bin"
cp "$BIN_STAGE/ruyi-host" "$APP_OUT/Contents/Resources/bin/ruyi-host"
chmod 755 "$APP_OUT/Contents/Resources/bin/ruyi-host"

if [ -x "$BIN_STAGE/ruyi_kernel" ]; then
  cp "$BIN_STAGE/ruyi_kernel" "$APP_OUT/Contents/Resources/bin/ruyi_kernel"
  chmod 755 "$APP_OUT/Contents/Resources/bin/ruyi_kernel"
fi

SIGN_ARGS=(--force --sign "$IDENTITY")
if [ "$IDENTITY" != "-" ]; then
  SIGN_ARGS+=(--options runtime --timestamp)
fi

echo "Signing embedded binaries and Ruyi.app (identity: $IDENTITY)..."
codesign "${SIGN_ARGS[@]}" "$APP_OUT/Contents/Resources/bin/ruyi-host"
if [ -x "$APP_OUT/Contents/Resources/bin/ruyi_kernel" ]; then
  codesign "${SIGN_ARGS[@]}" "$APP_OUT/Contents/Resources/bin/ruyi_kernel"
fi
codesign "${SIGN_ARGS[@]}" --entitlements "$ROOT/clients/desktop/macos/Runner/Release.entitlements" "$APP_OUT"
codesign --verify --deep --strict "$APP_OUT"

cp -R "$APP_OUT" "$STAGE/Ruyi.app"
ln -s /Applications "$STAGE/Applications"

echo "Creating DMG: $DMG_OUT"
hdiutil create -volname "Ruyi" -srcfolder "$STAGE" -ov -format UDZO "$DMG_OUT" >/dev/null
rm -rf "$STAGE" "$BIN_STAGE"

if [ -n "${NOTARY_PROFILE:-}" ]; then
  echo "Notarizing DMG with keychain profile ${NOTARY_PROFILE}..."
  xcrun notarytool submit "$DMG_OUT" --keychain-profile "$NOTARY_PROFILE" --wait
  xcrun stapler staple "$DMG_OUT"
  xcrun stapler validate "$DMG_OUT"
elif [ -n "${APPLE_ID:-}" ] && [ -n "${APPLE_TEAM_ID:-}" ] && [ -n "${APPLE_APP_PASSWORD:-}" ]; then
  echo "Notarizing DMG with Apple ID ${APPLE_ID}..."
  xcrun notarytool submit "$DMG_OUT" \
    --apple-id "$APPLE_ID" \
    --team-id "$APPLE_TEAM_ID" \
    --password "$APPLE_APP_PASSWORD" \
    --wait
  xcrun stapler staple "$DMG_OUT"
  xcrun stapler validate "$DMG_OUT"
else
  echo "warning: notarization skipped (set NOTARY_PROFILE, or APPLE_ID + APPLE_TEAM_ID + APPLE_APP_PASSWORD; and CODESIGN_IDENTITY to a Developer ID Application identity)" >&2
fi

(cd "$DIST" && shasum -a 256 "$(basename "$DMG_OUT")" > "$(basename "$DMG_OUT").sha256")
echo "Packaged: $DMG_OUT"
cat "$DMG_OUT.sha256"
