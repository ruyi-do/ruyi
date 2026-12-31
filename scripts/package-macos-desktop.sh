#!/usr/bin/env bash
# Package Ruyi.app and a macOS .dmg with embedded ruyi-host and ruyi_kernel binaries.
# Usage: bash scripts/package-macos-desktop.sh [version]
#
# Signing / notarization environment:
#   CODESIGN_IDENTITY       Developer ID Application identity (name or SHA-1 hash); default "-" (ad-hoc).
#   APPLE_API_KEY           Path to an App Store Connect API key (.p8) — preferred for CI.
#   APPLE_API_KEY_ID        Key ID of APPLE_API_KEY.
#   APPLE_API_ISSUER        Issuer ID for team API keys.
#   APPLE_ID, APPLE_TEAM_ID, APPLE_APP_PASSWORD   Alternative Apple ID notarization credentials.
#   NOTARY_PROFILE          Existing notarytool keychain profile (local use).
#   REQUIRE_NOTARIZATION=1  Fail when notarization credentials are missing (official release tags set this).
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

RAW_VERSION="${1:-$(cat "$ROOT/VERSION" 2>/dev/null || echo 0.0.0)}"
VERSION="${RAW_VERSION#v}"
IDENTITY="${CODESIGN_IDENTITY:--}"
FLUTTER_BIN="${FLUTTER_BIN:-$(command -v flutter || echo "$HOME/fvm/default/bin/flutter")}"

BUILD_NUMBER="${BUILD_NUMBER:-1}"

die() {
  echo "error: $*" >&2
  exit 1
}

if [ ! -x "$FLUTTER_BIN" ]; then
  echo "error: flutter binary not found (set FLUTTER_BIN)" >&2
  exit 1
fi

# Resolve notarization credentials. Partial configuration is always an error so a
# misconfigured release cannot silently ship an unsigned / unnotarized DMG.
NOTARY_MODE=""
NOTARY_CRED_HINT="APPLE_API_KEY + APPLE_API_KEY_ID + APPLE_API_ISSUER, APPLE_ID + APPLE_TEAM_ID + APPLE_APP_PASSWORD, or NOTARY_PROFILE"

if [ -n "${APPLE_API_KEY:-}" ] || [ -n "${APPLE_API_KEY_ID:-}" ] || [ -n "${APPLE_API_ISSUER:-}" ]; then
  if [ -z "${APPLE_API_KEY:-}" ] || [ -z "${APPLE_API_KEY_ID:-}" ] || [ -z "${APPLE_API_ISSUER:-}" ]; then
    die "incomplete App Store Connect API key credentials (need APPLE_API_KEY + APPLE_API_KEY_ID + APPLE_API_ISSUER)"
  fi
  [ -f "$APPLE_API_KEY" ] && [ -r "$APPLE_API_KEY" ] || die "APPLE_API_KEY is not a readable file: $APPLE_API_KEY"
  NOTARY_MODE="api-key"
elif [ -n "${APPLE_ID:-}" ] || [ -n "${APPLE_TEAM_ID:-}" ] || [ -n "${APPLE_APP_PASSWORD:-}" ]; then
  if [ -z "${APPLE_ID:-}" ] || [ -z "${APPLE_TEAM_ID:-}" ] || [ -z "${APPLE_APP_PASSWORD:-}" ]; then
    die "incomplete Apple ID notarization credentials (need APPLE_ID + APPLE_TEAM_ID + APPLE_APP_PASSWORD)"
  fi
  NOTARY_MODE="apple-id"
elif [ -n "${NOTARY_PROFILE:-}" ]; then
  NOTARY_MODE="profile"
fi

IDENTITY_LINE=""
if [ "$IDENTITY" != "-" ]; then
  IDENTITY_LIST="$(security find-identity -v -p codesigning 2>/dev/null || true)"
  while IFS= read -r line; do
    case "$line" in
      *"$IDENTITY"*) IDENTITY_LINE="$line"; break ;;
    esac
  done <<< "$IDENTITY_LIST"
  if [ -z "$IDENTITY_LINE" ]; then
    die "signing identity not found in keychain: $IDENTITY (import the Developer ID Application certificate and private key first)"
  fi
fi

