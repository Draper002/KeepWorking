# Security Policy

KeepWorking asks for the exact same narrow slice of root privilege as upstream
[Sleepless](https://github.com/Aboudjem/Sleepless) (baseline `2a690e50724ffc17440ef58e5e0c9f69c82452fa`,
MIT License © 2026 Adam Boudjemaa), so it owes you a precise, verifiable account of what
that privilege is, what KeepWorking reads, and how it fails safely.

## Reporting a vulnerability

If you discover a security issue in KeepWorking, please report it privately via GitHub
Security Advisories on `https://github.com/Draper002/KeepWorking` rather than opening a
public issue.

## What KeepWorking actually does as root

KeepWorking toggles lid-close sleep using two exact `pmset` commands:

```
sudo /usr/bin/pmset -a disablesleep 1   # keep awake, even lid-closed
sudo /usr/bin/pmset -a disablesleep 0   # restore normal sleep
```

Reading state (`pmset -g`, `pmset -g batt`, `sysctl -n kern.bootsessionuuid`) requires
**no root privilege**. After every write, KeepWorking reads `pmset -g` back and refuses to
pretend success if the command failed, the grant was revoked, or the observed system state
disagrees.

## The passwordless grant — strictly minimal & non-destructive

`grant.sh` (called by `install.sh` or the one-time native auth prompt) installs a single
drop-in at `/etc/sudoers.d/keepworking-disablesleep` (`root:wheel`, `0440`) validated via
`visudo -cf`:

```
<you> ALL=(root) NOPASSWD: /usr/bin/pmset -a disablesleep 0, /usr/bin/pmset -a disablesleep 1
```

Guarantees:

- **Exact two-command scope, no wildcards.** sudoers matches command-line arguments
  literally. No other `pmset` flags (`sleep 0`, `restoredefaults`, `hibernatemode`, etc.)
  match the rule.
- **No shell interpolation in privileged toggles.** `App.swift` invokes `/usr/bin/sudo`
  using an argv array (`Process.arguments`), with `stdin = /dev/null` and `-n`
  (non-interactive).
- **No root LaunchDaemon and no login bypass.** KeepWorking runs only as a user-session
  app (`LSUIElement` / LaunchAgent). Optional login auto-restore is **OFF by default**,
  only runs after user login, and refuses to enable if thermal, battery, timer, or grant
  checks fail.
- **Coexistence & shared `disablesleep` ownership:** KeepWorking **never** modifies,
  expands, or deletes an existing `/etc/sudoers.d/sleepless-disablesleep`,
  `/Applications/Sleepless.app`, or `com.aboudjem.Sleepless` preferences. Because
  `pmset disablesleep` is a single machine-wide kernel flag shared with other tools
  (such as Sleepless or AiShortVideo), KeepWorking refuses to claim or overwrite an
  externally enabled `SleepDisabled = 1` and surfaces an explicit conflict warning until
  the other tool releases it to the OFF baseline.
- **Honest failure reporting & bounded retries:** KeepWorking only reports that normal
  sleep was restored when live `pmset -g` readback confirms `0`/absent. On write failure,
  grant revocation, or ON/unknown readback during thermal/battery/unplug/timer guards, it
  displays an urgent bilingual warning telling the user that sleep has **not** been
  restored (open the lid, stop heavy load, check grant or run
  `sudo /usr/bin/pmset -a disablesleep 0`), uses bounded exponential backoff retries (no
  infinite write loops), and keeps safety guards active even if readback turns unknown
  while KeepWorking is managing sleep.

## Privacy of opt-in local monitors

Both optional monitors are **OFF by default**:

- **Network path monitor:** Uses Apple's local `NWPathMonitor` (`Network` framework). It
  observes local OS network interface reachability only and sends **zero external network
  requests**.
- **Target AI app monitor:** Uses `NSWorkspace.shared.runningApplications` and read-only
  `/bin/ps -axo comm=` (executable path/basename only — **never** `args=`, environment
  variables, window titles, prompts, API keys, or session content). User-entered custom
  names are sanitized to safe basenames before storage or notification. KeepWorking never
  restarts AI processes and makes no claims about task progress or API quotas.
- **Opt-in Sleepless migration:** Never reads `com.aboudjem.Sleepless` preferences
  automatically. Only reads the single `batteryFloorPercent` integer key when the user
  explicitly clicks **Import Sleepless Settings…** and confirms.

## Thermal, battery, and exit safety

- **Exit verification:** On normal quit, KeepWorking restores prior real `SleepDisabled`
  state (without overwriting third-party `SleepDisabled = 1`), verifies the read-back, and
  blocks with an alert + manual command if restoration fails.
- **Crash / force-kill (`kill -9`) recovery:** KeepWorking persists whether it is actively
  managing `SleepDisabled`. On next launch during the same boot, it detects leftover state
  and restores `disablesleep 0`. You can also recover anytime with
  `sudo /usr/bin/pmset -a disablesleep 0` or by rebooting.
- **Hard limits:** Battery floor (default 20%) always wins over user force-on and Low Power
  Mode. Unknown battery readings never default to 100%. Apple `ProcessInfo.thermalState`
  (`serious` debounced, `critical` immediate) safely disables keep-awake and never
  auto-restarts. KeepWorking does **not** bypass macOS hardware thermal or battery shutdown
  protections and cannot prevent all overheating (never run heavy loads lid-closed in a bag).

## Completely removing KeepWorking's privilege

Run `./uninstall.sh`. It restores normal sleep, quits `KeepWorking`, removes
`/Applications/KeepWorking.app`, removes `com.draper002.KeepWorking` LaunchAgent, deletes
**only** `/etc/sudoers.d/keepworking-disablesleep`, validates sudoers via `visudo -c`, and
verifies revocation (explicitly noting if a separate untouched Sleepless grant remains on
the machine).
