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
| [`Tests/KeepWorkingCoreTests/KeepWorkingCoreTests.swift`](../Tests/KeepWorkingCoreTests/KeepWorkingCoreTests.swift) | Unprivileged XCTest suite using deterministic fakes (zero calls to real `pmset`, `sudo`, or host settings). |

## Verify Locally on macOS

```sh
# 1. Inspect the single privileged sudoers file installed by KeepWorking
sudo cat /etc/sudoers.d/keepworking-disablesleep

# 2. Validate shell scripts without executing privileged steps
bash -n build.sh grant.sh install.sh uninstall.sh

# 3. Run the unprivileged pure-Swift unit test suite
swift test --verbose -Xswiftc -warnings-as-errors

# 4. Build from source (zero-warning check via build.sh)
./build.sh
```

## CI Verification

[`.github/workflows/ci.yml`](../.github/workflows/ci.yml) runs on `macos-latest`:

1. Shell syntax checks (`bash -n`)
2. Unprivileged `swift test -Xswiftc -warnings-as-errors`
3. Full `swiftc -O -parse-as-library` compile with zero-warning gate
4. `KeepWorking.app` bundle assembly via `./build.sh`

No CI step runs `sudo`, modifies `pmset`, or alters host settings.
