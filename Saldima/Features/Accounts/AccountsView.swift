// SPDX-License-Identifier: AGPL-3.0-only
import SwiftUI

import SaldimaPresentation

struct AccountsView: View {
    let app: AppModel
    let session: Session
    @State private var showsSettings = false
    @State private var addsBook = false

    private var model: OverviewModel { session.overview }
    private var books: BooksModel { session.books }

    var body: some View {
        NavigationStack {
            content
                .navigationDestination(for: AccountRow.ID.self) { id in
                    if let account = model.account(id) {
                        ActivityView(session: session, account: account)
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
            "Still in \(model.bookName ?? "the same book")",
            isPresented: Binding(get: { books.problem != nil }, set: { if !$0 { books.problem = nil } })
        ) {
            Button("OK") {}
        } message: {
            Text(books.problem ?? "")
        }
        .sheet(isPresented: $showsSettings) { SettingsView(app: app) }
        .sheet(isPresented: $addsBook) {
            AddBookView(books: books, currency: model.overview?.book.currency ?? "USD")
        }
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
            Button("Add a book", systemImage: "plus") { addsBook = true }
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
                Section { TotalsCard(totals: totals) }
                Section {
                    VStack(spacing: Spacing.xs) {
                        ForEach(model.dates) { fact in
                            LabeledContent(fact.label, value: fact.value)
                                .accessibilityElement(children: .combine)
                        }
                    }
                    .font(.saldimaCaption)
                }
                ForEach(model.accounts.sections) { section in
                    Section(section.title) {
                        ForEach(section.rows) { row in
                            NavigationLink(value: row.id) { AccountRowView(row: row) }
                        }
                    }
                }
                if model.accounts.leavesSomeOut {
                    Button(model.showsAll ? "Show fewer accounts" : "Show all accounts") {
                        withAnimation { model.showsAll.toggle() }
                    }
                }
            }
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

private struct TotalsCard: View {
    let totals: OverviewModel.Totals

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.m) {
            Figure("Net worth", totals.netWorth, font: .saldimaAmountHero)
            // Side by side while they fit, and one above the other when not.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: Spacing.xl) { parts }
                VStack(alignment: .leading, spacing: Spacing.s) { parts }
            }
            if let caveat = totals.caveat {
                Text(caveat).font(.saldimaCaption).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, Spacing.xs)
    }

    @ViewBuilder private var parts: some View {
        Figure("Assets", totals.assets, font: .saldimaAmount)
        Figure("You owe", totals.owed, font: .saldimaAmount)
    }

    private struct Figure: View {
        let title: LocalizedStringKey
        let amount: String
        let font: Font

        init(_ title: LocalizedStringKey, _ amount: String, font: Font) {
            self.title = title
            self.amount = amount
            self.font = font
        }

        var body: some View {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.saldimaCaption).foregroundStyle(.secondary)
                Text(amount).font(font).minimumScaleFactor(0.6)
            }
            .accessibilityElement(children: .combine)
        }
    }
}

private struct AccountRowView: View {
    let row: AccountRow

    var body: some View {
        SaldimaRow(
            title: row.name,
            subtitle: [row.note, row.dates].compactMap(\.self).joined(separator: "\n").nilIfEmpty,
            depth: row.depth
        ) {
            EmptyView()
        } trailing: {
            Text(row.amount).font(.saldimaAmount)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(row.spoken)
    }
}

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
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
                Link("Open saldima.com", destination: URL(string: "https://saldima.com/signin")!)
                    .buttonStyle(.borderedProminent)
                Button("Check again") { Task { await retry() } }
            case .appTooOld:
                EmptyView()
            default:
                Button("Try again") { Task { await retry() } }
                    .buttonStyle(.borderedProminent)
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
        case .subscriptionNeeded: "Nothing was deleted. Your book is safe on saldima.com."
        case .appTooOld: "This version is too old for the server. Get the new one to go on."
        case .refused(let message): message
        case .unexpected: "Please try again. If it keeps happening, update the app."
        }
    }
}
