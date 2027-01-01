// SPDX-License-Identifier: AGPL-3.0-only
import SwiftUI

import SaldimaCore
import SaldimaPresentation

struct TipView: View {
    let model: TipModel

    var body: some View {
        Form {
            Section {
                if let tips = model.tips {
                    if tips.isEmpty { Text("Tips are not available right now.").foregroundStyle(.secondary) }
                    ForEach(tips) { tip in
                        Button { Task { await model.give(tip) } } label: {
                            LabeledContent { Text(tip.price) } label: { Label(tip.name, systemImage: "heart").foregroundStyle(Color.primary) }
                        }
                    }
                } else {
                    ProgressView().frame(maxWidth: .infinity)
                }
            } footer: {
                Text("Saldima is free, with everything in it, without ads and without an account. A tip helps to keep it going. It unlocks nothing.")
            }
            .disabled(model.isWorking)
            if let notice = model.notice { Section { Text(notice) } }
            if model.hasGiven { Section { Label("Thank you for your support!", systemImage: "heart.fill") } }
        }
        .navigationTitle("Support Saldima")
        .navigationBarTitleDisplayMode(.inline)
        .announces(model.notice ?? (model.hasGiven ? say("Thank you for your support!") : nil))
        .task { await model.load() }
    }
}
