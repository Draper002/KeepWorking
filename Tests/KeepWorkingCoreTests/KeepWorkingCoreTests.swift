// KeepWorkingCoreTests.swift — Comprehensive, 100% unprivileged XCTest suite for KeepWorkingCore.
// Never invokes real pmset, sudo, osascript, network sockets, or system settings.

import Foundation
import XCTest
import KeepWorkingCore

// MARK: - Deterministic Test Doubles

private final class FakeClock: ClockProtocol {
    var now: Date
    init(start: Date = Date(timeIntervalSince1970: 1_770_000_000)) {
        self.now = start
    }
    func advance(seconds: TimeInterval) {
        now = now.addingTimeInterval(seconds)
    }
}

private final class FakePowerManager: PowerManagerProtocol {
    var readResult: SleepDisabledReadResult = .disabled
    var nextEnableResult: PrivilegedCommandResult = .ok
    var nextDisableResult: PrivilegedCommandResult = .ok
    var autoReflectWrites: Bool = true

    private(set) var enableCalls = 0
    private(set) var disableCalls = 0
    private(set) var readCalls = 0

    func readSleepDisabled() -> SleepDisabledReadResult {
        readCalls += 1
        return readResult
    }

    func setDisableSleep(_ enabled: Bool) -> PrivilegedCommandResult {
        if enabled {
            enableCalls += 1
            if nextEnableResult == .ok && autoReflectWrites {
                readResult = .enabled
            }
            return nextEnableResult
        } else {
            disableCalls += 1
            if nextDisableResult == .ok && autoReflectWrites {
                readResult = .disabled
            }
            return nextDisableResult
        }
    }
}

private final class FakeSystemMetrics: SystemMetricsProtocol {
    var battery: BatterySnapshot = BatterySnapshot(
        powerSource: .acPower,
        presence: .present(percent: 90, chargeState: .charged)
    )
    var lowPowerMode: Bool = false
    var thermal: ThermalLevel = .nominal
    var bootID: String? = "boot-session-1"

    func readBattery() -> BatterySnapshot { battery }
    func isLowPowerModeEnabled() -> Bool { lowPowerMode }
    func thermalLevel() -> ThermalLevel { thermal }
    func bootSessionID() -> String? { bootID }
}

private final class FakeMonitorProvider: MonitorProviderProtocol {
    var network: NetworkStatusSnapshot = NetworkStatusSnapshot(state: .satisfied, interfaceKind: .wifi)
    var processes: [RunningProcessEntry] = []
    private(set) var networkProbeCount = 0
    private(set) var processProbeCount = 0

    func currentNetworkStatus() -> NetworkStatusSnapshot {
        networkProbeCount += 1
        return network
    }

    func runningProcesses() -> [RunningProcessEntry] {
        processProbeCount += 1
        return processes
    }
}

private final class InMemoryStateStore: StateStoreProtocol {
    var settings: KeepWorkingSettings
    var session: PersistedSessionState

    init(
        settings: KeepWorkingSettings = KeepWorkingSettings(),
        session: PersistedSessionState = PersistedSessionState()
    ) {
        self.settings = settings
        self.session = session
    }

    func loadSettings() -> KeepWorkingSettings { settings }
    func saveSettings(_ settings: KeepWorkingSettings) { self.settings = settings }
    func loadSessionState() -> PersistedSessionState { session }
    func saveSessionState(_ state: PersistedSessionState) { self.session = state }
}

private final class FakeLegacyReader: LegacySettingsReaderProtocol {
    var legacySettings: LegacySleeplessSettings?
    private(set) var readCount = 0

    init(legacySettings: LegacySleeplessSettings? = nil) {
        self.legacySettings = legacySettings
    }

    func readLegacySleeplessSettings() -> LegacySleeplessSettings? {
        readCount += 1
        return legacySettings
    }
}

private final class RecordingNotifications: NotificationSinkProtocol {
    struct Entry: Equatable {
        let title: String
        let body: String
    }
    private(set) var entries: [Entry] = []

    func notify(title: String, body: String) {
        entries.append(Entry(title: title, body: body))
    }

    func clear() {
        entries.removeAll()
    }
}

// MARK: - Test Suite

final class KeepWorkingCoreTests: XCTestCase {
    private func makeHarness(
        settings: KeepWorkingSettings = KeepWorkingSettings(),
        session: PersistedSessionState = PersistedSessionState(),
        legacy: LegacySleeplessSettings? = nil,
        systemLanguages: [String] = ["en-US"]
    ) -> (
        engine: KeepWorkingEngine,
        clock: FakeClock,
        power: FakePowerManager,
        metrics: FakeSystemMetrics,
        monitor: FakeMonitorProvider,
        store: InMemoryStateStore,
        legacyReader: FakeLegacyReader,
        notifs: RecordingNotifications
    ) {
        let clock = FakeClock()
        let power = FakePowerManager()
        let metrics = FakeSystemMetrics()
        let monitor = FakeMonitorProvider()
        let store = InMemoryStateStore(settings: settings, session: session)
        let legacyReader = FakeLegacyReader(legacySettings: legacy)
        let notifs = RecordingNotifications()
        let engine = KeepWorkingEngine(
            clock: clock,
            powerManager: power,
            metrics: metrics,
            monitorProvider: monitor,
            store: store,
            legacyReader: legacyReader,
            notifications: notifs,
            systemPreferredLanguagesProvider: { systemLanguages }
        )
        return (engine, clock, power, metrics, monitor, store, legacyReader, notifs)
    }

