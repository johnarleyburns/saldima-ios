// SPDX-License-Identifier: AGPL-3.0-only
import SwiftUI

import SaldimaCore
import SaldimaPresentation

struct WelcomeView: View {
    let model: AppModel
    @State private var isPicking = false
    @State private var isStarting = false

    var body: some View {
        FullScreenPage {
            AppMark()
            Text("Your books,\non your phone")
                .font(.saldimaLargeTitle)
                .multilineTextAlignment(.center)
            Text("Open your GnuCash file, or start a new book. It stays on this iPhone, encrypted behind your passcode.")
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            if let notice = model.notice {
                Label(notice.text, systemImage: "exclamationmark.circle")
                    .font(.callout)
                    .padding(.top, Spacing.m)
            }
        } actions: {
            if model.hasBooks {
                Button { Task { await model.openKeptBooks() } } label: {
                    Text("Open the books on this iPhone").frame(maxWidth: .infinity)
                }
                .mainButton()
                Button { isPicking = true } label: {
                    Text("Open another file").frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
            } else {
                Button { isPicking = true } label: {
                    Text("Open a GnuCash file or backup").frame(maxWidth: .infinity)
                }
                .mainButton()
                Button { isStarting = true } label: {
                    Text("Start a new book").frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                Button("Look at a demo book") { Task { await model.openDemo() } }
            }
            Text("No account and no sign-in. Your original file is not changed.")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .disabled(model.isOpening)
        .announces(model.notice?.text)
        .picksBook($isPicking, for: model)
        .sheet(isPresented: $isStarting) { NewBookView(app: model) }
        .overlay { if model.isOpening { ProgressView("Reading your book") } }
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
        case nil: say("Locked")
        case .notRecognised: say("Not recognised. Try again, or use your passcode.")
        case .noPasscode: say("Turn your iPhone's passcode back on to open Saldima.")
        case .failed: say("Could not unlock. Try again.")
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
