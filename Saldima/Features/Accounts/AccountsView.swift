// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import SwiftUI
import UniformTypeIdentifiers

#if DEBUG
import Darwin
#endif

import SaldimaCore

private struct AccountRow: Identifiable {
    let account: Account
    let depth: Int
    var id: Guid { account.guid }
}

private func rows(
    _ accounts: [Account],
    depth: Int = 0,
    collapsed: Set<Guid> = []
) -> [AccountRow] {
    accounts.flatMap { account in
        [AccountRow(account: account, depth: depth)]
            + (collapsed.contains(account.guid)
                ? []
                : rows(account.children, depth: depth + 1, collapsed: collapsed))
    }
}

private func branchGuids(_ accounts: [Account]) -> Set<Guid> {
    var found: Set<Guid> = []
    func walk(_ nodes: [Account]) {
        for node in nodes where !node.children.isEmpty {
            found.insert(node.guid)
            walk(node.children)
        }
    }
    walk(accounts)
    return found
}

private func descendants(of guid: Guid, in accounts: [Account]) -> Set<Guid> {
    func walk(_ nodes: [Account], into found: inout Set<Guid>) {
        for node in nodes {
            found.insert(node.guid)
            walk(node.children, into: &found)
        }
    }
    func search(_ nodes: [Account]) -> Account? {
        for node in nodes {
            if node.guid == guid { return node }
            if let match = search(node.children) { return match }
        }
        return nil
    }
    guard let match = search(accounts) else { return [] }
    var found: Set<Guid> = [guid]
    walk(match.children, into: &found)
    return found
}

struct AccountsView: View {
    let session: BookSession
    @State private var sheet: SheetTarget?
    @State private var showImporter = false
    /// Backs the standalone "Books" toolbar button -- see that
    /// `ToolbarItem`'s own doc comment for why this is a dedicated sheet
    /// now, not the `Menu` it used to be.
    @State private var showingBookSwitcher = false
    /// Backs this stack's own programmatic pushes: the real per-account
    /// `NavigationLink(value:)` below appends to this the same way a tap
    /// would, and the mockup-fidelity-audit debug hook
    /// (`runDebugScreenshotSetupIfNeeded`) reuses that exact mechanism for
    /// its "register" screenshot target instead of opening a sheet --
    /// see that method's own doc comment for why a sheet was the wrong
    /// proxy for this screen's real navigation path.
    @State private var path = NavigationPath()
    /// Backs the "Reconcile" swipe action below -- jumps straight into
    /// the existing per-account `ReconcileView` for one account, without
    /// going through the separate Reconcile tab and picking the account
    /// there again. Deliberately a second, parallel path alongside that
    /// tab (not a replacement): `ReconcileTabView`'s own doc comment
    /// documents that Reconcile used to be reachable only from a button
    /// buried inside this screen's "Edit account" sheet, and that the
    /// owner found it "nearly unusable" there -- so this adds a quick
    /// entry point here without undoing that fix by burying it again.
    @State private var reconciling: Account?
    @AppStorage(ThemeKeys.accent) private var accentRaw = AccentChoice.green.rawValue
    /// GnuCash remembers which branches are folded; so do we, per device.
    @AppStorage("saldima.collapsedAccounts") private var collapsedRaw = ""
    /// Backs the mockup's own `.search` field (`data-panel="accounts"` line
    /// 536), missing entirely from the shipped app until now. Matching is
    /// pure logic in `SaldimaCore.accountMatchesSearch`.
    @State private var searchText = ""

    private enum SheetTarget: Identifiable {
        case newBook
        case account(Account?)
        case settings
        case register
        case reports
        case scheduled
        case budgets
        case prices
        case bills
        case bankLinks
        case audits

        var id: String {
            switch self {
            case .newBook: "new-book"
            case .account(let account): account?.guid.rawValue ?? "new-account"
            case .settings: "settings"
            case .register: "register"
            case .reports: "reports"
            case .scheduled: "scheduled"
            case .budgets: "budgets"
            case .prices: "prices"
            case .bills: "bills"
            case .bankLinks: "bank-links"
            case .audits: "audits"
            }
        }
    }

