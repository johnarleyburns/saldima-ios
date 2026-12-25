// SPDX-License-Identifier: AGPL-3.0-only
import SwiftUI

import SaldimaPresentation

/// Check what was read off the photo, fill in the rest, and save.
struct NewReceiptView: View {
    let app: AppModel
    let session: Session
    @Bindable var model: NewReceiptModel
    @State private var picking: Picking?
    @State private var asksToLeave = false
    @State private var source: PhotoSource?
    @Environment(\.dismiss) private var dismiss

    private enum Picking: Identifiable {
        case category, paidFrom
        var id: Self { self }
    }

    var body: some View {
        NavigationStack {
            Form {
                photo
                if let problem = model.problem {
                    Label(problem, systemImage: "exclamationmark.circle").foregroundStyle(Color.saldimaProblem)
                }
                fields.disabled(model.isUnsure)
            }
            .disabled(model.step != .editing)
            .takesReceiptPhoto(from: $source) { photo, lines in
                Task { await model.take(photo, lines: lines) }
            }
            .navigationTitle("New receipt")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { asksToLeave = true }
                        .disabled(model.step == .saving)
                        .confirmationDialog("Keep this receipt?", isPresented: $asksToLeave) {
                            Button("Keep for later") { dismiss() }
                            Button("Discard", role: .destructive) {
                                Task {
                                    await session.receipts.discardUnfinished()
                                    dismiss()
                                }
                            }
                        }
                }
                ToolbarItem(placement: .confirmationAction) {
                    if model.step == .saving {
                        ProgressView()
                    } else {
                        Button("Save") { Task { await model.save() } }.disabled(!model.canSave)
                    }
                }
            }
        }
        .interactiveDismissDisabled()
        .announces(model.problem)
        .coveredWhenAway(app)
        .onChange(of: model.step) { _, step in
            if step == .saved { dismiss() }
        }
        .sheet(isPresented: Binding(
            get: { if case .asking = model.step { true } else { false } }, set: { if !$0 { model.goBack() } })
        ) {
            MatchView(app: app, model: model)
        }
        .sheet(item: $picking) { what in
            if let book = session.overview.overview {
                switch what {
                case .category:
                    CategoryPicker(app: app, title: "Choose category") {
                        CategoryList.spending(book, search: $0)
                    } choose: {
                        model.category = $0
                    }
                case .paidFrom:
                    CategoryPicker(app: app, title: "Paid from") {
                        CategoryList.paying(book, search: $0)
                    } choose: {
                        model.paidFrom = $0
                    }
                }
            }
        }
    }

    private var photo: some View {
        Section {
            if let data = model.photo, let image = UIImage(data: data) {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
                    .frame(maxWidth: .infinity, maxHeight: 260)
                    .accessibilityLabel("Photo of the receipt")
            }
            ReceiptPhotoMenu(source: $source) {
                Label("Retake", systemImage: "camera")
            }
            .disabled(model.isUnsure)
        }
    }

    @ViewBuilder private var fields: some View {
        Section {
            LabeledContent("Amount") {
                TextField("0.00", text: $model.amount)
                    .keyboardType(.decimalPad)
                    .accessibilityLabel("Amount")
                    .multilineTextAlignment(.trailing)
            }
            LabeledContent("Where") {
                TextField("Shop", text: $model.shop)
                    .accessibilityLabel("Where")
                    .multilineTextAlignment(.trailing)
            }
            if model.date == nil {
                LabeledContent("Date") {
                    Button("Choose") { model.pickedDate = model.latestDate }
                }
            } else {
                DatePicker("Date", selection: $model.pickedDate, displayedComponents: .date)
            }
        } footer: {
            if model.wasRead { Text("Read from the photo on this iPhone. Check before saving.") }
        }
        Section {
            row("Category", model.categoryName) { picking = .category }
            row("Paid from", model.paidFromName) { picking = .paidFrom }
        }
    }

    private func row(_ title: LocalizedStringKey, _ value: String?, pick: @escaping () -> Void) -> some View {
        Button(action: pick) {
            LabeledContent {
                Text(value ?? "Choose").foregroundStyle(value == nil ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
            } label: {
                Text(title).foregroundStyle(Color.primary)
            }
        }
    }
}

/// "Already in your book?"
private struct MatchView: View {
    let app: AppModel
    let model: NewReceiptModel

    var body: some View {
        NavigationStack {
            List {
                if case .asking(let matches) = model.step {
                    ForEach(matches) { match in
                        Section {
                            SaldimaRow(title: match.title, subtitle: match.detail) {
                                EmptyView()
                            } trailing: {
                                Text(match.amount).font(.saldimaAmount)
                            }
                            .accessibilityElement(children: .combine)
                            if match.hasReceipt {
                                Text("It already has a receipt.").font(.callout).foregroundStyle(.secondary)
                            } else {
                                Button("Attach photo to it", systemImage: "link") {
                                    Task { await model.attach(to: match.id) }
                                }
                            }
                        } header: {
                            if match.id == matches.first?.id { Text("This looks like the same purchase.") }
                        }
                    }
                }
                Section {
                    Button("Record as a new purchase", systemImage: "plus") {
                        Task { await model.recordSeparately() }
                    }
                }
            }
            .navigationTitle("Already in your book?")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Back") { model.goBack() }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .coveredWhenAway(app)
    }
}
