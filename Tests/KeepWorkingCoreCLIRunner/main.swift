// main.swift — Standalone Command Line Tools (CLT) test runner for KeepWorkingCore.
// Runs all 18 pure-Swift state-machine test cases with ZERO XCTest and ZERO Xcode
// dependency. Never invokes real pmset, sudo, osascript, network, or system settings.
//
// Compile & run directly on a CLT-only Mac (in an isolated temp dir):
//   TMP_DIR="$(mktemp -d)" && trap 'rm -rf "$TMP_DIR"' EXIT
//   swiftc -warnings-as-errors -O \
//     Sources/KeepWorkingCore/Models.swift \
//     Sources/KeepWorkingCore/Parsers.swift \
//     Sources/KeepWorkingCore/Localization.swift \
//     Sources/KeepWorkingCore/Protocols.swift \
//     Sources/KeepWorkingCore/KeepWorkingEngine.swift \
//     Tests/KeepWorkingCoreTests/KeepWorkingTestSuite.swift \
//     Tests/KeepWorkingCoreCLIRunner/main.swift \
//     -o "$TMP_DIR/KeepWorkingCoreTestsCLI" && "$TMP_DIR/KeepWorkingCoreTestsCLI"

import Foundation

private func runKeepWorkingCLITests() -> Int32 {
    let cases = KeepWorkingCoreTestSuite.allCases
    let total = cases.count
    var passedTests = 0
    var failedTests = 0
    var totalAssertions = 0
    var totalFailures = 0

    print("KeepWorkingCore CLT pure-Swift test runner (\(total) test cases)")
    print("================================================================")

    for (index, entry) in cases.enumerated() {
        let ctx = TestAssertionContext()
        ctx.beginTest(entry.name)
        entry.run(ctx)

        let number = String(format: "%02d/%02d", index + 1, total)
        if ctx.assertionCount == 0 {
            failedTests += 1
            totalFailures += 1
            print("[FAIL] \(number) \(entry.name) — executed 0 assertions")
        } else if ctx.failures.isEmpty {
            passedTests += 1
            totalAssertions += ctx.assertionCount
            print("[PASS] \(number) \(entry.name) (\(ctx.assertionCount) assertions)")
        } else {
            failedTests += 1
            totalAssertions += ctx.assertionCount
            totalFailures += ctx.failures.count
            print("[FAIL] \(number) \(entry.name) (\(ctx.failures.count) failure(s) in \(ctx.assertionCount) assertions)")
            for failure in ctx.failures {
                print("       \(failure.file):\(failure.line): \(failure.message)")
            }
        }
    }

    print("----------------------------------------------------------------")
    print("Summary: \(passedTests)/\(total) passed, \(failedTests) failed, \(totalAssertions) assertions, \(totalFailures) failure(s)")
    fflush(stdout)

    return (failedTests == 0 && totalFailures == 0 && total > 0) ? 0 : 1
}

exit(runKeepWorkingCLITests())
