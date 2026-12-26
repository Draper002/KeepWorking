// Parsers.swift — Strict, fail-safe parsers for pmset outputs, sudo errors,
// custom timer durations, and privacy-safe process names.

import Foundation

public enum KeepWorkingParsers {
    /// Parses `pmset -g` output without ever silently treating command failure or
    /// garbled output as "OFF".
    public static func parseSleepDisabled(
        exitCode: Int32,
        stdout: String,
        stderr: String = ""
    ) -> SleepDisabledReadResult {
        if exitCode != 0 {
            let trimmedErr = stderr.trimmingCharacters(in: .whitespacesAndNewlines)
            return .commandFailed(exitCode: exitCode, stderr: trimmedErr.isEmpty ? "exit \(exitCode)" : trimmedErr)
        }

        let trimmed = stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            return .parseError("empty pmset -g output")
        }

        var sawRecognizedPowerKey = false
        for rawLine in trimmed.split(whereSeparator: \.isNewline) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.isEmpty { continue }

            let lower = line.lowercased()
            if lower.contains("system-wide power settings")
                || lower.hasPrefix("displaysleep")
                || lower.hasPrefix("sleep")
                || lower.hasPrefix("hibernatemode")
                || lower.hasPrefix("disksleep")
                || lower.hasPrefix("standby")
                || lower.hasPrefix("powernap")
                || lower.hasPrefix("womp")
                || lower.hasPrefix("currently in use")
            {
                sawRecognizedPowerKey = true
            }

