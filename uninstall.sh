#!/usr/bin/env bash
# uninstall.sh — cleanly remove KeepWorking: restore normal sleep, quit the app, remove
# KeepWorking.app, its login item, AND its passwordless grant. Verifies revocation.
#
# Derived from Sleepless (MIT License, Copyright (c) 2026 Adam Boudjemaa).
# KeepWorking modifications Copyright (c) 2026 Draper (Draper002/KeepWorking).
#
# Safety guarantee: NEVER modifies or deletes a separate Sleepless installation
# (/Applications/Sleepless.app, com.aboudjem.Sleepless, or /etc/sudoers.d/sleepless-disablesleep).
set -uo pipefail   # not -e: attempt every cleanup step even if one is already absent

APP_NAME="KeepWorking"
APP="/Applications/$APP_NAME.app"
BUNDLE_ID="com.draper002.KeepWorking"
SUDOERS_DST="/etc/sudoers.d/keepworking-disablesleep"
LEGACY_SUDOERS="/etc/sudoers.d/sleepless-disablesleep"
LAUNCH_AGENT="$HOME/Library/LaunchAgents/$BUNDLE_ID.plist"

echo "KeepWorking uninstaller"
echo "======================="

# 1. Restore normal sleep BEFORE removing the grant (a reboot also resets disablesleep to 0).
echo "==> Restoring normal sleep (disablesleep 0)"
if sudo -n /usr/bin/pmset -a disablesleep 0 2>/dev/null || sudo /usr/bin/pmset -a disablesleep 0; then
  SLEEP_STATE="$(pmset -g 2>/dev/null | awk 'tolower($1)=="sleepdisabled" {print $2}')"
  echo "    SleepDisabled is now: ${SLEEP_STATE:-0 (absent)}"
else
  echo "    ⚠️  could not restore disablesleep automatically; run 'sudo /usr/bin/pmset -a disablesleep 0' or reboot."
fi

# 2. Quit the app + remove the KeepWorking login item.
echo "==> Quitting $APP_NAME + removing login item"
osascript -e "quit app \"$APP_NAME\"" 2>/dev/null || true
launchctl bootout "gui/$(id -u)/$BUNDLE_ID" 2>/dev/null || true
rm -f "$LAUNCH_AGENT"

# 3. Remove KeepWorking.app (never touches Sleepless.app).
echo "==> Removing $APP"
rm -rf "$APP"

# 4. Remove ONLY KeepWorking's passwordless grant (never touches Sleepless's grant).
echo "==> Removing KeepWorking passwordless grant ($SUDOERS_DST)"
sudo rm -f "$SUDOERS_DST"
sudo visudo -c >/dev/null && echo "    sudoers still parses cleanly"

# 5. Proof of revocation (check /etc/sudoers.d via sudo BEFORE clearing cached credentials,
#    because /etc/sudoers.d is mode 0750 root:wheel on macOS).
echo "==> Verifying KeepWorking grant is gone"
HAS_KEEPWORKING_GRANT=0
sudo test -e "$SUDOERS_DST" && HAS_KEEPWORKING_GRANT=1
HAS_LEGACY_GRANT=0
sudo test -e "$LEGACY_SUDOERS" && HAS_LEGACY_GRANT=1

if [ "$HAS_KEEPWORKING_GRANT" -eq 1 ]; then
  echo "    ⚠️  unexpected: $SUDOERS_DST still exists."
else
  echo "    ✅ removed: $SUDOERS_DST no longer exists."
fi

sudo -k
if sudo -n /usr/bin/pmset -a disablesleep 0 2>/dev/null; then
  if [ "$HAS_LEGACY_GRANT" -eq 1 ]; then
    echo "    ℹ️  note: 'sudo -n pmset ...' still runs passwordless because the separate"
    echo "       Sleepless grant ($LEGACY_SUDOERS) is still present and was intentionally untouched."
    echo "       If you also want to remove Sleepless, run Sleepless's own uninstaller."
  else
    echo "    ⚠️  unexpected: pmset still ran without a password — audit /etc/sudoers.d/"
  fi
else
  echo "    ✅ revoked: 'sudo -n pmset …' now requires a password again."
fi

echo ""
echo "Done. KeepWorking and its grant are removed. KeepWorking preferences can be cleared with:"
echo "  defaults delete $BUNDLE_ID 2>/dev/null || true"
