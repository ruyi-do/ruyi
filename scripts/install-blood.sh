#!/usr/bin/env bash
# Install Blood v0.0.25 with pinned SHA-256 verification.
set -euo pipefail

VERSION="0.0.25"
OS="$(uname -s)"
ARCH="$(uname -m)"

case "${OS}-${ARCH}" in
  Linux-x86_64)
    ARCHIVE="blood-${VERSION}-linux-x86_64.tar.gz"
    EXPECTED_SHA="0c5e90877eda2a174500dbe02f37b35b0c5e771a7e60919b3eb42cb517fd7e84"
    ;;
  Linux-aarch64|Linux-arm64)
    ARCHIVE="blood-${VERSION}-linux-arm64.tar.gz"
    EXPECTED_SHA="68a0dd09f4386ee8a39c4120857e015fc94afa1830ca98341bb7a0fb294b2249"
    ;;
  Darwin-arm64)
    ARCHIVE="blood-${VERSION}-macos-arm64.tar.gz"
    EXPECTED_SHA="d480f13c805a11a829297fd5dcc9cb0cef71fbcbbacae87725dd3edaabdbe566"
    ;;
  *)
    echo "Unsupported platform for Blood ${VERSION}: ${OS}-${ARCH}" >&2
    exit 1
    ;;
esac

DEST="${HOME}/.blood/toolchains/v${VERSION}"
BIN_DIR="${HOME}/.blood/bin"
BLOOD_PATH="${BIN_DIR}/blood"

if [ ! -x "${BLOOD_PATH}" ]; then
  TMP="$(mktemp -d)"
  trap 'rm -rf "${TMP}"' EXIT
  URL="https://github.com/anomalyco/blood/releases/download/v${VERSION}/${ARCHIVE}"
  echo "Downloading ${URL}..."
  curl -fsSL "${URL}" -o "${TMP}/${ARCHIVE}"
  if command -v sha256sum >/dev/null 2>&1; then
    ACTUAL_SHA="$(sha256sum "${TMP}/${ARCHIVE}" | awk '{print $1}')"
  else
    ACTUAL_SHA="$(shasum -a 256 "${TMP}/${ARCHIVE}" | awk '{print $1}')"
  fi
  if [ "${ACTUAL_SHA}" != "${EXPECTED_SHA}" ]; then
    echo "SHA-256 mismatch for ${ARCHIVE}: expected ${EXPECTED_SHA}, got ${ACTUAL_SHA}" >&2
    exit 1
  fi
  mkdir -p "${DEST}" "${BIN_DIR}"
  tar -xzf "${TMP}/${ARCHIVE}" -C "${TMP}"
  FOUND="$(find "${TMP}" -maxdepth 3 -type f -name blood | head -n 1)"
  if [ -z "${FOUND}" ]; then
    echo "Could not locate blood binary in ${ARCHIVE}" >&2
    exit 1
  fi
  SRC_DIR="$(dirname "${FOUND}")"
  cp -a "${SRC_DIR}/." "${DEST}/"
  chmod +x "${DEST}/blood"
  ln -sf "${DEST}" "${HOME}/.blood/default"
  ln -sf ../default/blood "${BLOOD_PATH}"
fi

if [ -n "${GITHUB_ENV:-}" ]; then
  echo "BLOOD_BIN=${BLOOD_PATH}" >> "${GITHUB_ENV}"
fi
if [ -n "${GITHUB_PATH:-}" ]; then
  echo "${BIN_DIR}" >> "${GITHUB_PATH}"
fi
"${BLOOD_PATH}" --version | head -n 1
