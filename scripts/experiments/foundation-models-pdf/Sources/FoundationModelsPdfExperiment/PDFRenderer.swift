// SPDX-License-Identifier: AGPL-3.0-only
// THROWAWAY EXPERIMENT -- see ../README.md.
import AppKit
import Foundation

/// Renders a `SampleStatement` to a real, text-extractable (not scanned)
/// multi-page PDF using Core Graphics' native PDF context -- no bank
/// branding, no bank logos, just a plain table layout containing the
/// transcribed/extended transaction data. This is the same general
/// approach a real statement generator uses (draw text into a PDF
/// content stream), which is exactly what makes PDF text extraction
/// order-sensitive and worth stress-testing.
enum PDFRenderer {
    private static let pageWidth: CGFloat = 612   // US Letter, points
    private static let pageHeight: CGFloat = 792
    private static let margin: CGFloat = 48
    private static let lineHeight: CGFloat = 16
    // Computed, not stored: a stored static `let` of non-Sendable `NSFont`
    // trips Swift 6 strict concurrency's "global mutable state must be
    // Sendable" check, since a stored global/static property is shared
    // mutable state even when it's a `let`. A computed property isn't.
    private static var font: NSFont { NSFont.userFixedPitchFont(ofSize: 10) ?? NSFont.systemFont(ofSize: 10) }
    private static var headerFont: NSFont { NSFont.boldSystemFont(ofSize: 12) }

    static func render(_ statement: SampleStatement, to url: URL) {
        var mediaBox = CGRect(x: 0, y: 0, width: pageWidth, height: pageHeight)
        guard let ctx = CGContext(url as CFURL, mediaBox: &mediaBox, nil) else {
            fatalError("Could not create PDF context at \(url.path)")
        }

        var cursorY = pageHeight - margin
        func newPage() {
            ctx.beginPDFPage(nil)
            cursorY = pageHeight - margin
        }
        func endPageIfNeeded() {
            ctx.endPDFPage()
        }
        func ensureSpace(_ needed: CGFloat) {
            if cursorY - needed < margin {
                endPageIfNeeded()
                newPage()
            }
        }
        func draw(_ text: String, at x: CGFloat, font: NSFont = font, color: NSColor = .black) {
            NSGraphicsContext.saveGraphicsState()
            let nsContext = NSGraphicsContext(cgContext: ctx, flipped: false)
            NSGraphicsContext.current = nsContext
            let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color]
            NSAttributedString(string: text, attributes: attrs).draw(at: CGPoint(x: x, y: cursorY))
            NSGraphicsContext.restoreGraphicsState()
        }

        newPage()
        draw(statement.title, at: margin, font: headerFont)
        cursorY -= lineHeight * 1.5
        for headerLine in statement.headerLines {
            ensureSpace(lineHeight)
            draw(headerLine, at: margin)
            cursorY -= lineHeight
        }
        cursorY -= lineHeight

        let dateX = margin
        let descX = margin + 70
        let categoryX = margin + 330
        let amountX = margin + 420
        let balanceX = margin + 490

        for section in statement.sections {
            ensureSpace(lineHeight * 2)
            draw(section.heading, at: margin, font: headerFont)
            cursorY -= lineHeight
            draw("DATE", at: dateX, font: headerFont)
            draw("DESCRIPTION", at: descX, font: headerFont)
            if statement.showsRunningBalance {
                draw("BALANCE", at: balanceX, font: headerFont)
            } else if statement.allLines.contains(where: { $0.category != nil }) {
                draw("CATEGORY", at: categoryX, font: headerFont)
            }
            draw("AMOUNT", at: amountX, font: headerFont)
            cursorY -= lineHeight

            for txn in section.lines {
                let rowHeight = lineHeight * CGFloat(max(txn.descriptionLines.count, 1))
                ensureSpace(rowHeight + 4)

                if statement.columnMajorLayout {
                    // Deliberately emit this row's text operators in
                    // reverse-of-reading-order (amount and balance first,
                    // description and date last) rather than left-to-right.
                    // Real statement-generation libraries built around a
                    // table/grid layout commonly emit cells in whatever
                    // order their layout engine visited them, not in
                    // visual reading order -- which is exactly how a
                    // naive "first amount token wins" heuristic (the old
                    // regex parser this experiment replaces) ends up
                    // reading a running-balance figure as the
                    // transaction's own amount. This is the task's
                    // specific stress test.
                    let rowTop = cursorY
                    draw(txn.renderedAmountText, at: amountX)
                    cursorY = rowTop
                    if statement.showsRunningBalance, let balance = txn.category {
                        draw(balance, at: balanceX)
                    }
                    cursorY = rowTop
                    for descLine in txn.descriptionLines.reversed() {
                        draw(descLine, at: descX)
                        cursorY -= lineHeight
                    }
                    cursorY = rowTop
                    draw(txn.date, at: dateX)
                    cursorY = rowTop - rowHeight
                } else {
                    let rowTop = cursorY
                    draw(txn.date, at: dateX)
                    for descLine in txn.descriptionLines {
                        draw(descLine, at: descX)
                        cursorY -= lineHeight
                    }
                    cursorY = rowTop
                    if let category = txn.category {
                        draw(category, at: categoryX)
                    }
                    draw(txn.renderedAmountText, at: amountX)
                    cursorY = rowTop - rowHeight
                }
                cursorY -= 2
            }
            cursorY -= lineHeight
        }

        endPageIfNeeded()
        ctx.closePDF()
    }
}
