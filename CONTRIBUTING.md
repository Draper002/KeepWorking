# Contributing to KeepWorking

Thanks for your interest in KeepWorking (`https://github.com/Draper002/KeepWorking`), derived
from [Sleepless](https://github.com/Aboudjem/Sleepless) (MIT License © 2026 Adam Boudjemaa).

## Core Principles

- **Never widen root privilege.** Keep the exact two-command sudoers rule
  (`/usr/bin/pmset -a disablesleep 0`, `/usr/bin/pmset -a disablesleep 1`) with no wildcards,
  no helper daemon, and no kext.
- **Safety first, honesty always.** Never fabricate 100% battery, never mask `pmset` read or
  write failures, never bypass macOS login/thermal/battery protections, and never pretend
  exit restoration succeeded when it failed.
- **Keep pure logic testable.** Put state-machine rules, parsers, and localization in
  `Sources/KeepWorkingCore/` (Foundation only) with unprivileged unit tests in
  `Tests/KeepWorkingCoreTests/`.
- **Do not touch Sleepless.** Never silently replace, modify, or delete a user's existing
  Sleepless installation or sudoers rule.

## Building & Testing Locally (macOS)

```sh
# Run unprivileged pure-Swift tests (never calls real pmset or sudo)
swift test --verbose -Xswiftc -warnings-as-errors

# Build ./build/KeepWorking.app (never touches sudo or sleep settings)
./build.sh
```

## Coding Guidelines

- **Zero compiler warnings** under both `swift test -Xswiftc -warnings-as-errors` and
  `swiftc -O -parse-as-library`.
- **Keep both English and Simplified Chinese copy in sync** in
  `Sources/KeepWorkingCore/Localization.swift`, `README.md`, and `README.zh-CN.md`.
- **No personal paths, tokens, or secrets** anywhere in code, scripts, tests, or docs.
- **State hardware/macOS test status honestly** in PRs (e.g., unit-tested in CI vs verified
  on a real Apple Silicon Mac).

By contributing you agree your work is licensed under the [MIT License](LICENSE).
Please also read the [Code of Conduct](CODE_OF_CONDUCT.md).
