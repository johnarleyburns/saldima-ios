// SPDX-License-Identifier: AGPL-3.0-only
import SwiftUI
import UniformTypeIdentifiers

import SaldimaCore
import SaldimaPresentation

struct SettingsView: View {
    let app: AppModel
    let session: Session
    @Environment(\.dismiss) private var dismiss
    @AppStorage(ThemeKeys.appearance) private var appearance = AppearanceChoice.system
    @AppStorage(SettingsKeys.lockDelay) private var lockDelay = LockDelay.standard
    @State private var asksToRemove = false
    @State private var problem: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Lock", selection: $lockDelay) {
                        ForEach(LockDelay.allCases, id: \.self) { Text($0.name).tag($0) }
                    }
                    Picker("Appearance", selection: $appearance) {
                        ForEach(AppearanceChoice.allCases) { Text($0.name).tag($0) }
                    }
                }
                .roomyPickers()
                Section {
                    NavigationLink {
                        LinkedBanksView(app: app, bank: session.bank, talk: session.talk)
                    } label: {
                        LabeledContent("Linked banks", value: "\(session.overview.overview?.bank.links ?? 0)")
                    }
                } footer: {
                    Text("Saldima asks your bank service only when you tap Check bank now or link a bank.")
                }
                Section {
                    NavigationLink("Invoices and bills") { InvoicesView(app: app, model: session.business) }
                    NavigationLink("Scheduled") { PlansView(app: app, session: session) }
                    NavigationLink("Budget") { BudgetView(app: app, session: session) }
                    NavigationLink("Close a year") { YearClosingView(app: app, session: session) }
                    // Only a book with other currencies or shares has any use for them.
                    if session.prices.isUsed { NavigationLink("Prices") { PricesView(app: app, model: session.prices, quotes: session.quotes) } }
                }
                Section {
                    NavigationLink {
                        AssistantView(model: app.assistant)
                    } label: {
                        LabeledContent("Assistant", value: app.assistant.service?.name ?? say("Off"))
                    }
                }
                Section {
                    NavigationLink {
                        BackupView(backup: app.backup)
                    } label: {
                        LabeledContent("Backup", value: app.backup.folderName ?? say("Off"))
                    }
                    NavigationLink {
                        FileLinkView(link: app.link)
                    } label: {
                        LabeledContent("GnuCash file", value: app.link.fileName ?? say("Off"))
                    }
                }
                Section {
                    CopyBookButton(session: session)
                    NavigationLink(Feature.check.title) { CheckBookView(app: app, session: session) }
                    Button("Remove this book\u{2026}", role: .destructive) { asksToRemove = true }
                        .confirmationDialog(
                            say("Remove \(bookName) from this iPhone?"), isPresented: $asksToRemove, titleVisibility: .visible
                        ) {
                            Button("Remove", role: .destructive) {
                                Task { problem = await app.removeOpenBook() }
                            }
                        } message: {
                            Text("The book, its receipts and its earlier versions are deleted. This cannot be undone. Save a copy first if you may need it.")
                        }
                    if let problem { Text(problem).font(.saldimaNote).foregroundStyle(Color.saldimaProblem) }
                } header: {
                    Text(bookName)
                } footer: {
                    Text("The copy is a zip file with the GnuCash file, your receipts, your statements and your list of bank transactions. It is not locked, so keep it somewhere safe.")
                }
                Section {
                } footer: {
                    VStack(alignment: .leading, spacing: Spacing.xs) {
                        Text(say("Version \(version)"))
                        Link("Source code", destination: app.sourceURL)
                        Link("Privacy", destination: URL(string: "https://johnarleyburns.github.io/saldima-ios/privacy.html")!)
                    }
                    .padding(.top, Spacing.m)
                }
            }
            .task { await session.prices.load() }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .tint(Color.saldimaAccent)
        .coveredWhenAway(app)
        .announces(problem)
        .onChange(of: lockDelay) { _, delay in app.lock.delay = delay }
    }

    private var bookName: String { session.overview.bookName ?? say("This book") }

    private var version: String {
        let info = Bundle.main.infoDictionary
        let number = info?["CFBundleShortVersionString"] as? String ?? ""
        let build = info?["CFBundleVersion"] as? String ?? ""
        return "\(number) (\(build))"
    }
}

private extension LockDelay {
    var name: String {
        switch self {
        case .immediately: say("Immediately")
        case .oneMinute: say("After 1 minute")
        case .fiveMinutes: say("After 5 minutes")
        case .fifteenMinutes: say("After 15 minutes")
        }
    }
}
