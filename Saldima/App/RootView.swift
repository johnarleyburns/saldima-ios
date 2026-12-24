// SPDX-License-Identifier: AGPL-3.0-only
import SwiftUI

import SaldimaPresentation

struct RootView: View {
    let model: AppModel
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        content
            .tint(AccentChoice.green.color)
            .overlay {
                if model.isObscured {
                    Rectangle().fill(.background).ignoresSafeArea()
                }
            }
            .onChange(of: scenePhase, initial: true) { _, phase in
                model.sceneChanged(isActive: phase == .active)
            }
    }

    @ViewBuilder private var content: some View {
        switch model.screen {
        case .comingSoon: ComingSoonView(sourceURL: model.sourceURL)
        }
    }
}

private struct ComingSoonView: View {
    let sourceURL: URL

    var body: some View {
        ContentUnavailableView {
            Label("A new Saldima is on its way", systemImage: "books.vertical")
        } description: {
            Text("This app is being rebuilt to work with your book on saldima.com. Until then, use the website.")
        } actions: {
            Link("Open saldima.com", destination: URL(string: "https://saldima.com/signin")!)
                .buttonStyle(.borderedProminent)
            Link("Source code", destination: sourceURL)
                .font(.saldimaCaption)
        }
    }
}
