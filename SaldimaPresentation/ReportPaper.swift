// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

import SaldimaClient
import SaldimaCore

/// What stands around a report on paper, and in which letters and color. GnuCash calls it a style sheet.
public struct ReportPaper: Equatable, Sendable {
    public var look = ReportLook()
    /// Whoever sends it, the name first.
    public var own: [String] = []
    /// Drawn by whoever prints the page, into the room that is left for it at the top.
    public var logo: Data?
    public var logoHeight = PrintedPage.logoHeights[1]
    /// "Printed on December 31, 2026"
    public var day = ""

    public init() {}

    public static func title(of color: ReportLook.Color) -> String {
        switch color {
        case .black: say("Black")
        case .gray: say("Gray")
        case .green: say("Green")
        case .blue: say("Blue")
        case .red: say("Red")
        }
    }

    static func hex(_ color: ReportLook.Color) -> String {
        switch color {
        case .black: "#000"
        case .gray: "#555555"
        case .green: "#1d6b4a"
        case .blue: "#1f4e8c"
        case .red: "#962d2d"
        }
    }

    func html(_ body: String, size: Int, isRightToLeft: Bool) -> String {
        let start = isRightToLeft ? "right" : "left", end = isRightToLeft ? "left" : "right", ink = Self.hex(look.color)
        let room = logo == nil ? "" : "<div style=\"height: \(logoHeight + 12)pt\"></div>"
        func line(_ name: String, _ text: String) -> String { text.isEmpty ? "" : "\(PrintedPage.safe(name)) \(PrintedPage.safe(text))" }
        let made = [line(say("Prepared by"), look.madeBy), line(say("Prepared for"), look.madeFor)].filter { !$0.isEmpty }.joined(separator: "<br>")
        let sender = own.enumerated().map { $0.offset == 0 ? "<b>\(PrintedPage.safe($0.element))</b>" : PrintedPage.safe($0.element) }.joined(separator: "<br>")
        let ends = [look.closing, day].filter { !$0.isEmpty }.map { "<p class=\"end\">\(PrintedPage.safe($0))</p>" }.joined()
        return """
            <!DOCTYPE html><html dir="\(isRightToLeft ? "rtl" : "ltr")"><head><meta charset="utf-8"><style>
            body { font-family: \(look.font == .serif ? "ui-serif, 'New York', Georgia, serif" : "-apple-system, sans-serif"); font-size: \(size)pt; color: #000; background: #fff; margin: 0; }
            h1 { font-size: 18pt; margin: 0; color: \(ink); } h2 { font-size: 14pt; margin: 14pt 0 0 0; color: \(ink); page-break-after: avoid; }
            p { margin: 2pt 0 14pt 0; } table { border-collapse: collapse; width: 100%; font-size: inherit; }
            td, th { vertical-align: top; text-align: \(start); padding: 2.5pt 0; } th { border-bottom: 1pt solid \(ink); color: \(ink); }
            td.n, th.n { text-align: \(end); padding-\(start): 6pt; } td.n { white-space: nowrap; }
            .h td { font-weight: bold; padding-top: 12pt; } .t td { font-weight: bold; border-top: 0.5pt solid #888; } tr { page-break-inside: avoid; }
            .s6 { font-size: 6pt; } .s8 { font-size: 8pt; } .s10 { font-size: 10pt; }
            .own, .made { font-size: 10pt; margin: 0 0 14pt 0; } .end { font-size: 9pt; margin: 14pt 0 0 0; }
            \(look.hasStripes ? "tr:nth-child(even) td { background-color: #f0f0f0; }" : "")
            </style></head><body>\(room)\(sender.isEmpty ? "" : "<p class=\"own\">\(sender)</p>")\(made.isEmpty ? "" : "<p class=\"made\">\(made)</p>")\(body)\(ends)</body></html>
            """
    }
}

extension BusinessModel {
    /// For the reports of this book.
    public var reportPaper: ReportPaper { paper(pageChoices.reports ?? .init()) }

    /// As it would be with another look.
    public func paper(_ look: ReportLook) -> ReportPaper {
        var paper = ReportPaper()
        paper.look = look
        if look.hasBusiness { paper.own = [own.name, own.address, own.phone, own.email, own.website].filter { !$0.isEmpty } }
        if look.hasLogo, let logo = pageChoices.logo { (paper.logo, paper.logoHeight) = (logo, pageChoices.logoHeight ?? PrintedPage.logoHeights[1]) }
        if look.saysDay { paper.day = say("Printed on \(when.fullDay(when.dayOf(clock.now())))") }
        return paper
    }

    public func saveLook(_ look: ReportLook) async -> Bool {
        var page = pageChoices
        page.reports = look == .init() ? nil : look
        return await savePage(page)
    }
}

extension ReportModel {
    /// The lines in which a word is, or all of them. What an amount reads like counts too.
    public func rows(with words: String) -> [Row] {
        let parts = words.split(whereSeparator: \.isWhitespace)
        guard !parts.isEmpty else { return rows }
        return rows.filter { row in
            let text = ([row.title, row.detail, row.balance] + row.amounts).joined(separator: " ")
            return parts.allSatisfy { text.localizedStandardContains($0) }
        }
    }
}
