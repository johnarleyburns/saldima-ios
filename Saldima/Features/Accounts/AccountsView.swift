// SPDX-License-Identifier: AGPL-3.0-only
import SwiftUI

import SaldimaPresentation

struct AccountsView: View {
    let app: AppModel
    let session: Session
    let openReview: () -> Void
    @State private var showsSettings = false
    @State private var isPicking = false
    @State private var isStarting = false
    @State private var showsStatus = false

    private var model: OverviewModel { session.overview }
    private var books: BooksModel { session.books }

    var body: some View {
        NavigationStack {
            content
                .navigationDestination(for: AccountRow.ID.self) { id in
                    if let account = model.account(id) {
                        ActivityView(app: app, session: session, account: account)
                    }
                }
                .navigationTitle("Accounts")
                .navigationSubtitle(model.bookName ?? "")
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) { bookMenu }
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("Settings", systemImage: "gearshape") { showsSettings = true }
                    }
                }
        }
        .task {
            await model.load()
            await books.load()
        }
        .alert(
            "Not opened",
            isPresented: Binding(get: { books.problem != nil }, set: { if !$0 { books.problem = nil } })
        ) {
            Button("OK") {}
        } message: {
            Text(books.problem ?? "")
        }
        .sheet(isPresented: $showsSettings) { SettingsView(app: app, session: session) }
        .sheet(isPresented: $showsStatus) { UpdateStatusView(app: app, model: model) }
        .picksBook($isPicking, for: app)
        .sheet(isPresented: $isStarting) { NewBookView(app: app) }
        .overlay { if app.isOpening { ProgressView("Reading your book").padding().glassEffect() } }
    }

    private var bookMenu: some View {
        Menu("Books", systemImage: "books.vertical") {
            Picker("Book", selection: Binding(
                get: { books.openId ?? "" },
                set: { id in Task { await books.open(id) } }
            )) {
                ForEach(books.books) { Text($0.name).tag($0.id) }
            }
            Divider()
            Button("Open a GnuCash file", systemImage: "folder") { isPicking = true }
            Button("Start a new book", systemImage: "plus") { isStarting = true }
        }
        .disabled(books.isSwitching)
    }

    @ViewBuilder private var content: some View {
        if let totals = model.totals {
            List {
                if let staleness = model.staleness {
                    Label(staleness, systemImage: model.trouble == .offline ? "wifi.slash" : "exclamationmark.circle")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .listRowBackground(Color.clear)
                }
                Section {
                    StatementCard(statement: totals.balance)
                    Button("More details\u{2026}") { showsStatus = true }
                } header: {
                    Text("Balance sheet")
                } footer: {
                    if let caveat = totals.caveat { Text(caveat) }
                }
                Section("Income statement") { StatementCard(statement: totals.income) }
                if let imbalance = totals.imbalance {
                    Section {
                        LabeledContent {
                            Text(imbalance.amount).font(.saldimaAmount)
                        } label: {
                            Label(imbalance.name, systemImage: "exclamationmark.triangle.fill")
                        }
                        .foregroundStyle(Color.saldimaWarning)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(imbalance.spoken)
                    } footer: {
                        Text("Money that is not in any proper account yet. Open Imbalance under all accounts to see it.")
                    }
                }
                Section {
                    NavigationLink("Show all accounts") { AllAccountsView(model: model) }
                }
                if session.review.hasBank || session.review.pending > 0 {
                    Section { BankCard(bank: session.bank, pending: session.review.pending, openReview: openReview) }
                }
            }
            .announces(model.staleness)
            .refreshable {
                await model.refresh()
                await books.load()
            }
        } else if let trouble = model.trouble {
            TroubleView(trouble: trouble) { await model.refresh() }
        } else {
            ProgressView("Opening your book")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

/// Two lines, a rule, and what they come to.
private struct StatementCard: View {
    let statement: OverviewModel.Statement

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            Text(statement.period).font(.saldimaCaption).foregroundStyle(.secondary)
            ForEach(statement.lines) { row($0, font: .saldimaAmount) }
            Divider()
            row(statement.total, font: .saldimaAmountLarge).fontWeight(.semibold)
        }
        .padding(.vertical, Spacing.xs)
    }

    private func row(_ line: OverviewModel.Line, font: Font) -> some View {
        // Side by side while they fit, and one above the other when not.
        ViewThatFits(in: .horizontal) {
            HStack {
                Text(line.name)
                Spacer(minLength: Spacing.m)
                Text(line.amount).font(font)
            }
            VStack(alignment: .leading) {
                Text(line.name)
                Text(line.amount).font(font)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(line.spoken)
    }
}

/// A whole screen that has nothing to show, and why.
struct TroubleView: View {
    let trouble: LoadTrouble
    let retry: () async -> Void

    var body: some View {
        ContentUnavailableView {
            Label(title, systemImage: trouble == .offline ? "wifi.slash" : "exclamationmark.triangle")
        } description: {
            Text(explanation)
        } actions: {
            switch trouble {
            case .subscriptionNeeded:
                Button("Check again") { Task { await retry() } }
            case .appTooOld:
                EmptyView()
            default:
                Button("Try again") { Task { await retry() } }
                    .mainButton()
            }
        }
    }

    private var title: LocalizedStringKey {
        switch trouble {
        case .offline: "No connection"
        case .serverBusy: "Saldima is not answering"
        case .subscriptionNeeded: "No active subscription"
        case .appTooOld: "Update Saldima"
        case .refused, .unexpected: "Something went wrong"
        }
    }

    private var explanation: String {
        switch trouble {
        case .offline: "This will appear when you are online."
        case .serverBusy: "This is usually over in a minute."
        case .subscriptionNeeded: "Nothing was deleted. Your book is safe, and you can still download it from Settings."
        case .appTooOld: "This version is too old for the server. Get the new one to go on."
        case .refused(let message): message
        case .unexpected: "Please try again. If it keeps happening, update the app."
        }
    }
}
