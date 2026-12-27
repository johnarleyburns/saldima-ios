// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

import SaldimaClient
import SaldimaCore

/// An invoice or a bill as it is printed. It says what GnuCash's own "Printable Invoice"
/// says, so neither the notes nor the name of a bank account are on it by themselves.
public struct PrintedPage: Equatable, Sendable {
    public struct Fact: Equatable, Sendable {
        public let name: String
        public let value: String
    }

    public struct Row: Equatable, Sendable {
        public let date: String
        public let text: String
        public let quantity: String
        public let price: String
        /// "10%". Empty for none.
        public let discount: String
        public let isTaxed: Bool
        public let amount: String
    }

    public let title: String
    /// "Draft", when it is in no account yet.
    public let state: String?
    public let facts: [Fact]
    public let partner: [String]
    public let own: [String]
    public let rows: [Row]
    public let sums: [Fact]
    public let left: Fact
    public let notes: String

    /// One page of HTML that needs nothing from anywhere else.
    public func html(isRightToLeft: Bool = false) -> String {
        func lines(_ all: [String]) -> String {
            all.enumerated().map { $0.offset == 0 ? "<b>\(Self.safe($0.element))</b>" : Self.safe($0.element) }.joined(separator: "<br>")
        }
        let start = isRightToLeft ? "right" : "left", end = isRightToLeft ? "left" : "right"
        let hasDiscount = rows.contains { !$0.discount.isEmpty }, hasTax = rows.contains(where: \.isTaxed)
        func cell(_ tag: String, _ text: String, isNumber: Bool = false) -> String {
            "<\(tag)\(isNumber ? " class=\"n\"" : "")>\(Self.safe(text))</\(tag)>"
        }
        func row(_ tag: String, _ row: Row, taxed: String) -> String {
            var cells = [cell(tag, row.date), cell(tag, row.text), cell(tag, row.quantity, isNumber: true), cell(tag, row.price, isNumber: true)]
            if hasDiscount { cells.append(cell(tag, row.discount, isNumber: true)) }
            if hasTax { cells.append(cell(tag, taxed, isNumber: true)) }
            return "<tr>" + (cells + [cell(tag, row.amount, isNumber: true)]).joined() + "</tr>"
        }
        let head = Row(
            date: say("Date"), text: say("Description"), quantity: say("Quantity"), price: say("Price"), discount: say("Discount"), isTaxed: false,
            amount: say("Amount"))
        let facts = facts.map { "<tr><td>\(Self.safe($0.name))</td><td class=\"n\">\(Self.safe($0.value))</td></tr>" }.joined()
        let sums = (sums.map { ($0, "") } + [(left, " class=\"left\"")]).map { fact, style in
            "<tr\(style)><td>\(Self.safe(fact.name))</td><td class=\"n\">\(Self.safe(fact.value))</td></tr>"
        }.joined()
        return """
            <!DOCTYPE html><html dir="\(isRightToLeft ? "rtl" : "ltr")"><head><meta charset="utf-8"><style>
            body { font-family: -apple-system, sans-serif; font-size: 10pt; color: #000; background: #fff; margin: 0; }
            table { border-collapse: collapse; } td, th { vertical-align: top; text-align: \(start); padding: 3pt 0; }
            h1 { font-size: 20pt; margin: 0 0 2pt 0; } .wide { width: 100%; } .n { text-align: \(end); white-space: nowrap; }
            .rows { margin-top: 24pt; } .rows th { border-bottom: 1pt solid #000; } .rows td { border-bottom: 0.5pt solid #bbb; }
            .rows th, .rows td, .facts td, .sums td { padding-\(start): 10pt; }
            .rows th:first-child, .rows td:first-child { padding-\(start): 0; white-space: nowrap; }
            .sums { margin-top: 10pt; } .left td { font-weight: bold; font-size: 12pt; border-top: 1pt solid #000; }
            tr { page-break-inside: avoid; } p { margin-top: 24pt; }
            </style></head><body>
            <table class="wide"><tr><td><h1>\(Self.safe(title))</h1>\(state.map(Self.safe) ?? "")</td><td class="n">\(lines(own))</td></tr>
            <tr><td style="padding-top: 24pt">\(lines(partner))</td>
            <td style="padding-top: 24pt"><table class="facts" align="\(end)">\(facts)</table></td></tr></table>
            <table class="wide rows">\(row("th", head, taxed: say("Tax")))\(rows.map { row("td", $0, taxed: $0.isTaxed ? "\u{2713}" : "") }.joined())</table>
            <table class="sums" align="\(end)">\(sums)</table>
            \(notes.isEmpty ? "" : "<p style=\"clear: both\">\(Self.safe(notes))</p>")
            </body></html>
            """
    }

    /// Nothing that somebody typed can be a part of the page's own code.
    static func safe(_ text: String) -> String {
        text.replacing("&", with: "&amp;").replacing("<", with: "&lt;").replacing(">", with: "&gt;").replacing("\"", with: "&quot;")
            .replacing("\n", with: "<br>")
    }
}

