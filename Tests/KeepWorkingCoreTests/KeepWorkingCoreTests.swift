// KeepWorkingCoreTests.swift — XCTest adapter for full Xcode / `swift test` CI.
// Delegates all 24 test cases 1-for-1 to KeepWorkingCoreTestSuite (shared with the
// standalone CLT runner in Tests/KeepWorkingCoreCLIRunner/main.swift).
// Never invokes real pmset, sudo, osascript, network sockets, or system settings.

import XCTest

final class KeepWorkingCoreTests: XCTestCase {
    private func execute(
        _ body: (TestAssertionContext) -> Void,
        name: String = #function
    ) {
        let ctx = TestAssertionContext { message, file, line in
            XCTFail(message, file: file, line: line)
        }
        ctx.beginTest(name)
        body(ctx)
        XCTAssertGreaterThan(ctx.assertionCount, 0, "Test \(name) executed zero assertions")
    }

    func testAllCasesCountMatchesSuite() {
        XCTAssertEqual(KeepWorkingCoreTestSuite.allCases.count, 24)
    }

    func testParseSleepDisabledDistinguishesOnOffAbsentParseAndCommandErrors() {
        execute(KeepWorkingCoreTestSuite.testParseSleepDisabledDistinguishesOnOffAbsentParseAndCommandErrors)
    }

    func testParseBatteryNeverFabricates100PercentAndHandlesDesktopNoBattery() {
        execute(KeepWorkingCoreTestSuite.testParseBatteryNeverFabricates100PercentAndHandlesDesktopNoBattery)
    }

    func testSanitizeProcessNameStripsPathsFlagsAndCredentials() {
        execute(KeepWorkingCoreTestSuite.testSanitizeProcessNameStripsPathsFlagsAndCredentials)
    }

    func testAutoRestoreDefaultOffDoesNotReEnableAfterReboot() {
        execute(KeepWorkingCoreTestSuite.testAutoRestoreDefaultOffDoesNotReEnableAfterReboot)
    }

    func testAutoRestoreEnabledResumesAfterCleanRebootWhenSafe() {
        execute(KeepWorkingCoreTestSuite.testAutoRestoreEnabledResumesAfterCleanRebootWhenSafe)
    }

    func testAutoRestoreDoesNotTriggerAfterUserQuitOrManualDisableOrSafetyStop() {
        execute(KeepWorkingCoreTestSuite.testAutoRestoreDoesNotTriggerAfterUserQuitOrManualDisableOrSafetyStop)
    }

    func testCustomTimerValidationAcceptsValidAndRejectsInvalidInputs() {
        execute(KeepWorkingCoreTestSuite.testCustomTimerValidationAcceptsValidAndRejectsInvalidInputs)
    }

    func testTimerExpiryRestoresSleepAndPersistedDeadlineSurvivesOrBlocksRebootReentry() {
        execute(KeepWorkingCoreTestSuite.testTimerExpiryRestoresSleepAndPersistedDeadlineSurvivesOrBlocksRebootReentry)
    }

    func testTimerExpiryFailureTriggersBoundedRetryAndAlertWithoutInfiniteLoop() {
        execute(KeepWorkingCoreTestSuite.testTimerExpiryFailureTriggersBoundedRetryAndAlertWithoutInfiniteLoop)
    }

    func testExitSafetyRestoresManagedStateAndPreservesThirdPartySetting() {
        execute(KeepWorkingCoreTestSuite.testExitSafetyRestoresManagedStateAndPreservesThirdPartySetting)
    }

    func testCrashLeftoverDetectedAndRecoveredOnNextLaunch() {
        execute(KeepWorkingCoreTestSuite.testCrashLeftoverDetectedAndRecoveredOnNextLaunch)
    }

    func testThermalCriticalStopsImmediatelyAndSeriousDebouncesWithoutAutoRestart() {
        execute(KeepWorkingCoreTestSuite.testThermalCriticalStopsImmediatelyAndSeriousDebouncesWithoutAutoRestart)
    }

    func testPowerTransitionsAndBatteryFloorBoundaryAndLPM() {
        execute(KeepWorkingCoreTestSuite.testPowerTransitionsAndBatteryFloorBoundaryAndLPM)
    }

    func testLowPowerModeAutoStopsWhenNotForcedAndUnknownBatteryCutsOffFailSafe() {
        execute(KeepWorkingCoreTestSuite.testLowPowerModeAutoStopsWhenNotForcedAndUnknownBatteryCutsOffFailSafe)
    }

    func testDesktopNoBatteryAndACLowPowerModeStayHealthyWithoutFalseAlarms() {
        execute(KeepWorkingCoreTestSuite.testDesktopNoBatteryAndACLowPowerModeStayHealthyWithoutFalseAlarms)
    }

    func testStateMismatchExternalOffAndGrantRevokedHandling() {
        execute(KeepWorkingCoreTestSuite.testStateMismatchExternalOffAndGrantRevokedHandling)
    }

    func testMonitorsDefaultOffAndDeduplicateThrottleWithoutSecrets() {
        execute(KeepWorkingCoreTestSuite.testMonitorsDefaultOffAndDeduplicateThrottleWithoutSecrets)
    }

    func testBilingualLocalizationAndExplicitSleeplessMigration() {
        execute(KeepWorkingCoreTestSuite.testBilingualLocalizationAndExplicitSleeplessMigration)
    }

    func testThermalCriticalAndSeriousWriteFailureAndGrantRevokedShowHonestFailureWithoutClaimingStopped() {
        execute(KeepWorkingCoreTestSuite.testThermalCriticalAndSeriousWriteFailureAndGrantRevokedShowHonestFailureWithoutClaimingStopped)
    }

    func testWriteOkButReadbackStillOnOrUnknownNeverClaimsRestoredAndRecoversOnReadback() {
        execute(KeepWorkingCoreTestSuite.testWriteOkButReadbackStillOnOrUnknownNeverClaimsRestoredAndRecoversOnReadback)
    }

    func testOtherSafetyDisableFailuresBatteryFloorAndUnplugNeverClaimRestored() {
        execute(KeepWorkingCoreTestSuite.testOtherSafetyDisableFailuresBatteryFloorAndUnplugNeverClaimRestored)
    }

    func testContinuousThermalFailureEnforcesFiniteRetriesNoOverwriteNoSpamAndAllowsManualRecovery() {
        execute(KeepWorkingCoreTestSuite.testContinuousThermalFailureEnforcesFiniteRetriesNoOverwriteNoSpamAndAllowsManualRecovery)
    }

    func testUnknownReadbackWhileAppManagedStillTriggersSafetyGuards() {
        execute(KeepWorkingCoreTestSuite.testUnknownReadbackWhileAppManagedStillTriggersSafetyGuards)
    }

    func testExternalOnOwnershipConflictRefusesClaimAndNeverModifiesOtherToolsSwitch() {
        execute(KeepWorkingCoreTestSuite.testExternalOnOwnershipConflictRefusesClaimAndNeverModifiesOtherToolsSwitch)
    }
}
