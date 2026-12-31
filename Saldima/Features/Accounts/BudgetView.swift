// SPDX-License-Identifier: AGPL-3.0-only
import SwiftUI

import SaldimaClient
import SaldimaCore
import SaldimaPresentation

/// What was planned and what is left of it, one period at a time.
struct BudgetView: View {
    let app: AppModel
    let session: Session
    @State private var planning: BudgetModel.Row?
    @State private var isAdding = false
    @State private var form: BudgetForm.Kind?
    @State private var asksToDelete = false
    @State private var fills = false

    private var model: BudgetModel { session.budgets }

    var body: some View {
        List {
            if model.budget != nil {
                Section { period }
                if let problem = model.problem, planning == nil, form == nil {
                    Label(problem, systemImage: "exclamationmark.circle").foregroundStyle(Color.saldimaProblem)
                }
                ForEach(model.sections) { section in
                    Section(section.title) {
                        ForEach(section.rows) { row in
                            Button { planning = row } label: { BudgetRow(row: row) }.buttonStyle(.plain)
                                .accessibilityHint("Changes what is planned")
                        }
                        if section.rows.count > 1 { BudgetRow(row: section.total).fontWeight(.semibold) }
                    }
                }
                if let left = model.leftToPlan {
                    Section {
                        LabeledContent("Left to plan") { Text(left).font(.saldimaAmount) }
                    } footer: {
                        Text("What is planned to come in and has no purpose yet.")
                    }
                }
                if model.isLoaded {
                    Section {
                        Button("Plan another account", systemImage: "plus") { isAdding = true }
                    } footer: {
                        if let caveat = model.caveat { Text(caveat) }
                    }
                }
            }
        }
        .overlay {
            if model.isKnown, !model.isUsed {
                ContentUnavailableView {
                    Label("No budget yet", systemImage: "chart.pie")
                } description: {
                    Text("Plan what comes in and goes out, and see what is left. It can begin with last year's amounts.")
                } actions: {
                    Button("Make a budget") { form = .new }.mainButton()
                }
            } else if !model.isLoaded, model.budget != nil || !model.isKnown {
                if let trouble = model.trouble { TroubleView(trouble: trouble) { await model.load() } } else { ProgressView() }
            }
        }
        .navigationTitle(model.budget?.name ?? say("Budget"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { if model.isUsed { ToolbarItem(placement: .topBarTrailing) { menu } } }
        .refreshable { await model.load() }
        .task { await model.load() }
        .sheet(item: $planning) { PlanAmountView(app: app, model: model, row: $0) }
        .sheet(item: $form) { BudgetForm(app: app, model: model, kind: $0) }
        .sheet(isPresented: $fills) { NavigationStack { FillBudgetForm(model: model, account: nil) { fills = false } }.coveredWhenAway(app) }
        .sheet(isPresented: $isAdding) {
            CategoryPicker(app: app, title: say("Plan another account")) { model.choices(search: $0) } choose: { account in
                // After this sheet is gone.
                Task {
                    try? await Task.sleep(for: .milliseconds(600))
                    planning = model.row(for: account)
                }
            }
        }
        .confirmationDialog("Delete this budget?", isPresented: $asksToDelete, titleVisibility: .visible) {
            Button("Delete", role: .destructive) { Task { await model.delete() } }
        } message: {
            Text("Your transactions stay as they are.")
        }
    }

    private var period: some View {
        HStack {
            Button("Earlier", systemImage: "chevron.left") { Task { await model.choose(period: (model.period ?? 1) - 1) } }
                .disabled(!model.canGoBack)
            Spacer()
            Menu(model.periodTitle) {
                Picker("Period", selection: Binding(get: { model.period }, set: { new in Task { await model.choose(period: new) } })) {
                    Text("Whole budget").tag(Int?.none)
                    ForEach(Array((model.budget?.periods ?? []).indices), id: \.self) { Text(model.title(ofPeriod: $0)).tag(Int?.some($0)) }
                }
            }
            .fontWeight(.semibold)
            Spacer()
            Button("Later", systemImage: "chevron.right") { Task { await model.choose(period: (model.period ?? 0) + 1) } }
                .disabled(!model.canGoOn)
        }
        .labelStyle(.iconOnly)
        .buttonStyle(.borderless)
    }

    private var menu: some View {
        Menu("More", systemImage: "ellipsis") {
            if model.budgets.count > 1 {
                Picker("Budget", selection: Binding(get: { model.budget?.id }, set: { new in if let new { Task { await model.choose(new) } } })) {
                    ForEach(model.budgets) { Text($0.name).tag(Guid?.some($0.id)) }
                }
            }
            Button("Edit\u{2026}", systemImage: "pencil") { form = .change }
            Button("Fill in from the past\u{2026}", systemImage: "clock.arrow.circlepath") { fills = true }
            Button("Copy\u{2026}", systemImage: "plus.square.on.square") { form = .copy }
            Button("New budget\u{2026}", systemImage: "plus") { form = .new }
            Button("Delete\u{2026}", systemImage: "trash", role: .destructive) { asksToDelete = true }
        }
    }
}

private struct BudgetRow: View {
    let row: BudgetModel.Row

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            SaldimaRow(title: row.name, subtitle: row.detail) {
                EmptyView()
            } trailing: {
                // In words too, never by colour alone.
                Text(row.rest).font(.saldimaAmount).foregroundStyle(row.isOver ? Color.saldimaProblem : Color.primary)
            }
            if let share = row.share {
                ProgressView(value: share).tint(row.isOver ? Color.saldimaProblem : Color.saldimaAccent)
            }
            if !row.note.isEmpty { Text(row.note).font(.saldimaCaption).foregroundStyle(.secondary) }
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(row.spoken)
    }
}

/// How much is planned for one account.
private struct PlanAmountView: View {
    let app: AppModel
    let model: BudgetModel
    let row: BudgetModel.Row
    @State private var amount = ""
    @State private var note = ""
    @State private var reach = BudgetModel.Reach.one
    @State private var how = BudgetModel.How.set
    @FocusState private var types: Bool
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                if let problem = model.problem { Label(problem, systemImage: "exclamationmark.circle").foregroundStyle(Color.saldimaProblem) }
                Section {
                    Picker("What to do", selection: $how) { ForEach(BudgetModel.How.allCases, id: \.self) { Text($0.title) } }
                    LabeledContent(how == .percent ? say("Percent") : how == .add ? say("Amount") : model.plannedTitle(row)) {
                        TextField(how == .percent ? "5" : AmountText.zero, text: $amount).keyboardType(how == .set ? .decimalPad : .numbersAndPunctuation).focused($types).multilineTextAlignment(.trailing)
                    }
                    if model.period != nil {
                        Picker("For", selection: $reach) {
                            ForEach(BudgetModel.Reach.allCases, id: \.self) { Text($0.title) }
                        }
                    }
                } header: {
                    Text(model.periodTitle)
                } footer: {
                    Text(how != .set ? say("A minus makes it less.") : model.period == nil ? say("Each period gets this amount.") : say("Leave it empty to plan nothing."))
                }
                if model.period != nil, how == .set { Section { TextField("Notes", text: $note, axis: .vertical) } }
                Section { NavigationLink("Fill in from the past\u{2026}") { FillBudgetForm(model: model, account: row) { dismiss() } } }
            }
            .disabled(model.isWorking)
            .navigationTitle(row.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { Task { if await save() { dismiss() } } }.disabled(model.isWorking)
                }
            }
        }
        .announces(model.problem)
        .coveredWhenAway(app)
        .onAppear {
            model.problem = nil
            // What a whole budget adds up to is not what each period gets.
            amount = model.period == nil ? "" : model.planned(row)
            (note, types) = (row.note, true)
        }
        // An amount is not a change of it.
        .onChange(of: how) { amount = how == .set && model.period != nil ? model.planned(row) : "" }
    }

    private func save() async -> Bool {
        how == .set ? await model.plan(amount, note: note, for: row.id, reach) : await model.change(amount, how: how, for: row.id, reach)
    }
}

