// SPDX-License-Identifier: AGPL-3.0-only
import SwiftUI

struct RootView: View {
    let sourceURL: URL

    var body: some View {
        ComingSoonView(sourceURL: sourceURL)
            .tint(AccentChoice.green.color)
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