    // MARK: - 1. Parsers & Unknown/Error Safety (Req 2)

    func testParseSleepDisabledDistinguishesOnOffAbsentParseAndCommandErrors() {
        let onOut = """
        System-wide power settings:
        Currently in use:
         SleepDisabled\t\t1
         displaysleep         10
        """
        XCTAssertEqual(KeepWorkingParsers.parseSleepDisabled(exitCode: 0, stdout: onOut), .enabled)

        let offOut = """
        System-wide power settings:
         SleepDisabled        0
         sleep                1
        """
        XCTAssertEqual(KeepWorkingParsers.parseSleepDisabled(exitCode: 0, stdout: offOut), .disabled)

        let absentOut = """
        System-wide power settings:
        Currently in use:
         displaysleep         10
         sleep                1
        """
        XCTAssertEqual(KeepWorkingParsers.parseSleepDisabled(exitCode: 0, stdout: absentOut), .absent)

        // Parse errors & command failures MUST NOT report OFF!
        if case .parseError = KeepWorkingParsers.parseSleepDisabled(exitCode: 0, stdout: "") {
        } else {
            XCTFail("Empty stdout must be .parseError")
        }

        if case .parseError = KeepWorkingParsers.parseSleepDisabled(exitCode: 0, stdout: "SleepDisabled banana") {
        } else {
            XCTFail("Invalid SleepDisabled value must be .parseError")
        }

        if case .parseError = KeepWorkingParsers.parseSleepDisabled(exitCode: 0, stdout: "totally garbled text") {
        } else {
            XCTFail("Unrecognized output must be .parseError")
        }

        XCTAssertEqual(
            KeepWorkingParsers.parseSleepDisabled(exitCode: 1, stdout: "", stderr: "permission denied"),
            .commandFailed(exitCode: 1, stderr: "permission denied")
        )
    }

    func testParseBatteryNeverFabricates100PercentAndHandlesDesktopNoBattery() {
        let discharging = """
        Now drawing from 'Battery Power'
         -InternalBattery-0 (id=12345)\t42%; discharging; 3:12 remaining present: true
        """
        let snap1 = KeepWorkingParsers.parseBatteryStatus(exitCode: 0, stdout: discharging)
        XCTAssertEqual(snap1.powerSource, .batteryPower)
        XCTAssertEqual(snap1.percent, 42)
        XCTAssertTrue(snap1.isDischarging)

        let desktopNoBattery = "Now drawing from 'AC Power'\n"
        let snapDesktop = KeepWorkingParsers.parseBatteryStatus(exitCode: 0, stdout: desktopNoBattery)
        XCTAssertTrue(snapDesktop.isDesktopNoBattery)
        XCTAssertNil(snapDesktop.percent)

        // Missing % or invalid % must yield nil, NEVER 100%!
        let missingPercent = """
        Now drawing from 'Battery Power'
         -InternalBattery-0 (id=12345)\tunknown; discharging; (no estimate)
        """
        let snapUnknownPct = KeepWorkingParsers.parseBatteryStatus(exitCode: 0, stdout: missingPercent)
        XCTAssertEqual(snapUnknownPct.powerSource, .batteryPower)
        XCTAssertNil(snapUnknownPct.percent)
        XCTAssertTrue(snapUnknownPct.isPercentUnknownWhileOnBattery)

        let outOfRange = """
        Now drawing from 'Battery Power'
         -InternalBattery-0 (id=12345)\t155%; discharging
        """
        XCTAssertNil(KeepWorkingParsers.parseBatteryStatus(exitCode: 0, stdout: outOfRange).percent)

        let cmdFailed = KeepWorkingParsers.parseBatteryStatus(exitCode: 2, stdout: "", stderr: "pmset failed")
        XCTAssertEqual(cmdFailed.powerSource, .unknown)
        XCTAssertNil(cmdFailed.percent)
    }

    func testSanitizeProcessNameStripsPathsFlagsAndCredentials() {
        XCTAssertEqual(
            KeepWorkingParsers.sanitizeProcessName("/Applications/Claude.app/Contents/MacOS/Claude --token=secret123"),
            "Claude"
        )
        XCTAssertEqual(
            KeepWorkingParsers.sanitizeProcessName("/usr/local/bin/my-agent -k supersecret"),
            "my-agent"
        )
        XCTAssertEqual(KeepWorkingParsers.sanitizeProcessName("API_KEY=sk-12345"), "")
        XCTAssertEqual(KeepWorkingParsers.sanitizeProcessName("Cursor.app"), "Cursor")
    }

    // MARK: - 2. Persistent Auto-Restore at Login & Intent Safety (Req 1)

