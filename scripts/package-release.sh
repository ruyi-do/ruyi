#!/usr/bin/env bash
# Package a reproducible Ruyi release tarball and SHA-256 checksum.
# Usage: bash scripts/package-release.sh [version]
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

RAW_VERSION="${1:-$(node -p "require('./package.json').version")}"
VERSION="${RAW_VERSION#v}"

GOOS_VAL="${TARGET_GOOS:-$(go env GOOS)}"
GOARCH_VAL="${TARGET_GOARCH:-$(go env GOARCH)}"
PLATFORM="${GOOS_VAL}-${GOARCH_VAL}"

DIST="$ROOT/.dist"
STAGE="$DIST/ruyi-${VERSION}-${PLATFORM}"
ARCHIVE="$DIST/ruyi-${VERSION}-${PLATFORM}.tar.gz"

rm -rf "$STAGE" "$ARCHIVE"
mkdir -p "$STAGE/bin"

echo "Building unified Go CLI+TUI binary for ${GOOS_VAL}/${GOARCH_VAL}..."
(
  cd "$ROOT/clients/tui"
  CGO_ENABLED=0 GOOS="$GOOS_VAL" GOARCH="$GOARCH_VAL" go build -trimpath -o "$STAGE/bin/ruyi" .
  cp "$STAGE/bin/ruyi" "$STAGE/bin/ruyi-tui"
)

echo "Building Go host binary for ${GOOS_VAL}/${GOARCH_VAL}..."
(
  cd "$ROOT/host-go"
  CGO_ENABLED=0 GOOS="$GOOS_VAL" GOARCH="$GOARCH_VAL" go build -trimpath -o "$STAGE/bin/ruyi-host" ./cmd/ruyi-host
)

if [ -x "$ROOT/.probe-out/ruyi_kernel" ] && [ "$GOOS_VAL" = "$(go env GOOS)" ] && [ "$GOARCH_VAL" = "$(go env GOARCH)" ]; then
  cp "$ROOT/.probe-out/ruyi_kernel" "$STAGE/bin/ruyi_kernel"
fi

mkdir -p "$STAGE/protocol" "$STAGE/host" "$STAGE/clients/cli" "$STAGE/clients/web-ide"
cp -R "$ROOT/protocol/src" "$STAGE/protocol/src"
cp "$ROOT/protocol/package.json" "$ROOT/protocol/tsconfig.json" "$STAGE/protocol/"
cp -R "$ROOT/protocol/deepseek" "$ROOT/protocol/rules" "$ROOT/protocol/events" "$STAGE/protocol/"

cp -R "$ROOT/host/src" "$STAGE/host/src"
cp "$ROOT/host/package.json" "$ROOT/host/tsconfig.json" "$STAGE/host/"

cp "$ROOT/clients/package.json" "$STAGE/clients/package.json"
cp "$ROOT/clients/cli/ruyi.ts" "$ROOT/clients/cli/README.md" "$STAGE/clients/cli/"
cp "$ROOT/clients/web-ide/client.ts" "$ROOT/clients/web-ide/index.html" "$ROOT/clients/web-ide/README.md" "$STAGE/clients/web-ide/"

cp "$ROOT/package.json" "$ROOT/pnpm-lock.yaml" "$ROOT/pnpm-workspace.yaml" "$ROOT/tsconfig.base.json" "$ROOT/README.md" "$ROOT/LICENSE" "$STAGE/"

tar -C "$DIST" -czf "$ARCHIVE" "ruyi-${VERSION}-${PLATFORM}"
rm -rf "$STAGE"

if command -v sha256sum >/dev/null 2>&1; then
  (cd "$DIST" && sha256sum "$(basename "$ARCHIVE")" > "$(basename "$ARCHIVE").sha256")
else
  (cd "$DIST" && shasum -a 256 "$(basename "$ARCHIVE")" > "$(basename "$ARCHIVE").sha256")
fi

echo "Packaged: $ARCHIVE"
cat "$ARCHIVE.sha256"