    var body: some View {
        NavigationStack(path: $path) {
            // Attempt #4 (this PR): wraps `content`'s three-way
            // `!session.isOpen` / `session.accounts.isEmpty` / real-list
            // conditional in an explicit `Group`, matching `InvoicesView`'s
            // own `Group` around its two-way conditional exactly -- found
            // by direct comparison to be the one structural difference
            // between these two same-shaped screens (leading button,
            // trailing "+"-like action, conditional on `session.isOpen`, a
            // book-dependent empty state) where only this one drops its
            // toolbar on a real device. `Group` gives the conditional a
            // single stable node identity in the view tree across
            // re-renders, regardless of which branch is active; without
            // it, the `.navigationTitle`/`.navigationSubtitle`/`.toolbar`/
            // `.navigationDestination` modifiers below attach directly to
            // whichever `_ConditionalContent` branch is currently active,
            // tying their identity to that branch rather than to a stable
            // wrapper -- a plausible root cause for toolbar items dropping
            // specifically around the async `session.isOpen` flip (every
            // prior PR's comments already confirm this flips after first
            // layout, via `RootTabView`'s `.task { await
            // session.openDefaultBook() }`). Wrapped at this call site
            // (not inside `content` itself) since `content` is used only
            // here and this keeps `content`'s own body, and its existing
            // `@ViewBuilder` three-way `if`/`else if`/`else`, untouched.
            Group {
                content
            }
                .navigationTitle("Accounts")
                // The mockup's own subtitle line right under "Accounts"
                // (`.sub`, `data-panel="accounts"` line 518): the open
                // book's filename and currency. The mockup also shows a
                // "Synced" chip there, but this app has no hosted-book sync
                // concept yet (`BookSession` tracks only a local file URL
                // and currency -- "Link bank account" is a separate,
                // unrelated SimpleFIN-import feature) -- omitted rather
                // than faked, per the owner's own instruction to check
                // before inventing one.
                .navigationSubtitle(session.isOpen ? "\(session.bookName) \u{b7} \(session.currencyCode)" : "")
                .navigationDestination(for: Account.self) { account in
                    RegisterView(session: session, account: account)
                }
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        // Owner's real-device report (2026-12-03, before
                        // this comment): with `Books` as a `Menu` here,
                        // the upper-right ended up looking like a
                        // "double-layer overflow menu" instead of the
                        // mockup's plain standalone button. #123 changed
                        // `Books` from a `Menu` to this plain `Button`
                        // (removing the nested glass-chrome layer) but
                        // was never actually checked on a physical
                        // device -- its own PR description says so. The
                        // owner's next real screenshot (2026-12-04) showed
                        // the bug was never really about `Menu` chrome at
                        // all: `Books` was *entirely absent* (not
                        // mis-styled) and the "+" next to "..." was *also
                        // entirely absent*, leaving one lone "..." circle.
                        // That is a structural layout drop, not a chrome
                        // difference -- see the toolbar items below (now
                        // two standalone `ToolbarItem`s, not a
                        // `ToolbarItemGroup` -- see their own comment) for
                        // the actual fix. `Books` itself was already
                        // unconditional before and after #123 and isn't
                        // part of that fix; kept as a plain `Button`
                        // since the chrome argument for it was sound on
                        // its own, independent of whether it explains the
                        // missing-button report.
                        Button {
                            showingBookSwitcher = true
                        } label: {
                            // A plain `Label` with `.labelStyle(.titleAndIcon)`
                            // compiles but still renders icon-only in this
                            // `.topBarLeading` slot on a real device (mockup-
                            // fidelity audit, 2026-12-03 screenshot) -- iOS
                            // toolbars silently drop the title for a bar
                            // button item's label in some placements
                            // regardless of `labelStyle`. An explicit `HStack`
                            // is the reliable fix, matching the mockup's own
                            // `.gbtn.glass` icon+text pattern (line 506-509).
                            HStack(spacing: 4) {
                                Image(systemName: "building.2")
                                Text(session.bookName)
                            }
                        }
                        .accessibilityIdentifier("books.menu")
                    }

                    // Attempt #4 (this PR): two independent, standalone
                    // `ToolbarItem(placement: .primaryAction)` entries for
                    // "+" and "...", not a `ToolbarItemGroup` -- the
                    // reverse of #123's own change. #123 replaced the
                    // automatic behavior (adjacent `.primaryAction` items
                    // merge into one shared Liquid Glass capsule with no
                    // explicit grouping container needed) with this
                    // explicit `ToolbarItemGroup`, specifically because
                    // its own PR comment doubted that automatic grouping.
                    // #125 kept the `ToolbarItemGroup` and instead made
                    // "+"'s presence constant (disabled, not removed) --
                    // also confirmed still broken on a real device
                    // (owner-confirmed build 93, which includes #125).
                    // This attempt is the first to directly compare this
                    // screen against `InvoicesView`, which has the exact
                    // same shape (leading button, trailing "+"-like
                    // primaryAction, conditional on `session.isOpen`, a
                    // book-dependent empty state) and does NOT exhibit
                    // this bug: Invoices never uses `ToolbarItemGroup` at
                    // all -- "Clients" and "New invoice" are two
                    // independent, standalone `ToolbarItem`s, relying on
                    // the very automatic adjacent-grouping #123 doubted.
                    // #123's doubt may have been exactly backwards: an
                    // explicit `ToolbarItemGroup` may itself be the less
                    // stable construct under the async `session.isOpen`
                    // flip every prior PR's comments already pin this bug
                    // to (`RootTabView`'s `.task { await
                    // session.openDefaultBook() }`). "+" keeps #125's one
                    // correct insight -- constant presence, disabled
                    // rather than conditional -- just no longer sharing a
                    // group container with "...". Reasoned from direct
                    // comparison against a same-shaped screen that does
                    // not have this bug, not verified on a physical
                    // device per the owner's standing no-simulator
                    // policy; still needs real TestFlight confirmation,
                    // same as every attempt before it.
                    ToolbarItem(placement: .primaryAction) {
                        Button {
                            sheet = .account(nil)
                        } label: {
                            Image(systemName: "plus")
                        }
                        .accessibilityLabel("Add account")
                        .accessibilityIdentifier("accounts.add")
                        .disabled(!session.isOpen)
                    }

                    ToolbarItem(placement: .primaryAction) {
                        Menu {
                            if session.isOpen {
                                Button {
                                    sheet = .register
                                } label: {
                                    Label("Register", systemImage: "list.bullet.rectangle")
                                }
                                .accessibilityIdentifier("accounts.register")
                                Button {
                                    sheet = .reports
                                } label: {
                                    Label("Reports", systemImage: "chart.bar")
                                }
                                .accessibilityIdentifier("accounts.reports")
                                Button {
                                    sheet = .scheduled
                                } label: {
                                    Label("Scheduled", systemImage: "calendar.badge.clock")
                                }
                                .accessibilityIdentifier("accounts.scheduled")
                                Button {
                                    sheet = .budgets
                                } label: {
                                    Label("Budgets", systemImage: "tablecells")
                                }
                                .accessibilityIdentifier("accounts.budgets")
                                Button {
                                    sheet = .prices
                                } label: {
                                    Label("Prices", systemImage: "arrow.left.arrow.right")
                                }
                                .accessibilityIdentifier("accounts.prices")
                                Button {
                                    sheet = .bills
                                } label: {
                                    Label("Bills", systemImage: "truck.box")
                                }
                                .accessibilityIdentifier("accounts.bills")
                                Button {
                                    sheet = .bankLinks
                                } label: {
                                    Label("Link bank account", systemImage: "building.columns")
                                }
                                .accessibilityIdentifier("accounts.bankLinks")
                                Button {
                                    sheet = .audits
                                } label: {
                                    Label("Audits", systemImage: "archivebox")
                                }
                                .accessibilityIdentifier("accounts.audits")
                                Divider()
                            }
                            Button {
                                sheet = .settings
                            } label: {
                                Label("Settings", systemImage: "gearshape")
                            }
                            .accessibilityIdentifier("accounts.settings")
                        } label: {
                            Image(systemName: "ellipsis.circle")
                        }
                        .accessibilityLabel("More options")
                        .accessibilityIdentifier("accounts.view")
                    }
                }
                .fileImporter(
                    isPresented: $showImporter,
                    allowedContentTypes: [.data],
                    allowsMultipleSelection: false
                ) { result in
                    if case .success(let urls) = result, let url = urls.first {
                        Task { await session.importBook(from: url) }
                    }
                }
                .sheet(isPresented: $showingBookSwitcher) {
                    BookSwitcherSheet(
                        session: session,
                        onNewBook: { sheet = .newBook },
                        onImportBook: { showImporter = true }
                    )
                }
                .sheet(item: $sheet) { target in
                    switch target {
                    case .newBook:
                        NewBookSheet(session: session)
                    case .account(let account):
                        AccountEditor(
                            session: session,
                            editing: account,
                            accounts: session.accounts
                        )
                    case .settings:
                        SettingsView(session: session)
                    case .register:
                        // The mockup-fidelity-audit debug hook no longer
                        // ever sets `sheet = .register` (see
                        // `runDebugScreenshotSetupIfNeeded` below) -- it
                        // pushes the real `NavigationLink(value:)`
                        // destination above instead, through the same
                        // `.navigationDestination(for: Account.self)` a
                        // real tap resolves, so this case is always the
                        // real "Register" menu item's own picker now.
                        RegisterAccountPickerView(session: session)
                    case .reports:
                        ReportsView(session: session)
                    case .scheduled:
                        ScheduledTransactionsView(session: session)
                    case .budgets:
                        BudgetsView(session: session)
                    case .prices:
                        PricesView(session: session)
                    case .bills:
                        BillsView(session: session)
                    case .bankLinks:
                        // `BankLinksView` has no `NavigationStack` of its
                        // own (unlike `SettingsView`/`ReportsView`/etc.,
                        // each already wrapping one) -- it's normally
                        // pushed from inside `SettingsView`'s existing
                        // stack, so presenting it directly here as a sheet
                        // needs its own wrapper for the nav bar/title to
                        // show at all. Settings' own "Linked bank
                        // accounts" row keeps working unchanged; this is
                        // an additive, parallel entry point.
                        NavigationStack {
                            BankLinksView(session: session)
                        }
                    case .audits:
                        AuditsView(session: session)
                    }
                }
                .sheet(item: $reconciling) { account in
                    // `ReconcileView` is now a pure content view with no
                    // `NavigationStack`/dismiss of its own (the top-level
                    // Reconcile tab owns both) -- this swipe action still
                    // presents it as a one-off sheet for a fixed account,
                    // so it supplies its own `NavigationStack` here. Its
                    // breadcrumb account-switcher isn't meaningful for
                    // this fixed-account shortcut, so tapping it just
                    // closes this sheet.
                    NavigationStack {
                        ReconcileView(session: session, account: account, onChangeAccount: { reconciling = nil })
                    }
                }
                #if DEBUG
                .task(id: session.accounts.count) {
                    await runDebugScreenshotSetupIfNeeded()
                }
                #endif
                .alert(
                    "Saldima",
                    isPresented: Binding(
                        get: { session.lastError != nil },
                        set: { if !$0 { session.clearError() } }
                    )
                ) {
                    Button("OK", role: .cancel) { session.clearError() }
                } message: {
                    Text(session.lastError ?? "")
                }
        }
    }

    private var accent: AccentChoice {
        AccentChoice(rawValue: accentRaw) ?? .green
    }

    private var collapsed: Set<Guid> {
        Set(
            collapsedRaw
                .split(separator: ",")
                .compactMap { Guid(String($0)) }
        )
    }

    private func toggle(_ guid: Guid) {
        var next = collapsed
        if next.contains(guid) {
            next.remove(guid)
        } else {
            next.insert(guid)
        }
        collapsedRaw = next.map(\.rawValue).sorted().joined(separator: ",")
    }

    /// True once every branch is open -- `collapsedRaw` only ever holds
    /// branch guids (`toggle` is only reachable for an account with
    /// children), so an empty set means nothing is folded.
    private var allBranchesExpanded: Bool { collapsed.isEmpty }

    /// Backs the single "Expand All"/"Collapse All" toggle in the "Account
    /// tree" section header -- the same two actions the "..." overflow
    /// menu used to offer as separate buttons.
    private func toggleExpandAll() {
        if allBranchesExpanded {
            collapsedRaw = branchGuids(session.accounts)
                .map(\.rawValue)
                .sorted()
                .joined(separator: ",")
        } else {
            collapsedRaw = ""
        }
    }

    /// The account tree's rows, matching the mockup's own `.search` field
    /// (`data-panel="accounts"` line 536): an empty query shows the tree as
    /// the existing `collapsed` state leaves it; a non-empty query flattens
    /// every branch (ignoring `collapsed`, since a folded match should
    /// still surface) and keeps only the accounts `accountMatchesSearch`
    /// (`SaldimaCore/AccountSearch.swift`) matches.
    private var displayedRows: [AccountRow] {
        let trimmed = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return rows(session.accounts, collapsed: collapsed)
        }
        return rows(session.accounts, collapsed: []).filter {
            accountMatchesSearch(name: $0.account.name, code: $0.account.code, query: trimmed)
        }
    }

    #if DEBUG
    /// `mockup-fidelity-audit.yml`'s whole reason to exist: once this
    /// view's own `.task(id: session.accounts.count)` sees a freshly
    /// opened book with real accounts in it, this reads
    /// `-SaldimaInitialTab` (`DebugScreenshotTarget`, `SaldimaCore`),
    /// seeds a small real household dataset (`seedSampleDataIfNeeded`,
    /// `seedOneBudgetIfNeeded`) through `BookSession`'s own posting
    /// APIs -- the same calls the real entry sheets make, not a UI-tap
    /// simulation -- for every target (including Accounts itself, so
    /// its own figures aren't all $0.00), then drives this screen's
    /// existing `sheet`/`reconciling` state straight to the target
    /// screen. Finishes by writing a plain readiness marker file to
    /// Documents so the capture script can wait for the target screen
    /// to actually be ready instead of guessing a fixed delay.
    /// `debugScreenshotHandled` makes this run at most once per launch.
    @State private var debugScreenshotHandled = false

    private var debugScreenshotTarget: DebugScreenshotTarget? {
        DebugScreenshotTarget.parse(ProcessInfo.processInfo.arguments)
    }

    private static func findAccount(named name: String, in accounts: [Account]) -> Account? {
        for account in accounts {
            if account.name == name { return account }
            if let found = findAccount(named: name, in: account.children) { return found }
        }
        return nil
    }

    /// True for the exactly-one caller that wins the claim, across
    /// however many concurrent `AccountsView`/`BookSession` instances
    /// this one process ends up creating during early startup -- a
    /// plain `@State` flag (and even a 300ms grace delay on top of it)
    /// is not a strong enough guard, confirmed by actually dispatching
    /// this workflow: Register and Reconcile showed every seeded
    /// transaction duplicated 2-3x, and more than one "Audit" budget
    /// got created, because `seedSampleDataIfNeeded`/
    /// `seedOneBudgetIfNeeded` ran concurrently more than once within a
    /// single launch, each one reading `session.transactions`/
    /// `session.budgets` as still-empty before any of the others had
    /// posted anything. `open(_:O_CREAT | O_EXCL, _)` is atomic at the
    /// OS level -- immune to Swift concurrency scheduling the way any
    /// in-memory or `@Observable`-backed guard is not -- so exactly one
    /// caller ever sees success here, regardless of how many instances
    /// ask at once.
    private static func claimScreenshotSeedOnce() -> Bool {
        guard let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
        else { return false }
        let path = documents.appendingPathComponent("SaldimaScreenshotSeedClaimed").path
        let fd = open(path, O_CREAT | O_EXCL | O_WRONLY, 0o644)
        guard fd != -1 else { return false }
        close(fd)
        return true
    }

    private func runDebugScreenshotSetupIfNeeded() async {
        // `session.isOpen` alone isn't enough: it can flip true slightly
        // before `session.accounts` actually populates from the newly
        // created "Personal" template, so this view's own
        // `.task(id: session.accounts.count)` (not `session.isOpen`)
        // re-runs this once there really are accounts to look up --
        // confirmed by actually dispatching this workflow: with
        // `session.isOpen` alone, every `findAccount(named:...)` lookup
        // below returned nil, silently skipping both the seed and the
        // `.reconcile` target's navigation (its screenshot just showed
        // the Accounts screen unchanged).
        guard session.isOpen, !session.accounts.isEmpty, !debugScreenshotHandled, let target = debugScreenshotTarget
        else { return }
        debugScreenshotHandled = true

        // Every screen, including Accounts itself, should show real
        // figures -- an all-$0.00 Accounts screen or an empty Register
        // can't actually be compared against the mockup's own populated
        // screens.
        if Self.claimScreenshotSeedOnce() {
            await seedSampleDataIfNeeded()
            await seedOneBudgetIfNeeded()
        } else {
            // Someone else -- a concurrent instance within this same
            // launch, or an earlier launch entirely -- already won the
            // claim. Poll `session.transactions` (rather than guess a
            // fixed delay) until this instance's own `BookSession` has
            // actually caught up to whatever that winner posted.
            var waited = 0
            while session.transactions.isEmpty, waited < 30 {
                try? await Task.sleep(for: .milliseconds(100))
                waited += 1
            }
        }

        switch target {
        case .accounts:
            break
        case .register:
            // Pushes through the exact same `NavigationLink(value:)` /
            // `.navigationDestination(for:)` pair a real tap on this
            // screen's own "Checking" row resolves -- not a sheet.
            // `mockup-fidelity-audit.yml` exists to catch a redesigned
            // screen's real on-device appearance, and `RegisterView`'s
            // own half-screen blank-header bug (#112/#113) shipped past
            // that audit once already specifically because this hook used
            // to open `RegisterView` in a sheet, the one presentation
            // context that never reproduced the bug -- the real app only
            // ever reaches this screen by pushing it from here. Appending
            // to `path` (rather than tapping) still drives the identical
            // `NavigationStack` push/animate machinery SwiftUI uses for a
            // real tap; nothing about that machinery cares how `path`
            // changed.
            if let checking = Self.findAccount(named: "Checking", in: session.accounts) {
                path.append(checking)
            }
        case .reconcile:
            reconciling = Self.findAccount(named: "Checking", in: session.accounts)
        case .reports:
            sheet = .reports
        case .budgets:
            sheet = .budgets
        }

        writeScreenshotReadyMarker()
    }

    /// A small, hand-written household dataset -- opening balances so
    /// Checking/Savings/Credit Card aren't all $0.00, then a handful of
    /// real-looking, real-dated Income/Rent/Groceries/Utilities
    /// transactions inside the last 18 days (comfortably inside
    /// `seedOneBudgetIfNeeded`'s period 0 below -- see its own comment
    /// for why 18, not 25, days matters), plus one very recent,
    /// unreconciled one so Reconcile's Funds In/Out panes have something
    /// real to show. Posted through `BookSession`'s own real posting
    /// APIs -- the same calls the real entry sheets make -- never a
    /// UI-tap simulation. Mirrors in spirit (not copied from) the
    /// approved mockup's own synthetic `TX` array.
    private func seedSampleDataIfNeeded() async {
        guard session.transactions.isEmpty,
            let checking = Self.findAccount(named: "Checking", in: session.accounts),
            let savings = Self.findAccount(named: "Savings", in: session.accounts),
            let creditCard = Self.findAccount(named: "Credit Card", in: session.accounts),
            let opening = Self.findAccount(named: "Opening Balances", in: session.accounts),
            let salary = Self.findAccount(named: "Salary", in: session.accounts),
            let rent = Self.findAccount(named: "Rent", in: session.accounts),
            let groceries = Self.findAccount(named: "Groceries", in: session.accounts),
            let utilities = Self.findAccount(named: "Utilities", in: session.accounts)
        else { return }

        func money(_ text: String) -> Money? { try? Money.parseHalfUp(text, fraction: session.fraction) }
        func daysAgo(_ n: Int) -> Date { Calendar.current.date(byAdding: .day, value: -n, to: Date()) ?? Date() }

        struct Seed { let daysAgo: Int; let description: String; let debit: Guid; let credit: Guid; let amount: String }
        let seeds = [
            // Opening balances -- Equity, never Expense/Income, so these
            // never show up in the Income Statement or Budget Report.
            Seed(daysAgo: 90, description: "Opening Balance", debit: checking.guid, credit: opening.guid, amount: "500.00"),
            Seed(daysAgo: 90, description: "Opening Balance", debit: savings.guid, credit: opening.guid, amount: "11000.00"),
            Seed(daysAgo: 90, description: "Opening Balance", debit: opening.guid, credit: creditCard.guid, amount: "650.00"),
            // Real activity, all inside the last 18 days.
            Seed(daysAgo: 18, description: "Acme Corp Payroll", debit: checking.guid, credit: salary.guid, amount: "3060.00"),
            Seed(daysAgo: 15, description: "Lakeview Properties", debit: rent.guid, credit: checking.guid, amount: "1850.00"),
            Seed(daysAgo: 12, description: "Trader Joe's", debit: groceries.guid, credit: checking.guid, amount: "186.42"),
            Seed(daysAgo: 9, description: "PG&E", debit: utilities.guid, credit: checking.guid, amount: "112.37"),
            Seed(daysAgo: 7, description: "Acme Corp Payroll", debit: checking.guid, credit: salary.guid, amount: "3060.00"),
            Seed(daysAgo: 5, description: "Safeway", debit: groceries.guid, credit: checking.guid, amount: "92.18"),
            Seed(daysAgo: 4, description: "Chase Card Payment", debit: creditCard.guid, credit: checking.guid, amount: "150.00"),
            Seed(daysAgo: 2, description: "Trader Joe's", debit: groceries.guid, credit: checking.guid, amount: "45.92"),
            // Very recent and left unreconciled on purpose, so Reconcile
            // has a real candidate in its Funds In/Out panes.
            Seed(daysAgo: 1, description: "Comcast", debit: utilities.guid, credit: checking.guid, amount: "79.99"),
        ]

        for seed in seeds {
            guard let amount = money(seed.amount) else { continue }
            _ = await session.post(
                date: daysAgo(seed.daysAgo),
                description: seed.description,
                splits: [
                    (account: seed.debit, amount: amount),
                    (account: seed.credit, amount: amount.negated()),
                ]
            )
        }
    }

    private func seedOneBudgetIfNeeded() async {
        guard session.budgets.isEmpty else { return }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        // Starts 19 days ago, not 35: confirmed by actually dispatching
        // this workflow that 35 is wrong -- a calendar month is at most
        // 31 days, so a period starting 35 days ago already *ends*
        // (35 - 31 =) 4 days before today at the latest, and strictly
        // before today whenever the spanned month is shorter than 31
        // days (November's 30 pushed it to 4 extra days short), landing
        // "today" in period 1, not period 0 -- so period 0's budgeted
        // amounts below never lined up with any of today's "Actual".
        // 19 days comfortably clears every seeded transaction above
        // (all within the last 18 days) while staying well inside even
        // the shortest real month (28 days), so period 0 always
        // contains both every seed above and "today" itself, regardless
        // of which calendar months this period actually spans.
        let start = Calendar.current.date(byAdding: .day, value: -19, to: Date()) ?? Date()
        let draft = BudgetDraft(
            name: "Audit",
            description: "",
            periodCount: 12,
            recurrence: Recurrence(periodType: .month, multiplier: 1, start: formatter.string(from: start), weekendAdjust: .none)
        )
        guard await session.saveBudget(draft),
            let budget = session.budgets.first(where: { $0.name == "Audit" })
        else { return }

        func money(_ text: String) -> Money? { try? Money.parseHalfUp(text, fraction: session.fraction) }
        let budgeted: [(name: String, amount: String)] = [
            ("Rent", "1850.00"),
            ("Groceries", "300.00"),
            ("Utilities", "150.00"),
        ]
        let edits: [BookStore.BudgetAmountEdit] = budgeted.compactMap { entry in
            guard let account = Self.findAccount(named: entry.name, in: session.accounts),
                let amount = money(entry.amount)
            else { return nil }
            return BookStore.BudgetAmountEdit(accountGuid: account.guid, periodIndex: 0, amount: amount)
        }
        guard !edits.isEmpty else { return }
        _ = await session.saveBudgetAmounts(budget.guid, edits: edits)
    }

    private func writeScreenshotReadyMarker() {
        guard let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first else { return }
        try? "ready".write(
            to: documents.appendingPathComponent("SaldimaScreenshotReady"),
            atomically: true,
            encoding: .utf8
        )
    }
    #endif

    @ViewBuilder
    private var content: some View {
        if !session.isOpen {
            ContentUnavailableView {
                Label("No book yet", systemImage: "building.columns")
            } description: {
                Text("Create a book to start. It lives on this device and works with no account or network.")
            } actions: {
                Button("New book\u{2026}") { sheet = .newBook }
                    .buttonStyle(.glassProminent)
            }
        } else if session.accounts.isEmpty {
            ContentUnavailableView(
                "No accounts",
                systemImage: "list.bullet.indent",
                description: Text("Add an account to start the chart.")
            )
        } else {
            List {
                // A plain, opaque summary card -- not glass. The approved
                // redesign mockup's own net-worth card is a solid surface
                // (`.card`, never `.glass`); per WWDC25's tinting
                // guidance ("tinting should only be used to bring
                // emphasis to primary elements... when every element is
                // tinted, nothing stands out"), a saturated gradient
                // background on an inline summary card over-emphasizes
                // it, so only the figures themselves carry color.
                Section {
                    SaldimaCard {
                        VStack(alignment: .leading, spacing: Spacing.m) {
                            // The hero figure, matching the approved
                            // mockup's net-worth card: Net Worth itself,
                            // with net income for the period as a muted
                            // delta line underneath, rather than an
                            // equal-weight second figure beside it.
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Net Worth")
                                    .font(.saldimaCaption)
                                    .foregroundStyle(.secondary)
                                Text(session.formatted(session.netAssets))
                                    .font(.saldimaAmountHero)
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.6)
                                HStack(spacing: 4) {
                                    Text(session.formatted(session.profit))
                                        .foregroundStyle(session.profit.num < 0 ? .red : .green)
                                    Text("net income")
                                        .foregroundStyle(.secondary)
                                }
                                .font(.saldimaCaption)
                            }
                            Divider()
                            HStack(spacing: Spacing.l) {
                                SummaryFigure(title: "Assets", value: session.formatted(session.assets))
                                Divider()
                                SummaryFigure(title: "Liabilities", value: session.formatted(session.liabilities))
                            }
                        }
                    }
                }
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.clear)

                // The mockup's own `.search` field (line 536), between the
                // Net Worth card and the account tree -- missing entirely
                // from the shipped app until now.
                Section {
                    HStack(spacing: 6) {
                        Image(systemName: "magnifyingglass")
                            .foregroundStyle(.secondary)
                        TextField("Search accounts", text: $searchText)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                        if !searchText.isEmpty {
                            Button {
                                searchText = ""
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Clear search")
                        }
                    }
                    .font(.saldimaRowTitle)
                    .padding(.horizontal, Spacing.m)
                    .frame(height: 38)
                    .background(
                        Color(uiColor: .systemFill).opacity(0.5),
                        in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                    )
                }
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.clear)
                .accessibilityIdentifier("accounts.search")

                Section {
                    // GnuCash's own column headings, verbatim, matching
                    // the approved mockup's `.tree-head`.
                    HStack {
                        Text("Account Name")
                        Spacer()
                        Text("Total (\(session.currencyCode))")
                    }
                    .font(.saldimaCaption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    ForEach(displayedRows) { row in
                        HStack(spacing: 4) {
                            if row.account.children.isEmpty {
                                Color.clear.frame(width: 28, height: 1)
                            } else {
                                Button {
                                    toggle(row.account.guid)
                                } label: {
                                    Image(
                                        systemName: collapsed.contains(row.account.guid)
                                            ? "chevron.right"
                                            : "chevron.down"
                                    )
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.secondary)
                                    .frame(width: 28, height: 32)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel(
                                    collapsed.contains(row.account.guid)
                                        ? "Expand \(row.account.name)"
                                        : "Collapse \(row.account.name)"
                                )
                            }
                            // GnuCash's own convention (desktop's
                            // double-click, and this app's own
                            // `RegisterView`): tapping an account that can
                            // actually hold postings opens its register,
                            // the same `isReconcilable` gate (not ROOT, not
                            // a placeholder) Reconcile's own swipe action
                            // below already shares with `ReconcileTabView`.
                            // A placeholder/parent with no register of its
                            // own keeps its existing expand/collapse tap
                            // instead -- the mockup-fidelity audit's own
                            // fix, not a new paradigm: editing moved to the
                            // trailing "Edit" swipe action below.
                            if row.account.isReconcilable {
                                NavigationLink(value: row.account) {
                                    AccountLabel(
                                        account: row.account,
                                        depth: row.depth,
                                        balance: session.totals[row.account.guid].map(session.formatted)
                                    )
                                }
                                .accessibilityIdentifier("accounts.register.\(row.account.guid.rawValue)")
                            } else {
                                Button {
                                    if !row.account.children.isEmpty {
                                        toggle(row.account.guid)
                                    }
                                } label: {
                                    AccountLabel(
                                        account: row.account,
                                        depth: row.depth,
                                        balance: session.totals[row.account.guid].map(session.formatted)
                                    )
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                            if row.account.accountType != "ROOT" {
                                // Declared before "Delete" so it's the
                                // immediate, non-destructive action
                                // revealed first -- "Delete" needs a
                                // further swipe, matching this row's own
                                // existing `allowsFullSwipe: false`.
                                Button {
                                    sheet = .account(row.account)
                                } label: {
                                    Label("Edit", systemImage: "pencil")
                                }
                                .tint(.gray)
                                .accessibilityIdentifier("accounts.edit.\(row.account.guid.rawValue)")
                                Button(role: .destructive) {
                                    Task { await session.delete(row.account) }
                                } label: {
                                    Label("Delete", systemImage: "trash")
                                }
                            }
                        }
                        // Leading, non-destructive, and separate from the
                        // trailing "Delete" above -- jumps straight into
                        // the exact same `ReconcileView` the Reconcile
                        // tab opens, for this one account, without going
                        // there and picking it again.
                        .swipeActions(edge: .leading, allowsFullSwipe: true) {
                            if row.account.isReconcilable {
                                Button {
                                    reconciling = row.account
                                } label: {
                                    Label("Reconcile", systemImage: "checkmark.circle")
                                }
                                .tint(accent.color)
                                .accessibilityIdentifier("accounts.reconcile.\(row.account.guid.rawValue)")
                            }
                        }
                    }
                } header: {
                    // The mockup's own `.section-label` above the tree
                    // card (line 538): "Account tree" plus a single
                    // "Expand All"/"Collapse All" toggle -- moved here
                    // from the "..." overflow menu, which is where it used
                    // to live, per the owner's explicit correction: expand/
                    // collapse specifically belongs as a text link above
                    // the list, not buried in the overflow, even though
                    // other, less-frequent actions stay there.
                    HStack {
                        Text("Account tree")
                        Spacer()
                        Button(allBranchesExpanded ? "Collapse All" : "Expand All") {
                            toggleExpandAll()
                        }
                        .font(.saldimaCaption.weight(.semibold))
                        .foregroundStyle(accent.color)
                        .textCase(nil)
                        .accessibilityIdentifier("accounts.expandAll")
                    }
                }
                // No footer here: this section used to end with a plain
                // `Text(session.bookName)` footer -- a second, unstyled
                // render of the exact same filename already shown in the
                // nav bar via `.navigationSubtitle` above, with no card
                // border of its own (a `List` section footer is always
                // plain text, never wrapped in the surrounding card
                // styling). The owner's real-device screenshot
                // (2026-12-04) showed exactly this: "Insurance
                // agency.gnucash" floating with no border, directly above
                // the tab bar. The approved mockup's own `#tree` card
                // (`data-panel="accounts"` lines 539-541) has no footer
                // at all -- this was never part of the design, just a
                // leftover that happened to compile.
            }
        }
    }
}