    func testAutoRestoreDefaultOffDoesNotReEnableAfterReboot() {
        let h = makeHarness()
        XCTAssertFalse(h.engine.settings.autoRestoreAtLogin)
        h.engine.handleLaunch()
        XCTAssertEqual(h.engine.userToggle(wantOn: true), .succeeded(isOn: true))
        XCTAssertEqual(h.engine.prepareForSystemShutdown(), .cleanRestored)

        // Simulate reboot on new boot ID
        h.metrics.bootID = "boot-session-2"
        h.power.readResult = .disabled
        let relaunched = KeepWorkingEngine(
            clock: h.clock,
            powerManager: h.power,
            metrics: h.metrics,
            monitorProvider: h.monitor,
            store: h.store,
            notifications: h.notifs
        )
        relaunched.handleLaunch()
        XCTAssertEqual(relaunched.observedState, .off)
        XCTAssertEqual(h.power.enableCalls, 1) // Only the original manual enable
    }

    func testAutoRestoreEnabledResumesAfterCleanRebootWhenSafe() {
        let h = makeHarness(settings: KeepWorkingSettings(autoRestoreAtLogin: true))
        h.engine.handleLaunch()
        XCTAssertEqual(h.engine.userToggle(wantOn: true), .succeeded(isOn: true))
        XCTAssertEqual(h.engine.prepareForSystemShutdown(), .cleanRestored)

        // Simulate clean reboot
        h.metrics.bootID = "boot-session-2"
        h.power.readResult = .disabled
        let relaunched = KeepWorkingEngine(
            clock: h.clock,
            powerManager: h.power,
            metrics: h.metrics,
            monitorProvider: h.monitor,
            store: h.store,
            notifications: h.notifs
        )
        relaunched.handleLaunch()
        XCTAssertEqual(relaunched.observedState, .on)
        XCTAssertEqual(h.power.enableCalls, 2)
        XCTAssertTrue(relaunched.sessionState.appManagedSleepDisabled)
    }

    func testAutoRestoreDoesNotTriggerAfterUserQuitOrManualDisableOrSafetyStop() {
        // Case A: User quit
        do {
            let h = makeHarness(settings: KeepWorkingSettings(autoRestoreAtLogin: true))
            h.engine.handleLaunch()
            XCTAssertEqual(h.engine.userToggle(wantOn: true), .succeeded(isOn: true))
            XCTAssertEqual(h.engine.prepareForUserQuit(), .cleanRestored)

            h.metrics.bootID = "boot-session-2"
            let next = KeepWorkingEngine(
                clock: h.clock, powerManager: h.power, metrics: h.metrics,
                store: h.store, notifications: h.notifs
            )
            next.handleLaunch()
            XCTAssertEqual(next.observedState, .off)
            XCTAssertEqual(h.power.enableCalls, 1)
        }

        // Case B: Manual disable
        do {
            let h = makeHarness(settings: KeepWorkingSettings(autoRestoreAtLogin: true))
            h.engine.handleLaunch()
            _ = h.engine.userToggle(wantOn: true)
            _ = h.engine.userToggle(wantOn: false)
            _ = h.engine.prepareForSystemShutdown()

            h.metrics.bootID = "boot-session-2"
            let next = KeepWorkingEngine(
                clock: h.clock, powerManager: h.power, metrics: h.metrics,
                store: h.store, notifications: h.notifs
            )
            next.handleLaunch()
            XCTAssertEqual(next.observedState, .off)
        }

        // Case C: Stopped due to thermal critical -> must NEVER auto-restore
        do {
            let h = makeHarness(settings: KeepWorkingSettings(autoRestoreAtLogin: true))
            h.engine.handleLaunch()
            _ = h.engine.userToggle(wantOn: true)
            h.metrics.thermal = .critical
            h.engine.poll()
            XCTAssertEqual(h.engine.observedState, .off)

            h.metrics.thermal = .nominal
            h.metrics.bootID = "boot-session-2"
            let next = KeepWorkingEngine(
                clock: h.clock, powerManager: h.power, metrics: h.metrics,
                store: h.store, notifications: h.notifs
            )
            next.handleLaunch()
            XCTAssertEqual(next.observedState, .off)
        }

        // Case D: Auto-restore blocked when grant missing -> clears intent so no retry loop
        do {
            let h = makeHarness(settings: KeepWorkingSettings(autoRestoreAtLogin: true))
            h.engine.handleLaunch()
            _ = h.engine.userToggle(wantOn: true)
            _ = h.engine.prepareForSystemShutdown()

            h.metrics.bootID = "boot-session-2"
            h.power.nextEnableResult = .grantMissing
            let next = KeepWorkingEngine(
                clock: h.clock, powerManager: h.power, metrics: h.metrics,
                store: h.store, notifications: h.notifs
            )
            next.handleLaunch()
            XCTAssertEqual(next.observedState, .off)
            XCTAssertFalse(next.sessionState.lastExplicitEnableIntent)
            XCTAssertTrue(next.healthIssues.contains(.grantMissing))
        }
    }

    // MARK: - 3. Timer Presets, Validation, Expiry, Re-entry & Timezone (Req 7)