/// Plans what happened before. For one account, or for all that is earned and spent.
private struct FillBudgetForm: View {
    let model: BudgetModel
    let account: BudgetModel.Row?
    let onDone: () -> Void
    @State private var from = Date.now
    @State private var isEven = false
    @State private var digits: Int?

    var body: some View {
        Form {
            if let problem = model.problem { Label(problem, systemImage: "exclamationmark.circle").foregroundStyle(Color.saldimaProblem) }
            Section {
                DatePicker("From", selection: $from, displayedComponents: .date)
                Toggle("Each period the same", isOn: $isEven)
                Picker("Round to", selection: $digits) {
                    Text("The cent").tag(Int?.none)
                    Text("One digit").tag(Int?.some(1))
                    Text("Two digits").tag(Int?.some(2))
                    Text("Three digits").tag(Int?.some(3))
                }
            } footer: {
                Text("What happened from this day on becomes the plan, period by period, instead of what is planned now. Accounts in which nothing happened keep their plan. Two digits make 950 of 947.")
            }
        }
        .disabled(model.isWorking)
        .navigationTitle(account?.name ?? say("Fill in from the past"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if account == nil { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { onDone() } } }
            ToolbarItem(placement: .confirmationAction) {
                Button("Fill in") { Task { if await model.fill(account?.id, from: from, isEven: isEven, digits: digits) { onDone() } } }.disabled(model.isWorking)
            }
        }
        .announces(model.problem)
        .onAppear { (model.problem, from) = (nil, model.usualPast) }
    }
}