            if lower.hasPrefix("sleepdisabled") {
                let tokens = line.split(whereSeparator: { $0 == " " || $0 == "\t" })
                guard tokens.count >= 2 else {
                    return .parseError("missing SleepDisabled value")
                }
                let value = String(tokens[1]).lowercased()
                switch value {
                case "1", "yes", "true":
                    return .enabled
                case "0", "no", "false":
                    return .disabled
                default:
                    return .parseError("unexpected SleepDisabled value: \(value)")
                }
            }
        }

        if sawRecognizedPowerKey {
            return .absent
        }
        return .parseError("unrecognized pmset -g output")
    }

    /// Parses `pmset -g batt` output strictly. Never fabricates a default 100% battery level.
    public static func parseBatteryStatus(
        exitCode: Int32,
        stdout: String,
        stderr: String = ""
    ) -> BatterySnapshot {
        if exitCode != 0 {
            let detail = stderr.trimmingCharacters(in: .whitespacesAndNewlines)
            return BatterySnapshot(
                powerSource: .unknown,
                presence: .unknown(reason: detail.isEmpty ? "pmset -g batt exit \(exitCode)" : detail)
            )
        }

        let trimmed = stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            return BatterySnapshot(powerSource: .unknown, presence: .unknown(reason: "empty battery output"))
        }

        let lines = trimmed.split(whereSeparator: \.isNewline).map { String($0) }
        guard let header = lines.first else {
            return BatterySnapshot(powerSource: .unknown, presence: .unknown(reason: "missing header"))
        }

        let powerSource: PowerSourceKind
        if header.localizedCaseInsensitiveContains("Battery Power") {
            powerSource = .batteryPower
        } else if header.localizedCaseInsensitiveContains("AC Power") {
            powerSource = .acPower
        } else {
            powerSource = .unknown
        }

        let batteryLines = lines.dropFirst().filter { line in
            line.localizedCaseInsensitiveContains("InternalBattery")
                || line.localizedCaseInsensitiveContains("Battery")
                || line.contains("%")
        }

        if batteryLines.isEmpty {
            if powerSource == .acPower && header.localizedCaseInsensitiveContains("Now drawing from") {
                // Desktop Mac or Mac without an internal battery reporting only AC Power.
                return BatterySnapshot(powerSource: .acPower, presence: .noBattery)
            }
            return BatterySnapshot(
                powerSource: powerSource,
                presence: .unknown(reason: "no battery line in pmset -g batt output")
            )
        }

        let battLine = batteryLines[0]
        let parsedPercent = extractPercentage(from: battLine)
        let chargeState = parseChargeState(from: battLine, powerSource: powerSource)

        if powerSource == .unknown && parsedPercent == nil {
            return BatterySnapshot(
                powerSource: .unknown,
                presence: .unknown(reason: "unrecognized power source and battery percentage")
            )
        }

        return BatterySnapshot(
            powerSource: powerSource,
            presence: .present(percent: parsedPercent, chargeState: chargeState)
        )
    }

    private static func extractPercentage(from line: String) -> Int? {
        let tokens = line.split(whereSeparator: { " \t\n;(),".contains($0) })
        for tok in tokens {
            guard tok.hasSuffix("%") else { continue }
            let digits = tok.dropLast()
            guard !digits.isEmpty, digits.allSatisfy(\.isNumber), let value = Int(digits) else {
                return nil
            }
            guard (0...100).contains(value) else {
                return nil
            }
            return value
        }
        return nil
    }

    private static func parseChargeState(from line: String, powerSource: PowerSourceKind) -> BatteryChargeState {
        let lower = line.lowercased()
        if lower.contains("finishing charge") {
            return .finishingCharge
        }
        if lower.contains("discharging") {
            return .discharging
        }
        if lower.contains("ac attached") && lower.contains("not charging") {
            return .acAttachedNotCharging
        }
        if lower.contains("not charging") {
            return powerSource == .acPower ? .acAttachedNotCharging : .discharging
        }
        if lower.contains("charging") {
            return .charging
        }
        if lower.contains("charged") {
            return .charged
        }
        return .unknown
    }

    /// Classifies `sudo -n /usr/bin/pmset -a disablesleep 0/1` exit status + stderr.
    public static func classifySudoResult(exitCode: Int32, stderr: String) -> PrivilegedCommandResult {
        if exitCode == 0 {
            return .ok
        }
        let lower = stderr.lowercased()
        if lower.contains("a password is required")
            || lower.contains("password is required")
            || lower.contains("not allowed")
            || lower.contains("may not run")
            || lower.contains("not in the sudoers")
        {
            return .grantMissing
        }
        let trimmed = stderr.trimmingCharacters(in: .whitespacesAndNewlines)
        return .failed(exitCode: exitCode, message: trimmed.isEmpty ? "exit \(exitCode)" : trimmed)
    }

    /// Parses custom timer user input into validated minutes (1...1440).
    /// Supports integer minutes ("45", "90m"), hours ("2h", "1.5h"), and combined ("1h30m").
    public static func parseCustomTimerMinutes(_ rawInput: String) -> Result<Int, TimerValidationError> {
        let cleaned = rawInput
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .replacingOccurrences(of: " ", with: "")
        guard !cleaned.isEmpty else {
            return .failure(.empty)
        }

        // Reject leading signs early so negative numbers return a clear validation error.
        if cleaned.hasPrefix("-") {
            return .failure(.belowMinimum(min: KeepWorkingConstants.customTimerMinMinutes))
        }
        if cleaned.hasPrefix("+") {
            return .failure(.invalidFormat)
        }

        let minutes: Int
        if cleaned.allSatisfy(\.isNumber) {
            guard let parsed = Int(cleaned) else {
                return .failure(.aboveMaximum(max: KeepWorkingConstants.customTimerMaxMinutes))
            }
            minutes = parsed
        } else if cleaned.hasSuffix("m"), !cleaned.contains("h") {
            let numPart = String(cleaned.dropLast())
            guard !numPart.isEmpty, numPart.allSatisfy(\.isNumber) else {
                return .failure(.invalidFormat)
            }
            guard let parsed = Int(numPart) else {
                return .failure(.aboveMaximum(max: KeepWorkingConstants.customTimerMaxMinutes))
            }
            minutes = parsed
        } else if cleaned.hasSuffix("h"), !cleaned.contains("m") {
            let numPart = String(cleaned.dropLast())
            guard let hours = parseStrictDecimal(numPart) else {
                return .failure(.invalidFormat)
            }
            let total = (hours * 60.0).rounded()
            guard total.isFinite, total <= Double(Int.max) else {
                return .failure(.aboveMaximum(max: KeepWorkingConstants.customTimerMaxMinutes))
            }
            minutes = Int(total)
        } else if let hIdx = cleaned.firstIndex(of: "h") {
            let hourPart = String(cleaned[..<hIdx])
            let afterH = cleaned.index(after: hIdx)
            var minPart = String(cleaned[afterH...])
            if minPart.hasSuffix("m") {
                minPart = String(minPart.dropLast())
            }
            guard !hourPart.isEmpty, hourPart.allSatisfy(\.isNumber),
                  !minPart.isEmpty, minPart.allSatisfy(\.isNumber) else {
                return .failure(.invalidFormat)
            }
            guard let hVal = Int(hourPart), let mVal = Int(minPart), mVal < 60 else {
                return .failure(.invalidFormat)
            }
            let (hMinutes, overflow1) = hVal.multipliedReportingOverflow(by: 60)
            let (sum, overflow2) = hMinutes.addingReportingOverflow(mVal)
            if overflow1 || overflow2 {
                return .failure(.aboveMaximum(max: KeepWorkingConstants.customTimerMaxMinutes))
            }
            minutes = sum
        } else {
            return .failure(.invalidFormat)
        }

        if minutes < KeepWorkingConstants.customTimerMinMinutes {
            return .failure(.belowMinimum(min: KeepWorkingConstants.customTimerMinMinutes))
        }
        if minutes > KeepWorkingConstants.customTimerMaxMinutes {
            return .failure(.aboveMaximum(max: KeepWorkingConstants.customTimerMaxMinutes))
        }
        return .success(minutes)
    }

    private static func parseStrictDecimal(_ text: String) -> Double? {
        guard !text.isEmpty else { return nil }
        var dotCount = 0
        for ch in text {
            if ch == "." {
                dotCount += 1
                if dotCount > 1 { return nil }
            } else if !ch.isNumber {
                return nil
            }
        }
        guard text != "." else { return nil }
        guard let value = Double(text), value.isFinite else { return nil }
        return value
    }

    /// Sanitizes an executable path or user-entered app name down to a safe basename.
    /// Guarantees CLI arguments, flags, environment values, and secrets are NEVER kept.
    public static func sanitizeProcessName(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }

        // If a command line was accidentally passed, drop everything starting at the first flag/separator.
        var candidate = trimmed
        if let firstNewline = candidate.firstIndex(where: \.isNewline) {
            candidate = String(candidate[..<firstNewline])
        }
        if let flagRange = candidate.range(of: " -") {
            candidate = String(candidate[..<flagRange.lowerBound])
        }
        if let eqRange = candidate.range(of: "=") {
            // Strip key=value secret-like assignments.
            let prefix = candidate[..<eqRange.lowerBound]
            if let lastSpace = prefix.lastIndex(of: " ") {
                candidate = String(candidate[..<lastSpace])
            } else {
                return ""
            }
        }

        // Extract basename if a filesystem path was supplied.
        let normalizedSlashes = candidate.replacingOccurrences(of: "\\", with: "/")
        let basename: String
        if let slashIdx = normalizedSlashes.lastIndex(of: "/") {
            basename = String(normalizedSlashes[normalizedSlashes.index(after: slashIdx)...])
        } else {
            basename = normalizedSlashes
        }

        var clean = basename.trimmingCharacters(in: .whitespacesAndNewlines)
        if clean.lowercased().hasSuffix(".app") {
            clean = String(clean.dropLast(4))
        }
        // Remove control characters and restrict length.
        let filtered = clean.unicodeScalars.filter { !CharacterSet.controlCharacters.contains($0) }
        let result = String(String.UnicodeScalarView(filtered)).trimmingCharacters(in: .whitespaces)
        if result.count > 64 {
            return String(result.prefix(64))
        }
        return result
    }

    public static func formatCountdown(remainingSeconds: Int) -> String {
        let clamped = max(0, remainingSeconds)
        let h = clamped / 3600
        let m = (clamped % 3600) / 60
        let s = clamped % 60
        if h > 0 {
            return String(format: "%d:%02d:%02d", h, m, s)
        }
        return String(format: "%d:%02d", m, s)
    }

    public static func escapeForAppleScript(_ text: String) -> String {
        text
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "\r", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
    }
}
