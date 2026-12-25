// SPDX-License-Identifier: AGPL-3.0-only
import SwiftUI

import SaldimaPresentation

struct WelcomeView: View {
    let model: AppModel

    var body: some View {
        FullScreenPage {
            AppMark()
            Text("Your books,\non your phone")
                .font(.saldimaLargeTitle)
                .multilineTextAlignment(.center)
            Text("See your accounts, check the bank and save receipts.")
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            if let notice = model.notice {
                Label(notice.text, systemImage: "exclamationmark.circle")
                    .font(.callout)
                    .padding(.top, Spacing.m)
            }
        } actions: {
            Button { Task { await model.signIn(.signIn) } } label: {
                Text("Sign in").frame(maxWidth: .infinity)
            }
            .mainButton()
            Button { Task { await model.signIn(.createAccount) } } label: {
                Text("Create account").frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            Text("Compatible with GnuCash. Download your book any time.")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .disabled(model.isSigningIn)
        .announces(model.notice?.text)
        .overlay { if model.isSigningIn { ProgressView() } }
    }
}

struct LockView: View {
    let trouble: LockController.Trouble?
    let isAsking: Bool
    let unlock: () async -> Void

    var body: some View {
        FullScreenPage {
            AppMark()
            Text("Saldima").font(.saldimaLargeTitle)
            Text(message)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        } actions: {
            Button { Task { await unlock() } } label: {
                Label("Unlock", systemImage: "lock.open").frame(maxWidth: .infinity)
            }
            .mainButton()
            .disabled(isAsking)
        }
    }

    private var message: LocalizedStringKey {
        switch trouble {
        case nil: "Locked"
        case .notRecognised: "Not recognised. Try again, or use your passcode."
        case .noPasscode: "Turn your iPhone's passcode back on to open Saldima."
        case .failed: "Could not unlock. Try again."
        }
    }
}

/// Something in the middle and buttons at the bottom, which scrolls instead of
/// squeezing when the text is very large.
struct FullScreenPage<Content: View, Actions: View>: View {
    @ViewBuilder let content: Content
    @ViewBuilder let actions: Actions

    var body: some View {
        GeometryReader { space in
            ScrollView {
                VStack(spacing: Spacing.m) { content }
                    .padding(Spacing.xl)
                    .frame(maxWidth: .infinity, minHeight: space.size.height)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: Spacing.m) { actions }
                .controlSize(.large)
                .padding(Spacing.l)
                .frame(maxWidth: 480)
        }
        .background(Color(uiColor: .systemGroupedBackground))
    }
}
