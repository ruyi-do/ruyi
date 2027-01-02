#!/usr/bin/env bash
# Install Blood v0.0.30 with pinned SHA-256 verification.
set -euo pipefail

VERSION="0.0.30"
OS="$(uname -s)"
ARCH="$(uname -m)"

case "${OS}-${ARCH}" in
  Linux-x86_64)
    ARCHIVE="blood-${VERSION}-linux-x86_64.tar.gz"
    EXPECTED_SHA="634709a5df3dcea0b6922ad6d48c426cfe92987f1457c4a13e678ab4915cf1ab"
    ;;
  Linux-aarch64|Linux-arm64)
    ARCHIVE="blood-${VERSION}-linux-arm64.tar.gz"
    EXPECTED_SHA="db755c912a1de54152ba1cb7bebcc0cf7266356416df4f29e650df3bae96a387"
    ;;
  Darwin-arm64)
    ARCHIVE="blood-${VERSION}-macos-arm64.tar.gz"
    EXPECTED_SHA="302e8fa1c7cdf15822870f8c4577eb7fd1f4796f06beedba6f545f2ac55007ed"
    ;;
  *)
    echo "Unsupported platform for Blood ${VERSION}: ${OS}-${ARCH}" >&2
    exit 1
    ;;
esac

DEST="${HOME}/.blood/toolchains/v${VERSION}"
BIN_DIR="${HOME}/.blood/bin"
BLOOD_PATH="${BIN_DIR}/blood"

INSTALLED_VERSION=""
if [ -x "${BLOOD_PATH}" ]; then
  INSTALLED_VERSION="$("${BLOOD_PATH}" --version 2>/dev/null | head -n 1 || true)"
fi

case "${INSTALLED_VERSION}" in
  "blood ${VERSION} "*)
    ;;
  *)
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
    rm -rf "${DEST}"
    mkdir -p "${DEST}" "${BIN_DIR}"
    EXTRACT="${TMP}/extract"
    mkdir -p "${EXTRACT}"
    tar -xzf "${TMP}/${ARCHIVE}" -C "${EXTRACT}"
    FOUND="$(find "${EXTRACT}" -maxdepth 3 -type f -name blood | head -n 1)"
    if [ -z "${FOUND}" ]; then
      echo "Could not locate blood binary in ${ARCHIVE}" >&2
      exit 1
    fi
    SRC_DIR="$(dirname "${FOUND}")"
    cp -a "${SRC_DIR}/." "${DEST}/"
    chmod +x "${DEST}/blood"
    rm -f "${HOME}/.blood/default" "${BLOOD_PATH}"
    ln -s "${DEST}" "${HOME}/.blood/default"
    ln -s ../default/blood "${BLOOD_PATH}"
    ;;
esac

if [ -n "${GITHUB_ENV:-}" ]; then
  echo "BLOOD_BIN=${BLOOD_PATH}" >> "${GITHUB_ENV}"
fi
if [ -n "${GITHUB_PATH:-}" ]; then
  echo "${BIN_DIR}" >> "${GITHUB_PATH}"
fi
"${BLOOD_PATH}" --version | head -n 1