/// One figure (label + value) inside the Accounts summary `SaldimaCard`.
/// `tint` colors only the value text, never a background -- see the
/// tinting note at this card's call site.
private struct SummaryFigure: View {
    let title: String
    let value: String
    var tint: Color = .primary

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.saldimaCaption)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.saldimaAmountLarge)
                .foregroundStyle(tint)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct AccountLabel: View {
    let account: Account
    let depth: Int
    let balance: String?

    var body: some View {
        SaldimaRow(
            title: account.name,
            // `.saldimaRowTitle`/`.saldimaRowAmount` (15pt), not the
            // shared `.saldimaBody`/`.saldimaAmount` (17pt/16pt): matches
            // the mockup's own `.tree-row .name .t`/`.amt` (15px,
            // `saldima-ios-redesign-mockup.html` lines 226/230) without
            // resizing `.saldimaBody`/`.saldimaAmount` for their other
            // callers (Register, Budgets, Reconcile, Reports).
            titleFont: account.accountType == "ROOT" ? .saldimaTitle : .saldimaRowTitle,
            subtitle: subtitle,
            depth: depth,
            leading: {
                Image(systemName: account.placeholder ? "folder" : "doc.text")
                    .foregroundStyle(accountColor(account.accountType))
            },
            trailing: {
                if let balance, account.accountType != "ROOT" {
                    Text(balance)
                        .font(.saldimaRowAmount)
                        .foregroundStyle(.secondary)
                }
            }
        )
    }

    private var subtitle: String {
        var parts = [AccountType.displayName(forRawValue: account.accountType)]
        if account.hidden { parts.append("hidden") }
        if account.placeholder { parts.append("placeholder") }
        if !account.code.isEmpty { parts.append(account.code) }
        return parts.joined(separator: " · ")
    }
}