    func testCustomTimerValidationAcceptsValidAndRejectsInvalidInputs() {
        XCTAssertEqual(KeepWorkingParsers.parseCustomTimerMinutes("1"), .success(1))
        XCTAssertEqual(KeepWorkingParsers.parseCustomTimerMinutes("45"), .success(45))
        XCTAssertEqual(KeepWorkingParsers.parseCustomTimerMinutes("90m"), .success(90))
        XCTAssertEqual(KeepWorkingParsers.parseCustomTimerMinutes("1.5h"), .success(90))
        XCTAssertEqual(KeepWorkingParsers.parseCustomTimerMinutes("2h30m"), .success(150))
        XCTAssertEqual(KeepWorkingParsers.parseCustomTimerMinutes("1440"), .success(1440))
        XCTAssertEqual(KeepWorkingParsers.parseCustomTimerMinutes("24h"), .success(1440))

        XCTAssertEqual(KeepWorkingParsers.parseCustomTimerMinutes(""), .failure(.empty))
        XCTAssertEqual(KeepWorkingParsers.parseCustomTimerMinutes("   "), .failure(.empty))
        XCTAssertEqual(KeepWorkingParsers.parseCustomTimerMinutes("0"), .failure(.belowMinimum(min: 1)))
        XCTAssertEqual(KeepWorkingParsers.parseCustomTimerMinutes("-10"), .failure(.belowMinimum(min: 1)))
        XCTAssertEqual(KeepWorkingParsers.parseCustomTimerMinutes("1441"), .failure(.aboveMaximum(max: 1440)))
        XCTAssertEqual(KeepWorkingParsers.parseCustomTimerMinutes("25h"), .failure(.aboveMaximum(max: 1440)))
        XCTAssertEqual(KeepWorkingParsers.parseCustomTimerMinutes("999999999999999999999999"), .failure(.aboveMaximum(max: 1440)))
        XCTAssertEqual(KeepWorkingParsers.parseCustomTimerMinutes("abc"), .failure(.invalidFormat))
        XCTAssertEqual(KeepWorkingParsers.parseCustomTimerMinutes("1h75m"), .failure(.invalidFormat))
        XCTAssertEqual(KeepWorkingParsers.parseCustomTimerMinutes("+30"), .failure(.invalidFormat))
    }

    func testTimerExpiryRestoresSleepAndPersistedDeadlineSurvivesOrBlocksRebootReentry() {
        // Part A: Expiry during active session
        let h = makeHarness(settings: KeepWorkingSettings(autoRestoreAtLogin: true))
        h.engine.handleLaunch()
        XCTAssertEqual(h.engine.userToggle(wantOn: true), .succeeded(isOn: true))
        h.engine.selectTimerPreset(.minutes30)
        XCTAssertEqual(h.engine.remainingTimerSeconds(), 1800)

        h.clock.advance(seconds: 1799)
        h.engine.poll()
        XCTAssertEqual(h.engine.observedState, .on)
        XCTAssertEqual(h.engine.remainingTimerSeconds(), 1)

        h.clock.advance(seconds: 2)
        h.engine.poll()
        XCTAssertEqual(h.engine.observedState, .off)
        XCTAssertEqual(h.engine.sessionState.lastIntentSource, .timerExpired)

        // Part B: Reboot while deadline is STILL in future -> resumes exact remaining time (UTC-based, TZ-invariant)
        let h2 = makeHarness(settings: KeepWorkingSettings(autoRestoreAtLogin: true))
        h2.engine.handleLaunch()
        XCTAssertEqual(h2.engine.userToggle(wantOn: true), .succeeded(isOn: true))
        h2.engine.selectTimerPreset(.hours2) // 7200s
        let expectedDeadline = h2.clock.now.addingTimeInterval(7200)
        XCTAssertEqual(h2.engine.prepareForSystemShutdown(), .cleanRestored)

        h2.clock.advance(seconds: 3000) // 4200s remaining
        h2.metrics.bootID = "boot-session-2"
        let resumed = KeepWorkingEngine(
            clock: h2.clock, powerManager: h2.power, metrics: h2.metrics,
            store: h2.store, notifications: h2.notifs
        )
        resumed.handleLaunch()
        XCTAssertEqual(resumed.observedState, .on)
        XCTAssertEqual(resumed.timerDeadline, expectedDeadline)
        XCTAssertEqual(resumed.remainingTimerSeconds(), 4200)

        // Part C: Reboot AFTER deadline passed -> MUST NOT re-enable!
        XCTAssertEqual(resumed.prepareForSystemShutdown(), .cleanRestored)
        h2.clock.advance(seconds: 5000)
        h2.metrics.bootID = "boot-session-3"
        let expiredLaunch = KeepWorkingEngine(
            clock: h2.clock, powerManager: h2.power, metrics: h2.metrics,
            store: h2.store, notifications: h2.notifs
        )
        expiredLaunch.handleLaunch()
        XCTAssertEqual(expiredLaunch.observedState, .off)
        XCTAssertEqual(expiredLaunch.sessionState.lastIntentSource, .timerExpired)
    }

