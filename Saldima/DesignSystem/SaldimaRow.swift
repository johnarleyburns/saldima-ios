// SPDX-License-Identifier: AGPL-3.0-only
import SwiftUI

/// A plain, content-layer row for dense lists (the account tree, register,
/// reconcile checklists, report tables, budget lists). Deliberately never
/// glass: per WWDC25's "Meet Liquid Glass" guidance, dense tableview
/// content stays in the content layer for clarity, and only floating
/// chrome (toolbars, summary bars, sheets) gets `.glassEffect()`.
///
/// Other feature screens can adopt this instead of each defining their
/// own `AccountLabel`-style row from scratch. This PR adopts it in
/// `AccountsView`; later phases of the redesign plan can adopt it in
/// Register/Reconcile/Reports/Budgets as those screens are rebuilt.
///
/// No automated test: this is a SwiftUI view with no logic beyond layout,
/// and this repo has no SwiftUI view-testing target. Verify visually
/// (including at larger Dynamic Type sizes) on device.
struct SaldimaRow<Leading: View, Trailing: View>: View {
    let title: String
    var titleFont: Font = .saldimaBody
    var subtitle: String?
    /// Indentation level, e.g. for a tree row's depth.
    var depth: Int = 0
    let leading: Leading
    let trailing: Trailing

    init(
        title: String,
        titleFont: Font = .saldimaBody,
        subtitle: String? = nil,
        depth: Int = 0,
        @ViewBuilder leading: () -> Leading,
        @ViewBuilder trailing: () -> Trailing
    ) {
        self.title = title
        self.titleFont = titleFont
        self.subtitle = subtitle
        self.depth = depth
        self.leading = leading()
        self.trailing = trailing()
    }

    var body: some View {
        HStack(spacing: Spacing.s) {
            leading
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(titleFont)
                if let subtitle {
                    Text(subtitle)
                        .font(.saldimaCaption)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: Spacing.s)
            trailing
        }
        .padding(.leading, CGFloat(depth) * Spacing.l)
        .contentShape(Rectangle())
    }
}
