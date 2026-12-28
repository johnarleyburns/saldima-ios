// SPDX-License-Identifier: AGPL-3.0-only
import SwiftUI

import SaldimaClient
import SaldimaCore
import SaldimaPresentation

/// What can be chosen for a report that lists transactions. What is seldom needed stays folded.
struct LedgerOptions: View {
    let accounts: [Overview.Account]
    @Binding var choices: LedgerChoices

    var body: some View {
        Section {
            chooser(say("Accounts"), $choices.accounts, usual: say("Usual", about: "accounts of a report"))
            Toggle("Other sides of each transaction", isOn: $choices.hasOtherSides)
            Toggle("Only the totals", isOn: $choices.hasOnlyTotals)
            Toggle("Totals side by side", isOn: $choices.hasSummary)
            Toggle("Grand total", isOn: $choices.hasGrandTotal)
        }
        order(say("First in order of"), $choices.first, not: choices.second.key)
        order(say("Then in order of"), $choices.second, not: choices.first.key)
        Section {
            DisclosureGroup("Details") {
                ForEach(LedgerChoices.Column.allCases) { column in
                    Toggle(ReportModel.name(of: column), isOn: Binding(get: { choices.columns.contains(column) }, set: { isOn in
                        if isOn { choices.columns.insert(column) } else { choices.columns.remove(column) }
                    }))
                }
                Toggle("Full account names", isOn: $choices.hasFullNames)
                Toggle("Account codes", isOn: $choices.hasCodes)
                Toggle("Debit and credit on paper", isOn: $choices.hasDebitAndCredit)
                Picker("Signs", selection: $choices.signs) {
                    Text("Debts, income and equity turned").tag(LedgerChoices.Signs.creditAccounts)
                    Text("Income and expenses turned").tag(LedgerChoices.Signs.incomeAndExpenses)
                    Text("As in the book").tag(LedgerChoices.Signs.asInTheBook)
                }
            }
        }
        Section {
            DisclosureGroup("Only some transactions") {
                Picker("Reconciled or not", selection: $choices.state) {
                    Text("All").tag(LedgerChoices.State?.none)
                    ForEach(LedgerChoices.State.allCases) { Text(ReportModel.name(of: $0)).tag(LedgerChoices.State?.some($0)) }
                }
                which(say("Voided"), $choices.voids)
                which(say("Closing entries"), $choices.closing)
                Picker("Days are those of", selection: $choices.day) {
                    Text("The transaction").tag(LedgerChoices.DayKind.posted)
                    Text("Reconciling").tag(LedgerChoices.DayKind.reconciled)
                    Text("Entering").tag(LedgerChoices.DayKind.entered)
                }
                chooser(say("Other side is one of"), $choices.with, usual: say("Any", about: "accounts"))
                chooser(say("Other side is none of"), $choices.without, usual: say("None"))
            }
            DisclosureGroup("Words in the transaction") { search($choices.search) }
            DisclosureGroup("Words in the account's name") { search($choices.accountSearch) }
        }
    }

    private func chooser(_ title: String, _ chosen: Binding<Set<Guid>?>, usual: String) -> some View {
        NavigationLink {
            ReportAccountsView(accounts: accounts, chosen: chosen)
        } label: {
            LabeledContent(title, value: chosen.wrappedValue.map { "\($0.count)" } ?? usual)
        }
    }

    private func order(_ title: String, _ sort: Binding<LedgerChoices.Sort>, not other: LedgerChoices.Key) -> some View {
        Section {
            Picker(title, selection: sort.key) {
                ForEach(LedgerChoices.Key.allCases.filter { $0 != other || $0 == .none }) { Text(ReportModel.name(of: $0)).tag($0) }
            }
            if sort.wrappedValue.key != .none { Toggle("Last ones first", isOn: sort.isDescending) }
            if sort.wrappedValue.key.isDate {
                Picker("Subtotal for each", selection: sort.period) {
                    ForEach(LedgerChoices.Period.allCases) { Text(ReportModel.name(of: $0)).tag($0) }
                }
            } else if sort.wrappedValue.key.makesGroups {
                Toggle("Subtotals", isOn: sort.hasSubtotals)
            }
        }
    }

    private func which(_ title: String, _ which: Binding<LedgerChoices.Which>) -> some View {
        Picker(title, selection: which) {
            Text("Leave out").tag(LedgerChoices.Which.without)
            Text("Only these").tag(LedgerChoices.Which.only)
            Text("Include").tag(LedgerChoices.Which.with)
        }
    }

    @ViewBuilder private func search(_ search: Binding<LedgerChoices.Search>) -> some View {
        TextField("Words to look for", text: search.text).textInputAutocapitalization(.never).autocorrectionDisabled()
        Toggle("Leave out what has them", isOn: search.excludes)
        Toggle("Capitals count", isOn: Binding(get: { !search.wrappedValue.ignoresCase }, set: { search.wrappedValue.ignoresCase = !$0 }))
        Toggle("Regular expression", isOn: search.isRegularExpression)
    }
}