    func testTimerExpiryFailureTriggersBoundedRetryAndAlertWithoutInfiniteLoop() {
        let h = makeHarness(settings: KeepWorkingSettings(maxRetryAttempts: 3, retryBaseBackoffSeconds: 5))
        h.engine.handleLaunch()
        XCTAssertEqual(h.engine.userToggle(wantOn: true), .succeeded(isOn: true))
        h.engine.selectTimerPreset(.minutes30)

        // Force disable to fail
        h.power.nextDisableResult = .failed(exitCode: 1, message: "io error")
        h.clock.advance(seconds: 1801)
        h.engine.poll()

        // Must NOT pretend success
        XCTAssertEqual(h.engine.observedState, .on)
        XCTAssertTrue(h.engine.isDisableRetryActive)
        XCTAssertEqual(h.power.disableCalls, 1)

        // Before backoff expires (t+2s): throttled, no retry call yet
        h.clock.advance(seconds: 2)
        h.engine.poll()
        XCTAssertEqual(h.power.disableCalls, 1)

        // Retry 1 at t+5s
        h.clock.advance(seconds: 4)
        h.engine.poll()
        XCTAssertEqual(h.power.disableCalls, 2)
        XCTAssertEqual(h.engine.disableRetryCount, 1)

        // Retry 2 at +10s
        h.clock.advance(seconds: 11)
        h.engine.poll()
        XCTAssertEqual(h.power.disableCalls, 3)
        XCTAssertEqual(h.engine.disableRetryCount, 2)

        // Retry 3 at +20s -> budget exhausted, MUST halt!
        h.clock.advance(seconds: 21)
        h.engine.poll()
        XCTAssertEqual(h.power.disableCalls, 4)
        XCTAssertEqual(h.engine.disableRetryCount, 3)
        XCTAssertFalse(h.engine.isDisableRetryActive)

        // Further polls must NOT retry endlessly
        h.clock.advance(seconds: 600)
        h.engine.poll()
        XCTAssertEqual(h.power.disableCalls, 4)
    }

    // MARK: - 4. Exit Safety & Crash Leftover Recovery (Req 3)

    func testExitSafetyRestoresManagedStateAndPreservesThirdPartySetting() {
        // Case A: Managed state restored cleanly on user quit
        let h = makeHarness()
        h.engine.handleLaunch()
        XCTAssertEqual(h.engine.userToggle(wantOn: true), .succeeded(isOn: true))
        XCTAssertEqual(h.engine.prepareForUserQuit(), .cleanRestored)
        XCTAssertEqual(h.power.readResult, .disabled)
        XCTAssertFalse(h.store.session.appManagedSleepDisabled)

        // Case B: Pre-existing third-party SleepDisabled = 1 is NOT clobbered on quit
        let hExt = makeHarness()
        hExt.power.readResult = .enabled
        hExt.engine.handleLaunch()
        XCTAssertEqual(hExt.engine.observedState, .on)
        XCTAssertTrue(hExt.engine.healthIssues.contains(.externalStatePreexisting))
        XCTAssertEqual(hExt.engine.prepareForUserQuit(), .cleanNoChangeNeeded)
        XCTAssertEqual(hExt.power.disableCalls, 0)
        XCTAssertEqual(hExt.power.readResult, .enabled)

        // Case C: Failed exit restore MUST NOT pretend success
        let hFail = makeHarness()
        hFail.engine.handleLaunch()
        XCTAssertEqual(hFail.engine.userToggle(wantOn: true), .succeeded(isOn: true))
        hFail.power.nextDisableResult = .grantMissing
        let exitOutcome = hFail.engine.prepareForUserQuit()
        if case .failedToRestore(_, let observed, let manualCmd) = exitOutcome {
            XCTAssertEqual(observed, .enabled)
            XCTAssertEqual(manualCmd, KeepWorkingConstants.manualRestoreCommand)
        } else {
            XCTFail("Expected .failedToRestore, got \(exitOutcome)")
        }
        XCTAssertTrue(hFail.store.session.appManagedSleepDisabled)
    }

    func testCrashLeftoverDetectedAndRecoveredOnNextLaunch() {
        let crashedSession = PersistedSessionState(
            lastExplicitEnableIntent: true,
            lastIntentSource: .userEnabled,
            persistedTimerDeadline: nil,
            persistedTimerSource: .none,
            appManagedSleepDisabled: true,
            priorExternalSleepDisabled: false,
            lastSessionBootID: "boot-session-1"
        )
        let h = makeHarness(
            settings: KeepWorkingSettings(autoRestoreAtLogin: true),
            session: crashedSession
        )
        h.power.readResult = .enabled // Leftover active after kill -9
        h.engine.handleLaunch()

        XCTAssertEqual(h.power.disableCalls, 1)
        XCTAssertEqual(h.engine.observedState, .off)
        XCTAssertFalse(h.engine.sessionState.appManagedSleepDisabled)
        XCTAssertFalse(h.engine.sessionState.lastExplicitEnableIntent)
        XCTAssertTrue(h.engine.healthIssues.contains(.leftoverRecovered))
        XCTAssertEqual(h.power.enableCalls, 0) // Must NOT auto-re-enable after crash!
    }

    // MARK: - 5. Thermal Protection (Req 4)

