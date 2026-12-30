// SPDX-License-Identifier: AGPL-3.0-only
import SwiftUI

import SaldimaCore
import SaldimaPresentation

/// What is waiting, and a way to ask the banks for more.
struct BankCard: View {
    let bank: BankModel
    let pending: Int
    let openReview: () -> Void

    var body: some View {
        if pending > 0 {
            Button(action: openReview) {
                LabeledContent {
                    Image(systemName: "chevron.right").font(.saldimaSmall.weight(.semibold)).accessibilityHidden(true)
                } label: {
                    Label(
                        pending == 1 ? say("1 transaction to review") : say("\(count: pending) transactions to review"),
                        systemImage: "checkmark.circle")
                }
            }
        }
        BankRefreshRow(bank: bank)
    }
}

/// The refresh button, with what it found.
struct BankRefreshRow: View {
    let bank: BankModel

    var body: some View {
        Button {
            Task { await bank.refresh() }
        } label: {
            HStack {
                Label(bank.isRefreshing ? say("Checking your bank\u{2026}") : say("Check bank now"), systemImage: "arrow.clockwise")
                if bank.isRefreshing {
                    Spacer()
                    ProgressView()
                }
            }
        }
        .disabled(bank.isRefreshing)
        .announces(bank.isRefreshing ? nil : bank.outcome.joined(separator: ". "))
        ForEach(bank.outcome, id: \.self) { line in
            Text(line)
                .font(.saldimaNote)
                .foregroundStyle(.secondary)
        }
    }
}
