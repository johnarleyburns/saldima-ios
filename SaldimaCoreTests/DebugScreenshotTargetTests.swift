// SPDX-License-Identifier: AGPL-3.0-only
import Testing

@testable import SaldimaCore

@Suite("Debug screenshot target launch-argument parsing")
struct DebugScreenshotTargetTests {
    @Test("parses a known value right after the flag")
    func parsesKnownValue() {
        #expect(DebugScreenshotTarget.parse(["-SaldimaInitialTab", "register"]) == .register)
    }

    @Test("ignores unrelated arguments around the flag")
    func ignoresSurroundingArguments() {
        #expect(
            DebugScreenshotTarget.parse(["/path/to/app", "-SaldimaInitialTab", "budgets", "-other", "1"]) == .budgets
        )
    }

    @Test("every case round-trips through its own raw value")
    func everyCaseRoundTrips() {
        for target in DebugScreenshotTarget.allCases {
            #expect(DebugScreenshotTarget.parse(["-SaldimaInitialTab", target.rawValue]) == target)
        }
    }

    @Test("nil for a missing flag")
    func nilWhenMissing() {
        #expect(DebugScreenshotTarget.parse(["/path/to/app"]) == nil)
    }

    @Test("nil for an unrecognized value")
    func nilForUnrecognizedValue() {
        #expect(DebugScreenshotTarget.parse(["-SaldimaInitialTab", "nonsense"]) == nil)
    }

    @Test("nil when the flag is the last argument with no value")
    func nilWhenFlagIsLast() {
        #expect(DebugScreenshotTarget.parse(["-SaldimaInitialTab"]) == nil)
    }

    @Test("nil for an empty argument list")
    func nilForEmptyArguments() {
        #expect(DebugScreenshotTarget.parse([]) == nil)
    }
}