/// Not `private`: reused as-is by the Receipts "New expense account…"
/// flow (`ReceiptsView.swift`), rather than that screen building a
/// second, parallel account-creation sheet. `defaultType`/`onCreated`
/// exist only for that reuse -- both default to this editor's original
/// behavior, so `AccountsView`'s own "Add account"/"Edit account" call
/// site is unaffected.
struct AccountEditor: View {
    let session: BookSession
    let editing: Account?
    let accounts: [Account]
    let onCreated: ((Guid) -> Void)?

    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var type: AccountType
    @State private var parent: Guid?
    @State private var code: String
    @State private var details: String
    @State private var hidden: Bool
    @State private var placeholder: Bool
    @State private var confirmingDelete = false
    @State private var exportDocument: RegisterExportDocument?
    @State private var exportFilename = ""
    @State private var exportContentType = UTType.plainText
    @State private var exporting = false

    init(
        session: BookSession,
        editing: Account?,
        accounts: [Account],
        defaultType: AccountType = .asset,
        onCreated: ((Guid) -> Void)? = nil
    ) {
        self.session = session
        self.editing = editing
        self.accounts = accounts
        self.onCreated = onCreated
        _name = State(initialValue: editing?.name ?? "")
        let initialType = AccountType(rawValue: editing?.accountType ?? "") ?? defaultType
        _type = State(initialValue: initialType)
        _parent = State(
            initialValue: editing?.parentGuid
                ?? Self.defaultParentGuid(for: initialType, in: accounts)
        )
        _code = State(initialValue: editing?.code ?? "")
        _details = State(initialValue: editing?.description ?? "")
        _hidden = State(initialValue: editing?.hidden ?? false)
        _placeholder = State(initialValue: editing?.placeholder ?? false)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Name", text: $name)
                        .accessibilityIdentifier("account.name")
                    Picker("Type", selection: $type) {
                        ForEach(AccountType.allCases, id: \.self) { option in
                            Text(option.displayName).tag(option)
                        }
                    }
                    .onChange(of: type) { _, newType in
                        guard editing == nil else { return }
                        parent = Self.defaultParentGuid(for: newType, in: accounts)
                    }
                    Picker("Parent", selection: $parent) {
                        Text("No parent (top level)").tag(Guid?.none)
                        ForEach(parentOptions, id: \.guid) { option in
                            Text(String(repeating: "  ", count: option.depth) + option.name)
                                .tag(Guid?.some(option.guid))
                        }
                    }
                }
                Section {
                    TextField("Code", text: $code)
                    TextField("Description", text: $details, axis: .vertical)
                }
                Section {
                    Toggle("Hidden", isOn: $hidden)
                    Toggle("Placeholder", isOn: $placeholder)
                }
                if editing != nil {
                    Section {
                        Button("Export QIF") { exportRegister(extension: "qif") }
                        Button("Export CSV") { exportRegister(extension: "csv") }
                    }
                    Section {
                        Button("Delete account", role: .destructive) {
                            confirmingDelete = true
                        }
                    }
                }
            }
            .navigationTitle(editing == nil ? "New account" : "Edit account")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }
                        .buttonStyle(.glassProminent)
                    .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            .fileExporter(
                isPresented: $exporting,
                document: exportDocument,
                contentType: exportContentType,
                defaultFilename: exportFilename
            ) { _ in
                exportDocument = nil
            }
            .confirmationDialog(
                "Delete this account?",
                isPresented: $confirmingDelete,
                titleVisibility: .visible
            ) {
                Button("Delete", role: .destructive) {
                    guard let editing else { return }
                    Task {
                        if await session.delete(editing) { dismiss() }
                    }
                }
            } message: {
                Text("Accounts with children or postings cannot be deleted.")
            }
        }
    }

    private var parentOptions: [(guid: Guid, name: String, depth: Int)] {
        let excluded = editing.map { descendants(of: $0.guid, in: accounts) } ?? []
        return rows(accounts)
            .filter { !excluded.contains($0.account.guid) }
            .filter { $0.account.accountType != "ROOT" }
            .map { ($0.account.guid, $0.account.name, max(0, $0.depth - 1)) }
    }

    /// GnuCash's own type hierarchy: the top-level category a type always
    /// nests under on a real chart of accounts (e.g. a bank account is
    /// always under Assets, never left at the top level).
    private static func categoryRootType(for type: AccountType) -> AccountType {
        switch type {
        case .asset, .bank, .cash, .receivable: .asset
        case .liability, .credit, .payable: .liability
        case .income: .income
        case .expense: .expense
        case .equity: .equity
        }
    }

    /// The top-level account of the matching category, if the chart has
    /// one -- used to default a new account's parent instead of leaving it
    /// at "No parent" for types that are never really top level.
    private static func defaultParentGuid(for type: AccountType, in accounts: [Account]) -> Guid? {
        let category = categoryRootType(for: type)
        return rows(accounts)
            .first { $0.depth == 0 && AccountType(rawValue: $0.account.accountType) == category }?
            .account.guid
    }

    private func save() {
        let draft = AccountDraft(
            name: name,
            type: type,
            parentGuid: parent,
            code: code,
            description: details,
            hidden: hidden,
            placeholder: placeholder
        )
        Task {
            guard let editing else {
                // A new account, not an edit: `createAccount` (unlike
                // `save`) hands back the guid `onCreated` needs -- see
                // this editor's own doc comment.
                if let guid = await session.createAccount(draft) {
                    onCreated?(guid)
                    dismiss()
                }
                return
            }
            if await session.save(draft, editing: editing) {
                dismiss()
            }
        }
    }

    private func exportRegister(extension fileExtension: String) {
        guard let editing else { return }
        let result = fileExtension == "qif"
            ? session.exportQif(accountGuid: editing.guid)
            : session.exportCsv(accountGuid: editing.guid)
        guard let result else { return }
        exportDocument = RegisterExportDocument(data: result.data)
        exportFilename = result.filename
        exportContentType = UTType(filenameExtension: fileExtension) ?? .plainText
        exporting = true
    }
}

