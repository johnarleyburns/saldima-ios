// SPDX-License-Identifier: AGPL-3.0-only
import SwiftUI

import SaldimaPresentation

struct RootView: View {
    let model: AppModel
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        content
            .tint(AccentChoice.green.color)
            .coveredWhenAway(model)
            .task { await model.start() }
            .onChange(of: scenePhase) { _, phase in
                let scene: LockController.Scene = switch phase {
                case .active: .active
                case .background: .background
                default: .inactive
                }
                Task { await model.sceneChanged(to: scene) }
            }
    }

    @ViewBuilder private var content: some View {
        switch model.screen {
        case .blank: Cover()
        case .welcome: WelcomeView(model: model)
        case .locked(let trouble): LockView(trouble: trouble, isAsking: false) { await model.lock.unlock() }
        case .unlocking: LockView(trouble: nil, isAsking: true) {}
        case .open(let session): AccountsView(app: model, model: session.overview, books: session.books)
        }
    }
}

extension View {
    /// Hides this from the app switcher. A sheet needs its own: it lies above
    /// whatever the rest of the app draws.
    func coveredWhenAway(_ model: AppModel) -> some View {
        overlay {
            // Not while Face ID or the sign-in page is what took the front.
            if model.isObscured, case .open = model.screen {
                Cover()
            }
        }
    }
}

/// What the app switcher sees.
private struct Cover: View {
    var body: some View {
        Color(uiColor: .systemGroupedBackground)
            .ignoresSafeArea()
            .overlay { AppMark() }
            .accessibilityHidden(true)
    }
}

struct AppMark: View {
    @ScaledMetric(relativeTo: .largeTitle) private var side = 84

    var body: some View {
        Text(verbatim: "S")
            .font(.system(size: side * 0.6, weight: .bold, design: .serif))
            .foregroundStyle(.white)
            .frame(width: side, height: side)
            .background(AccentChoice.green.color, in: .rect(cornerRadius: side * 0.23, style: .continuous))
            .accessibilityHidden(true)
    }
}
