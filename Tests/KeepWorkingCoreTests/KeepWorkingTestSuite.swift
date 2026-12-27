// KeepWorkingTestSuite.swift — Shared pure-Foundation 24-test suite and deterministic
// test doubles for KeepWorkingCore.
//
// Zero dependency on XCTest, AppKit, pmset, sudo, osascript, or real system state:
//   - Consumed directly by KeepWorkingCoreTests (XCTest / `swift test` in full Xcode CI)
//   - Consumed directly by Tests/KeepWorkingCoreCLIRunner/main.swift (`swiftc` on CLT-only Macs)

import Foundation
#if canImport(KeepWorkingCore)
import KeepWorkingCore
#endif

// MARK: - Lightweight Assertion Harness (XCTest + Standalone CLT Compatible)

struct TestFailureRecord: Equatable {
    let testName: String
    let message: String
    let file: String
    let line: UInt
}

final class TestAssertionContext {
    private let onFailure: (String, StaticString, UInt) -> Void
    private(set) var failures: [TestFailureRecord] = []
    private(set) var assertionCount: Int = 0
    private var currentTestName: String = ""

    init(onFailure: @escaping (String, StaticString, UInt) -> Void = { _, _, _ in }) {
        self.onFailure = onFailure
    }

    func beginTest(_ name: String) {
        currentTestName = name
    }

    func pass() {
        assertionCount += 1
    }

    func fail(_ message: String, file: StaticString = #filePath, line: UInt = #line) {
        assertionCount += 1
        failures.append(TestFailureRecord(
            testName: currentTestName,
            message: message,
            file: "\(file)",
            line: line
        ))
        onFailure(message, file, line)
    }

    func assertEqual<T: Equatable>(
        _ actual: T,
        _ expected: T,
        _ message: String = "",
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        if actual == expected {
            assertionCount += 1
        } else {
            let suffix = message.isEmpty ? "" : " — \(message)"
            fail(
                "assertEqual failed: (\(String(describing: actual))) is not equal to (\(String(describing: expected)))\(suffix)",
                file: file,
                line: line
            )
        }
    }

    func assertNotEqual<T: Equatable>(
        _ actual: T,
        _ unexpected: T,
        _ message: String = "",
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        if actual != unexpected {
            assertionCount += 1
        } else {
            let suffix = message.isEmpty ? "" : " — \(message)"
            fail(
                "assertNotEqual failed: (\(String(describing: actual))) is equal to (\(String(describing: unexpected)))\(suffix)",
                file: file,
                line: line
            )
        }
    }

    func assertTrue(
        _ condition: Bool,
        _ message: String = "",
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        if condition {
            assertionCount += 1
        } else {
            let suffix = message.isEmpty ? "" : " — \(message)"
            fail("assertTrue failed\(suffix)", file: file, line: line)
        }
    }

    func assertFalse(
        _ condition: Bool,
        _ message: String = "",
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        if !condition {
            assertionCount += 1
        } else {
            let suffix = message.isEmpty ? "" : " — \(message)"
            fail("assertFalse failed\(suffix)", file: file, line: line)
        }
    }

    func assertNil<T>(
        _ value: T?,
        _ message: String = "",
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        if let unwrapped = value {
            let suffix = message.isEmpty ? "" : " — \(message)"
            fail("assertNil failed: expected nil, got (\(String(describing: unwrapped)))\(suffix)", file: file, line: line)
        } else {
            assertionCount += 1
        }
    }

    func assertNotNil<T>(
        _ value: T?,
        _ message: String = "",
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        if value != nil {
            assertionCount += 1
        } else {
            let suffix = message.isEmpty ? "" : " — \(message)"
            fail("assertNotNil failed: expected non-nil value\(suffix)", file: file, line: line)
        }
    }
}

// MARK: - Deterministic Test Doubles (Pure In-Memory, Zero System Side Effects)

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

// MARK: - Shared 24-Case Pure Logic Test Suite

enum KeepWorkingCoreTestSuite {
    struct TestCaseEntry {
        let name: String
        let run: (TestAssertionContext) -> Void
    }

    static let allCases: [TestCaseEntry] = [
        TestCaseEntry(
            name: "testParseSleepDisabledDistinguishesOnOffAbsentParseAndCommandErrors",
            run: testParseSleepDisabledDistinguishesOnOffAbsentParseAndCommandErrors
        ),
        TestCaseEntry(
            name: "testParseBatteryNeverFabricates100PercentAndHandlesDesktopNoBattery",
            run: testParseBatteryNeverFabricates100PercentAndHandlesDesktopNoBattery
        ),
        TestCaseEntry(
            name: "testSanitizeProcessNameStripsPathsFlagsAndCredentials",
            run: testSanitizeProcessNameStripsPathsFlagsAndCredentials
        ),
        TestCaseEntry(
            name: "testAutoRestoreDefaultOffDoesNotReEnableAfterReboot",
            run: testAutoRestoreDefaultOffDoesNotReEnableAfterReboot
        ),
        TestCaseEntry(
            name: "testAutoRestoreEnabledResumesAfterCleanRebootWhenSafe",
            run: testAutoRestoreEnabledResumesAfterCleanRebootWhenSafe
        ),
        TestCaseEntry(
            name: "testAutoRestoreDoesNotTriggerAfterUserQuitOrManualDisableOrSafetyStop",
            run: testAutoRestoreDoesNotTriggerAfterUserQuitOrManualDisableOrSafetyStop
        ),
        TestCaseEntry(
            name: "testCustomTimerValidationAcceptsValidAndRejectsInvalidInputs",
            run: testCustomTimerValidationAcceptsValidAndRejectsInvalidInputs
        ),
        TestCaseEntry(
            name: "testTimerExpiryRestoresSleepAndPersistedDeadlineSurvivesOrBlocksRebootReentry",
            run: testTimerExpiryRestoresSleepAndPersistedDeadlineSurvivesOrBlocksRebootReentry
        ),
        TestCaseEntry(
            name: "testTimerExpiryFailureTriggersBoundedRetryAndAlertWithoutInfiniteLoop",
            run: testTimerExpiryFailureTriggersBoundedRetryAndAlertWithoutInfiniteLoop
        ),
        TestCaseEntry(
            name: "testExitSafetyRestoresManagedStateAndPreservesThirdPartySetting",
            run: testExitSafetyRestoresManagedStateAndPreservesThirdPartySetting
        ),
        TestCaseEntry(
            name: "testCrashLeftoverDetectedAndRecoveredOnNextLaunch",
            run: testCrashLeftoverDetectedAndRecoveredOnNextLaunch
        ),
        TestCaseEntry(
            name: "testThermalCriticalStopsImmediatelyAndSeriousDebouncesWithoutAutoRestart",
            run: testThermalCriticalStopsImmediatelyAndSeriousDebouncesWithoutAutoRestart
        ),
        TestCaseEntry(
            name: "testPowerTransitionsAndBatteryFloorBoundaryAndLPM",
            run: testPowerTransitionsAndBatteryFloorBoundaryAndLPM
        ),
        TestCaseEntry(
            name: "testLowPowerModeAutoStopsWhenNotForcedAndUnknownBatteryCutsOffFailSafe",
            run: testLowPowerModeAutoStopsWhenNotForcedAndUnknownBatteryCutsOffFailSafe
        ),
        TestCaseEntry(
            name: "testDesktopNoBatteryAndACLowPowerModeStayHealthyWithoutFalseAlarms",
            run: testDesktopNoBatteryAndACLowPowerModeStayHealthyWithoutFalseAlarms
        ),
        TestCaseEntry(
            name: "testStateMismatchExternalOffAndGrantRevokedHandling",
            run: testStateMismatchExternalOffAndGrantRevokedHandling
        ),
        TestCaseEntry(
            name: "testMonitorsDefaultOffAndDeduplicateThrottleWithoutSecrets",
            run: testMonitorsDefaultOffAndDeduplicateThrottleWithoutSecrets
        ),
        TestCaseEntry(
            name: "testBilingualLocalizationAndExplicitSleeplessMigration",
            run: testBilingualLocalizationAndExplicitSleeplessMigration
        ),
        TestCaseEntry(
            name: "testThermalCriticalAndSeriousWriteFailureAndGrantRevokedShowHonestFailureWithoutClaimingStopped",
            run: testThermalCriticalAndSeriousWriteFailureAndGrantRevokedShowHonestFailureWithoutClaimingStopped
        ),
        TestCaseEntry(
            name: "testWriteOkButReadbackStillOnOrUnknownNeverClaimsRestoredAndRecoversOnReadback",
            run: testWriteOkButReadbackStillOnOrUnknownNeverClaimsRestoredAndRecoversOnReadback
        ),
        TestCaseEntry(
            name: "testOtherSafetyDisableFailuresBatteryFloorAndUnplugNeverClaimRestored",
            run: testOtherSafetyDisableFailuresBatteryFloorAndUnplugNeverClaimRestored
        ),
        TestCaseEntry(
            name: "testContinuousThermalFailureEnforcesFiniteRetriesNoOverwriteNoSpamAndAllowsManualRecovery",
            run: testContinuousThermalFailureEnforcesFiniteRetriesNoOverwriteNoSpamAndAllowsManualRecovery
        ),
        TestCaseEntry(
            name: "testUnknownReadbackWhileAppManagedStillTriggersSafetyGuards",
            run: testUnknownReadbackWhileAppManagedStillTriggersSafetyGuards
        ),
        TestCaseEntry(
            name: "testExternalOnOwnershipConflictRefusesClaimAndNeverModifiesOtherToolsSwitch",
            run: testExternalOnOwnershipConflictRefusesClaimAndNeverModifiesOtherToolsSwitch
        ),
    ]

