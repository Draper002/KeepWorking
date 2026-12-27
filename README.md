<p align="center">
  <b>English</b> &nbsp;·&nbsp;
  <a href="README.zh-CN.md">简体中文</a>
</p>

<h1 align="center">☕ KeepWorking</h1>

<p align="center">
  <b>Keep your MacBook awake with the lid closed for long-running local AI tools — with strict thermal, battery, power-mode, and exit-safety guards.</b><br>
  <sub>Menu-bar coffee cup · English &amp; 简体中文 · Derived from <a href="https://github.com/Aboudjem/Sleepless">Sleepless</a> (MIT)</sub>
</p>

<p align="center">
  <a href="https://github.com/Draper002/KeepWorking/actions/workflows/ci.yml"><img alt="CI" src="https://img.shields.io/github/actions/workflow/status/Draper002/KeepWorking/ci.yml?branch=main&label=CI&logo=githubactions&logoColor=white&style=flat-square&color=8B5CF6"></a>
  <a href="LICENSE"><img alt="License: MIT" src="https://img.shields.io/badge/license-MIT-D946EF?style=flat-square"></a>
  <img alt="Platform: macOS 13+, Apple Silicon" src="https://img.shields.io/badge/macOS%2013%2B-Apple%20Silicon-8B5CF6?style=flat-square&logo=apple&logoColor=white">
  <img alt="Telemetry: none" src="https://img.shields.io/badge/telemetry-none-D946EF?style=flat-square">
</p>

> [!NOTE]
> Closing a MacBook lid triggers hardware sleep, which `caffeinate`-based apps cannot override. KeepWorking uses `pmset disablesleep` (strictly scoped to two literal commands) so lid-closed workloads can keep running **without requiring the screen to stay on**. Behavior depends on macOS version and Apple Silicon hardware — KeepWorking does **not** claim support for every Mac model, and **never** bypasses macOS thermal, battery, login, or security protections.

> [!WARNING]
> **Thermal & physical safety:** Thermal monitoring uses Apple's public `ProcessInfo.thermalState` API to exit keep-awake safely on sustained `serious` or immediate `critical` pressure, and never auto-restarts. It **cannot prevent all overheating** — **never run heavy sustained workloads with the lid closed inside a bag, sleeve, or enclosed space.**

## Features

| | Feature | Details |
|---|---|---|
| ☕ | **Native Coffee-Cup Menu Bar (EN / 简体中文)** | Monochrome SF Symbol coffee cup: empty = off · steaming = awake · steaming + dot = awake on battery · cup + warning badge = anomaly/unknown state. Instant Simplified Chinese / English / System switching, remembered across launches. |
| 🔁 | **Opt-In Persistent Auto-Restore** | **OFF by default.** Remembers your explicit enable intent and UTC timer deadline. After reboot/login, restores *only* if explicitly enabled, timer not expired, thermal & power are safe, and the grant works. Never re-arms after user quit, manual off, low battery, thermal stop, timer expiry, or failure. Never bypasses macOS login/FileVault. |
| 🩺 | **Stability Self-Check & Safe Parsing** | Reads live `pmset -g` and `pmset -g batt` with explicit `.unknown` / parse-error handling — never fakes ON/OFF and never defaults unknown battery to 100%. Distinguishes AC no-battery desktops cleanly. Verifies every privileged write with bounded exponential backoff retries (no infinite loops). |
| 🛡️ | **Exit Safety & Crash Recovery** | Normal quit stops monitors/timers, restores your prior real `SleepDisabled` state (without clobbering third-party settings), and verifies the result — alerting with manual recovery steps if restoration fails. On relaunch after crash/`kill -9`, automatically detects and cleans up leftover KeepWorking state. |
| 🌡️ | **Thermal Protection** | Subscribes to Apple's public `ProcessInfo.thermalState`. Debounced safe exit on sustained `.serious` (30s) and immediate exit on `.critical`, with clear alerts and **no automatic restart**. |
| ⚡ | **Power Modes & 20% Hard Battery Floor** | Built for AC long-running sessions with selectable unplug behavior (**Restore sleep**, **Battery timer**, or **Continue**). Default hard battery floor is **20%** (range 5–50%; safety notice below 15%). The hard battery floor **always** overrides user force-on and Low Power Mode. |
| 📡 | **Opt-In Read-Only Local Monitors** | **OFF by default.** Optional local `NWPathMonitor` (zero outbound network requests) and read-only AI app/process presence check (`NSWorkspace` + `ps -axo comm=` basename only — **never** reads CLI args, tokens, prompts, or credentials). Deduplicated/throttled alerts; never auto-restarts AI apps and does not claim to read task progress or quotas. |
| ⏱️ | **Flexible Auto-Off Timer** | `Off / 30m / 1h / 2h / 4h / 8h` + validated custom input (`1–1440m`, e.g. `45m`, `1.5h`, `2h30m`). Live countdown, timezone/DST-safe UTC deadline, guaranteed sleep restoration on expiry, and failure alerts. |

