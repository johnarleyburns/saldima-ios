// SPDX-License-Identifier: AGPL-3.0-only
import SwiftUI
import UIKit

/// A plain surface for summary/floating-feeling content (e.g. the
/// Accounts screen's net-worth summary) -- opaque, not glass. The
/// approved mockup's own `.card` (used for exactly this kind of content)
/// is a solid `background: var(--surface)` surface, never `.glass`;
/// per WWDC25's tinting guidance, saturated/glass treatment is reserved
/// for content that actually floats above other content, which an inline
/// summary card in a scrolling list does not.
///
/// Uses the design system's shared container radius (`ConcentricRadius
/// .card`) rather than an independently-chosen value. A view placed
/// inside this card that itself needs a rounded child shape (e.g. a chip
/// or nested group) should derive its own radius from
/// `ConcentricRadius.derive(containerRadius: ConcentricRadius.card,
/// padding:)` so the two stay concentric, per WWDC25's guidance.
///
/// No automated test: SwiftUI layout only, no logic, and this repo has no
/// SwiftUI view-testing target. Verify visually (light/dark, Reduce
/// Transparency, Increase Contrast, largest Dynamic Type) on device.
struct SaldimaCard<Content: View>: View {
    var padding: CGFloat = Spacing.l
    let content: Content

    init(padding: CGFloat = Spacing.l, @ViewBuilder content: () -> Content) {
        self.padding = padding
        self.content = content()
    }

    var body: some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                Color(uiColor: .secondarySystemBackground),
                in: RoundedRectangle(cornerRadius: ConcentricRadius.card, style: .continuous)
            )
    }
}
