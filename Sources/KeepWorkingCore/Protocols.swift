// Protocols.swift — Pure dependency-injection boundaries for KeepWorkingCore.
// Enables 100% deterministic, unprivileged unit tests without invoking pmset, sudo,
// osascript, or modifying system state.

import Foundation

public protocol ClockProtocol {
    var now: Date { get }
}

public struct SystemClock: ClockProtocol {
    public init() {}
    public var now: Date { Date() }
}

public protocol PowerManagerProtocol {
    func readSleepDisabled() -> SleepDisabledReadResult
    func setDisableSleep(_ enabled: Bool) -> PrivilegedCommandResult
}

public protocol SystemMetricsProtocol {
    func readBattery() -> BatterySnapshot
    func isLowPowerModeEnabled() -> Bool
    func thermalLevel() -> ThermalLevel
    func bootSessionID() -> String?
}

public protocol MonitorProviderProtocol {
    func currentNetworkStatus() -> NetworkStatusSnapshot
    func runningProcesses() -> [RunningProcessEntry]
}

public protocol StateStoreProtocol {
    func loadSettings() -> KeepWorkingSettings
    func saveSettings(_ settings: KeepWorkingSettings)
    func loadSessionState() -> PersistedSessionState
    func saveSessionState(_ state: PersistedSessionState)
}

public protocol LegacySettingsReaderProtocol {
    /// Called ONLY after explicit user consent. Must NEVER modify or delete Sleepless data.
    func readLegacySleeplessSettings() -> LegacySleeplessSettings?
}

public protocol NotificationSinkProtocol {
    func notify(title: String, body: String)
}
