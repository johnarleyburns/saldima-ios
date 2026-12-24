// SPDX-License-Identifier: AGPL-3.0-only
import SwiftUI

import SaldimaPresentation

@main
struct SaldimaApp: App {
    @State private var model = AppModel(
        sourceCommit: Bundle.main.object(forInfoDictionaryKey: "SaldimaSourceCommit") as? String ?? ""
    )

    var body: some Scene {
        WindowGroup {
            RootView(model: model)
        }
    }
}