    func testThermalCriticalStopsImmediatelyAndSeriousDebouncesWithoutAutoRestart() {
        // Part A: Serious debounce — brief spike cools down without stopping
        let h = makeHarness(settings: KeepWorkingSettings(seriousThermalDebounceSeconds: 30))
        h.engine.handleLaunch()
        XCTAssertEqual(h.engine.userToggle(wantOn: true), .succeeded(isOn: true))

        h.metrics.thermal = .serious
        h.engine.poll()
        XCTAssertEqual(h.engine.observedState, .on)
        XCTAssertTrue(h.engine.healthIssues.contains(.thermalSeriousPending))

        h.clock.advance(seconds: 15)
        h.engine.poll()
        XCTAssertEqual(h.engine.observedState, .on) // Still under 30s debounce

        // Cools back down at t=20s
        h.clock.advance(seconds: 5)
        h.metrics.thermal = .fair
        h.engine.poll()
        XCTAssertEqual(h.engine.observedState, .on)
        XCTAssertFalse(h.engine.healthIssues.contains(.thermalSeriousPending))

        // Sustained serious >= 30s -> safely exits and NEVER auto-restarts!
        h.metrics.thermal = .serious
        h.engine.poll()
        h.clock.advance(seconds: 30)
        h.engine.poll()
        XCTAssertEqual(h.engine.observedState, .off)
        XCTAssertEqual(h.engine.sessionState.lastIntentSource, .safetyAutoOff(.thermalSerious))

        h.metrics.thermal = .nominal
        h.clock.advance(seconds: 60)
        h.engine.poll()
        XCTAssertEqual(h.engine.observedState, .off) // Never auto-restarts!

        // Part B: Critical stops immediately with ZERO debounce and blocks manual enable
        XCTAssertEqual(h.engine.userToggle(wantOn: true), .succeeded(isOn: true))
        h.engine.handleThermalStateChanged(.critical)
        XCTAssertEqual(h.engine.observedState, .off)
        XCTAssertEqual(h.engine.sessionState.lastIntentSource, .safetyAutoOff(.thermalCritical))

        h.metrics.thermal = .critical
        XCTAssertEqual(h.engine.userToggle(wantOn: true), .blockedBySafety(reason: .thermalCritical))
    }

    // MARK: - 6. Power Modes, Floor Boundaries, Unknown Battery & Low Power Mode (Req 5)

    func testPowerTransitionsAndBatteryFloorBoundaryAndLPM() {
        // Default floor is 20%
        let h = makeHarness()
        XCTAssertEqual(h.engine.settings.batteryFloorPercent, 20)
        h.engine.handleLaunch()
        XCTAssertEqual(h.engine.userToggle(wantOn: true), .succeeded(isOn: true))

        // Unplug with default .restoreSleep -> immediately turns off
        h.metrics.battery = BatterySnapshot(
            powerSource: .batteryPower,
            presence: .present(percent: 80, chargeState: .discharging)
        )
        h.engine.poll()
        XCTAssertEqual(h.engine.observedState, .off)
        XCTAssertEqual(h.engine.sessionState.lastIntentSource, .safetyAutoOff(.unpluggedRestoreSleep))

        // Unplug with .timed(minutes: 60) shortens a 2h manual timer and restores it on AC replug
        let hTimed = makeHarness(settings: KeepWorkingSettings(unplugPolicy: .timed(minutes: 60)))
        hTimed.engine.handleLaunch()
        XCTAssertEqual(hTimed.engine.userToggle(wantOn: true), .succeeded(isOn: true))
        hTimed.engine.selectTimerPreset(.hours2)
        let manualDeadline = hTimed.engine.timerDeadline
        XCTAssertNotNil(manualDeadline)

        hTimed.metrics.battery = BatterySnapshot(
            powerSource: .batteryPower,
            presence: .present(percent: 80, chargeState: .discharging)
        )
        hTimed.engine.poll()
        XCTAssertEqual(hTimed.engine.observedState, .on)
        XCTAssertEqual(hTimed.engine.timerSource, .unplugPolicy)
        XCTAssertEqual(hTimed.engine.remainingTimerSeconds(), 3600)

        // Replug to AC -> restores original 2h manual deadline!
        hTimed.clock.advance(seconds: 600)
        hTimed.metrics.battery = BatterySnapshot(
            powerSource: .acPower,
            presence: .present(percent: 78, chargeState: .charging)
        )
        hTimed.engine.poll()
        XCTAssertEqual(hTimed.engine.timerSource, .manual)
        XCTAssertEqual(hTimed.engine.timerDeadline, manualDeadline)

        // Hard floor boundary: 21% stays ON, 20% cuts off EVEN with userForcedOn = true!
        let hFloor = makeHarness(settings: KeepWorkingSettings(batteryFloorPercent: 20, unplugPolicy: .continueOnBattery))
        hFloor.metrics.battery = BatterySnapshot(
            powerSource: .batteryPower,
            presence: .present(percent: 25, chargeState: .discharging)
        )
        hFloor.metrics.lowPowerMode = true
        hFloor.engine.handleLaunch()
        // Explicit user enable honors over LPM while above hard floor
        XCTAssertEqual(hFloor.engine.userToggle(wantOn: true), .succeeded(isOn: true))
        XCTAssertTrue(hFloor.engine.userForcedOn)

        hFloor.metrics.battery = BatterySnapshot(
            powerSource: .batteryPower,
            presence: .present(percent: 21, chargeState: .discharging)
        )
        hFloor.engine.poll()
        XCTAssertEqual(hFloor.engine.observedState, .on) // 21% > 20% floor, LPM overridden by userForcedOn

        hFloor.metrics.battery = BatterySnapshot(
            powerSource: .batteryPower,
            presence: .present(percent: 20, chargeState: .discharging)
        )
        hFloor.engine.poll()
        XCTAssertEqual(hFloor.engine.observedState, .off) // Hard floor ALWAYS wins!
        XCTAssertEqual(hFloor.engine.sessionState.lastIntentSource, .safetyAutoOff(.batteryFloor))
    }

