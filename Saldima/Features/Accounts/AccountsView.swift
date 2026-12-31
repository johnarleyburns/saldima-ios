// SPDX-License-Identifier: AGPL-3.0-only
import SwiftUI

import SaldimaCore
import SaldimaPresentation

struct AccountsView: View {
    let app: AppModel
    let session: Session
    let openReview: () -> Void
    @State private var showsSettings = false
    @State private var isPicking = false
    @State private var isStarting = false
    @State private var showsQuotes = false
    @State private var showsStatus = false
    @State private var entry: EntryModel?
    @State private var linking: ConnectBankModel?

    private var model: OverviewModel { session.overview }
    private var books: BooksModel { session.books }

    var body: some View {
        NavigationStack {
            content
                .opensRoutes(app: app, session: session)
                .navigationTitle("Accounts")
                .navigationSubtitle(model.bookName ?? "")
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) { bookMenu }
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("New entry", systemImage: "plus") { entry = session.newEntry() }
                            .disabled(model.overview == nil)
                    }
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("Settings", systemImage: "gearshape") { showsSettings = true }
                    }
                }
        }
        .task {
            await model.load()
            await books.load()
            await session.business.load()
            await session.plans.load()
            await session.budgets.load()
        }
        // Shares that were just entered can have no price yet.
        .task(id: model.overview) { await session.quotes.load() }
        .alert(
            "Not opened",
            isPresented: Binding(get: { books.problem != nil }, set: { if !$0 { books.problem = nil } })
        ) {
            Button("OK") {}
        } message: {
            Text(books.problem ?? "")
        }
        .sheet(item: $entry) { EntryView(app: app, model: $0) }
        .sheet(isPresented: $showsSettings) { SettingsView(app: app, session: session) }
        .sheet(isPresented: $showsStatus) { UpdateStatusView(app: app, model: model) }
        .picksBook($isPicking, for: app)
        .offersToKeepInStep(app.link)
        // One question at a time.
        .onChange(of: asksForBank, initial: true) { _, asks in
            guard asks, let book = model.overview?.book.id else { return }
            app.bankOffer.seen(in: book)
            linking = session.bank.connecting()
        }
        .sheet(item: $linking) { connecting in
            ConnectBankView(app: app, model: connecting, talk: session.talk, isOffer: true) {
                if let book = model.overview?.book.id { app.bankOffer.notNow(in: book) }
            }
        }
        .sheet(isPresented: $showsQuotes) {
            NavigationStack {
                OnlinePricesView(model: session.quotes)
                    .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { showsQuotes = false } } }
            }
            .coveredWhenAway(app)
        }
        .sheet(isPresented: $isStarting) { NewBookView(app: app) }
        .overlay { if app.isOpening { ProgressView("Reading your book").padding().glassEffect() } }
    }

    private var asksForBank: Bool {
        app.bankOffer.place(in: model.overview) == .sheet && app.link.offer == nil && !app.isOpening && books.problem == nil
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
            Button("Open a GnuCash file or backup", systemImage: "folder") { isPicking = true }
            Button("Start a new book", systemImage: "plus") { isStarting = true }
        }
        .disabled(books.isSwitching)
    }

    @ViewBuilder private var content: some View {
        if let totals = model.totals {
            List {
                if let staleness = model.staleness {
                    Label(staleness, systemImage: model.trouble == .offline ? "wifi.slash" : "exclamationmark.circle")
                        .font(.saldimaNote)
                        .foregroundStyle(.secondary)
                        .listRowBackground(Color.clear)
                }
                // One suggestion at a time, so that the figures stay in sight.
                let offersBank = app.bankOffer.place(in: model.overview) == .card
                if offersBank, let book = model.overview?.book.id {
                    Section {
                        BankOfferCard { linking = session.bank.connecting() } notNow: { app.bankOffer.notNow(in: book) }
                    }
                }
                if let question = app.link.question {
                    FileLinkQuestion(link: app.link, question: question)
                } else if let problem = app.link.problem {
                    Section { Label(problem, systemImage: "exclamationmark.circle").font(.saldimaNote).foregroundStyle(.secondary) }
                }
                if let advice = app.backup.advice, !(offersBank && advice == .offer) {
                    Section { BackupCard(backup: app.backup, advice: advice) }
                } else if !offersBank, let offer = session.quotes.offer {
                    Section { QuotesCard(offer: offer, turnOn: { showsQuotes = true }, model: session.quotes) }
                }
                Section {
                    NavigationLink(value: Route.statement(.balanceSheet)) { StatementCard(statement: totals.balance) }
                } header: {
                    Text("Balance sheet")
                } footer: {
                    if let caveat = totals.caveat { Text(caveat) }
                }
                Section("Income statement") {
                    NavigationLink(value: Route.statement(.income)) { StatementCard(statement: totals.income) }
                }
                if !totals.unplaced.isEmpty {
                    Section {
                        ForEach(totals.unplaced) { unplaced in
                            NavigationLink(value: Route.account(unplaced.id)) {
                                LabeledContent {
                                    Text(unplaced.line.amount).font(.saldimaAmount)
                                } label: {
                                    Label(unplaced.line.name, systemImage: "exclamationmark.triangle.fill")
                                }
                                .foregroundStyle(Color.saldimaWarning)
                                .accessibilityElement(children: .ignore)
                                .accessibilityLabel(unplaced.line.spoken)
                            }
                        }
                    } footer: {
                        Text("Money that is not in any proper account yet. Tap to see it.")
                    }
                }
                if let update = model.update {
                    Section {
                        Button { showsStatus = true } label: {
                            VStack(alignment: .leading, spacing: Spacing.xxs) {
                                Text(update.book)
                                if let bank = update.bank { Text(bank).font(.saldimaCaption).foregroundStyle(.secondary) }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityHint("Shows how current each account is")
                    }
                }
                Section {
                    NavigationLink("Show all accounts", value: Route.allAccounts)
                    NavigationLink("Reports", value: Route.reports)
                }
                if session.business.isUsed {
                    Section {
                        NavigationLink(value: Route.invoices) {
                            SaldimaRow(title: say("Invoices and bills"), subtitle: session.business.summary) {
                                EmptyView()
                            } trailing: {
                                EmptyView()
                            }
                        }
                    }
                }
                if session.plans.isUsed {
                    Section {
                        NavigationLink(value: Route.plans) {
                            SaldimaRow(title: say("Scheduled"), subtitle: session.plans.summary) {
                                EmptyView()
                            } trailing: {
                                EmptyView()
                            }
                        }
                    }
                }
                if session.budgets.isUsed {
                    Section {
                        NavigationLink(value: Route.budget) {
                            SaldimaRow(title: say("Budget"), subtitle: session.budgets.summary) {
                                EmptyView()
                            } trailing: {
                                EmptyView()
                            }
                        }
                    }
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

/// Keeps the place for whoever went off to get a token.
private struct BankOfferCard: View {
    let link: () -> Void
    let notNow: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            Label("Link your bank account", systemImage: "building.columns.fill").font(.saldimaTitle)
            Text("New transactions then come in by themselves, ready to check and file.").foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
        Button("Link my bank", action: link)
        Button("Not now", action: notNow)
    }
}

/// Only for a book with shares whose prices are missing or old.
private struct QuotesCard: View {
    let offer: QuotesModel.Offer
    let turnOn: () -> Void
    let model: QuotesModel

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            Label(offer.title, systemImage: "chart.line.uptrend.xyaxis").font(.saldimaTitle)
            Text(model.problem ?? offer.text).foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
        if offer.canGet {
            Button("Check prices now") { Task { await model.get() } }
        } else {
            Button("Check prices online", action: turnOn)
        }
        Button("Not now") { model.notNow() }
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
            Button("Try again") { Task { await retry() } }
                .mainButton()
        }
    }

    private var title: String {
        switch trouble {
        case .offline: say("No connection")
        case .serverBusy: say("Saldima is not answering")
        case .refused, .unexpected: say("Something went wrong")
        }
    }

    private var explanation: String {
        switch trouble {
        case .offline: say("This will appear when you are online.")
        case .serverBusy: say("This is usually over in a minute.")
        case .refused(let message): message
        case .unexpected: say("Please try again. If it keeps happening, update the app.")
        }
    }
}