    private static func makeHarness(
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

    static func testParseSleepDisabledDistinguishesOnOffAbsentParseAndCommandErrors(_ ctx: TestAssertionContext) {
        let onOut = """
        System-wide power settings:
        Currently in use:
         SleepDisabled\t\t1
         displaysleep         10
        """
        ctx.assertEqual(KeepWorkingParsers.parseSleepDisabled(exitCode: 0, stdout: onOut), .enabled)

        let offOut = """
        System-wide power settings:
         SleepDisabled        0
         sleep                1
        """
        ctx.assertEqual(KeepWorkingParsers.parseSleepDisabled(exitCode: 0, stdout: offOut), .disabled)

        let absentOut = """
        System-wide power settings:
        Currently in use:
         displaysleep         10
         sleep                1
        """
        ctx.assertEqual(KeepWorkingParsers.parseSleepDisabled(exitCode: 0, stdout: absentOut), .absent)

        // Parse errors & command failures MUST NOT report OFF!
        if case .parseError = KeepWorkingParsers.parseSleepDisabled(exitCode: 0, stdout: "") {
            ctx.pass()
        } else {
            ctx.fail("Empty stdout must be .parseError")
        }

        if case .parseError = KeepWorkingParsers.parseSleepDisabled(exitCode: 0, stdout: "SleepDisabled banana") {
            ctx.pass()
        } else {
            ctx.fail("Invalid SleepDisabled value must be .parseError")
        }

        if case .parseError = KeepWorkingParsers.parseSleepDisabled(exitCode: 0, stdout: "totally garbled text") {
            ctx.pass()
        } else {
            ctx.fail("Unrecognized output must be .parseError")
        }

        ctx.assertEqual(
            KeepWorkingParsers.parseSleepDisabled(exitCode: 1, stdout: "", stderr: "permission denied"),
            .commandFailed(exitCode: 1, stderr: "permission denied")
        )
    }

    static func testParseBatteryNeverFabricates100PercentAndHandlesDesktopNoBattery(_ ctx: TestAssertionContext) {
        let discharging = """
        Now drawing from 'Battery Power'
         -InternalBattery-0 (id=12345)\t42%; discharging; 3:12 remaining present: true
        """
        let snap1 = KeepWorkingParsers.parseBatteryStatus(exitCode: 0, stdout: discharging)
        ctx.assertEqual(snap1.powerSource, .batteryPower)
        ctx.assertEqual(snap1.percent, 42)
        ctx.assertTrue(snap1.isDischarging)

        let desktopNoBattery = "Now drawing from 'AC Power'\n"
        let snapDesktop = KeepWorkingParsers.parseBatteryStatus(exitCode: 0, stdout: desktopNoBattery)
        ctx.assertTrue(snapDesktop.isDesktopNoBattery)
        ctx.assertNil(snapDesktop.percent)

        // Missing % or invalid % must yield nil, NEVER 100%!
        let missingPercent = """
        Now drawing from 'Battery Power'
         -InternalBattery-0 (id=12345)\tunknown; discharging; (no estimate)
        """
        let snapUnknownPct = KeepWorkingParsers.parseBatteryStatus(exitCode: 0, stdout: missingPercent)
        ctx.assertEqual(snapUnknownPct.powerSource, .batteryPower)
        ctx.assertNil(snapUnknownPct.percent)
        ctx.assertTrue(snapUnknownPct.isPercentUnknownWhileOnBattery)

        let outOfRange = """
        Now drawing from 'Battery Power'
         -InternalBattery-0 (id=12345)\t155%; discharging
        """
        ctx.assertNil(KeepWorkingParsers.parseBatteryStatus(exitCode: 0, stdout: outOfRange).percent)

        let cmdFailed = KeepWorkingParsers.parseBatteryStatus(exitCode: 2, stdout: "", stderr: "pmset failed")
        ctx.assertEqual(cmdFailed.powerSource, .unknown)
        ctx.assertNil(cmdFailed.percent)
    }

    static func testSanitizeProcessNameStripsPathsFlagsAndCredentials(_ ctx: TestAssertionContext) {
        ctx.assertEqual(
            KeepWorkingParsers.sanitizeProcessName("/Applications/Claude.app/Contents/MacOS/Claude --token=secret123"),
            "Claude"
        )
        ctx.assertEqual(
            KeepWorkingParsers.sanitizeProcessName("/usr/local/bin/my-agent -k supersecret"),
            "my-agent"
        )
        ctx.assertEqual(KeepWorkingParsers.sanitizeProcessName("API_KEY=sk-12345"), "")
        ctx.assertEqual(KeepWorkingParsers.sanitizeProcessName("Cursor.app"), "Cursor")
    }

    // MARK: - 2. Persistent Auto-Restore at Login & Intent Safety (Req 1)

    static func testAutoRestoreDefaultOffDoesNotReEnableAfterReboot(_ ctx: TestAssertionContext) {
        let h = makeHarness()
        ctx.assertFalse(h.engine.settings.autoRestoreAtLogin)
        h.engine.handleLaunch()
        ctx.assertEqual(h.engine.userToggle(wantOn: true), .succeeded(isOn: true))
        ctx.assertEqual(h.engine.prepareForSystemShutdown(), .cleanRestored)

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
        ctx.assertEqual(relaunched.observedState, .off)
        ctx.assertEqual(h.power.enableCalls, 1) // Only the original manual enable
    }

    static func testAutoRestoreEnabledResumesAfterCleanRebootWhenSafe(_ ctx: TestAssertionContext) {
        let h = makeHarness(settings: KeepWorkingSettings(autoRestoreAtLogin: true))
        h.engine.handleLaunch()
        ctx.assertEqual(h.engine.userToggle(wantOn: true), .succeeded(isOn: true))
        ctx.assertEqual(h.engine.prepareForSystemShutdown(), .cleanRestored)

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
        ctx.assertEqual(relaunched.observedState, .on)
        ctx.assertEqual(h.power.enableCalls, 2)
        ctx.assertTrue(relaunched.sessionState.appManagedSleepDisabled)
    }

    static func testAutoRestoreDoesNotTriggerAfterUserQuitOrManualDisableOrSafetyStop(_ ctx: TestAssertionContext) {
        // Case A: User quit
        do {
            let h = makeHarness(settings: KeepWorkingSettings(autoRestoreAtLogin: true))
            h.engine.handleLaunch()
            ctx.assertEqual(h.engine.userToggle(wantOn: true), .succeeded(isOn: true))
            ctx.assertEqual(h.engine.prepareForUserQuit(), .cleanRestored)

            h.metrics.bootID = "boot-session-2"
            let next = KeepWorkingEngine(
                clock: h.clock, powerManager: h.power, metrics: h.metrics,
                store: h.store, notifications: h.notifs
            )
            next.handleLaunch()
            ctx.assertEqual(next.observedState, .off)
            ctx.assertEqual(h.power.enableCalls, 1)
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
            ctx.assertEqual(next.observedState, .off)
        }

        // Case C: Stopped due to thermal critical -> must NEVER auto-restore
        do {
            let h = makeHarness(settings: KeepWorkingSettings(autoRestoreAtLogin: true))
            h.engine.handleLaunch()
            _ = h.engine.userToggle(wantOn: true)
            h.metrics.thermal = .critical
            h.engine.poll()
            ctx.assertEqual(h.engine.observedState, .off)

            h.metrics.thermal = .nominal
            h.metrics.bootID = "boot-session-2"
            let next = KeepWorkingEngine(
                clock: h.clock, powerManager: h.power, metrics: h.metrics,
                store: h.store, notifications: h.notifs
            )
            next.handleLaunch()
            ctx.assertEqual(next.observedState, .off)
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
            ctx.assertEqual(next.observedState, .off)
            ctx.assertFalse(next.sessionState.lastExplicitEnableIntent)
            ctx.assertTrue(next.healthIssues.contains(.grantMissing))
        }
    }

    // MARK: - 3. Timer Presets, Validation, Expiry, Re-entry & Timezone (Req 7)

    static func testCustomTimerValidationAcceptsValidAndRejectsInvalidInputs(_ ctx: TestAssertionContext) {
        ctx.assertEqual(KeepWorkingParsers.parseCustomTimerMinutes("1"), .success(1))
        ctx.assertEqual(KeepWorkingParsers.parseCustomTimerMinutes("45"), .success(45))
        ctx.assertEqual(KeepWorkingParsers.parseCustomTimerMinutes("90m"), .success(90))
        ctx.assertEqual(KeepWorkingParsers.parseCustomTimerMinutes("1.5h"), .success(90))
        ctx.assertEqual(KeepWorkingParsers.parseCustomTimerMinutes("2h30m"), .success(150))
        ctx.assertEqual(KeepWorkingParsers.parseCustomTimerMinutes("1440"), .success(1440))
        ctx.assertEqual(KeepWorkingParsers.parseCustomTimerMinutes("24h"), .success(1440))

        ctx.assertEqual(KeepWorkingParsers.parseCustomTimerMinutes(""), .failure(.empty))
        ctx.assertEqual(KeepWorkingParsers.parseCustomTimerMinutes("   "), .failure(.empty))
        ctx.assertEqual(KeepWorkingParsers.parseCustomTimerMinutes("0"), .failure(.belowMinimum(min: 1)))
        ctx.assertEqual(KeepWorkingParsers.parseCustomTimerMinutes("-10"), .failure(.belowMinimum(min: 1)))
        ctx.assertEqual(KeepWorkingParsers.parseCustomTimerMinutes("1441"), .failure(.aboveMaximum(max: 1440)))
        ctx.assertEqual(KeepWorkingParsers.parseCustomTimerMinutes("25h"), .failure(.aboveMaximum(max: 1440)))
        ctx.assertEqual(KeepWorkingParsers.parseCustomTimerMinutes("999999999999999999999999"), .failure(.aboveMaximum(max: 1440)))
        ctx.assertEqual(KeepWorkingParsers.parseCustomTimerMinutes("abc"), .failure(.invalidFormat))
        ctx.assertEqual(KeepWorkingParsers.parseCustomTimerMinutes("1h75m"), .failure(.invalidFormat))
        ctx.assertEqual(KeepWorkingParsers.parseCustomTimerMinutes("+30"), .failure(.invalidFormat))
    }

    static func testTimerExpiryRestoresSleepAndPersistedDeadlineSurvivesOrBlocksRebootReentry(_ ctx: TestAssertionContext) {
        // Part A: Expiry during active session
        let h = makeHarness(settings: KeepWorkingSettings(autoRestoreAtLogin: true))
        h.engine.handleLaunch()
        ctx.assertEqual(h.engine.userToggle(wantOn: true), .succeeded(isOn: true))
        h.engine.selectTimerPreset(.minutes30)
        ctx.assertEqual(h.engine.remainingTimerSeconds(), 1800)

        h.clock.advance(seconds: 1799)
        h.engine.poll()
        ctx.assertEqual(h.engine.observedState, .on)
        ctx.assertEqual(h.engine.remainingTimerSeconds(), 1)

        h.clock.advance(seconds: 2)
        h.engine.poll()
        ctx.assertEqual(h.engine.observedState, .off)
        ctx.assertEqual(h.engine.sessionState.lastIntentSource, .timerExpired)

        // Part B: Reboot while deadline is STILL in future -> resumes exact remaining time (UTC-based, TZ-invariant)
        let h2 = makeHarness(settings: KeepWorkingSettings(autoRestoreAtLogin: true))
        h2.engine.handleLaunch()
        ctx.assertEqual(h2.engine.userToggle(wantOn: true), .succeeded(isOn: true))
        h2.engine.selectTimerPreset(.hours2) // 7200s
        let expectedDeadline = h2.clock.now.addingTimeInterval(7200)
        ctx.assertEqual(h2.engine.prepareForSystemShutdown(), .cleanRestored)

        h2.clock.advance(seconds: 3000) // 4200s remaining
        h2.metrics.bootID = "boot-session-2"
        let resumed = KeepWorkingEngine(
            clock: h2.clock, powerManager: h2.power, metrics: h2.metrics,
            store: h2.store, notifications: h2.notifs
        )
        resumed.handleLaunch()
        ctx.assertEqual(resumed.observedState, .on)
        ctx.assertEqual(resumed.timerDeadline, expectedDeadline)
        ctx.assertEqual(resumed.remainingTimerSeconds(), 4200)

        // Part C: Reboot AFTER deadline passed -> MUST NOT re-enable!
        ctx.assertEqual(resumed.prepareForSystemShutdown(), .cleanRestored)
        h2.clock.advance(seconds: 5000)
        h2.metrics.bootID = "boot-session-3"
        let expiredLaunch = KeepWorkingEngine(
            clock: h2.clock, powerManager: h2.power, metrics: h2.metrics,
            store: h2.store, notifications: h2.notifs
        )
        expiredLaunch.handleLaunch()
        ctx.assertEqual(expiredLaunch.observedState, .off)
        ctx.assertEqual(expiredLaunch.sessionState.lastIntentSource, .timerExpired)
    }

    static func testTimerExpiryFailureTriggersBoundedRetryAndAlertWithoutInfiniteLoop(_ ctx: TestAssertionContext) {
        let h = makeHarness(settings: KeepWorkingSettings(maxRetryAttempts: 3, retryBaseBackoffSeconds: 5))
        h.engine.handleLaunch()
        ctx.assertEqual(h.engine.userToggle(wantOn: true), .succeeded(isOn: true))
        h.engine.selectTimerPreset(.minutes30)

        // Force disable to fail
        h.power.nextDisableResult = .failed(exitCode: 1, message: "io error")
        h.clock.advance(seconds: 1801)
        h.engine.poll()

        // Must NOT pretend success
        ctx.assertEqual(h.engine.observedState, .on)
        ctx.assertTrue(h.engine.isDisableRetryActive)
        ctx.assertEqual(h.power.disableCalls, 1)

        // Before backoff expires (t+2s): throttled, no retry call yet
        h.clock.advance(seconds: 2)
        h.engine.poll()
        ctx.assertEqual(h.power.disableCalls, 1)

        // Retry 1 at t+5s
        h.clock.advance(seconds: 4)
        h.engine.poll()
        ctx.assertEqual(h.power.disableCalls, 2)
        ctx.assertEqual(h.engine.disableRetryCount, 1)

        // Retry 2 at +10s
        h.clock.advance(seconds: 11)
        h.engine.poll()
        ctx.assertEqual(h.power.disableCalls, 3)
        ctx.assertEqual(h.engine.disableRetryCount, 2)

        // Retry 3 at +20s -> budget exhausted, MUST halt!
        h.clock.advance(seconds: 21)
        h.engine.poll()
        ctx.assertEqual(h.power.disableCalls, 4)
        ctx.assertEqual(h.engine.disableRetryCount, 3)
        ctx.assertFalse(h.engine.isDisableRetryActive)

        // Further polls must NOT retry endlessly
        h.clock.advance(seconds: 600)
        h.engine.poll()
        ctx.assertEqual(h.power.disableCalls, 4)
    }

    // MARK: - 4. Exit Safety & Crash Leftover Recovery (Req 3)

    static func testExitSafetyRestoresManagedStateAndPreservesThirdPartySetting(_ ctx: TestAssertionContext) {
        // Case A: Managed state restored cleanly on user quit
        let h = makeHarness()
        h.engine.handleLaunch()
        ctx.assertEqual(h.engine.userToggle(wantOn: true), .succeeded(isOn: true))
        ctx.assertEqual(h.engine.prepareForUserQuit(), .cleanRestored)
        ctx.assertEqual(h.power.readResult, .disabled)
        ctx.assertFalse(h.store.session.appManagedSleepDisabled)

        // Case B: Pre-existing third-party SleepDisabled = 1 is NOT clobbered on quit
        let hExt = makeHarness()
        hExt.power.readResult = .enabled
        hExt.engine.handleLaunch()
        ctx.assertEqual(hExt.engine.observedState, .on)
        ctx.assertTrue(hExt.engine.healthIssues.contains(.externalStatePreexisting))
        ctx.assertEqual(hExt.engine.prepareForUserQuit(), .cleanNoChangeNeeded)
        ctx.assertEqual(hExt.power.disableCalls, 0)
        ctx.assertEqual(hExt.power.readResult, .enabled)

        // Case C: Failed exit restore MUST NOT pretend success
        let hFail = makeHarness()
        hFail.engine.handleLaunch()
        ctx.assertEqual(hFail.engine.userToggle(wantOn: true), .succeeded(isOn: true))
        hFail.power.nextDisableResult = .grantMissing
        let exitOutcome = hFail.engine.prepareForUserQuit()
        if case .failedToRestore(_, let observed, let manualCmd) = exitOutcome {
            ctx.assertEqual(observed, .enabled)
            ctx.assertEqual(manualCmd, KeepWorkingConstants.manualRestoreCommand)
        } else {
            ctx.fail("Expected .failedToRestore, got \(exitOutcome)")
        }
        ctx.assertTrue(hFail.store.session.appManagedSleepDisabled)
    }

    static func testCrashLeftoverDetectedAndRecoveredOnNextLaunch(_ ctx: TestAssertionContext) {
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

        ctx.assertEqual(h.power.disableCalls, 1)
        ctx.assertEqual(h.engine.observedState, .off)
        ctx.assertFalse(h.engine.sessionState.appManagedSleepDisabled)
        ctx.assertFalse(h.engine.sessionState.lastExplicitEnableIntent)
        ctx.assertTrue(h.engine.healthIssues.contains(.leftoverRecovered))
        ctx.assertEqual(h.power.enableCalls, 0) // Must NOT auto-re-enable after crash!
    }

    // MARK: - 5. Thermal Protection (Req 4)

    static func testThermalCriticalStopsImmediatelyAndSeriousDebouncesWithoutAutoRestart(_ ctx: TestAssertionContext) {
        // Part A: Serious debounce — brief spike cools down without stopping
        let h = makeHarness(settings: KeepWorkingSettings(seriousThermalDebounceSeconds: 30))
        h.engine.handleLaunch()
        ctx.assertEqual(h.engine.userToggle(wantOn: true), .succeeded(isOn: true))

        h.metrics.thermal = .serious
        h.engine.poll()
        ctx.assertEqual(h.engine.observedState, .on)
        ctx.assertTrue(h.engine.healthIssues.contains(.thermalSeriousPending))

        h.clock.advance(seconds: 15)
        h.engine.poll()
        ctx.assertEqual(h.engine.observedState, .on) // Still under 30s debounce

        // Cools back down at t=20s
        h.clock.advance(seconds: 5)
        h.metrics.thermal = .fair
        h.engine.poll()
        ctx.assertEqual(h.engine.observedState, .on)
        ctx.assertFalse(h.engine.healthIssues.contains(.thermalSeriousPending))

        // Sustained serious >= 30s -> safely exits and NEVER auto-restarts!
        h.metrics.thermal = .serious
        h.engine.poll()
        h.clock.advance(seconds: 30)
        h.engine.poll()
        ctx.assertEqual(h.engine.observedState, .off)
        ctx.assertEqual(h.engine.sessionState.lastIntentSource, .safetyAutoOff(.thermalSerious))

        h.metrics.thermal = .nominal
        h.clock.advance(seconds: 60)
        h.engine.poll()
        ctx.assertEqual(h.engine.observedState, .off) // Never auto-restarts!

        // Part B: Critical stops immediately with ZERO debounce and blocks manual enable
        ctx.assertEqual(h.engine.userToggle(wantOn: true), .succeeded(isOn: true))
        h.engine.handleThermalStateChanged(.critical)
        ctx.assertEqual(h.engine.observedState, .off)
        ctx.assertEqual(h.engine.sessionState.lastIntentSource, .safetyAutoOff(.thermalCritical))

        h.metrics.thermal = .critical
        ctx.assertEqual(h.engine.userToggle(wantOn: true), .blockedBySafety(reason: .thermalCritical))
    }

    // MARK: - 6. Power Modes, Floor Boundaries, Unknown Battery & Low Power Mode (Req 5)

    static func testPowerTransitionsAndBatteryFloorBoundaryAndLPM(_ ctx: TestAssertionContext) {
        // Default floor is 20%
        let h = makeHarness()
        ctx.assertEqual(h.engine.settings.batteryFloorPercent, 20)
        h.engine.handleLaunch()
        ctx.assertEqual(h.engine.userToggle(wantOn: true), .succeeded(isOn: true))

        // Unplug with default .restoreSleep -> immediately turns off
        h.metrics.battery = BatterySnapshot(
            powerSource: .batteryPower,
            presence: .present(percent: 80, chargeState: .discharging)
        )
        h.engine.poll()
        ctx.assertEqual(h.engine.observedState, .off)
        ctx.assertEqual(h.engine.sessionState.lastIntentSource, .safetyAutoOff(.unpluggedRestoreSleep))

        // Unplug with .timed(minutes: 60) shortens a 2h manual timer and restores it on AC replug
        let hTimed = makeHarness(settings: KeepWorkingSettings(unplugPolicy: .timed(minutes: 60)))
        hTimed.engine.handleLaunch()
        ctx.assertEqual(hTimed.engine.userToggle(wantOn: true), .succeeded(isOn: true))
        hTimed.engine.selectTimerPreset(.hours2)
        let manualDeadline = hTimed.engine.timerDeadline
        ctx.assertNotNil(manualDeadline)

        hTimed.metrics.battery = BatterySnapshot(
            powerSource: .batteryPower,
            presence: .present(percent: 80, chargeState: .discharging)
        )
        hTimed.engine.poll()
        ctx.assertEqual(hTimed.engine.observedState, .on)
        ctx.assertEqual(hTimed.engine.timerSource, .unplugPolicy)
        ctx.assertEqual(hTimed.engine.remainingTimerSeconds(), 3600)

        // Replug to AC -> restores original 2h manual deadline!
        hTimed.clock.advance(seconds: 600)
        hTimed.metrics.battery = BatterySnapshot(
            powerSource: .acPower,
            presence: .present(percent: 78, chargeState: .charging)
        )
        hTimed.engine.poll()
        ctx.assertEqual(hTimed.engine.timerSource, .manual)
        ctx.assertEqual(hTimed.engine.timerDeadline, manualDeadline)

        // Hard floor boundary: 21% stays ON, 20% cuts off EVEN with userForcedOn = true!
        let hFloor = makeHarness(settings: KeepWorkingSettings(batteryFloorPercent: 20, unplugPolicy: .continueOnBattery))
        hFloor.metrics.battery = BatterySnapshot(
            powerSource: .batteryPower,
            presence: .present(percent: 25, chargeState: .discharging)
        )
        hFloor.metrics.lowPowerMode = true
        hFloor.engine.handleLaunch()
        // Explicit user enable honors over LPM while above hard floor
        ctx.assertEqual(hFloor.engine.userToggle(wantOn: true), .succeeded(isOn: true))
        ctx.assertTrue(hFloor.engine.userForcedOn)

        hFloor.metrics.battery = BatterySnapshot(
            powerSource: .batteryPower,
            presence: .present(percent: 21, chargeState: .discharging)
        )
        hFloor.engine.poll()
        ctx.assertEqual(hFloor.engine.observedState, .on) // 21% > 20% floor, LPM overridden by userForcedOn

        hFloor.metrics.battery = BatterySnapshot(
            powerSource: .batteryPower,
            presence: .present(percent: 20, chargeState: .discharging)
        )
        hFloor.engine.poll()
        ctx.assertEqual(hFloor.engine.observedState, .off) // Hard floor ALWAYS wins!
        ctx.assertEqual(hFloor.engine.sessionState.lastIntentSource, .safetyAutoOff(.batteryFloor))
    }

    static func testLowPowerModeAutoStopsWhenNotForcedAndUnknownBatteryCutsOffFailSafe(_ ctx: TestAssertionContext) {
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
        ctx.assertEqual(h.engine.observedState, .on)
        ctx.assertFalse(h.engine.userForcedOn)

        h.metrics.lowPowerMode = true
        h.engine.poll()
        ctx.assertEqual(h.engine.observedState, .off)
        ctx.assertEqual(h.engine.sessionState.lastIntentSource, .safetyAutoOff(.lowPowerMode))

        // Unknown battery while active on battery: warns on read 1, fail-safe cutoff on read 2
        h.metrics.lowPowerMode = false
        ctx.assertEqual(h.engine.userToggle(wantOn: true), .succeeded(isOn: true))

        h.metrics.battery = BatterySnapshot(
            powerSource: .batteryPower,
            presence: .present(percent: nil, chargeState: .discharging)
        )
        h.engine.poll()
        ctx.assertEqual(h.engine.observedState, .on)
        ctx.assertTrue(h.engine.healthIssues.contains(.batteryUnknown))

        h.engine.poll()
        ctx.assertEqual(h.engine.observedState, .off)
        ctx.assertEqual(h.engine.sessionState.lastIntentSource, .safetyAutoOff(.unknownBattery))
    }

    static func testDesktopNoBatteryAndACLowPowerModeStayHealthyWithoutFalseAlarms(_ ctx: TestAssertionContext) {
        let h = makeHarness(settings: KeepWorkingSettings(unplugPolicy: .restoreSleep))
        h.metrics.battery = BatterySnapshot(powerSource: .acPower, presence: .noBattery)
        h.metrics.lowPowerMode = true
        h.engine.handleLaunch()

        ctx.assertEqual(h.engine.userToggle(wantOn: true), .succeeded(isOn: true))
        h.engine.poll()
        h.engine.poll()

        ctx.assertEqual(h.engine.observedState, .on)
        ctx.assertFalse(h.engine.healthIssues.contains(.batteryUnknown))
        ctx.assertEqual(h.engine.snapshot.glyph, .on)
    }

    // MARK: - 7. State Mismatch, External Off, Grant Revoked & Unknown Read (Req 2)

    static func testStateMismatchExternalOffAndGrantRevokedHandling(_ ctx: TestAssertionContext) {
        let h = makeHarness()
        h.engine.handleLaunch()

        // pmset -g read failure -> observedState is .unknown, enable blocked
        h.power.readResult = .parseError("corrupt")
        h.engine.poll()
        ctx.assertTrue(h.engine.observedState.isUnknown)
        ctx.assertEqual(h.engine.snapshot.glyph, .warning)
        if case .failed = h.engine.userToggle(wantOn: true) {
            ctx.pass()
        } else {
            ctx.fail("Enable must fail when pmset state is unknown")
        }

        // Write exits 0, but read-back still says .disabled -> state mismatch!
        h.power.readResult = .disabled
        h.power.autoReflectWrites = false
        if case .failed = h.engine.userToggle(wantOn: true) {
            ctx.pass()
        } else {
            ctx.fail("Expected state mismatch failure")
        }
        ctx.assertTrue(h.engine.healthIssues.contains(where: {
            if case .stateMismatch(expectedOn: true, observed: .disabled) = $0 { return true }
            return false
        }))

        // Enable normally, then external tool disables SleepDisabled -> syncs OFF, never re-enables!
        h.power.autoReflectWrites = true
        ctx.assertEqual(h.engine.userToggle(wantOn: true), .succeeded(isOn: true))
        let enableCountBefore = h.power.enableCalls
        h.power.readResult = .disabled
        h.engine.poll()
        ctx.assertEqual(h.engine.observedState, .off)
        ctx.assertFalse(h.engine.sessionState.appManagedSleepDisabled)
        ctx.assertEqual(h.power.enableCalls, enableCountBefore) // Zero auto-re-enable attempts!

        // Grant revoked mid-session on safety disable -> halts retries immediately
        ctx.assertEqual(h.engine.userToggle(wantOn: true), .succeeded(isOn: true))
        h.power.nextDisableResult = .grantMissing
        h.engine.handleThermalStateChanged(.critical)
        ctx.assertFalse(h.engine.isDisableRetryActive)
        ctx.assertTrue(h.engine.healthIssues.contains(.grantRevoked))
    }

    // MARK: - 8. Opt-In Network & AI App Monitoring with Deduplication & Throttling (Req 6)

    static func testMonitorsDefaultOffAndDeduplicateThrottleWithoutSecrets(_ ctx: TestAssertionContext) {
        let h = makeHarness(settings: KeepWorkingSettings(anomalyNotificationCooldownSeconds: 300))
        h.engine.handleLaunch()
        // Default OFF: never probes monitor provider
        ctx.assertEqual(h.monitor.networkProbeCount, 0)
        ctx.assertEqual(h.monitor.processProbeCount, 0)

        // Enable network monitoring
        h.monitor.network = NetworkStatusSnapshot(state: .satisfied, interfaceKind: .wifi)
        h.engine.setNetworkMonitoring(true)
        ctx.assertEqual(h.notifs.entries.count, 0)

        // Drop offline -> 1 alert
        h.monitor.network = NetworkStatusSnapshot(state: .unsatisfied, interfaceKind: .none)
        h.engine.poll()
        ctx.assertEqual(h.notifs.entries.count, 1)

        // Still offline -> deduplicated (no spam)
        h.clock.advance(seconds: 60)
        h.engine.poll()
        ctx.assertEqual(h.notifs.entries.count, 1)

        // Flapping online -> offline within cooldown -> offline alert throttled
        h.monitor.network = NetworkStatusSnapshot(state: .satisfied, interfaceKind: .wifi)
        h.engine.poll() // recovery notice
        let countAfterRecovery = h.notifs.entries.count
        h.clock.advance(seconds: 30)
        h.monitor.network = NetworkStatusSnapshot(state: .unsatisfied, interfaceKind: .none)
        h.engine.poll()
        ctx.assertEqual(h.notifs.entries.count, countAfterRecovery) // Throttled!

        // Enable app monitoring with a custom app whose raw input had sensitive CLI args
        h.notifs.clear()
        let added = h.engine.addCustomWatchedApp(rawName: "/usr/local/bin/ai-runner --api-key=sk-topsecret")
        ctx.assertEqual(added?.displayName, "ai-runner")
        h.monitor.processes = [RunningProcessEntry(name: "ai-runner", bundleIdentifier: nil)]
        h.engine.setAppMonitoring(true)
        ctx.assertEqual(h.engine.watchedAppStatuses.first?.isRunning, true)
        ctx.assertEqual(h.notifs.entries.count, 0)

        // Watched app stops -> 1 sanitized alert, never contains secret
        h.monitor.processes = []
        h.engine.poll()
        ctx.assertEqual(h.notifs.entries.count, 1)
        ctx.assertTrue(h.notifs.entries[0].body.contains("ai-runner"))
        ctx.assertFalse(h.notifs.entries[0].body.contains("sk-topsecret"))
        ctx.assertFalse(h.notifs.entries[0].body.contains("--api-key"))

        // Stays stopped -> no duplicate alert
        h.clock.advance(seconds: 60)
        h.engine.poll()
        ctx.assertEqual(h.notifs.entries.count, 1)
    }

    // MARK: - 9. Bilingual EN/ZH Localization & Explicit Opt-In Sleepless Migration (Req 8)

    static func testBilingualLocalizationAndExplicitSleeplessMigration(_ ctx: TestAssertionContext) {
        ctx.assertEqual(L10n.resolveLanguage(.system, systemPreferredLanguages: ["zh-Hans-CN"]), .zhHans)
        ctx.assertEqual(L10n.resolveLanguage(.system, systemPreferredLanguages: ["en-US"]), .en)
        ctx.assertNotEqual(L10n.keepAwakeToggleLabel(.zhHans), L10n.keepAwakeToggleLabel(.en))
        ctx.assertNotEqual(L10n.quitButton(.zhHans), L10n.quitButton(.en))
        ctx.assertNotEqual(
            L10n.notifyThermalStopped(level: .critical, lang: .zhHans),
            L10n.notifyThermalStopped(level: .critical, lang: .en)
        )

        // Migration must NEVER run silently on launch or without explicit user confirmation
        let h = makeHarness(legacy: LegacySleeplessSettings(batteryFloorPercent: 5))
        h.engine.handleLaunch()
        ctx.assertEqual(h.legacyReader.readCount, 0)
        ctx.assertEqual(h.engine.settings.batteryFloorPercent, 20)

        let unconfirmed = h.engine.migrateFromSleepless(userConfirmed: false)
        ctx.assertFalse(unconfirmed.migrated)
        ctx.assertEqual(h.legacyReader.readCount, 0)

        // Confirmed migration preserves user's 5% floor AND emits low-floor safety warning!
        h.engine.setLanguage(.zhHans)
        ctx.assertEqual(h.store.settings.language, .zhHans)
        let migrated = h.engine.migrateFromSleepless(userConfirmed: true)
        ctx.assertTrue(migrated.migrated)
        ctx.assertEqual(migrated.appliedFloorPercent, 5)
        ctx.assertTrue(migrated.safetyWarning)
        ctx.assertEqual(h.engine.settings.batteryFloorPercent, 5)
        ctx.assertTrue(h.engine.healthIssues.contains(.lowFloorWarning(percent: 5)))
        ctx.assertTrue(migrated.message.contains("安全提示"))
    }

    // MARK: - 10. Security Review Regressions: Honest Failure Copy, Bounded Retries, Unknown Readback & External Ownership

    static func testThermalCriticalAndSeriousWriteFailureAndGrantRevokedShowHonestFailureWithoutClaimingStopped(_ ctx: TestAssertionContext) {
        // Case A: Critical thermal with fake write failure (EN) — MUST NOT claim stopped!
        do {
            let h = makeHarness(settings: KeepWorkingSettings(language: .en))
            h.engine.handleLaunch()
            ctx.assertEqual(h.engine.userToggle(wantOn: true), .succeeded(isOn: true))

            h.power.nextDisableResult = .failed(exitCode: 1, message: "pmset io error")
            h.metrics.thermal = .critical
            h.engine.poll()

            ctx.assertEqual(h.engine.observedState, .on)
            ctx.assertTrue(h.engine.sessionState.appManagedSleepDisabled)
            ctx.assertFalse(h.engine.healthIssues.contains(.thermalStopped(.critical)))
            ctx.assertTrue(h.engine.healthIssues.contains(where: {
                if case .safetyRestoreFailed(reason: .thermalCritical, _) = $0 { return true }
                return false
            }))
            let msg = h.engine.lastStatusMessage ?? ""
            ctx.assertTrue(msg.contains("NOT been restored"))
            ctx.assertTrue(msg.contains("Open the lid"))
            ctx.assertTrue(msg.contains(KeepWorkingConstants.manualRestoreCommand))
            ctx.assertFalse(msg.contains("restored and verified"))
            ctx.assertEqual(h.notifs.entries.count, 1)
            ctx.assertTrue(h.notifs.entries[0].body.contains("NOT been restored"))
        }

        // Case B: Sustained serious thermal with fake write failure (ZH) — MUST NOT claim safely exited!
        do {
            let h = makeHarness(settings: KeepWorkingSettings(language: .zhHans, seriousThermalDebounceSeconds: 30))
            h.engine.handleLaunch()
            ctx.assertEqual(h.engine.userToggle(wantOn: true), .succeeded(isOn: true))

            h.power.nextDisableResult = .failed(exitCode: 2, message: "write failed")
            h.metrics.thermal = .serious
            h.engine.poll()
            h.clock.advance(seconds: 30)
            h.engine.poll()

            ctx.assertEqual(h.engine.observedState, .on)
            ctx.assertTrue(h.engine.sessionState.appManagedSleepDisabled)
            ctx.assertFalse(h.engine.healthIssues.contains(.thermalStopped(.serious)))
            ctx.assertTrue(h.engine.healthIssues.contains(where: {
                if case .safetyRestoreFailed(reason: .thermalSerious, _) = $0 { return true }
                return false
            }))
            let msg = h.engine.lastStatusMessage ?? ""
            ctx.assertTrue(msg.contains("尚未恢复正常休眠"))
            ctx.assertTrue(msg.contains("打开盖子"))
            ctx.assertTrue(msg.contains("停止高负载"))
            ctx.assertTrue(msg.contains(KeepWorkingConstants.manualRestoreCommand))
            ctx.assertFalse(msg.contains("已安全退出"))
        }

        // Case C: Critical thermal with grant revoked — distinct grant-revoked message & immediate retry halt
        do {
            let h = makeHarness(settings: KeepWorkingSettings(language: .zhHans))
            h.engine.handleLaunch()
            ctx.assertEqual(h.engine.userToggle(wantOn: true), .succeeded(isOn: true))

            h.power.nextDisableResult = .grantMissing
            h.metrics.thermal = .critical
            h.engine.poll()

            ctx.assertEqual(h.engine.observedState, .on)
            ctx.assertFalse(h.engine.isDisableRetryActive)
            ctx.assertTrue(h.engine.isAutoDisableHalted)
            ctx.assertTrue(h.engine.healthIssues.contains(.grantRevoked))
            ctx.assertFalse(h.engine.healthIssues.contains(.thermalStopped(.critical)))
            let msg = h.engine.lastStatusMessage ?? ""
            ctx.assertTrue(msg.contains("免密授权已失效"))
            ctx.assertTrue(msg.contains("尚未恢复正常休眠"))
            ctx.assertTrue(msg.contains("打开盖子"))

            // Subsequent polls & thermal callbacks must NOT fire further automatic writes or duplicate notifications
            h.clock.advance(seconds: 60)
            h.engine.poll()
            h.engine.handleThermalStateChanged(.critical)
            ctx.assertEqual(h.power.disableCalls, 1)
            ctx.assertEqual(h.notifs.entries.count, 1)
        }
    }

    static func testWriteOkButReadbackStillOnOrUnknownNeverClaimsRestoredAndRecoversOnReadback(_ ctx: TestAssertionContext) {
        // Case A: Write OK but readback stays .enabled -> fails honestly, then recovers on bounded retry #1
        do {
            let h = makeHarness(settings: KeepWorkingSettings(language: .en, maxRetryAttempts: 3, retryBaseBackoffSeconds: 5))
            h.engine.handleLaunch()
            ctx.assertEqual(h.engine.userToggle(wantOn: true), .succeeded(isOn: true))

            h.power.autoReflectWrites = false
            h.power.nextDisableResult = .ok
            h.metrics.thermal = .critical
            h.engine.poll()

            ctx.assertEqual(h.engine.observedState, .on)
            ctx.assertTrue(h.engine.sessionState.appManagedSleepDisabled)
            ctx.assertFalse(h.engine.healthIssues.contains(.thermalStopped(.critical)))
            ctx.assertTrue(h.engine.healthIssues.contains(.stateMismatch(expectedOn: false, observed: .enabled)))
            ctx.assertTrue((h.engine.lastStatusMessage ?? "").contains("NOT been restored"))
            ctx.assertTrue(h.engine.isDisableRetryActive)

            // Retry #1 now reflects OFF cleanly -> recovery message + failure issues cleared!
            h.power.autoReflectWrites = true
            h.clock.advance(seconds: 5)
            h.engine.poll()

            ctx.assertEqual(h.engine.observedState, .off)
            ctx.assertFalse(h.engine.sessionState.appManagedSleepDisabled)
            ctx.assertFalse(h.engine.isDisableRetryActive)
            ctx.assertTrue(h.engine.healthIssues.contains(.thermalStopped(.critical)))
            ctx.assertFalse(h.engine.healthIssues.contains(where: {
                if case .safetyRestoreFailed = $0 { return true }
                return false
            }))
            ctx.assertTrue((h.engine.lastStatusMessage ?? "").contains("Recovery confirmed"))
        }

        // Case B: Write OK but readback is .parseError (unknown) -> NEVER claims restored!
        do {
            let h = makeHarness(settings: KeepWorkingSettings(language: .zhHans))
            h.engine.handleLaunch()
            ctx.assertEqual(h.engine.userToggle(wantOn: true), .succeeded(isOn: true))

            h.power.autoReflectWrites = false
            h.power.nextDisableResult = .ok
            h.power.readResult = .parseError("garbled pmset")
            h.engine.handleThermalStateChanged(.critical)

            ctx.assertTrue(h.engine.observedState.isUnknown)
            ctx.assertTrue(h.engine.sessionState.appManagedSleepDisabled)
            ctx.assertFalse(h.engine.healthIssues.contains(.thermalStopped(.critical)))
            ctx.assertTrue(h.engine.healthIssues.contains(where: {
                if case .safetyRestoreFailed(reason: .thermalCritical, _) = $0 { return true }
                return false
            }))
            ctx.assertTrue((h.engine.lastStatusMessage ?? "").contains("尚未恢复正常休眠"))
        }
    }

    static func testOtherSafetyDisableFailuresBatteryFloorAndUnplugNeverClaimRestored(_ ctx: TestAssertionContext) {
        // Case A: Battery floor disable fails (write OK but readback still ON, ZH)
        do {
            let h = makeHarness(settings: KeepWorkingSettings(
                language: .zhHans,
                batteryFloorPercent: 20,
                unplugPolicy: .continueOnBattery
            ))
            h.metrics.battery = BatterySnapshot(
                powerSource: .batteryPower,
                presence: .present(percent: 30, chargeState: .discharging)
            )
            h.engine.handleLaunch()
            ctx.assertEqual(h.engine.userToggle(wantOn: true), .succeeded(isOn: true))

            h.power.autoReflectWrites = false
            h.power.nextDisableResult = .ok
            h.metrics.battery = BatterySnapshot(
                powerSource: .batteryPower,
                presence: .present(percent: 20, chargeState: .discharging)
            )
            h.engine.poll()

            ctx.assertEqual(h.engine.observedState, .on)
            ctx.assertTrue(h.engine.sessionState.appManagedSleepDisabled)
            ctx.assertTrue(h.engine.healthIssues.contains(where: {
                if case .safetyRestoreFailed(reason: .batteryFloor, _) = $0 { return true }
                return false
            }))
            let msg = h.engine.lastStatusMessage ?? ""
            ctx.assertTrue(msg.contains("尚未恢复正常休眠"))
            ctx.assertTrue(msg.contains("打开盖子"))
            ctx.assertFalse(msg.contains("已自动关闭保持唤醒"))
        }

        // Case B: Unplug .restoreSleep fails (write failed, EN)
        do {
            let h = makeHarness(settings: KeepWorkingSettings(language: .en, unplugPolicy: .restoreSleep))
            h.engine.handleLaunch()
            ctx.assertEqual(h.engine.userToggle(wantOn: true), .succeeded(isOn: true))

            h.power.nextDisableResult = .failed(exitCode: 1, message: "sudo error")
            h.metrics.battery = BatterySnapshot(
                powerSource: .batteryPower,
                presence: .present(percent: 80, chargeState: .discharging)
            )
            h.engine.poll()

            ctx.assertEqual(h.engine.observedState, .on)
            ctx.assertTrue(h.engine.sessionState.appManagedSleepDisabled)
            ctx.assertTrue(h.engine.healthIssues.contains(where: {
                if case .safetyRestoreFailed(reason: .unpluggedRestoreSleep, _) = $0 { return true }
                return false
            }))
            let msg = h.engine.lastStatusMessage ?? ""
            ctx.assertTrue(msg.contains("NOT been restored"))
            ctx.assertTrue(msg.contains(KeepWorkingConstants.manualRestoreCommand))
            ctx.assertFalse(msg.contains("Restored normal sleep per power mode"))
        }
    }

    static func testContinuousThermalFailureEnforcesFiniteRetriesNoOverwriteNoSpamAndAllowsManualRecovery(_ ctx: TestAssertionContext) {
        let h = makeHarness(settings: KeepWorkingSettings(
            language: .en,
            maxRetryAttempts: 3,
            retryBaseBackoffSeconds: 5,
            anomalyNotificationCooldownSeconds: 300
        ))
        h.engine.handleLaunch()
        ctx.assertEqual(h.engine.userToggle(wantOn: true), .succeeded(isOn: true))

        h.power.nextDisableResult = .failed(exitCode: 1, message: "persistent failure")
        h.metrics.thermal = .critical
        h.engine.poll()
        ctx.assertEqual(h.power.disableCalls, 1)
        ctx.assertEqual(h.notifs.entries.count, 1)

        // Repeated polls and thermal state changes inside backoff MUST NOT trigger extra writes or notification spam
        h.clock.advance(seconds: 2)
        h.engine.poll()
        h.engine.handleThermalStateChanged(.serious)
        h.engine.handleThermalStateChanged(.critical)
        ctx.assertEqual(h.power.disableCalls, 1)
        ctx.assertEqual(h.notifs.entries.count, 1)

        // Exhaust all 3 bounded retries (5s, 10s, 20s)
        h.clock.advance(seconds: 4)
        h.engine.poll()
        ctx.assertEqual(h.power.disableCalls, 2)
        ctx.assertEqual(h.engine.disableRetryCount, 1)

        h.clock.advance(seconds: 11)
        h.engine.poll()
        ctx.assertEqual(h.power.disableCalls, 3)
        ctx.assertEqual(h.engine.disableRetryCount, 2)

        h.clock.advance(seconds: 21)
        h.engine.poll()
        ctx.assertEqual(h.power.disableCalls, 4)
        ctx.assertEqual(h.engine.disableRetryCount, 3)
        ctx.assertFalse(h.engine.isDisableRetryActive)
        ctx.assertTrue(h.engine.isAutoDisableHalted)

        let haltedStatus = h.engine.lastStatusMessage ?? ""
        ctx.assertTrue(haltedStatus.contains("NOT been restored"))

        // Further polls & thermal events over a long window MUST NOT restart automatic writes, overwrite error, or spam
        h.clock.advance(seconds: 60)
        h.engine.poll()
        h.engine.handleThermalStateChanged(.critical)
        h.clock.advance(seconds: 600)
        h.engine.poll()
        ctx.assertEqual(h.power.disableCalls, 4)
        ctx.assertEqual(h.engine.lastStatusMessage, haltedStatus)
        ctx.assertEqual(h.notifs.entries.count, 1)
        ctx.assertTrue(h.engine.healthIssues.contains(where: {
            if case .safetyRestoreFailed(reason: .thermalCritical, _) = $0 { return true }
            return false
        }))

        // Case 1: Live readback later shows OFF (e.g., user ran manual pmset command) -> recovers cleanly!
        h.power.readResult = .disabled
        h.engine.poll()
        ctx.assertEqual(h.engine.observedState, .off)
        ctx.assertFalse(h.engine.isAutoDisableHalted)
        ctx.assertFalse(h.engine.sessionState.appManagedSleepDisabled)
        ctx.assertTrue(h.engine.healthIssues.contains(.thermalStopped(.critical)))
        ctx.assertTrue((h.engine.lastStatusMessage ?? "").contains("Recovery confirmed"))

        // Case 2: Explicit manual user OFF toggle can also recover cleanly after halt
        let h2 = makeHarness(settings: KeepWorkingSettings(language: .zhHans, maxRetryAttempts: 1, retryBaseBackoffSeconds: 5))
        h2.engine.handleLaunch()
        ctx.assertEqual(h2.engine.userToggle(wantOn: true), .succeeded(isOn: true))
        h2.power.nextDisableResult = .failed(exitCode: 1, message: "temp fail")
        h2.metrics.thermal = .critical
        h2.engine.poll()
        h2.clock.advance(seconds: 6)
        h2.engine.poll()
        ctx.assertTrue(h2.engine.isAutoDisableHalted)
        ctx.assertEqual(h2.power.disableCalls, 2)

        h2.power.nextDisableResult = .ok
        ctx.assertEqual(h2.engine.userToggle(wantOn: false), .succeeded(isOn: false))
        ctx.assertEqual(h2.engine.observedState, .off)
        ctx.assertFalse(h2.engine.isAutoDisableHalted)
        ctx.assertTrue((h2.engine.lastStatusMessage ?? "").contains("恢复确认"))
    }

    static func testUnknownReadbackWhileAppManagedStillTriggersSafetyGuards(_ ctx: TestAssertionContext) {
        let h = makeHarness(settings: KeepWorkingSettings(language: .en))
        h.engine.handleLaunch()
        ctx.assertEqual(h.engine.userToggle(wantOn: true), .succeeded(isOn: true))
        h.engine.selectTimerPreset(.minutes30)

        // pmset -g read fails while KeepWorking owns SleepDisabled = 1
        h.power.readResult = .commandFailed(exitCode: 1, stderr: "pmset read error")
        h.engine.poll()
        ctx.assertTrue(h.engine.observedState.isUnknown)
        ctx.assertTrue(h.engine.sessionState.appManagedSleepDisabled)
        ctx.assertNotNil(h.engine.remainingTimerSeconds())

        // Thermal critical arrives while readback is STILL unknown -> safety guard MUST NOT silently skip!
        h.power.autoReflectWrites = false
        h.power.nextDisableResult = .ok
        h.metrics.thermal = .critical
        h.engine.poll()

        ctx.assertEqual(h.power.disableCalls, 1)
        ctx.assertTrue(h.engine.observedState.isUnknown)
        ctx.assertTrue(h.engine.sessionState.appManagedSleepDisabled)
        ctx.assertTrue(h.engine.isDisableRetryActive)
        ctx.assertTrue((h.engine.lastStatusMessage ?? "").contains("NOT been restored"))

        // Readback subsequently confirms OFF -> completes verified recovery cleanly
        h.power.readResult = .disabled
        h.engine.poll()
        ctx.assertEqual(h.engine.observedState, .off)
        ctx.assertFalse(h.engine.sessionState.appManagedSleepDisabled)
        ctx.assertFalse(h.engine.isDisableRetryActive)
        ctx.assertTrue((h.engine.lastStatusMessage ?? "").contains("Recovery confirmed"))
    }

    static func testExternalOnOwnershipConflictRefusesClaimAndNeverModifiesOtherToolsSwitch(_ ctx: TestAssertionContext) {
        // Case A: Pre-existing external ON (e.g., Sleepless / AiShortVideo)
        do {
            let h = makeHarness(settings: KeepWorkingSettings(language: .zhHans, unplugPolicy: .restoreSleep))
            h.power.readResult = .enabled
            h.engine.handleLaunch()

            ctx.assertEqual(h.engine.observedState, .on)
            ctx.assertFalse(h.engine.snapshot.isAppManagingSleep)
            ctx.assertEqual(h.engine.snapshot.glyph, .warning)
            ctx.assertTrue(h.engine.healthIssues.contains(.externalStatePreexisting))

            // Must NOT mistake external ON as KeepWorking enable success
            ctx.assertEqual(h.engine.userToggle(wantOn: true), .blockedByExternalOwnership)
            ctx.assertEqual(h.power.enableCalls, 0)
            ctx.assertFalse(h.engine.sessionState.appManagedSleepDisabled)
            ctx.assertFalse(h.engine.sessionState.lastExplicitEnableIntent)

            // Must NOT silently turn off another tool's switch
            ctx.assertEqual(h.engine.userToggle(wantOn: false), .blockedByExternalOwnership)
            ctx.assertEqual(h.power.disableCalls, 0)

            // Safety guards (unplug, low battery, critical thermal) MUST NOT alter another tool's switch
            h.metrics.battery = BatterySnapshot(
                powerSource: .batteryPower,
                presence: .present(percent: 10, chargeState: .discharging)
            )
            h.metrics.thermal = .critical
            h.engine.poll()
            h.engine.handleThermalStateChanged(.critical)
            ctx.assertEqual(h.power.disableCalls, 0)
            ctx.assertEqual(h.power.readResult, .enabled)
            ctx.assertTrue((h.engine.lastStatusMessage ?? "").contains("其他程序"))
        }

        // Case B: Mid-session external ON while KeepWorking is OFF, then external tool turns OFF cleanly
        do {
            let h = makeHarness(settings: KeepWorkingSettings(language: .en))
            h.engine.handleLaunch()
            ctx.assertEqual(h.engine.observedState, .off)

            // Another tool flips SleepDisabled = 1 mid-session
            h.power.readResult = .enabled
            h.engine.poll()
            ctx.assertEqual(h.engine.observedState, .on)
            ctx.assertFalse(h.engine.snapshot.isAppManagingSleep)
            ctx.assertTrue(h.engine.healthIssues.contains(.externalStatePreexisting))
            ctx.assertEqual(h.engine.userToggle(wantOn: true), .blockedByExternalOwnership)
            ctx.assertEqual(h.power.enableCalls, 0)

            // Other tool releases SleepDisabled = 0 -> conflict clears and KeepWorking can take clean ownership
            h.power.readResult = .disabled
            h.engine.poll()
            ctx.assertFalse(h.engine.healthIssues.contains(.externalStatePreexisting))
            ctx.assertEqual(h.engine.userToggle(wantOn: true), .succeeded(isOn: true))
            ctx.assertEqual(h.power.enableCalls, 1)
            ctx.assertTrue(h.engine.snapshot.isAppManagingSleep)
        }
    }
}