if [ -n "$NOTARY_MODE" ]; then
  if [ "$IDENTITY" = "-" ]; then
    die "notarization requires CODESIGN_IDENTITY to be a Developer ID Application identity"
  fi
  case "$IDENTITY_LINE" in
    *"Developer ID Application"*) ;;
    *) die "CODESIGN_IDENTITY must be a Developer ID Application identity, got: $IDENTITY" ;;
  esac
elif [ "${REQUIRE_NOTARIZATION:-0}" = "1" ]; then
  die "notarization credentials missing (REQUIRE_NOTARIZATION=1; set $NOTARY_CRED_HINT and CODESIGN_IDENTITY)"
else
  echo "warning: notarization skipped (set $NOTARY_CRED_HINT and CODESIGN_IDENTITY to a Developer ID Application identity)" >&2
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
  echo "error: ruyi_kernel not found; build it with 'make kernel-build' or install Blood before packaging" >&2
  exit 1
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

sign_macho_dir() {
  local dir="$1"
  [ -d "$dir" ] || return 0
  local bin kind
  while IFS= read -r -d '' bin; do
    kind="$(file -b "$bin" 2>/dev/null || true)"
    case "$kind" in
      *Mach-O*) codesign "${SIGN_ARGS[@]}" "$bin" ;;
    esac
  done < <(find "$dir" -type f -print0)
}

echo "Signing nested frameworks, embedded binaries, and Ruyi.app (identity: $IDENTITY)..."
for nested_dir in \
  "$APP_OUT/Contents/Frameworks" \
  "$APP_OUT/Contents/PlugIns" \
  "$APP_OUT/Contents/Helpers" \
  "$APP_OUT/Contents/MacOS" \
  "$APP_OUT/Contents/Resources/bin"; do
  sign_macho_dir "$nested_dir"
done

# Sign nested bundles from the inside out after their Mach-O payloads.
for nested_root in "$APP_OUT/Contents/Frameworks" "$APP_OUT/Contents/PlugIns" "$APP_OUT/Contents/Helpers"; do
  [ -d "$nested_root" ] || continue
  while IFS= read -r -d '' bundle; do
    codesign "${SIGN_ARGS[@]}" "$bundle"
  done < <(find "$nested_root" -depth -type d \( -name '*.framework' -o -name '*.appex' -o -name '*.app' -o -name '*.bundle' -o -name '*.xpc' \) -print0)
done

codesign "${SIGN_ARGS[@]}" --entitlements "$ROOT/clients/desktop/macos/Runner/Release.entitlements" "$APP_OUT"
codesign --verify --deep --strict --verbose=2 "$APP_OUT"
if [ "$IDENTITY" != "-" ]; then
  APP_SIGNATURE="$(codesign -dv --verbose=2 "$APP_OUT" 2>&1)"
  case "$APP_SIGNATURE" in
    *"Authority=Developer ID Application:"*) ;;
    *) die "Ruyi.app is not signed with a Developer ID Application certificate" ;;
  esac
fi

cp -R "$APP_OUT" "$STAGE/Ruyi.app"
ln -s /Applications "$STAGE/Applications"

echo "Creating DMG: $DMG_OUT"
hdiutil create -volname "Ruyi" -srcfolder "$STAGE" -ov -format UDZO "$DMG_OUT" >/dev/null
rm -rf "$STAGE" "$BIN_STAGE"

if [ "$IDENTITY" != "-" ]; then
  echo "Signing DMG..."
  codesign --force --sign "$IDENTITY" --timestamp "$DMG_OUT"
  codesign --verify --verbose=2 "$DMG_OUT"
fi

NOTARY_JSON=""
NOTARY_TMP_DIR=""
NOTARY_KEYCHAIN=""
cleanup_notary() {
  if [ -n "${NOTARY_KEYCHAIN:-}" ]; then
    security delete-keychain "$NOTARY_KEYCHAIN" >/dev/null 2>&1 || true
  fi
  if [ -n "${NOTARY_TMP_DIR:-}" ]; then
    rm -rf "$NOTARY_TMP_DIR"
  fi
  if [ -n "${NOTARY_JSON:-}" ]; then
    rm -f "$NOTARY_JSON"
  fi
}
trap cleanup_notary EXIT

