// SPDX-License-Identifier: AGPL-3.0-only
import SwiftUI

import SaldimaCore

@main
struct SaldimaApp: App {
    private let sourceURL = SourceOffer.url(
        commit: Bundle.main.object(forInfoDictionaryKey: "SaldimaSourceCommit") as? String ?? ""
    )

    var body: some Scene {
        WindowGroup {
            RootView(sourceURL: sourceURL)
        }
    }
}
