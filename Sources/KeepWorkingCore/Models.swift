// Models.swift — Pure-Swift value types for KeepWorking.
// Derived from Sleepless (MIT License, Copyright (c) 2026 Adam Boudjemaa).
// KeepWorking modifications Copyright (c) 2026 Draper (Draper002/KeepWorking).

import Foundation

public enum KeepWorkingConstants {
    public static let appName = "KeepWorking"
    public static let bundleIdentifier = "com.draper002.KeepWorking"
    public static let legacySleeplessBundleIdentifier = "com.aboudjem.Sleepless"
    public static let legacyBatteryFloorKey = "batteryFloorPercent"
    public static let batteryFloorDefault = 20
    public static let batteryFloorMin = 5
    public static let batteryFloorMax = 50
    public static let batteryFloorLowWarningThreshold = 15
    public static let customTimerMinMinutes = 1
    public static let customTimerMaxMinutes = 1440
    public static let defaultUnplugTimerMinutes = 60
    public static let manualRestoreCommand = "sudo /usr/bin/pmset -a disablesleep 0"
    public static let sudoersPath = "/etc/sudoers.d/keepworking-disablesleep"
    public static let legacySudoersPath = "/etc/sudoers.d/sleepless-disablesleep"
}

public enum AppLanguage: String, Codable, Equatable, CaseIterable, Sendable {
    case system
    case zhHans = "zh-Hans"
    case en
}

public enum ResolvedLanguage: String, Codable, Equatable, Sendable {
    case zhHans = "zh-Hans"
    case en
}

public enum UnplugPolicy: Codable, Equatable, Sendable {
    case restoreSleep
    case timed(minutes: Int)
    case continueOnBattery

    public var sanitized: UnplugPolicy {
        switch self {
        case .restoreSleep:
            return .restoreSleep
        case .timed(let minutes):
            let clamped = min(
                max(minutes, KeepWorkingConstants.customTimerMinMinutes),
                KeepWorkingConstants.customTimerMaxMinutes
            )
            return .timed(minutes: clamped)
        case .continueOnBattery:
            return .continueOnBattery
        }
    }
}

public enum TimerPreset: Equatable, Sendable {
    case off
    case minutes30
    case hours1
    case hours2
    case hours4
    case hours8
    case custom(minutes: Int)

    public var minutes: Int {
        switch self {
        case .off: return 0
        case .minutes30: return 30
        case .hours1: return 60
        case .hours2: return 120
        case .hours4: return 240
        case .hours8: return 480
        case .custom(let m): return m
        }
    }

    public static var standardPresets: [TimerPreset] {
        [.off, .minutes30, .hours1, .hours2, .hours4, .hours8]
    }
}

public enum TimerSource: String, Codable, Equatable, Sendable {
    case none
    case manual
    case unplugPolicy
}

public enum TimerValidationError: Equatable, Error, Sendable {
    case empty
    case invalidFormat
    case belowMinimum(min: Int)
    case aboveMaximum(max: Int)
}

public enum ThermalLevel: Int, Codable, Equatable, Comparable, Sendable {
    case nominal = 0
    case fair = 1
    case serious = 2
    case critical = 3

    public static func < (lhs: ThermalLevel, rhs: ThermalLevel) -> Bool {
        lhs.rawValue < rhs.rawValue
    }
}

public enum PowerSourceKind: String, Codable, Equatable, Sendable {
    case acPower
    case batteryPower
    case unknown
}

public enum BatteryChargeState: String, Codable, Equatable, Sendable {
    case discharging
    case charging
    case charged
    case finishingCharge
    case acAttachedNotCharging
    case unknown
}

public enum BatteryPresence: Equatable, Sendable {
    case present(percent: Int?, chargeState: BatteryChargeState)
    case noBattery
    case unknown(reason: String)
}

public struct BatterySnapshot: Equatable, Sendable {
    public let powerSource: PowerSourceKind
    public let presence: BatteryPresence

    public init(powerSource: PowerSourceKind, presence: BatteryPresence) {
        self.powerSource = powerSource
        self.presence = presence
    }

    public var percent: Int? {
        if case .present(let pct, _) = presence {
            return pct
        }
        return nil
    }

    public var chargeState: BatteryChargeState {
        if case .present(_, let state) = presence {
            return state
        }
        return .unknown
    }