/// Carries a finished QIF or CSV register export to the system document
/// picker -- the actual UTType written is whatever `.fileExporter` is
/// given at the call site, matching `XMLExportDocument`'s precedent.
private struct RegisterExportDocument: FileDocument {
    static var readableContentTypes: [UTType] {
        [UTType(filenameExtension: "qif") ?? .plainText, UTType(filenameExtension: "csv") ?? .commaSeparatedText]
    }

    let data: Data

    init(data: Data) {
        self.data = data
    }

    init(configuration: ReadConfiguration) throws {
        data = configuration.file.regularFileContents ?? Data()
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}

#Preview {
    AccountsView(session: BookSession())
}

/// The "Books" toolbar button's whole interaction surface: a plain sheet,
/// not an iOS `Menu` -- see that `ToolbarItem`'s own doc comment in
/// `AccountsView` for why. Matches the mockup's own plain `.gbtn.glass`
/// "Books" button, which opens a dialog/sheet, never a native dropdown.
/// "New book…"/"Import book…" dismiss this sheet first and hand off to
/// the parent's own existing `sheet`/`showImporter` state, rather than
/// each duplicating `NewBookSheet`/the file importer here.
private struct BookSwitcherSheet: View {
    let session: BookSession
    let onNewBook: () -> Void
    let onImportBook: () -> Void

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                if !session.books.isEmpty {
                    Section {
                        ForEach(session.books, id: \.absoluteString) { url in
                            Button {
                                Task { try? await session.open(url: url) }
                                dismiss()
                            } label: {
                                Label(
                                    url.lastPathComponent,
                                    systemImage: url == session.bookURL
                                        ? "checkmark.circle.fill"
                                        : "building.2"
                                )
                            }
                            .foregroundStyle(.primary)
                        }
                    }
                }
                Section {
                    Button {
                        dismiss()
                        onNewBook()
                    } label: {
                        Label("New book\u{2026}", systemImage: "plus.rectangle.on.folder")
                    }
                    .accessibilityIdentifier("books.new")
                    Button {
                        dismiss()
                        onImportBook()
                    } label: {
                        Label("Import book\u{2026}", systemImage: "square.and.arrow.down")
                    }
                    .accessibilityIdentifier("books.import")
                }
            }
            .navigationTitle("Books")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}

private struct NewBookSheet: View {
    let session: BookSession

    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var template: BookTemplate = BookTemplates.personal
    @State private var currency: BookCurrency = .usd

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Company name", text: $name)
                        .accessibilityIdentifier("newbook.name")
                    Picker("Template", selection: $template) {
                        ForEach(BookTemplates.all) { option in
                            Text(option.name).tag(option)
                        }
                    }
                    Picker("Currency", selection: $currency) {
                        Text("USD").tag(BookCurrency.usd)
                        Text("EUR").tag(BookCurrency.eur)
                        Text("GBP").tag(BookCurrency.gbp)
                    }
                } footer: {
                    Text(template.description)
                }
            }
            .navigationTitle("New book")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Create") {
                        let chosen = name
                        let chosenTemplate = template
                        let chosenCurrency = currency
                        Task {
                            await session.createBook(
                                named: chosen,
                                template: chosenTemplate,
                                currency: chosenCurrency
                            )
                            dismiss()
                        }
                    }
                    .buttonStyle(.glassProminent)
                    .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
    }
}
