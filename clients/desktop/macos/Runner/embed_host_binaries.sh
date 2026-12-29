#!/bin/sh
# Embeds ruyi-host and ruyi_kernel into Ruyi.app/Contents/Resources/bin during Xcode builds.
set -eu

REPO_ROOT="${PROJECT_DIR}/../../.."
DEST_BIN="${TARGET_BUILD_DIR}/${UNLOCALIZED_RESOURCES_FOLDER_PATH}/bin"
mkdir -p "$DEST_BIN"

export PATH="/opt/homebrew/bin:/usr/local/bin:/usr/local/go/bin:$PATH"

HOST_SRC="$REPO_ROOT/.probe-out/ruyi-host"
HOST_DST="$DEST_BIN/ruyi-host"
if [ -x "$HOST_SRC" ]; then
  cp -f "$HOST_SRC" "$HOST_DST"
  chmod 755 "$HOST_DST"
elif command -v go >/dev/null 2>&1 && [ -d "$REPO_ROOT/host-go" ]; then
  (cd "$REPO_ROOT/host-go" && CGO_ENABLED=0 go build -trimpath -o "$HOST_DST" ./cmd/ruyi-host)
  chmod 755 "$HOST_DST"
else
  echo "warning: ruyi-host not found at $HOST_SRC and go not found in PATH; skipping embed"
fi

KERNEL_SRC="$REPO_ROOT/.probe-out/ruyi_kernel"
KERNEL_DST="$DEST_BIN/ruyi_kernel"
if [ -x "$KERNEL_SRC" ]; then
  cp -f "$KERNEL_SRC" "$KERNEL_DST"
  chmod 755 "$KERNEL_DST"
fi

SIGN_ID="${EXPANDED_CODE_SIGN_IDENTITY:-}"
if [ -z "$SIGN_ID" ]; then
  SIGN_ID="-"
fi
for bin in "$HOST_DST" "$KERNEL_DST"; do
  if [ -x "$bin" ]; then
    codesign --force --sign "$SIGN_ID" "$bin"
  fi
done
