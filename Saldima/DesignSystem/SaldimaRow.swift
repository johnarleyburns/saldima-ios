// SPDX-License-Identifier: AGPL-3.0-only
import SwiftUI

/// A row of a list: a title, something below it, and mostly an amount. Lists are content and never glass.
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

    @Environment(\.dynamicTypeSize) private var size

    var body: some View {
        // With very large text there is no room side by side: the amount goes below.
        let layout = size.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: Spacing.xs))
            : AnyLayout(HStackLayout(spacing: Spacing.s))
        layout {
            leading
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                Text(title)
                    .font(titleFont)
                if let subtitle {
                    Text(subtitle)
                        .font(.saldimaCaption)
                        .foregroundStyle(.secondary)
                }
            }
            if !size.isAccessibilitySize { Spacer(minLength: Spacing.s) }
            trailing
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.leading, CGFloat(depth) * Spacing.l)
        .contentShape(Rectangle())
    }
}