if [ -n "$NOTARY_MODE" ]; then
  case "$NOTARY_MODE" in
    api-key)
      echo "Notarizing DMG with App Store Connect API key (key id: $APPLE_API_KEY_ID)..."
      NOTARY_AUTH_ARGS=(--key "$APPLE_API_KEY" --key-id "$APPLE_API_KEY_ID" --issuer "$APPLE_API_ISSUER")
      ;;
    apple-id)
      echo "Notarizing DMG with Apple ID $APPLE_ID..."
      NOTARY_TMP_DIR="$(mktemp -d)"
      NOTARY_KEYCHAIN="$NOTARY_TMP_DIR/notary.keychain-db"
      NOTARY_KEYCHAIN_PASS="$(openssl rand -hex 24)"
      NOTARY_PROFILE_TMP="ruyi-notary-$$"
      security create-keychain -p "$NOTARY_KEYCHAIN_PASS" "$NOTARY_KEYCHAIN"
      security unlock-keychain -p "$NOTARY_KEYCHAIN_PASS" "$NOTARY_KEYCHAIN"
      security set-keychain-settings -lut 21600 "$NOTARY_KEYCHAIN"
      xcrun notarytool store-credentials "$NOTARY_PROFILE_TMP" \
        --apple-id "$APPLE_ID" \
        --team-id "$APPLE_TEAM_ID" \
        --password "$APPLE_APP_PASSWORD" \
        --keychain "$NOTARY_KEYCHAIN" \
        --no-validate
      NOTARY_AUTH_ARGS=(--keychain-profile "$NOTARY_PROFILE_TMP" --keychain "$NOTARY_KEYCHAIN")
      ;;
    profile)
      echo "Notarizing DMG with keychain profile $NOTARY_PROFILE..."
      NOTARY_AUTH_ARGS=(--keychain-profile "$NOTARY_PROFILE")
      ;;
  esac

  NOTARY_JSON="$(mktemp)"
  if ! xcrun notarytool submit "$DMG_OUT" "${NOTARY_AUTH_ARGS[@]}" --wait --timeout 30m --output-format json > "$NOTARY_JSON" 2>&1; then
    cat "$NOTARY_JSON" >&2
    NOTARY_STATUS="$(sed -n 's/.*"status"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' "$NOTARY_JSON" | head -n 1 || true)"
    NOTARY_ID="$(sed -n 's/.*"id"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' "$NOTARY_JSON" | head -n 1 || true)"
    if [ -n "$NOTARY_ID" ]; then
      echo "Fetching notarization log for submission $NOTARY_ID..." >&2
      xcrun notarytool log "$NOTARY_ID" "${NOTARY_AUTH_ARGS[@]}" >&2 || true
    fi
    die "Apple notarization failed (status: ${NOTARY_STATUS:-unknown})"
  fi
  cat "$NOTARY_JSON"
  NOTARY_STATUS="$(sed -n 's/.*"status"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' "$NOTARY_JSON" | head -n 1 || true)"
  if [ "$NOTARY_STATUS" != "Accepted" ]; then
    NOTARY_ID="$(sed -n 's/.*"id"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' "$NOTARY_JSON" | head -n 1 || true)"
    if [ -n "$NOTARY_ID" ]; then
      xcrun notarytool log "$NOTARY_ID" "${NOTARY_AUTH_ARGS[@]}" >&2 || true
    fi
    die "Apple notarization was not accepted (status: ${NOTARY_STATUS:-unknown})"
  fi
  rm -f "$NOTARY_JSON"
  NOTARY_JSON=""

  echo "Stapling and validating notarization ticket..."
  xcrun stapler staple "$DMG_OUT"
  xcrun stapler validate "$DMG_OUT"

  echo "Verifying Gatekeeper assessment..."
  spctl --assess --type open --context context:primary-signature --verbose=4 "$DMG_OUT"
  spctl --assess --type execute --verbose=4 "$APP_OUT"
fi

(cd "$DIST" && shasum -a 256 "$(basename "$DMG_OUT")" > "$(basename "$DMG_OUT").sha256")
echo "Packaged: $DMG_OUT"
cat "$DMG_OUT.sha256"
