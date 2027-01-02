// SPDX-License-Identifier: AGPL-3.0-only
import SwiftUI

import SaldimaCore
import SaldimaPresentation

/// A statement with a column for each month, quarter and so on. The names stay while the amounts move sideways.
struct ReportGrid: View {
    let columns: [String]
    let rows: [ReportModel.Row]
    /// Nil for an account that is gone.
    let opens: (ReportModel.Row) -> (() -> Void)?
    @ScaledMetric(relativeTo: .body) private var nameWidth = 120
    @ScaledMetric(relativeTo: .caption) private var titleWidth = 80
    /// Of the tallest title. The corner beside them is as high, or they would show through while they slide away.
    private var titleHeight: CGFloat { columns.indices.compactMap { heights[$0] }.max() ?? 0 }
    @State private var heights: [Int: CGFloat] = [:]
    @Environment(\.layoutDirection) private var direction
    @Environment(\.dynamicTypeSize) private var size

    var body: some View {
        ScrollView(.horizontal) {
            Grid(alignment: .trailing, horizontalSpacing: Spacing.m - Spacing.xs, verticalSpacing: Spacing.m) {
                GridRow(alignment: .bottom) {
                    pinned(Color.clear.frame(height: titleHeight))
                    ForEach(columns.indices, id: \.self) { index in
                        Text(columns[index]).font(.saldimaCaption).foregroundStyle(.secondary).multilineTextAlignment(.trailing)
                            .frame(width: titleWidth, alignment: .trailing).fixedSize(horizontal: false, vertical: true)
                            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { heights[index] = $0 }
                    }
                }
                .accessibilityHidden(true)
                ForEach(rows) { row in
                    GridRow(alignment: .firstTextBaseline) {
                        pinned(name(row).frame(width: nameWidth + room(beside: row), alignment: .leading))
                        ForEach(Array(row.amounts.enumerated()), id: \.offset) { index, amount in
                            Text(amount).font(.saldimaRowAmount).multilineTextAlignment(.trailing).fixedSize()
                                .accessibilityLabel(Text(verbatim: [row.title, columns.indices.contains(index) ? columns[index] : "", amount].joined(separator: ", ")))
                                .accessibilityHidden(amount.isEmpty)
                        }
                    }
                    .fontWeight(row.isHeading || row.isTotal ? .semibold : nil)
                }
            }
            .padding(.vertical, Spacing.xs)
        }
    }

    /// A heading without amounts may go on over the empty columns, so that no long word breaks.
    private func room(beside row: ReportModel.Row) -> CGFloat {
        row.isHeading && row.amounts.allSatisfy(\.isEmpty) ? titleWidth * CGFloat(min(columns.count, 2)) : 0
    }

    @ViewBuilder private func name(_ row: ReportModel.Row) -> some View {
        let words = VStack(alignment: .leading, spacing: Spacing.xs) {
            Text(row.title).lineLimit(size.isAccessibilitySize ? nil : row.isHeading || row.isTotal ? nil : 2)
            if !row.detail.isEmpty { Text(row.detail).font(.saldimaCaption).foregroundStyle(.secondary).lineLimit(size.isAccessibilitySize ? nil : 4) }
        }
        .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true).padding(.leading, CGFloat(min(row.depth, 4)) * Spacing.s)
        if let open = opens(row) {
            Button(action: open) { words }.buttonStyle(.plain)
        } else {
            words.accessibilityAddTraits(row.isHeading ? .isHeader : [])
        }
    }

    private func pinned(_ content: some View) -> some View {
        let isRightToLeft = direction == .rightToLeft
        return content
            .frame(width: nameWidth, alignment: .leading)
            // So that no amount touches a name while it slides away below it.
            .padding(.trailing, Spacing.s)
            .background(Color(.secondarySystemGroupedBackground))
            .visualEffect { view, place in
                let seen = place.bounds(of: .scrollView(axis: .horizontal)) ?? .zero
                return view.offset(x: isRightToLeft ? min(0, seen.maxX - place.size.width) : max(0, seen.minX))
            }
            .zIndex(1)
    }
}