    public var isOnBattery: Bool {
        powerSource == .batteryPower
    }

    public var isOnAC: Bool {
        powerSource == .acPower
    }

    public var isDischarging: Bool {
        isOnBattery && chargeState == .discharging
    }

    public var isDesktopNoBattery: Bool {
        powerSource == .acPower && presence == .noBattery
    }

    public var isPercentUnknownWhileOnBattery: Bool {
        if powerSource == .batteryPower {
            return percent == nil
        }
        if case .unknown = presence, powerSource == .unknown {
            return true
        }
        return false
    }
}

public enum SleepDisabledReadResult: Equatable, Sendable {
    case enabled
    case disabled
    case absent
    case parseError(String)
    case commandFailed(exitCode: Int32, stderr: String)

    public var isKnownOff: Bool {
        switch self {
        case .disabled, .absent: return true
        default: return false
        }
    }

    public var isKnownOn: Bool {
        self == .enabled
    }

    public var isUnknown: Bool {
        !isKnownOn && !isKnownOff
    }
}

public enum PrivilegedCommandResult: Equatable, Sendable {
    case ok
    case grantMissing
    case failed(exitCode: Int32, message: String)
}

public enum KeepAwakeObservedState: Equatable, Sendable {
    case off
    case on
    case unknown(reason: String)

    public var isOn: Bool {
        self == .on
    }

    public var isUnknown: Bool {
        if case .unknown = self { return true }
        return false
    }
}

public enum MenuBarGlyphState: Equatable, Sendable {
    case off
    case on
    case armed
    case warning
}

public enum SafetyStopReason: String, Codable, Equatable, Sendable {
    case batteryFloor
    case unknownBattery
    case lowPowerMode
    case thermalSerious
    case thermalCritical
    case unpluggedRestoreSleep
}

public enum FailureReason: String, Codable, Equatable, Sendable {
    case grantMissing
    case grantRevoked
    case commandFailed
    case stateMismatch
    case readFailed
    case crashedLeftoverRecovered
    case exitRestoreFailed
}

public enum EnableIntentSource: Codable, Equatable, Sendable {
    case none
    case userEnabled
    case userDisabled
    case userQuit
    case timerExpired
    case safetyAutoOff(SafetyStopReason)
    case failure(FailureReason)
}

public enum NetworkInterfaceKind: String, Codable, Equatable, Sendable {
    case wifi
    case wired
    case cellular
    case other
    case none
}

public enum NetworkPathState: String, Codable, Equatable, Sendable {
    case satisfied
    case unsatisfied
    case requiresConnection
    case unknown
}

public struct NetworkStatusSnapshot: Equatable, Sendable {
    public let state: NetworkPathState
    public let interfaceKind: NetworkInterfaceKind
    public let isConstrained: Bool
    public let isExpensive: Bool

    public init(
        state: NetworkPathState,
        interfaceKind: NetworkInterfaceKind = .none,
        isConstrained: Bool = false,
        isExpensive: Bool = false
    ) {
        self.state = state
        self.interfaceKind = interfaceKind
        self.isConstrained = isConstrained
        self.isExpensive = isExpensive
    }

    public var isOnline: Bool {
        state == .satisfied
    }

    public static let unknown = NetworkStatusSnapshot(state: .unknown, interfaceKind: .none)
}

public struct WatchedAppSpec: Codable, Equatable, Hashable, Sendable {
    public let id: String
    public let displayName: String
    public let bundleIdentifier: String?
    public let processNames: [String]
    public var enabled: Bool

    public init(
        id: String,
        displayName: String,
        bundleIdentifier: String? = nil,
        processNames: [String],
        enabled: Bool = false
    ) {
        self.id = id
        self.displayName = displayName
        self.bundleIdentifier = bundleIdentifier
        self.processNames = processNames
        self.enabled = enabled
    }
}

public struct WatchedAppStatus: Equatable, Sendable {
    public let spec: WatchedAppSpec
    public let isRunning: Bool

    public init(spec: WatchedAppSpec, isRunning: Bool) {
        self.spec = spec
        self.isRunning = isRunning
    }
}

public struct RunningProcessEntry: Equatable, Sendable {
    /// Sanitized executable/app basename only (never full CLI args or credentials).
    public let name: String
    public let bundleIdentifier: String?

    public init(name: String, bundleIdentifier: String? = nil) {
        self.name = name
        self.bundleIdentifier = bundleIdentifier
    }
}