    func testLowPowerModeAutoStopsWhenNotForcedAndUnknownBatteryCutsOffFailSafe() {
        // Auto-restored session (userForcedOn == false) stops on LPM when on battery
        let prior = PersistedSessionState(
            lastExplicitEnableIntent: true,
            lastIntentSource: .userEnabled,
            appManagedSleepDisabled: false,
            lastSessionBootID: "boot-0"
        )
        let h = makeHarness(
            settings: KeepWorkingSettings(
                unplugPolicy: .continueOnBattery,
                autoRestoreAtLogin: true,
                unknownBatteryCutoffThreshold: 2
            ),
            session: prior
        )
        h.metrics.battery = BatterySnapshot(
            powerSource: .batteryPower,
            presence: .present(percent: 60, chargeState: .discharging)
        )
        h.engine.handleLaunch()
        XCTAssertEqual(h.engine.observedState, .on)
        XCTAssertFalse(h.engine.userForcedOn)

        h.metrics.lowPowerMode = true
        h.engine.poll()
        XCTAssertEqual(h.engine.observedState, .off)
        XCTAssertEqual(h.engine.sessionState.lastIntentSource, .safetyAutoOff(.lowPowerMode))

        // Unknown battery while active on battery: warns on read 1, fail-safe cutoff on read 2
        h.metrics.lowPowerMode = false
        XCTAssertEqual(h.engine.userToggle(wantOn: true), .succeeded(isOn: true))

        h.metrics.battery = BatterySnapshot(
            powerSource: .batteryPower,
            presence: .present(percent: nil, chargeState: .discharging)
        )
        h.engine.poll()
        XCTAssertEqual(h.engine.observedState, .on)
        XCTAssertTrue(h.engine.healthIssues.contains(.batteryUnknown))

        h.engine.poll()
        XCTAssertEqual(h.engine.observedState, .off)
        XCTAssertEqual(h.engine.sessionState.lastIntentSource, .safetyAutoOff(.unknownBattery))
    }

    func testDesktopNoBatteryAndACLowPowerModeStayHealthyWithoutFalseAlarms() {
        let h = makeHarness(settings: KeepWorkingSettings(unplugPolicy: .restoreSleep))
        h.metrics.battery = BatterySnapshot(powerSource: .acPower, presence: .noBattery)
        h.metrics.lowPowerMode = true
        h.engine.handleLaunch()

        XCTAssertEqual(h.engine.userToggle(wantOn: true), .succeeded(isOn: true))
        h.engine.poll()
        h.engine.poll()

        XCTAssertEqual(h.engine.observedState, .on)
        XCTAssertFalse(h.engine.healthIssues.contains(.batteryUnknown))
        XCTAssertEqual(h.engine.snapshot.glyph, .on)
    }

    // MARK: - 7. State Mismatch, External Off, Grant Revoked & Unknown Read (Req 2)

    func testStateMismatchExternalOffAndGrantRevokedHandling() {
        let h = makeHarness()
        h.engine.handleLaunch()

        // pmset -g read failure -> observedState is .unknown, enable blocked
        h.power.readResult = .parseError("corrupt")
        h.engine.poll()
        XCTAssertTrue(h.engine.observedState.isUnknown)
        XCTAssertEqual(h.engine.snapshot.glyph, .warning)
        if case .failed = h.engine.userToggle(wantOn: true) {
        } else {
            XCTFail("Enable must fail when pmset state is unknown")
        }

        // Write exits 0, but read-back still says .disabled -> state mismatch!
        h.power.readResult = .disabled
        h.power.autoReflectWrites = false
        if case .failed = h.engine.userToggle(wantOn: true) {
        } else {
            XCTFail("Expected state mismatch failure")
        }
        XCTAssertTrue(h.engine.healthIssues.contains(where: {
            if case .stateMismatch(expectedOn: true, observed: .disabled) = $0 { return true }
            return false
        }))

        // Enable normally, then external tool disables SleepDisabled -> syncs OFF, never re-enables!
        h.power.autoReflectWrites = true
        XCTAssertEqual(h.engine.userToggle(wantOn: true), .succeeded(isOn: true))
        let enableCountBefore = h.power.enableCalls
        h.power.readResult = .disabled
        h.engine.poll()
        XCTAssertEqual(h.engine.observedState, .off)
        XCTAssertFalse(h.engine.sessionState.appManagedSleepDisabled)
        XCTAssertEqual(h.power.enableCalls, enableCountBefore) // Zero auto-re-enable attempts!

        // Grant revoked mid-session on safety disable -> halts retries immediately
        XCTAssertEqual(h.engine.userToggle(wantOn: true), .succeeded(isOn: true))
        h.power.nextDisableResult = .grantMissing
        h.engine.handleThermalStateChanged(.critical)
        XCTAssertFalse(h.engine.isDisableRetryActive)
        XCTAssertTrue(h.engine.healthIssues.contains(.grantRevoked))
    }

