// SPDX-License-Identifier: AGPL-3.0-only
import SwiftUI

/// A floating Liquid Glass surface for chrome that genuinely floats above
/// scrolling content -- the register's Present/Cleared/Reconciled/
/// Projected-Minimum summary bar, Reconcile's Difference/Finish/Postpone
/// dock -- per WWDC25's "Meet Liquid Glass" guidance that glass belongs
/// on navigation/floating controls, never on dense list/table content
/// (those stay on `SaldimaRow`/`SaldimaCard`, deliberately plain).
///
/// Uses a real `.glassEffect()`, not a no-op `GlassEffectContainer`
/// wrapping an opaque fill -- the exact bug PR #102 fixed in
/// `AccountsView`. Only ever placed as an `.overlay(alignment: .bottom)`
/// (or similar) on top of already-scrolling content, never inline in a
/// list, so it reads as chrome rather than as another content row.
///
/// No automated test: SwiftUI layout and a real system material, neither
/// of which this repo's logic-only test target can exercise. Verify
/// visually (light/dark, Reduce Transparency, Increase Contrast, largest
/// Dynamic Type) on device.
struct SaldimaGlassDock<Content: View>: View {
    var padding: CGFloat = Spacing.m
    let content: Content

    init(padding: CGFloat = Spacing.m, @ViewBuilder content: () -> Content) {
        self.padding = padding
        self.content = content()
    }

    var body: some View {
        GlassEffectContainer {
            content
                .padding(padding)
                .glassEffect(.regular, in: RoundedRectangle(cornerRadius: ConcentricRadius.dock, style: .continuous))
        }
    }
}
