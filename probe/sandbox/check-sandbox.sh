#!/usr/bin/env bash
# Sandbox availability probe (P0). macOS: Seatbelt profile that only allows writes
# under a session temp root and denies network outbound. Linux: bubblewrap + Landlock
# indicators (full Landlock enforcement is verified again in M4).
set -u

case "$(uname -s)" in
  Darwin)
    if ! command -v sandbox-exec >/dev/null 2>&1; then
      echo '{"seatbelt":false,"pass":false,"error":"sandbox-exec missing"}'
      exit 1
    fi
    TMPD=$(mktemp -d "${TMPDIR:-/tmp}/ruyi-sb.XXXXXX")
    TMPR=$(cd "$TMPD" && pwd -P)
    OUTSIDE="$HOME/.ruyi-sandbox-check-$$"
    PROFILE="(version 1)(allow default)(deny file-write*)(allow file-write* (subpath \"$TMPR\"))"
    sandbox-exec -p "$PROFILE" /bin/sh -c "printf inside > '$TMPR/a.txt'" >/dev/null 2>&1
    INSIDE_RC=$?
    sandbox-exec -p "$PROFILE" /bin/sh -c "printf outside > '$OUTSIDE'" >/dev/null 2>&1
    OUTSIDE_RC=$?
    sandbox-exec -p "(version 1)(allow default)(deny network-outbound)" /bin/sh -c "true" >/dev/null 2>&1
    NET_RC=$?
    INSIDE_OK=false; [ "$INSIDE_RC" -eq 0 ] && [ -f "$TMPR/a.txt" ] && INSIDE_OK=true
    OUTSIDE_OK=false; [ "$OUTSIDE_RC" -ne 0 ] && [ ! -e "$OUTSIDE" ] && OUTSIDE_OK=true
    NET_OK=false; [ "$NET_RC" -eq 0 ] && NET_OK=true
    PASS=false
    if [ "$INSIDE_OK" = true ] && [ "$OUTSIDE_OK" = true ] && [ "$NET_OK" = true ]; then PASS=true; fi
    rm -rf "$TMPD"
    rm -f "$OUTSIDE"
    printf '{"seatbelt":true,"write_allow_inside":%s,"write_deny_outside":%s,"net_deny_profile_ok":%s,"pass":%s}\n' \
      "$INSIDE_OK" "$OUTSIDE_OK" "$NET_OK" "$PASS"
    [ "$PASS" = true ]
    ;;
  Linux)
    BWRAP=false
    if command -v bwrap >/dev/null 2>&1; then
      if bwrap --ro-bind / / --unshare-net /bin/true >/dev/null 2>&1; then BWRAP=true; fi
    fi
    LANDLOCK=false
    if [ -e /sys/kernel/security/landlock ] || grep -q "landlock" /proc/filesystems 2>/dev/null; then LANDLOCK=true; fi
    # GAP-01: verify the bwrap --tmpfs masking of sensitive dirs (~/.ruyi/auth.json
    # etc.) actually hides contents from inside the sandbox. Use a throwaway HOME
    # so the probe never depends on real credentials.
    MASK_OK=false
    if [ "$BWRAP" = true ]; then
      MASK_HOME=$(mktemp -d "${TMPDIR:-/tmp}/ruyi-mask-home.XXXXXX")
      mkdir -p "$MASK_HOME/.ruyi"
      printf 'probe-secret' > "$MASK_HOME/.ruyi/auth.json"
      # Mask the temp HOME's .ruyi with tmpfs; reading auth.json inside must fail.
      if bwrap --ro-bind / / --tmpfs "$MASK_HOME/.ruyi" --unshare-net /bin/sh -c "cat '$MASK_HOME/.ruyi/auth.json'" >/dev/null 2>&1; then
        MASK_OK=false
      else
        MASK_OK=true
      fi
      rm -rf "$MASK_HOME"
    fi
    # Host Linux shell sandbox enforces mount + network isolation via bwrap;
    # report Landlock honestly as advisory metadata on kernels that omit it (e.g. Azure CI).
    PASS="$BWRAP"
    printf '{"bwrap":%s,"landlock":%s,"sensitive_dir_masked":%s,"pass":%s}\n' "$BWRAP" "$LANDLOCK" "$MASK_OK" "$PASS"
    [ "$PASS" = true ]
    ;;
  *)
    echo '{"pass":false,"error":"unsupported platform for sandbox probe"}'
    exit 1
    ;;
esac
