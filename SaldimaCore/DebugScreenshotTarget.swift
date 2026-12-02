// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

/// DEBUG-only launch-argument parsing for
/// `.github/workflows/mockup-fidelity-audit.yml`'s screenshot capture:
/// `-SaldimaInitialTab <value>` tells a freshly launched app which of the
/// five redesigned screens (Accounts, Register, Reconcile, Reports,
/// Budgets) to navigate straight to, bypassing normal tap-through
/// navigation entirely -- no animation-timing races, no flaky element
/// queries, matching the pattern `parso-voxglass`'s own
/// `generate-app-store-screenshots.sh` already uses successfully.
///
/// Pure and tested here even though its only real caller
/// (`Saldima/Features/Accounts/AccountsView`) wraps every call to it in
/// `#if DEBUG`, so it never reaches a Release build either way; `SaldimaCore`
/// stays the one place this repo tests pure logic without a simulator.
public enum DebugScreenshotTarget: String, CaseIterable, Sendable {
    case accounts
    case register
    case reconcile
    case reports
    case budgets

    /// `-SaldimaInitialTab` followed by one of this enum's raw values --
    /// the same "-Key value" launch-argument convention used throughout
    /// this app's own tooling. `nil` for a missing flag, a flag with no
    /// following value, or a value that isn't one of this enum's cases.
    public static func parse(_ arguments: [String]) -> DebugScreenshotTarget? {
        guard let index = arguments.firstIndex(of: "-SaldimaInitialTab"),
            arguments.indices.contains(index + 1)
        else { return nil }
        return DebugScreenshotTarget(rawValue: arguments[index + 1])
    }
}