struct BudgetForm: View {
    enum Kind: Identifiable {
        case new, change, copy
        var id: Self { self }
    }

    let app: AppModel
    let model: BudgetModel
    let kind: Kind
    @State private var title = ""
    @State private var notes = ""
    @State private var first = Date.now
    @State private var step = CreateBudget.Step.month
    @State private var count = 12
    @State private var start = CreateBudget.Start.lastYear
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                if let problem = model.problem { Label(problem, systemImage: "exclamationmark.circle").foregroundStyle(Color.saldimaProblem) }
                Section {
                    TextField("Name", text: $title)
                    if kind == .change { TextField("Notes", text: $notes, axis: .vertical) }
                }
                Section {
                    DatePicker("Starts", selection: $first, displayedComponents: .date)
                    if kind == .new || kind == .change && model.budget?.step != nil {
                        Picker("Each period", selection: $step) {
                            Text("Week").tag(CreateBudget.Step.week)
                            Text("Two weeks").tag(CreateBudget.Step.twoWeeks)
                            Text("Month").tag(CreateBudget.Step.month)
                            Text("Quarter").tag(CreateBudget.Step.quarter)
                            Text("Year").tag(CreateBudget.Step.year)
                        }
                    }
                    Stepper(count == 1 ? say("1 period") : say("\(count: count) periods"), value: $count, in: 1...60)
                }
                if kind == .new {
                    Section {
                        Picker("Begin with", selection: $start) {
                            Text("Last year's amounts").tag(CreateBudget.Start.lastYear)
                            Text("Last year's average").tag(CreateBudget.Start.lastYearEven)
                            Text("Nothing").tag(CreateBudget.Start.empty)
                        }
                    } footer: {
                        Text("What you earned and spent one year earlier. You can change every amount afterwards.")
                    }
                }
            }
            .disabled(model.isWorking)
            .navigationTitle(kind == .change ? say("Edit") : say("New budget"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { Task { if await save() { dismiss() } } }
                        .disabled(model.isWorking || title.allSatisfy(\.isWhitespace))
                }
            }
        }
        .announces(model.problem)
        .coveredWhenAway(app)
        .onAppear {
            model.problem = nil
            if kind == .change, let budget = model.budget {
                (title, notes, count, first, step) = (budget.name, budget.notes, budget.periods.count, model.firstDate, budget.step ?? .month)
            } else if kind == .copy, let budget = model.budget {
                (title, first, count) = (model.next.title, model.next.first, budget.periods.count)
            } else {
                (title, first) = (model.usualTitle, model.usualStart)
            }
        }
    }

    private func save() async -> Bool {
        switch kind {
        case .new: await model.create(title, first: first, step: step, count: count, start: start)
        case .copy: await model.create(title, first: first, step: step, count: count, start: .empty, copied: model.budget?.id)
        case .change: await model.change(title, notes: notes, first: first, step: model.budget?.step == nil ? nil : step, count: count)
        }
    }
}