extension BusinessModel {
    public var own: BusinessCard { ownCard ?? .init() }

    /// Nil when it is gone, or cannot be worked out.
    public func page(for id: Guid, withNotes: Bool = false) -> PrintedPage? {
        guard let one = document(id), let total = one.total, !one.lines.isEmpty else { return nil }
        let isCash = isCash == true
        // On the cash basis it is only posted by its payment, and that is not its date.
        let isDraft = one.posted == nil && !isCash
        var facts: [PrintedPage.Fact] = []
        if !isDraft {
            facts.append(.init(name: say("Date"), value: dayText(isCash ? one.opened : one.posted ?? one.opened)))
            if let due = one.due, !one.isCreditNote { facts.append(.init(name: say("Due"), value: dayText(due))) }
        }
        if !one.reference.isEmpty { facts.append(.init(name: say("Reference"), value: one.reference)) }
        let partner = partner(one.partnerId)
        let place = partner.map { ([$0.contact] + $0.address).filter { !$0.isEmpty }.joined(separator: "\n") } ?? ""
        let own = own
        var sums: [PrintedPage.Fact] = []
        if let tax = Self.sum(one.taxes.map(\.amount)), tax.num != 0, let net = Self.sum(one.lines.map(\.amount)) {
            sums += [.init(name: say("Before tax"), value: text(net)), .init(name: say("Tax"), value: text(tax))]
        }
        sums.append(.init(name: say("Total"), value: money(total)))
        for paid in one.payments {
            guard let amount = Self.sum([paid.amount]) else { continue }
            sums.append(.init(name: say("Payment on \(dayText(paid.date))"), value: text(amount.negated())))
        }
        var due = total
        if let card = one.card, let paid = Self.sum([card]), let whole = Self.sum([total]), let rest = try? Money.subtract(whole, paid) {
            sums.append(.init(name: say("Paid by card"), value: text(paid.negated())))
            due = (try? rest.formatted(fraction: 100)).flatMap(Amount.init) ?? total
        }
        return PrintedPage(
            title: "\(Self.word(one, kind(of: id))) \(one.number)", state: isDraft ? say("Draft") : nil, facts: facts,
            partner: [one.partnerName, place].filter { !$0.isEmpty },
            own: [own.name, own.address, own.phone, own.fax, own.email, own.website, own.taxNumber].filter { !$0.isEmpty },
            rows: one.lines.map { line in
                PrintedPage.Row(
                    date: dayText(line.date), text: line.text, quantity: AmountText.typed(line.quantity), price: price(line.price),
                    discount: line.discount.map { discount in
                        discount.isPercent ? AmountText.typed(discount.amount) + "%" : price(discount.amount)
                    } ?? "", isTaxed: line.tax != nil, amount: money(line.amount))
            }, sums: sums, left: .init(name: say("Still open"), value: isDraft ? money(due) : openText(one)), notes: withNotes ? one.notes : "")
    }

    private func text(_ money: Money) -> String { (try? money.formatted(fraction: 100)).flatMap(Amount.init).map(self.money) ?? "?" }

    /// Some prices have more decimals than the currency. None is rounded on paper.
    private func price(_ text: String) -> String {
        guard let exact = InvoiceNumber.money(text), exact.denom > 0, 100 % exact.normalized().denom == 0 else { return AmountText.typed(text) }
        return self.text(exact)
    }

    public func saveOwn(_ card: BusinessCard) async -> Bool { await run { _ = try await $0.call(SaveBusinessCard(card: card)) } }
}
