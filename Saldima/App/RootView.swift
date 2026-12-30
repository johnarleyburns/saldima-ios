// SPDX-License-Identifier: AGPL-3.0-only
import SwiftUI

import SaldimaCore
import SaldimaPresentation

struct RootView: View {
    let model: AppModel
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        content
            .tint(Color.saldimaAccent)
            .coveredWhenAway(model)
            .task {
                await model.start()
                #if DEBUG
                await TapTestBook.open(in: model)
                #endif
            }
            .onChange(of: scenePhase) { _, phase in
                let scene: LockController.Scene = switch phase {
                case .active: .active
                case .background: .background
                default: .inactive
                }
                Task {
                    // Leaving can mean a backup, which takes a few seconds.
                    let time = BackgroundTime()
                    if scene == .background { time.start() }
                    await model.sceneChanged(to: scene)
                    time.end()
                }
            }
            .asksForPassword(model)
    }

    @ViewBuilder private var content: some View {
        switch model.screen {
        case .blank: Cover()
        case .welcome: WelcomeView(model: model)
        case .locked(let trouble): LockView(trouble: trouble, isAsking: false) { await model.lock.unlock() }
        case .unlocking: LockView(trouble: nil, isAsking: true) {}
        case .open(let session): HomeView(app: model, session: session)
        }
    }
}

/// Asks iOS not to stop the app at once when it is left.
@MainActor
private final class BackgroundTime {
    private var id = UIBackgroundTaskIdentifier.invalid

    func start() {
        id = UIApplication.shared.beginBackgroundTask { [weak self] in self?.end() }
    }

    func end() {
        guard id != .invalid else { return }
        UIApplication.shared.endBackgroundTask(id)
        id = .invalid
    }
}

private struct PasswordAlert: ViewModifier {
    let model: AppModel
    @State private var password = ""

    func body(content: Content) -> some View {
        content.alert(
            "This backup is locked",
            isPresented: Binding(get: { model.lockedFile != nil && !model.isOpening }, set: { _ in })
        ) {
            SecureField("Password", text: $password)
            Button("Open") {
                let secret = password
                password = ""
                Task { await model.unlockFile(with: secret) }
            }
            Button("Cancel", role: .cancel) {
                password = ""
                model.forgetLockedFile()
            }
        } message: {
            Text(model.isWrongPassword ? say("That is not the password. Please try again.") : say("Enter the password you chose for your backups."))
        }
    }
}

extension View {
    fileprivate func asksForPassword(_ model: AppModel) -> some View { modifier(PasswordAlert(model: model)) }

    /// Hides this from the app switcher. A sheet needs its own: it lies above
    /// whatever the rest of the app draws.
    func coveredWhenAway(_ model: AppModel) -> some View {
        overlay {
            // Not while Face ID is what took the front.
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

/// The icon, as `scripts/make-icon.py` draws it.
struct AppMark: View {
    @ScaledMetric(relativeTo: .largeTitle) private var side = 84

    var body: some View {
        Image(.appMark)
            .resizable()
            .frame(width: side, height: side)
            // The share of its side that the corner of an icon has on the Home Screen.
            .clipShape(.rect(cornerRadius: side * 0.225, style: .continuous))
            .accessibilityHidden(true)
    }
}
