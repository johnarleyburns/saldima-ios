// SPDX-License-Identifier: AGPL-3.0-only
import SwiftUI

import SaldimaCore
import SaldimaPresentation

/// One transaction: where the money went, and the receipt.
struct TransactionView: View {
    let app: AppModel
    let session: Session
    @State var model: TransactionModel
    @State private var source: PhotoSource?
    @State private var entry: EntryModel?
    @State private var asksToDelete = false
    @State private var asksToVoid = false
    @State private var reason = ""
    @State private var checks: CheckModel?
    @State private var asksForLink = false
    @State private var link = ""
    @State private var asksToReverse = false
    @State private var showsPaper = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        List {
            Section("Where it went") {
                if model.transaction != nil {
                    ForEach(model.splits) { split in
                        SaldimaRow(title: split.account, subtitle: split.note) {
                            EmptyView()
                        } trailing: {
                            Text(split.amount).font(.saldimaAmount)
                        }
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(split.spoken)
                    }
                } else if let trouble = model.trouble {
                    TroubleView(trouble: trouble) { await model.load() }
                } else {
                    ProgressView().frame(maxWidth: .infinity)
                }
            }
            if !model.extras.isEmpty {
                Section {
                    ForEach(model.extras) { LabeledContent($0.label, value: $0.value) }
                }
            }
            if let paper = model.paper {
                Section { Button(paper.title, systemImage: "doc.text") { showsPaper = true } }
            }
            if let other = model.reversal, let day = model.reversalText {
                Section { NavigationLink(value: Route.transaction(other)) { LabeledContent("Reversed", value: day) } }
            }
            if let page = model.page {
                Section("Linked document") { Link(page.host() ?? page.absoluteString, destination: page) }
            } else if let file = model.linkedFile {
                Section { LabeledContent("Linked document", value: file) } footer: { Text("This file is on a computer. Desktop GnuCash can open it.") }
            }
            Section("Receipt") {
                if model.receipt != .none { receipt }
                if let problem = model.attachProblem {
                    Text(problem).foregroundStyle(.secondary)
                    Button("Send the photo again") { Task { await model.sendAgain() } }
                }
                if model.isAttaching {
                    LabeledContent("Saving the photo") { ProgressView() }
                } else {
                    ReceiptPhotoMenu(source: $source) {
                        Label(model.receipt == .none ? say("Add photo") : say("Replace photo"), systemImage: "camera")
                    }
                }
            }
            if let problem = model.changeProblem {
                Section { Text(problem).foregroundStyle(Color.saldimaProblem) }
            } else if model.isVoided {
                Section { Text("This transaction is voided, so it counts for nothing.").foregroundStyle(.secondary) }
            } else if model.transaction != nil, !model.canChange {
                Section { Text("GnuCash has locked this transaction, so it cannot be changed.").foregroundStyle(.secondary) }
            }
        }
        .toolbar {
            if model.canChange {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Edit") { entry = session.entry(changing: model) }
                }
            }
            if model.transaction != nil {
                ToolbarItem(placement: .topBarTrailing) { more }
            }
        }
        .confirmationDialog("Delete this transaction?", isPresented: $asksToDelete, titleVisibility: .visible) {
            Button("Delete", role: .destructive) {
                Task { if await model.delete() { dismiss() } }
            }
        } message: {
            Text(model.deleteWarning)
        }
        .alert("Void this transaction?", isPresented: $asksToVoid) {
            TextField("Reason", text: $reason)
            Button("Void") { Task { await model.void(because: reason) } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("It stays in the book and counts for nothing. You can take this back.")
        }
        .alert("Link to a web page", isPresented: $asksForLink) {
            TextField("https://", text: $link).textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL)
            Button("Save") { Task { await model.link(to: link) } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("An invoice or a contract that you keep online, for example.")
        }
        .sheet(item: $entry) { EntryView(app: app, model: $0) }
        .sheet(isPresented: $asksToReverse) { ReverseView(app: app, model: model) }
        .sheet(isPresented: $showsPaper) {
            if let paper = model.paper {
                DocumentView(app: app, model: session.business, id: paper.id).task { if session.business.document(paper.id) == nil { await session.business.load() } }
            }
        }
        .sheet(item: $checks) { ChecksView(app: app, model: $0) }
        .takesReceiptPhoto(from: $source) { photo, _ in
            Task { await model.attach(photo) }
        }
        .navigationTitle(model.title)
        .announces(model.attachProblem)
        .announces(model.changeProblem)
        .navigationSubtitle(model.summary)
        .task { await model.load() }
    }

    private var more: some View {
        Menu("More", systemImage: "ellipsis") {
            if model.isVoided {
                Button("Unvoid", systemImage: "arrow.uturn.backward") { Task { await model.unvoid() } }
            } else {
                Button("Copy", systemImage: "plus.square.on.square") { entry = session.copy(of: model) }
                Button("Repeat\u{2026}", systemImage: "repeat") { entry = session.plan(like: model) }
                Button("Print check", systemImage: "printer") { checks = session.checks(for: model.id) }
            }
            if model.canReverse { Button("Reverse\u{2026}", systemImage: "arrow.left.arrow.right") { asksToReverse = true } }
            if model.canLink {
                Button("Link to a web page", systemImage: "link") { (link, asksForLink) = (model.page?.absoluteString ?? "", true) }
                if model.page != nil || model.linkedFile != nil { Button("Remove the link", systemImage: "xmark") { Task { await model.link(to: "") } } }
            }
            if model.canChange {
                Button("Void\u{2026}", systemImage: "nosign") { (reason, asksToVoid) = ("", true) }
                Button("Delete\u{2026}", systemImage: "trash", role: .destructive) { asksToDelete = true }
            }
        }
        .disabled(model.isChanging)
    }

    @ViewBuilder private var receipt: some View {
        switch model.receipt {
        case .none:
            EmptyView()
        case .loading:
            ProgressView().frame(maxWidth: .infinity, minHeight: 120)
        case .shown(let data):
            if let picture = UIImage(data: data) {
                Image(uiImage: picture)
                    .resizable()
                    .scaledToFit()
                    .frame(maxWidth: .infinity)
                    .listRowInsets(EdgeInsets())
                    .accessibilityLabel("Photo of the receipt")
            } else {
                Text("This picture cannot be shown here.")
                    .foregroundStyle(.secondary)
            }
        case .failed(let reason):
            Text(reason).foregroundStyle(.secondary)
            Button("Try again") { Task { await model.loadReceipt() } }
        }
    }
}

/// On which day the other way round counts.
private struct ReverseView: View {
    let app: AppModel
    let model: TransactionModel
    @State private var day = Date()
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                if let problem = model.changeProblem {
                    Label(problem, systemImage: "exclamationmark.circle").foregroundStyle(Color.saldimaProblem)
                }
                Section {
                    DatePicker("Date", selection: $day, displayedComponents: .date)
                } footer: {
                    Text("A new entry with the same amounts the other way round. This one stays as it is.")
                }
            }
            .disabled(model.isChanging)
            .navigationTitle("Reverse")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        Task {
                            await model.reverse(on: day)
                            if model.changeProblem == nil { dismiss() }
                        }
                    }
                }
            }
        }
        .announces(model.changeProblem)
        .coveredWhenAway(app)
        .presentationDetents([.medium])
    }
}