## Build & Install (macOS)

No Xcode project is required — only Apple Command Line Tools (`xcode-select --install`).

```sh
git clone https://github.com/Draper002/KeepWorking.git
cd KeepWorking

# Build ./build/KeepWorking.app (never touches sudo, sleep settings, or menu bar)
./build.sh

# Or build + install to /Applications + install scoped sudoers grant + user login item
./install.sh
```

Run the unprivileged pure-Swift state-machine test suite (never runs `pmset` or `sudo`):

```sh
# Works with Command Line Tools only (no Xcode / no XCTest required)
bash ./test-clt.sh

# Or with full Xcode / SwiftPM (XCTest)
swift test
```

## Coexistence, Shared `disablesleep` Ownership & Migration from Sleepless

KeepWorking is designed to live side-by-side with upstream [Sleepless](https://github.com/Aboudjem/Sleepless) and other sleep-management tools (such as **AiShortVideo**):

- **Separate identity:** `KeepWorking.app`, bundle ID `com.draper002.KeepWorking`, LaunchAgent `com.draper002.KeepWorking.plist`, and sudoers file `/etc/sudoers.d/keepworking-disablesleep`.
- **Non-destructive:** `./install.sh`, `./grant.sh`, and `./uninstall.sh` **never** replace, modify, expand, or delete `/Applications/Sleepless.app`, `com.aboudjem.Sleepless`, or `/etc/sudoers.d/sleepless-disablesleep`.
- **Machine-wide `SleepDisabled` ownership coordination:** `pmset disablesleep` is a single host-wide kernel flag shared across the entire Mac. If another tool (e.g., Sleepless, AiShortVideo, or manual `pmset`) already enabled `SleepDisabled = 1`, KeepWorking **will not** mistake that external ON state for its own success, **will not** silently alter another tool's switch, and will display a clear conflict warning until the other tool releases it.
- **Opt-in settings import:** KeepWorking never reads other software's preferences silently. If you want to import your previous Sleepless battery floor (including a custom 5% value, with a safety notice), click **Import Sleepless Settings…** inside the KeepWorking popover and confirm.

## Safe Real-Mac Lid-Closed Acceptance Guide

When verifying KeepWorking on a real Apple Silicon Mac (e.g., MacBook Air M5), follow this safe, non-destructive checklist:

1. **Ensure no critical jobs will be affected** before toggling sleep settings or closing the lid.
2. **Isolate other keep-awake tools first:** stop/disable Sleepless, AiShortVideo, or any other `pmset disablesleep` utility so only one controller owns the host flag.
3. **Verify the OFF baseline:** run `pmset -g | grep -i SleepDisabled` and confirm it reads `0` (or is absent).
4. **Ventilated desk, harmless heartbeat only:** place the Mac on an open, well-ventilated desk (never inside a bag/sleeve and do **not** run artificial thermal stress tests). Enable KeepWorking, close the lid, and run a harmless 10–15 minute timestamp heartbeat (e.g., appending `date` to a temporary log every 60 seconds).
5. **Verify post-exit baseline readback:** open the lid, quit KeepWorking normally, and confirm `pmset -g | grep -i SleepDisabled` returns to the OFF baseline (`0` or absent).

## Safe Recovery After a Crash or Force-Kill (`kill -9`)

Because `pmset disablesleep` is a runtime kernel setting, you always have three clean recovery paths if KeepWorking ever terminates abnormally:

1. **Relaunch KeepWorking** — it detects leftover KeepWorking-managed `SleepDisabled = 1` on the same boot, automatically restores `disablesleep 0`, verifies the result, and notifies you.
2. **Run one Terminal command:**
   ```sh
   sudo /usr/bin/pmset -a disablesleep 0
   ```
3. **Reboot your Mac** — macOS always resets runtime `SleepDisabled` to `0` on reboot.

## Security Model & Uninstalling

KeepWorking preserves upstream Sleepless's minimal two-command sudoers model at `/etc/sudoers.d/keepworking-disablesleep` (`root:wheel`, `0440`):

```
<you> ALL=(root) NOPASSWD: /usr/bin/pmset -a disablesleep 0, /usr/bin/pmset -a disablesleep 1
```

To remove KeepWorking, its login item, and its sudoers drop-in cleanly (without touching Sleepless):

```sh
./uninstall.sh
```

See [SECURITY.md](SECURITY.md) and [docs/AUDIT.md](docs/AUDIT.md) for the complete threat model and audit checklist.

## Attribution & License

KeepWorking is derived from **[Sleepless](https://github.com/Aboudjem/Sleepless)** (baseline commit `2a690e50724ffc17440ef58e5e0c9f69c82452fa`) by **Adam Boudjemaa**.

Licensed under the [MIT License](LICENSE) © 2026 Adam Boudjemaa; KeepWorking modifications © 2026 Draper (`Draper002/KeepWorking`).