public enum HealthIssue: Equatable, Sendable {
    case pmsetReadFailed(String)
    case pmsetParseError(String)
    case grantMissing
    case grantRevoked
    case commandFailed(String)
    case stateMismatch(expectedOn: Bool, observed: SleepDisabledReadResult)
    case externalStateDisabled
    case externalStatePreexisting
    case batteryUnknown
    case lowFloorWarning(percent: Int)
    case thermalSeriousPending
    case thermalStopped(ThermalLevel)
    case safetyRestoreFailed(reason: SafetyStopReason, detail: String)
    case timerExpiryRestoreFailed(String)
    case leftoverRecovered
    case leftoverRecoveryFailed(String)
    case exitRestoreFailed(String)
    case networkOffline
    case watchedAppStopped(name: String)
}

public struct KeepWorkingSettings: Codable, Equatable, Sendable {
    public var language: AppLanguage
    public var batteryFloorPercent: Int
    public var unplugPolicy: UnplugPolicy
    public var autoRestoreAtLogin: Bool
    public var networkMonitoringEnabled: Bool
    public var appMonitoringEnabled: Bool
    public var watchedApps: [WatchedAppSpec]
    public var seriousThermalDebounceSeconds: TimeInterval
    public var maxRetryAttempts: Int
    public var retryBaseBackoffSeconds: TimeInterval
    public var anomalyNotificationCooldownSeconds: TimeInterval
    public var unknownBatteryCutoffThreshold: Int

    public static let defaultWatchedApps: [WatchedAppSpec] = [
        WatchedAppSpec(
            id: "claude",
            displayName: "Claude",
            bundleIdentifier: "com.anthropic.claudefordesktop",
            processNames: ["Claude", "claude"],
            enabled: false
        ),
        WatchedAppSpec(
            id: "codex",
            displayName: "Codex",
            bundleIdentifier: "com.openai.codex",
            processNames: ["Codex", "codex"],
            enabled: false
        ),
        WatchedAppSpec(
            id: "cursor",
            displayName: "Cursor",
            bundleIdentifier: "com.todesktop.230313mzl4w4u92",
            processNames: ["Cursor"],
            enabled: false
        ),
        WatchedAppSpec(
            id: "ollama",
            displayName: "Ollama",
            bundleIdentifier: "com.electron.ollama",
            processNames: ["Ollama", "ollama"],
            enabled: false
        ),
    ]

    public init(
        language: AppLanguage = .system,
        batteryFloorPercent: Int = KeepWorkingConstants.batteryFloorDefault,
        unplugPolicy: UnplugPolicy = .restoreSleep,
        autoRestoreAtLogin: Bool = false,
        networkMonitoringEnabled: Bool = false,
        appMonitoringEnabled: Bool = false,
        watchedApps: [WatchedAppSpec] = KeepWorkingSettings.defaultWatchedApps,
        seriousThermalDebounceSeconds: TimeInterval = 30,
        maxRetryAttempts: Int = 3,
        retryBaseBackoffSeconds: TimeInterval = 5,
        anomalyNotificationCooldownSeconds: TimeInterval = 300,
        unknownBatteryCutoffThreshold: Int = 2
    ) {
        self.language = language
        self.batteryFloorPercent = min(
            max(batteryFloorPercent, KeepWorkingConstants.batteryFloorMin),
            KeepWorkingConstants.batteryFloorMax
        )
        self.unplugPolicy = unplugPolicy.sanitized
        self.autoRestoreAtLogin = autoRestoreAtLogin
        self.networkMonitoringEnabled = networkMonitoringEnabled
        self.appMonitoringEnabled = appMonitoringEnabled
        self.watchedApps = watchedApps
        self.seriousThermalDebounceSeconds = max(0, seriousThermalDebounceSeconds)
        self.maxRetryAttempts = max(1, maxRetryAttempts)
        self.retryBaseBackoffSeconds = max(1, retryBaseBackoffSeconds)
        self.anomalyNotificationCooldownSeconds = max(1, anomalyNotificationCooldownSeconds)
        self.unknownBatteryCutoffThreshold = max(1, unknownBatteryCutoffThreshold)
    }
}

