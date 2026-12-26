#!/usr/bin/env bash
# install.sh — build KeepWorking, install it to /Applications, add the minimum-privilege
# passwordless grant, and install a user-session login item.
#
# Derived from Sleepless (MIT License, Copyright (c) 2026 Adam Boudjemaa).
# KeepWorking modifications Copyright (c) 2026 Draper (Draper002/KeepWorking).
#
# Security & coexistence guarantees:
#   - Never silently replaces, modifies, or deletes an existing Sleepless.app, its
#     LaunchAgent, its UserDefaults, or /etc/sudoers.d/sleepless-disablesleep.
#   - Never widens the sudoers grant beyond the exact two pmset commands.
#   - Starts idle on login unless the user explicitly opts into Auto-Restore inside the app.
#   - Back everything out cleanly with ./uninstall.sh.
set -euo pipefail

REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
APP_NAME="KeepWorking"
APP="/Applications/$APP_NAME.app"
BUNDLE_ID="com.draper002.KeepWorking"
SUDOERS_DST="/etc/sudoers.d/keepworking-disablesleep"
LAUNCH_AGENT="$HOME/Library/LaunchAgents/$BUNDLE_ID.plist"
USER_NAME="$(id -un)"

echo "KeepWorking installer"
echo "====================="
if [ -d "/Applications/Sleepless.app" ] || [ -f "/etc/sudoers.d/sleepless-disablesleep" ]; then
  echo "Note: Existing Sleepless installation detected."
  echo "      KeepWorking installs side-by-side and will NOT replace or delete Sleepless."
  echo ""
fi
echo "This will:"
echo "  1. Build $APP_NAME.app and copy it to /Applications."
echo "  2. Install a passwordless sudo grant at $SUDOERS_DST (root:wheel, 0440) for EXACTLY:"
echo ""
echo "       $USER_NAME ALL=(root) NOPASSWD: /usr/bin/pmset -a disablesleep 0, /usr/bin/pmset -a disablesleep 1"
echo ""
echo "     That is the only thing it permits — turn lid-close sleep on or off. Nothing else."
echo "  3. Add a user-session login item (~/Library/LaunchAgents/$BUNDLE_ID.plist)."
echo "     (KeepWorking starts idle at login; Auto-Restore is OFF by default and never"
echo "     bypasses macOS login or security protections.)"
echo ""
read -r -p "Continue? [y/N] " reply
case "$reply" in [yY]*) ;; *) echo "Aborted."; exit 1 ;; esac

# 1. Build into /Applications.
echo "==> Building into /Applications"
DEST=/Applications "$REPO/build.sh" /Applications

# 2. Passwordless grant (delegated to grant.sh, the single source of truth).
echo "==> Installing passwordless grant (you'll be asked for your password once)"
"$REPO/grant.sh" --yes

# 3. User-session login item (never a root LaunchDaemon).
echo "==> Installing login item"
mkdir -p "$HOME/Library/LaunchAgents"
cat > "$LAUNCH_AGENT" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>Label</key>            <string>$BUNDLE_ID</string>
    <key>ProgramArguments</key> <array><string>/usr/bin/open</string><string>-a</string><string>$APP</string></array>
    <key>RunAtLoad</key>        <true/>
    <key>KeepAlive</key>        <false/>
    <key>ProcessType</key>      <string>Interactive</string>
</dict>
</plist>
PLIST
launchctl bootout "gui/$(id -u)/$BUNDLE_ID" 2>/dev/null || true
launchctl bootstrap "gui/$(id -u)" "$LAUNCH_AGENT" 2>/dev/null || true

# Launch now.
open "$APP"

echo ""
echo "✅ Installed $APP_NAME."
echo "   Click the coffee cup in your menu bar to configure power mode, timer, and language."
echo "   To remove KeepWorking and its grant (without touching Sleepless): ./uninstall.sh"
