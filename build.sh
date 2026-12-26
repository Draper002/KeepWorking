#!/usr/bin/env bash
# build.sh — compile KeepWorking.app from source with the Command Line Tools only.
#
# Derived from Sleepless (MIT License, Copyright (c) 2026 Adam Boudjemaa).
# KeepWorking modifications Copyright (c) 2026 Draper (Draper002/KeepWorking).
#
# No Xcode project required: just `swiftc` + a hand-assembled .app bundle, ad-hoc signed.
# Works from any clone (no hardcoded paths or usernames).
#
# Usage:
#   ./build.sh                      # build into ./build/KeepWorking.app
#   ./build.sh /Applications        # build straight into /Applications
#   DEST=/Applications ./build.sh   # same, via env
#   ./build.sh --regen-icon         # re-render assets/KeepWorking.icns from make-icon.swift first
#
# Security constraint (preserved from upstream):
#   It NEVER touches sudo, sleep settings, or the menu bar.
#   Use install.sh / grant.sh for the one-time passwordless grant.
set -euo pipefail

REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
APP_NAME="KeepWorking"
# macOS arm64 target. Override with TARGET=... (e.g. CI uses arm64-apple-macos13.0).
TARGET="${TARGET:-arm64-apple-macos26.0}"

# Destination: first non-flag arg, else $DEST, else ./build
DEST="${DEST:-}"
REGEN_ICON=0
for arg in "$@"; do
  case "$arg" in
    --regen-icon) REGEN_ICON=1 ;;
    *) DEST="$arg" ;;
  esac
done
DEST="${DEST:-$REPO/build}"

APP="$DEST/$APP_NAME.app"
CONTENTS="$APP/Contents"

echo "==> Building $APP_NAME.app"
echo "    repo:   $REPO"
echo "    dest:   $DEST"
echo "    target: $TARGET"

command -v swiftc >/dev/null || { echo "error: swiftc not found. Install the Command Line Tools: xcode-select --install" >&2; exit 1; }

# 1. Optionally regenerate the icon from the SF Symbol (needs a GUI session for AppKit).
ICNS="$REPO/assets/$APP_NAME.icns"
FALLBACK_ICNS="$REPO/assets/Sleepless.icns"
if [ "$REGEN_ICON" = "1" ]; then
  echo "==> Regenerating icon from make-icon.swift"
  TMP_ICON="$(mktemp -d)"
  swiftc -O -framework AppKit "$REPO/make-icon.swift" -o "$TMP_ICON/mkicon"
  "$TMP_ICON/mkicon" "$TMP_ICON"
  iconutil -c icns "$TMP_ICON/$APP_NAME.iconset" -o "$ICNS"
  rm -rf "$TMP_ICON"
fi

if [ ! -f "$ICNS" ] && [ -f "$FALLBACK_ICNS" ]; then
  ICNS="$FALLBACK_ICNS"
fi
[ -f "$ICNS" ] || { echo "error: missing app icon (run ./build.sh --regen-icon)" >&2; exit 1; }

# 2. Compile the pure-Swift core + AppKit shell executable.
echo "==> Compiling KeepWorkingCore + App.swift"
BIN_TMP="$(mktemp -d)"
swiftc -O -parse-as-library -target "$TARGET" \
  -framework AppKit -framework ServiceManagement -framework Network \
  "$REPO/Sources/KeepWorkingCore/Models.swift" \
  "$REPO/Sources/KeepWorkingCore/Parsers.swift" \
  "$REPO/Sources/KeepWorkingCore/Localization.swift" \
  "$REPO/Sources/KeepWorkingCore/Protocols.swift" \
  "$REPO/Sources/KeepWorkingCore/KeepWorkingEngine.swift" \
  "$REPO/App.swift" \
  -o "$BIN_TMP/$APP_NAME"

# 3. Assemble the bundle: Contents/{Info.plist, MacOS/<exe>, Resources/<name>.icns}
echo "==> Assembling bundle"
rm -rf "$APP"
mkdir -p "$CONTENTS/MacOS" "$CONTENTS/Resources"
cp "$REPO/Info.plist" "$CONTENTS/Info.plist"
cp "$BIN_TMP/$APP_NAME" "$CONTENTS/MacOS/$APP_NAME"
cp "$ICNS" "$CONTENTS/Resources/$APP_NAME.icns"
chmod +x "$CONTENTS/MacOS/$APP_NAME"
# Ship grant + uninstall scripts inside the bundle for standalone users.
cp "$REPO/grant.sh" "$REPO/uninstall.sh" "$CONTENTS/Resources/"
chmod +x "$CONTENTS/Resources/grant.sh" "$CONTENTS/Resources/uninstall.sh"
rm -rf "$BIN_TMP"

# 4. Ad-hoc sign (no Apple Developer ID needed; trust comes from building it yourself).
echo "==> Ad-hoc signing"
codesign --force --deep --sign - "$APP"
codesign --verify --verbose=1 "$APP" 2>&1 | sed 's/^/    /' || true

echo ""
echo "✅ Built $APP"
echo "   Launch it:  open \"$APP\""
echo "   For lid-closed keep-awake to work, run ./install.sh (or grant.sh) once to add the"
echo "   minimum-privilege passwordless grant (it explains exactly what it installs)."