public struct PersistedSessionState: Codable, Equatable, Sendable {
    public var lastExplicitEnableIntent: Bool
    public var lastIntentSource: EnableIntentSource
    public var persistedTimerDeadline: Date?
    public var persistedTimerSource: TimerSource
    public var appManagedSleepDisabled: Bool
    public var priorExternalSleepDisabled: Bool?
    public var lastSessionBootID: String?

    public init(
        lastExplicitEnableIntent: Bool = false,
        lastIntentSource: EnableIntentSource = .none,
        persistedTimerDeadline: Date? = nil,
        persistedTimerSource: TimerSource = .none,
        appManagedSleepDisabled: Bool = false,
        priorExternalSleepDisabled: Bool? = nil,
        lastSessionBootID: String? = nil
    ) {
        self.lastExplicitEnableIntent = lastExplicitEnableIntent
        self.lastIntentSource = lastIntentSource
        self.persistedTimerDeadline = persistedTimerDeadline
        self.persistedTimerSource = persistedTimerSource
        self.appManagedSleepDisabled = appManagedSleepDisabled
        self.priorExternalSleepDisabled = priorExternalSleepDisabled
        self.lastSessionBootID = lastSessionBootID
    }
}

public struct LegacySleeplessSettings: Equatable, Sendable {
    public let batteryFloorPercent: Int?

    public init(batteryFloorPercent: Int?) {
        self.batteryFloorPercent = batteryFloorPercent
    }
}

public struct MigrationOutcome: Equatable, Sendable {
    public let migrated: Bool
    public let appliedFloorPercent: Int?
    public let safetyWarning: Bool
    public let message: String

    public init(migrated: Bool, appliedFloorPercent: Int?, safetyWarning: Bool, message: String) {
        self.migrated = migrated
        self.appliedFloorPercent = appliedFloorPercent
        self.safetyWarning = safetyWarning
        self.message = message
    }
}

public enum ExitCleanupOutcome: Equatable, Sendable {
    case cleanRestored
    case cleanNoChangeNeeded
    case failedToRestore(reason: String, observed: SleepDisabledReadResult, manualCommand: String)
}

public enum UserToggleOutcome: Equatable, Sendable {
    case succeeded(isOn: Bool)
    case needsGrantSetup
    case blockedBySafety(reason: SafetyStopReason)
    case blockedByExternalOwnership
    case failed(reason: String)
}

public struct EngineSnapshot: Equatable, Sendable {
    public let observedState: KeepAwakeObservedState
    public let glyph: MenuBarGlyphState
    public let language: ResolvedLanguage
    public let settings: KeepWorkingSettings
    public let battery: BatterySnapshot
    public let isLowPowerMode: Bool
    public let thermalLevel: ThermalLevel
    public let userForcedOn: Bool
    public let activeTimerPreset: TimerPreset
    public let timerDeadline: Date?
    public let timerSource: TimerSource
    public let networkStatus: NetworkStatusSnapshot?
    public let watchedAppStatuses: [WatchedAppStatus]
    public let healthIssues: [HealthIssue]
    public let lastStatusMessage: String?
    public let isAppManagingSleep: Bool

    public init(
        observedState: KeepAwakeObservedState,
        glyph: MenuBarGlyphState,
        language: ResolvedLanguage,
        settings: KeepWorkingSettings,
        battery: BatterySnapshot,
        isLowPowerMode: Bool,
        thermalLevel: ThermalLevel,
        userForcedOn: Bool,
        activeTimerPreset: TimerPreset,
        timerDeadline: Date?,
        timerSource: TimerSource,
        networkStatus: NetworkStatusSnapshot?,
        watchedAppStatuses: [WatchedAppStatus],
        healthIssues: [HealthIssue],
        lastStatusMessage: String?,
        isAppManagingSleep: Bool
    ) {
        self.observedState = observedState
        self.glyph = glyph
        self.language = language
        self.settings = settings
        self.battery = battery
        self.isLowPowerMode = isLowPowerMode
        self.thermalLevel = thermalLevel
        self.userForcedOn = userForcedOn
        self.activeTimerPreset = activeTimerPreset
        self.timerDeadline = timerDeadline
        self.timerSource = timerSource
        self.networkStatus = networkStatus
        self.watchedAppStatuses = watchedAppStatuses
        self.healthIssues = healthIssues
        self.lastStatusMessage = lastStatusMessage
        self.isAppManagingSleep = isAppManagingSleep
    }
}
