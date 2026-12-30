// SPDX-License-Identifier: AGPL-3.0-only
import SwiftUI

import SaldimaCore

enum AppearanceChoice: String, CaseIterable, Identifiable {
    case system
    case light
    case dark

    var id: String { rawValue }

    var name: String {
        switch self {
        case .system: say("System")
        case .light: say("Light")
        case .dark: say("Dark")
        }
    }

    var scheme: ColorScheme? {
        switch self {
        case .system: nil
        case .light: .light
        case .dark: .dark
        }
    }
}

enum ThemeKeys {
    static let appearance = "saldima.appearance"
}
