// SPDX-License-Identifier: AGPL-3.0-only
import XCTest

/// Drives the real app in a real Simulator to capture real screenshots of
/// the five redesigned screens (Accounts, Register, Reconcile, Reports,
/// Budgets) for `.github/workflows/mockup-fidelity-audit.yml`'s on-demand
/// mockup-fidelity audit. This is **not** part of `ci` and never runs on
/// every push -- it exists only to be triggered by hand (or by that
/// workflow's `workflow_dispatch`) when someone wants real, current
/// screenshots to compare against
/// `saldima-ios-redesign-mockup.html`'s approved design.
///
/// Appearance (light/dark) is controlled outside this test, at the
/// Simulator level (`xcrun simctl ui <device> appearance light|dark`)
/// before each launch -- `RootTabView` defaults to following the system
/// appearance (`AppearanceChoice.system`), so a fresh install never
/// overrides it. This test runs once per appearance, each into its own
/// `-resultBundlePath`; the workflow tells the two runs apart by which
/// `.xcresult` bundle an attachment came from, not by anything inside
/// this process -- a Simulator app's process environment isn't a
/// reliable way to thread a value down from the `xcodebuild` invocation
/// that launched it, so this test doesn't try.
///
/// Register and Reconcile start empty on a freshly created book (the
/// "Personal" template has accounts but no transactions), which would
/// make for a screenshot audit against nothing -- so this test first
/// posts one real transaction (via Reconcile's own "Add transaction…"
/// sheet, the most reliably automatable entry point: fixed account,
/// single category picker, segmented direction, one amount field) before
/// capturing Register and Reconcile, and creates one real (empty-amounts)
/// budget before capturing Budgets, so every screenshot shows the real
/// layout with real, if sparse, content rather than only an empty state.
final class MockupFidelityAuditUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launch()
    }

    func testCaptureMockupFidelityScreenshots() throws {
        // ---- Accounts (the app's home screen) ----
        let accountsTab = app.tabBars.buttons["Accounts"]
        XCTAssertTrue(accountsTab.waitForExistence(timeout: 30), "Accounts tab never appeared")
        XCTAssertTrue(
            app.buttons["accounts.view"].waitForExistence(timeout: 15),
            "Accounts overflow menu never appeared -- book never finished opening"
        )
        attach(name: "accounts")

        // ---- Register (via Accounts' overflow menu, then the account picker) ----
        tap(identifier: "accounts.view")
        tap(identifier: "accounts.register")
        tapRow(containing: "Checking")
        XCTAssertTrue(app.buttons["register.reconcile"].waitForExistence(timeout: 15), "RegisterView never appeared")

        // ---- Post one real transaction via Reconcile's "Add transaction…" ----
        // (Reconcile's toolbar is unconditional even with nothing to
        // reconcile yet, unlike the body's own empty-state text.)
        tap(identifier: "register.reconcile")
        XCTAssertTrue(app.buttons["reconcile.more"].waitForExistence(timeout: 15), "ReconcileView never appeared")
        tap(identifier: "reconcile.more")
        tap(identifier: "reconcile.addTransaction")

        let description = app.textFields["reconcile.addTransaction.description"]
        XCTAssertTrue(description.waitForExistence(timeout: 10), "Add-transaction sheet never appeared")
        description.tap()
        description.typeText("Audit fidelity check")

        tap(identifier: "reconcile.addTransaction.counterAccount")
        tapRow(containing: "Groceries")

        let directionGroup = app.segmentedControls["reconcile.addTransaction.direction"]
        if directionGroup.waitForExistence(timeout: 5) {
            let withdrawal = directionGroup.buttons["Withdrawal"]
            if withdrawal.exists {
                withdrawal.tap()
            }
        }

        let amount = app.textFields["reconcile.addTransaction.amount"]
        XCTAssertTrue(amount.waitForExistence(timeout: 5))
        amount.tap()
        amount.typeText("25.00")

        tap(label: "Add")

        // Back in Reconcile, now with one real candidate split in its
        // Funds In / Funds Out panes.
        XCTAssertTrue(app.buttons["reconcile.finish"].waitForExistence(timeout: 15), "Reconcile never returned from Add transaction")
        attach(name: "reconcile")

        // Back in Register, now with one real ledger row.
        tap(identifier: "reconcile.close")
        XCTAssertTrue(app.buttons["register.reconcile"].waitForExistence(timeout: 15), "Register never returned from Reconcile")
        attach(name: "register")

        dismissSheet() // Register
        dismissSheet() // Register account picker
        XCTAssertTrue(app.buttons["accounts.view"].waitForExistence(timeout: 15), "Never returned to Accounts")

        // ---- Reports ----
        tap(identifier: "accounts.view")
        tap(identifier: "accounts.reports")
        XCTAssertTrue(app.navigationBars["Reports"].waitForExistence(timeout: 15), "ReportsView never appeared")
        attach(name: "reports")
        dismissSheet()
        XCTAssertTrue(app.buttons["accounts.view"].waitForExistence(timeout: 15), "Never returned to Accounts after Reports")

        // ---- Budgets (create one so the screen isn't only an empty state) ----
        tap(identifier: "accounts.view")
        tap(identifier: "accounts.budgets")
        XCTAssertTrue(app.navigationBars["Budgets"].waitForExistence(timeout: 15), "BudgetsView never appeared")

        if app.buttons["budgets.add"].waitForExistence(timeout: 5) {
            tap(identifier: "budgets.add")
            let name = app.textFields.firstMatch
            XCTAssertTrue(name.waitForExistence(timeout: 10), "New-budget sheet never appeared")
            name.tap()
            name.typeText("Audit")
            tap(label: "Save")
        }

        tapRow(containing: "Audit")
        XCTAssertTrue(app.staticTexts["Budgeted"].waitForExistence(timeout: 15) || app.staticTexts["Period 1 of 12"].waitForExistence(timeout: 5), "BudgetPeriodView never appeared")
        attach(name: "budgets")
    }

    // MARK: - Helpers

    private func tap(identifier: String, timeout: TimeInterval = 15) {
        let element = app.descendants(matching: .any).matching(identifier: identifier).firstMatch
        XCTAssertTrue(element.waitForExistence(timeout: timeout), "Never found element with identifier \(identifier)")
        element.tap()
    }

    private func tap(label: String, timeout: TimeInterval = 15) {
        let predicate = NSPredicate(format: "label == %@", label)
        let element = app.buttons.matching(predicate).firstMatch
        XCTAssertTrue(element.waitForExistence(timeout: timeout), "Never found a button labeled \(label)")
        element.tap()
    }

    /// Tap any button- or cell-like element whose label contains `text`
    /// -- used for list rows whose accessibility identifier embeds a
    /// guid this test can't predict ahead of time (account rows, the
    /// just-created budget's own row).
    private func tapRow(containing text: String, timeout: TimeInterval = 15) {
        let predicate = NSPredicate(format: "label CONTAINS[c] %@", text)
        let candidate = app.descendants(matching: .any).matching(predicate).firstMatch
        XCTAssertTrue(candidate.waitForExistence(timeout: timeout), "Never found a row containing \"\(text)\"")
        candidate.tap()
    }

    /// Every sheet this test opens relies on the system's default
    /// interactive swipe-to-dismiss (none sets
    /// `.interactiveDismissDisabled()`), so a plain swipe down from the
    /// top of the presented sheet dismisses it, the same gesture a person
    /// would use.
    private func dismissSheet() {
        app.swipeDown(velocity: .fast)
    }

    private func attach(name: String) {
        let screenshot = app.screenshot()
        let attachment = XCTAttachment(screenshot: screenshot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
