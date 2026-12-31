#!/usr/bin/env bash
set -euo pipefail

LABEL="com.ruyi.evolve"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
TMPL="${SCRIPT_DIR}/com.ruyi.evolve.plist.tmpl"
DEST_DIR="${HOME}/Library/LaunchAgents"
DEST_PLIST="${DEST_DIR}/${LABEL}.plist"
GUI_DOMAIN="gui/$(id -u)"

ROUNDS="${ROUNDS:-3}"
HOUR="${HOUR:-3}"
MINUTE="${MINUTE:-0}"
WEBHOOK_URL="${EVOLVE_WEBHOOK_URL:-}"

render_plist() {
  local target="$1"
  python3 - "$TMPL" "$target" "$REPO_ROOT" "$HOME" "$ROUNDS" "$HOUR" "$MINUTE" "$WEBHOOK_URL" << 'PY'
import sys
from pathlib import Path

tmpl, target, repo_root, home, rounds, hour, minute, webhook = sys.argv[1:]
text = Path(tmpl).read_text(encoding="utf-8")
replacements = {
    "__REPO_ROOT__": repo_root,
    "__HOME__": home,
    "__ROUNDS__": rounds,
    "__HOUR__": hour,
    "__MINUTE__": minute,
    "__WEBHOOK_URL__": webhook,
}
for k, v in replacements.items():
    text = text.replace(k, v)
Path(target).write_text(text, encoding="utf-8")
PY
  plutil -lint "$target" >/dev/null
}

case "${1:-help}" in
  install)
    mkdir -p "$DEST_DIR" "${REPO_ROOT}/.git/evolve-logs"
    render_plist "$DEST_PLIST"
    launchctl bootout "${GUI_DOMAIN}/${LABEL}" 2>/dev/null || true
    launchctl bootstrap "$GUI_DOMAIN" "$DEST_PLIST"
    echo "INSTALLED: ${DEST_PLIST} (daily at $(printf '%02d:%02d' "$HOUR" "$MINUTE"), rounds=${ROUNDS})"
    ;;
  uninstall)
    launchctl bootout "${GUI_DOMAIN}/${LABEL}" 2>/dev/null || true
    rm -f "$DEST_PLIST"
    echo "UNINSTALLED: ${LABEL}"
    ;;
  status)
    launchctl print "${GUI_DOMAIN}/${LABEL}" 2>/dev/null || echo "NOT_LOADED: ${LABEL}"
    ;;
  run-now)
    launchctl kickstart -k "${GUI_DOMAIN}/${LABEL}"
    echo "TRIGGERED: ${LABEL} (tail -f ${REPO_ROOT}/.git/evolve-logs/launchd.out.log)"
    ;;
  render-check)
    tmp_plist="$(mktemp /tmp/com.ruyi.evolve.XXXXXX.plist)"
    trap 'rm -f "$tmp_plist"' EXIT
    render_plist "$tmp_plist"
    echo "RENDER_OK: ${tmp_plist} passed plutil -lint"
    ;;
  *)
    cat << 'USAGE'
Usage: bash scripts/install-evolve-launchd.sh <install|uninstall|status|run-now|render-check>

Optional env vars for install:
  ROUNDS=3 HOUR=3 MINUTE=0 EVOLVE_WEBHOOK_URL=https://... bash scripts/install-evolve-launchd.sh install
USAGE
    ;;
esac