    // MARK: - 8. Opt-In Network & AI App Monitoring with Deduplication & Throttling (Req 6)

    func testMonitorsDefaultOffAndDeduplicateThrottleWithoutSecrets() {
        let h = makeHarness(settings: KeepWorkingSettings(anomalyNotificationCooldownSeconds: 300))
        h.engine.handleLaunch()
        // Default OFF: never probes monitor provider
        XCTAssertEqual(h.monitor.networkProbeCount, 0)
        XCTAssertEqual(h.monitor.processProbeCount, 0)

        // Enable network monitoring
        h.monitor.network = NetworkStatusSnapshot(state: .satisfied, interfaceKind: .wifi)
        h.engine.setNetworkMonitoring(true)
        XCTAssertEqual(h.notifs.entries.count, 0)

        // Drop offline -> 1 alert
        h.monitor.network = NetworkStatusSnapshot(state: .unsatisfied, interfaceKind: .none)
        h.engine.poll()
        XCTAssertEqual(h.notifs.entries.count, 1)

        // Still offline -> deduplicated (no spam)
        h.clock.advance(seconds: 60)
        h.engine.poll()
        XCTAssertEqual(h.notifs.entries.count, 1)

        // Flapping online -> offline within cooldown -> offline alert throttled
        h.monitor.network = NetworkStatusSnapshot(state: .satisfied, interfaceKind: .wifi)
        h.engine.poll() // recovery notice
        let countAfterRecovery = h.notifs.entries.count
        h.clock.advance(seconds: 30)
        h.monitor.network = NetworkStatusSnapshot(state: .unsatisfied, interfaceKind: .none)
        h.engine.poll()
        XCTAssertEqual(h.notifs.entries.count, countAfterRecovery) // Throttled!

        // Enable app monitoring with a custom app whose raw input had sensitive CLI args
        h.notifs.clear()
        let added = h.engine.addCustomWatchedApp(rawName: "/usr/local/bin/ai-runner --api-key=sk-topsecret")
        XCTAssertEqual(added?.displayName, "ai-runner")
        h.monitor.processes = [RunningProcessEntry(name: "ai-runner", bundleIdentifier: nil)]
        h.engine.setAppMonitoring(true)
        XCTAssertEqual(h.engine.watchedAppStatuses.first?.isRunning, true)
        XCTAssertEqual(h.notifs.entries.count, 0)

        // Watched app stops -> 1 sanitized alert, never contains secret
        h.monitor.processes = []
        h.engine.poll()
        XCTAssertEqual(h.notifs.entries.count, 1)
        XCTAssertTrue(h.notifs.entries[0].body.contains("ai-runner"))
        XCTAssertFalse(h.notifs.entries[0].body.contains("sk-topsecret"))
        XCTAssertFalse(h.notifs.entries[0].body.contains("--api-key"))

        // Stays stopped -> no duplicate alert
        h.clock.advance(seconds: 60)
        h.engine.poll()
        XCTAssertEqual(h.notifs.entries.count, 1)
    }

    // MARK: - 9. Bilingual EN/ZH Localization & Explicit Opt-In Sleepless Migration (Req 8)

    func testBilingualLocalizationAndExplicitSleeplessMigration() {
        XCTAssertEqual(L10n.resolveLanguage(.system, systemPreferredLanguages: ["zh-Hans-CN"]), .zhHans)
        XCTAssertEqual(L10n.resolveLanguage(.system, systemPreferredLanguages: ["en-US"]), .en)
        XCTAssertNotEqual(L10n.keepAwakeToggleLabel(.zhHans), L10n.keepAwakeToggleLabel(.en))
        XCTAssertNotEqual(L10n.quitButton(.zhHans), L10n.quitButton(.en))
        XCTAssertNotEqual(L10n.notifyThermalStopped(level: .critical, lang: .zhHans),
                          L10n.notifyThermalStopped(level: .critical, lang: .en))

        // Migration must NEVER run silently on launch or without explicit user confirmation
        let h = makeHarness(legacy: LegacySleeplessSettings(batteryFloorPercent: 5))
        h.engine.handleLaunch()
        XCTAssertEqual(h.legacyReader.readCount, 0)
        XCTAssertEqual(h.engine.settings.batteryFloorPercent, 20)

        let unconfirmed = h.engine.migrateFromSleepless(userConfirmed: false)
        XCTAssertFalse(unconfirmed.migrated)
        XCTAssertEqual(h.legacyReader.readCount, 0)

        // Confirmed migration preserves user's 5% floor AND emits low-floor safety warning!
        h.engine.setLanguage(.zhHans)
        XCTAssertEqual(h.store.settings.language, .zhHans)
        let migrated = h.engine.migrateFromSleepless(userConfirmed: true)
        XCTAssertTrue(migrated.migrated)
        XCTAssertEqual(migrated.appliedFloorPercent, 5)
        XCTAssertTrue(migrated.safetyWarning)
        XCTAssertEqual(h.engine.settings.batteryFloorPercent, 5)
        XCTAssertTrue(h.engine.healthIssues.contains(.lowFloorWarning(percent: 5)))
        XCTAssertTrue(migrated.message.contains("安全提示"))
    }
}
