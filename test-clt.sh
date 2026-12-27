#!/usr/bin/env bash
# test-clt.sh — compile and run all 24 KeepWorkingCore pure-Swift unit tests using ONLY
# Apple Command Line Tools (`swiftc`), with ZERO Xcode and ZERO XCTest dependency.
#
# Safety guarantees:
#   - Compiles into an isolated temporary directory removed automatically on exit.
#   - Never launches KeepWorking.app, never invokes sudo/pmset/osascript, never touches
#     network sockets, UserDefaults, LaunchAgents, or host power settings.
set -euo pipefail

REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

command -v swiftc >/dev/null || {
  echo "error: swiftc not found. Install Command Line Tools: xcode-select --install" >&2
  exit 1
}

TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT

set -- -warnings-as-errors -O
if [ -n "${TARGET:-}" ]; then
  set -- "$@" -target "$TARGET"
fi

echo "==> Compiling KeepWorkingCore CLT test runner in isolated temp dir"
swiftc "$@" \
  "$REPO/Sources/KeepWorkingCore/Models.swift" \
  "$REPO/Sources/KeepWorkingCore/Parsers.swift" \
  "$REPO/Sources/KeepWorkingCore/Localization.swift" \
  "$REPO/Sources/KeepWorkingCore/Protocols.swift" \
  "$REPO/Sources/KeepWorkingCore/KeepWorkingEngine.swift" \
  "$REPO/Tests/KeepWorkingCoreTests/KeepWorkingTestSuite.swift" \
  "$REPO/Tests/KeepWorkingCoreCLIRunner/main.swift" \
  -o "$TMP_DIR/KeepWorkingCoreTestsCLI"

echo "==> Running KeepWorkingCore pure-Swift tests (no pmset/sudo/AppKit)"
"$TMP_DIR/KeepWorkingCoreTestsCLI"
