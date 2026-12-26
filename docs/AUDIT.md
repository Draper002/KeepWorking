# Audit & Verify KeepWorking

KeepWorking asks for a narrow slice of root privilege, so every file should be easy to
audit directly. Derived from [Sleepless](https://github.com/Aboudjem/Sleepless) (MIT
License © 2026 Adam Boudjemaa, baseline `2a690e50724ffc17440ef58e5e0c9f69c82452fa`).

## Source Audit Map

| File | What to check |
|---|---|
| [`Sources/KeepWorkingCore/Models.swift`](../Sources/KeepWorkingCore/Models.swift) | Pure Foundation data models, defaults (20% floor, auto-restore OFF, monitors OFF). |
| [`Sources/KeepWorkingCore/Parsers.swift`](../Sources/KeepWorkingCore/Parsers.swift) | Strict `pmset -g` & `pmset -g batt` parsers (explicit unknown/parse-error handling, never defaults to 100%), timer validator, process-name sanitizer stripping CLI args/secrets. |
| [`Sources/KeepWorkingCore/KeepWorkingEngine.swift`](../Sources/KeepWorkingCore/KeepWorkingEngine.swift) | Pure state machine: opt-in login restore gate, thermal debounce/critical cutoff, power transitions, exit verification, crash leftover recovery, bounded retries, deduplicated/throttled alerts. |
| [`Sources/KeepWorkingCore/Localization.swift`](../Sources/KeepWorkingCore/Localization.swift) | Complete Simplified Chinese & English UI and alert copy. |
| [`App.swift`](../App.swift) | Thin macOS AppKit shell. Only privileged execution is `sudo -n /usr/bin/pmset -a disablesleep 0/1` via argv array. Optional monitors use local `NWPathMonitor` and `NSWorkspace` / `ps -axo comm=` (basename only, zero outbound packets). |
| [`keepworking.sudoers.template`](../keepworking.sudoers.template) / [`grant.sh`](../grant.sh) | Installs `/etc/sudoers.d/keepworking-disablesleep` (`root:wheel`, `0440`) with `visudo -cf` validation for exactly those two literal commands. Never modifies `/etc/sudoers.d/sleepless-disablesleep`. |
| [`build.sh`](../build.sh) | `swiftc` + ad-hoc signed `.app` bundle. Never touches `sudo`, sleep settings, or menu bar. |
| [`uninstall.sh`](../uninstall.sh) | Restores normal sleep, removes KeepWorking app/login item/grant only, validates `visudo -c`, and verifies revocation without touching Sleepless. |
| [`Tests/KeepWorkingCoreTests/KeepWorkingTestSuite.swift`](../Tests/KeepWorkingCoreTests/KeepWorkingTestSuite.swift) | Shared pure-Foundation 18-test suite and deterministic fakes (zero `pmset`, `sudo`, or host changes). |
| [`Tests/KeepWorkingCoreCLIRunner/main.swift`](../Tests/KeepWorkingCoreCLIRunner/main.swift) / [`test-clt.sh`](../test-clt.sh) | Standalone CLT runner compiling in an isolated temp dir with `swiftc -warnings-as-errors` (no Xcode/XCTest required). |
| [`Tests/KeepWorkingCoreTests/KeepWorkingCoreTests.swift`](../Tests/KeepWorkingCoreTests/KeepWorkingCoreTests.swift) | XCTest adapter running the same 18 tests under `swift test` in full Xcode / CI. |

## Verify Locally on macOS

```sh
# 1. Inspect the single privileged sudoers file installed by KeepWorking
sudo cat /etc/sudoers.d/keepworking-disablesleep

# 2. Validate shell scripts individually without executing privileged steps
for s in build.sh grant.sh install.sh uninstall.sh test-clt.sh; do bash -n "$s"; done

# 3. Run the unprivileged pure-Swift tests (CLT-only, no Xcode required)
bash ./test-clt.sh

# 4. (Optional, requires full Xcode / XCTest) Run via SwiftPM
swift test --verbose -Xswiftc -warnings-as-errors

# 5. Build from source (zero-warning check via build.sh)
./build.sh
```

## CI Verification

[`.github/workflows/ci.yml`](../.github/workflows/ci.yml) runs on `macos-latest`:

1. Per-script shell syntax checks (`for s in ...; do bash -n "$s"; done`)
2. Standalone CLT pure-Swift test runner (`bash ./test-clt.sh`, `swiftc -warnings-as-errors`)
3. Unprivileged XCTest suite (`swift test -Xswiftc -warnings-as-errors`)
4. Full `swiftc -O -parse-as-library` compile with zero-warning gate
5. `KeepWorking.app` bundle assembly via `./build.sh`

No CI step runs `sudo`, modifies `pmset`, or alters host settings.
