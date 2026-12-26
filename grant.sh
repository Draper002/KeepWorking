#!/usr/bin/env bash
# grant.sh — install ONLY the minimum-privilege passwordless grant that lets KeepWorking
# toggle lid-close sleep without a prompt. Self-contained: works from a clone OR from
# inside KeepWorking.app/Contents/Resources.
#
# Derived from Sleepless (MIT License, Copyright (c) 2026 Adam Boudjemaa).
# KeepWorking modifications Copyright (c) 2026 Draper (Draper002/KeepWorking).
#
# Writes ONE tightly scoped sudoers drop-in (/etc/sudoers.d/keepworking-disablesleep,
# root:wheel, 0440) permitting EXACTLY two commands and nothing else.
# Existing Sleepless files (/etc/sudoers.d/sleepless-disablesleep) are NEVER modified,
# widened, or deleted. See SECURITY.md. Undo with uninstall.sh.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SUDOERS_DST="/etc/sudoers.d/keepworking-disablesleep"
LEGACY_SUDOERS="/etc/sudoers.d/sleepless-disablesleep"

# Resolve the REAL user. Prefer KEEPWORKING_USER (passed by the app under the native auth
# sheet when running as root), then SLEEPLESS_USER, SUDO_USER, then the caller.
USER_NAME="${KEEPWORKING_USER:-${SLEEPLESS_USER:-${SUDO_USER:-$(id -un)}}}"
if [ -z "$USER_NAME" ] || [ "$USER_NAME" = "root" ]; then
  USER_NAME="$(stat -f%Su /dev/console 2>/dev/null || true)"
fi
if [ -z "$USER_NAME" ] || [ "$USER_NAME" = "root" ]; then
  echo "error: could not resolve a non-root user for the grant; refusing to install." >&2
  exit 1
fi
# Strict username validation to prevent sudoers/sed injection.
if ! printf '%s' "$USER_NAME" | grep -Eq '^[A-Za-z0-9._-]+$'; then
  echo "error: resolved username '$USER_NAME' contains unexpected characters; refusing to install." >&2
  exit 1
fi

# Run privileged steps with sudo normally, or directly when already root (native auth sheet).
SUDO="sudo"
[ "$(id -u)" -eq 0 ] && SUDO=""

# Source of truth for the grant line: repo template if present, else identical inline string.
TEMPLATE="$SCRIPT_DIR/keepworking.sudoers.template"
if [ -f "$TEMPLATE" ]; then
  GRANT="$(sed -n 's/^__USER__ /'"$USER_NAME"' /p' "$TEMPLATE" | tail -n 1)"
fi
if [ -z "${GRANT:-}" ]; then
  GRANT="$USER_NAME ALL=(root) NOPASSWD: /usr/bin/pmset -a disablesleep 0, /usr/bin/pmset -a disablesleep 1"
fi

echo "KeepWorking will install this passwordless grant at $SUDOERS_DST (root:wheel, 0440):"
echo ""
echo "    $GRANT"
echo ""
echo "It permits ONLY turning lid-close sleep on (1) or off (0). Nothing else."
echo "Existing Sleepless sudoers rules ($LEGACY_SUDOERS), if any, will NOT be modified or removed."
if [ "${1:-}" != "--yes" ] && [ "${1:-}" != "-y" ]; then
  read -r -p "Continue? [y/N] " reply
  case "$reply" in [yY]*) ;; *) echo "Aborted."; exit 1 ;; esac
fi

TMP="$(mktemp)"
trap 'rm -f "$TMP"' EXIT
printf '%s\n' "$GRANT" > "$TMP"
if ! $SUDO visudo -cf "$TMP" >/dev/null; then
  echo "error: generated sudoers failed validation; not installing." >&2
  exit 1
fi
$SUDO install -m 0440 -o root -g wheel "$TMP" "$SUDOERS_DST"
$SUDO visudo -c >/dev/null && echo "✅ grant installed and sudoers parses cleanly ($SUDOERS_DST)."
if $SUDO test -f "$LEGACY_SUDOERS"; then
  echo "   Note: existing Sleepless grant ($LEGACY_SUDOERS) was detected and left untouched."
fi
echo "   Toggle KeepWorking from the menu bar; it will no longer need a password."
