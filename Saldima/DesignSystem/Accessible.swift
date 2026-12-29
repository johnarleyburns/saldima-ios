// SPDX-License-Identifier: AGPL-3.0-only
import SwiftUI
import UIKit

import SaldimaCore

extension Color {
    /// Something did not work, or cannot be undone.
    static let saldimaProblem = Color(DesignTokens.Palette.problem)
    /// Something needs a look.
    static let saldimaWarning = Color(DesignTokens.Palette.warning)
    static let saldimaAccent = Color(DesignTokens.Palette.accent)
    static let saldimaOnAccent = Color(DesignTokens.Palette.onAccent)

    init(_ tone: DesignTokens.Tone) {
        self.init(uiColor: UIColor { traits in
            let isStrong = traits.accessibilityContrast == .high
            return UIColor(rgb: traits.userInterfaceStyle == .dark ? (isStrong ? tone.strongDark : tone.dark) : (isStrong ? tone.strongLight : tone.light))
        })
    }
}

private extension UIColor {
    convenience init(rgb: UInt32) {
        func part(_ shift: UInt32) -> CGFloat { CGFloat((rgb >> shift) & 0xFF) / 255 }
        self.init(red: part(16), green: part(8), blue: part(0), alpha: 1)
    }
}

extension View {
    /// The main button in a page. White on the dark green would be too faint.
    func mainButton() -> some View {
        buttonStyle(.borderedProminent).foregroundStyle(Color.saldimaOnAccent)
    }

    /// Says it aloud when it changes, for someone who cannot see that it did.
    func announces(_ text: String?) -> some View {
        onChange(of: text) { _, text in
            if let text, !text.isEmpty { AccessibilityNotification.Announcement(text).post() }
        }
    }
}
