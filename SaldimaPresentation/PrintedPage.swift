// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

import SaldimaBook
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
        /// Without the tax.
        public let amount: String
        public var unit = ""
        public var taxRate = ""
        public var tax = ""
        /// With the tax.
        public var whole = ""
        /// The discount in money.
        public var takenOff = ""
    }

    struct Column: Equatable, Sendable {
        let title: String
        var isNumber = true
        let values: [String]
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
    var style = PageChoices.Style.usual
    var parts = PageChoices().parts
    /// Below everything, a paragraph each.
    public internal(set) var closing: [String] = []
    /// Whoever prints the page draws it into the room that is left for it at the top.
    public internal(set) var logo: Data?
    public internal(set) var logoHeight = Self.logoHeights[1]
    public static let logoHeights = [40, 64, 100]
    var more = PageExtras()

    public static func title(of word: PageExtras.Word) -> String {
        switch word {
        case .unit: say("Unit")
        case .quantity: say("Quantity")
        case .price: say("Price")
        case .discount: say("Discount")
        case .beforeTax: say("Before tax")
        case .taxRate: say("Tax rate")
        case .tax: say("Tax")
        case .total: say("Total")
        case .due: say("Amount due")
        case .reference: say("Reference")
        case .job: say("Job")
        }
    }

    private func word(_ word: PageExtras.Word) -> String { Self.word(word, more) }

    static func word(_ word: PageExtras.Word, _ more: PageExtras?) -> String {
        more?.words[word.rawValue].flatMap { $0.isEmpty ? nil : $0 } ?? title(of: word)
    }

    public static func title(of style: PageChoices.Style) -> String {
        switch style {
        case .usual: say("Invoice")
        case .tax: say("Tax invoice")
        case .receipt: say("Receipt for a till")
        }
    }

    public static func title(of part: PageChoices.Part) -> String {
        switch part {
        case .due: say("Due date")
        case .reference: say("Reference")
        case .terms: say("Terms")
        case .number: say("Customer number")
        case .job: say("Job")
        case .date: say("Date of each line")
        case .action: say("Unit")
        case .quantity: say("Quantity")
        case .price: say("Price")
        case .discount: say("Discount")
        case .tax: say("Tax on each line")
        case .beforeTax: say("Before tax")
        case .eachTax: say("Each tax by itself")
        case .payments: say("Payments")
        }
    }

    /// As wide as the paper of a till.
    public var isNarrow: Bool { style == .receipt }

    /// What nobody chose, or no line has, takes no room.
    var columns: [Column] {
        func has(_ part: PageChoices.Part) -> Bool { parts.contains(part) }
        func column(_ title: String, _ value: (Row) -> String, isNumber: Bool = true) -> Column? {
            let values = rows.map(value)
            return values.allSatisfy(\.isEmpty) ? nil : Column(title: title, isNumber: isNumber, values: values)
        }
        let isTaxed = rows.contains(where: \.isTaxed), hasTax = style == .tax && isTaxed
        return [
            has(.date) ? column(say("Date"), \.date, isNumber: false) : nil, Column(title: say("Description"), isNumber: false, values: rows.map(\.text)),
            has(.action) ? column(word(.unit), \.unit, isNumber: false) : nil, has(.quantity) ? column(word(.quantity), \.quantity) : nil,
            has(.price) ? column(word(.price), \.price) : nil, has(.discount) ? column(word(.discount), \.discount) : nil,
            has(.discount) && more.showsTakenOff ? column(say("Taken off"), \.takenOff) : nil,
            hasTax ? column(word(.beforeTax), \.amount) : nil, hasTax ? column(word(.taxRate), \.taxRate) : nil,
            isTaxed && !hasTax && !has(.tax) ? column(word(.tax), { $0.isTaxed ? "\u{2713}" : "" }) : nil,
            hasTax || has(.tax) ? column(word(.tax), \.tax) : nil,
            hasTax ? column(word(.total), \.whole) : column(say("Amount"), \.amount),
        ].compactMap(\.self)
    }

    /// One page of HTML that needs nothing from anywhere else.
    public func html(isRightToLeft: Bool = false) -> String {
        func lines(_ all: [String]) -> String {
            all.enumerated().map { $0.offset == 0 ? "<b>\(Self.safe($0.element))</b>" : Self.safe($0.element) }.joined(separator: "<br>")
        }
        let room = logo == nil ? "" : "<div style=\"height: \(logoHeight + 12)pt\"></div>"
        let start = isRightToLeft ? "right" : "left", end = isRightToLeft ? "left" : "right"
        func cell(_ tag: String, _ text: String, isNumber: Bool = false) -> String {
            "<" + tag + (isNumber ? " class=\"n\"" : "") + ">" + Self.safe(text) + "</" + tag + ">"
        }
        let columns = columns
        let head = "<tr>" + columns.map { cell("th", $0.title, isNumber: $0.isNumber) }.joined() + "</tr>"
        let body = rows.indices.map { index in "<tr>" + columns.map { cell("td", $0.values[index], isNumber: $0.isNumber) }.joined() + "</tr>" }.joined()
        let facts = facts.map { "<tr><td>\(Self.safe($0.name))</td><td class=\"n\">\(Self.safe($0.value))</td></tr>" }.joined()
        let sums = (sums.map { ($0, "") } + [(left, " class=\"left\"")]).map { fact, style in
            "<tr\(style)><td>\(Self.safe(fact.name))</td><td class=\"n\">\(Self.safe(fact.value))</td></tr>"
        }.joined()
        let font = more.font == .serif ? "ui-serif, 'New York', Georgia, serif" : "-apple-system, sans-serif", ink = ReportPaper.hex(more.color)
        if isNarrow { return receipt(font: font, ink: ink, room: room, sums: sums, isRightToLeft: isRightToLeft, start: start, end: end) }
        return """
            <!DOCTYPE html><html dir="\(isRightToLeft ? "rtl" : "ltr")"><head><meta charset="utf-8"><style>
            body { font-family: \(font); font-size: 10pt; color: #000; background: #fff; margin: 0; }
            table { border-collapse: collapse; } td, th { vertical-align: top; text-align: \(start); padding: 3pt 0; }
            h1 { font-size: 20pt; margin: 0 0 2pt 0; color: \(ink); } .wide { width: 100%; } .n { text-align: \(end); white-space: nowrap; }
            .rows { margin-top: 24pt; } .rows th { border-bottom: 1pt solid \(ink); color: \(ink); } .rows td { border-bottom: 0.5pt solid #bbb; }
            .rows th, .rows td, .facts td, .sums td { padding-\(start): 10pt; }
            .rows th:first-child, .rows td:first-child { padding-\(start): 0; white-space: nowrap; }
            .sums { margin-top: 10pt; } .left td { font-weight: bold; font-size: 12pt; border-top: 1pt solid \(ink); }
            tr { page-break-inside: avoid; } p { margin-top: 24pt; }
            </style></head><body>\(room)
            <table class="wide"><tr><td><h1>\(Self.safe(title))</h1>\(state.map(Self.safe) ?? "")</td><td class="n">\(lines(more.isTurned ? partner : own))</td></tr>
            <tr><td style="padding-top: 24pt">\(lines(more.isTurned ? own : partner))</td>
            <td style="padding-top: 24pt"><table class="facts" align="\(end)">\(facts)</table></td></tr></table>
            <table class="wide rows">\(head)\(body)</table>
            <table class="sums" align="\(end)">\(sums)</table>
            \(([notes] + closing).filter { !$0.isEmpty }.map { "<p style=\"clear: both\">\(Self.safe($0))</p>" }.joined())
            </body></html>
            """
    }

    private func receipt(font: String, ink: String, room: String, sums: String, isRightToLeft: Bool, start: String, end: String) -> String {
        let items = rows.map { row in
            let times = [parts.contains(.quantity) ? row.quantity + (row.unit.isEmpty || !parts.contains(.action) ? "" : " " + row.unit) : "", parts.contains(.price) ? row.price : ""]
                .filter { !$0.isEmpty }.joined(separator: " \u{D7} ")
            let more = [parts.contains(.date) ? row.date : "", times, parts.contains(.discount) && !row.discount.isEmpty ? "\u{2212}" + row.discount : ""]
                .filter { !$0.isEmpty }.joined(separator: " \u{B7} ")
            return "<tr><td>\(Self.safe(row.text))<br><small>\(Self.safe(more))</small></td><td class=\"n\">\(Self.safe(row.amount))</td></tr>"
        }.joined()
        func block(_ lines: [String]) -> String { lines.isEmpty ? "" : "<p>" + lines.map(Self.safe).joined(separator: "<br>") + "</p>" }
        return """
            <!DOCTYPE html><html dir="\(isRightToLeft ? "rtl" : "ltr")"><head><meta charset="utf-8"><style>
            body { font-family: \(font); font-size: 8pt; color: #000; background: #fff; margin: 0; }
            table { border-collapse: collapse; width: 100%; } td { vertical-align: top; text-align: \(start); padding: 2pt 0; }
            h1 { font-size: 11pt; margin: 6pt 0 0 0; color: \(ink); } p { margin: 4pt 0; } .n { text-align: \(end); white-space: nowrap; padding-\(start): 6pt; }
            .own { text-align: center; } .items { margin-top: 8pt; } .items td { border-top: 0.5pt solid #bbb; } .sums { margin-top: 4pt; border-top: 1pt solid #000; }
            .left td { font-weight: bold; font-size: 10pt; } tr { page-break-inside: avoid; }
            </style></head><body>\(room)<div class="own">\(block(own))</div><h1>\(Self.safe(title))</h1>
            \(block((state.map { [$0] } ?? []) + facts.map { $0.name + ": " + $0.value }))\(block(partner))
            <table class="items">\(items)</table><table class="sums">\(sums)</table>
            \(([notes] + closing).filter { !$0.isEmpty }.map { "<p>" + Self.safe($0) + "</p>" }.joined())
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
        let isCash = isCash == true, look = pageChoices
        func money(_ amount: Amount) -> String { self.money(amount, one) }
        func text(_ sum: Money) -> String { (try? sum.written()).flatMap(Amount.init).map(money) ?? "?" }
        /// Some prices have more decimals than the currency. None is rounded on paper.
        func price(_ typed: String) -> String {
            guard let exact = InvoiceNumber.money(typed), exact.denom > 0, Money.parts(of: one.currency) % exact.normalized().denom == 0 else { return AmountText.typed(typed) }
            return text(exact)
        }
        func has(_ part: PageChoices.Part) -> Bool { look.parts.contains(part) }
        func word(_ word: PageExtras.Word) -> String { PrintedPage.word(word, look.more) }
        // On the cash basis it is only posted by its payment, and that is not its date.
        let isDraft = one.posted == nil && !isCash
        var facts: [PrintedPage.Fact] = []
        if !isDraft {
            facts.append(.init(name: say("Date"), value: printedDay(isCash ? one.opened : one.posted ?? one.opened)))
            if has(.due), let due = one.due, !one.isCreditNote { facts.append(.init(name: say("Due"), value: printedDay(due))) }
        }
        if has(.reference), !one.reference.isEmpty { facts.append(.init(name: word(.reference), value: one.reference)) }
        if has(.terms), let terms = terms(one.termsId) { facts.append(.init(name: say("Terms"), value: terms.name)) }
        if has(.job), let job = job(one.jobId) { facts.append(.init(name: word(.job), value: [job.number, job.name].filter { !$0.isEmpty }.joined(separator: " "))) }
        if has(.number), let number = number(ofPartner: one.partnerId), !number.isEmpty { facts.append(.init(name: say("Customer number"), value: number)) }
        let partner = partner(one.partnerId)
        let place = partner.map { ([$0.contact] + $0.address).filter { !$0.isEmpty }.joined(separator: "\n") } ?? ""
        let own = own
        var sums: [PrintedPage.Fact] = []
        if let tax = Self.sum(one.taxes.map(\.amount)), tax.num != 0, let net = Self.sum(one.lines.map(\.amount)) {
            if has(.beforeTax) { sums.append(.init(name: word(.beforeTax), value: text(net))) }
            sums += has(.eachTax) ? one.taxes.map { .init(name: $0.account, value: money($0.amount)) } : [.init(name: word(.tax), value: text(tax))]
        }
        sums.append(.init(name: word(.total), value: money(total)))
        for paid in one.payments where has(.payments) {
            guard let amount = Self.sum([paid.amount]) else { continue }
            sums.append(.init(name: say("Payment on \(printedDay(paid.date))"), value: text(amount.negated())))
        }
        var due = total
        if let card = one.card, let paid = Self.sum([card]), let whole = Self.sum([total]), let rest = try? Money.subtract(whole, paid) {
            sums.append(.init(name: say("Paid by card"), value: text(paid.negated())))
            due = (try? rest.written()).flatMap(Amount.init) ?? total
        }
        /// Not when the price has the tax in it: then nobody could follow it.
        func takenOff(_ line: ListBusiness.Line) -> Money? {
            guard line.discount != nil, line.tax?.isIncluded != true, let quantity = InvoiceNumber.money(line.quantity), let price = InvoiceNumber.money(line.price), let net = Self.sum([line.amount]),
                  let whole = try? DocumentLine(day: "", text: "", quantity: quantity, price: price, account: nil).amount(fraction: Money.parts(of: one.currency)) else { return nil }
            return try? Money.subtract(whole, net)
        }
        var page = PrintedPage(
            title: "\(look.title.isEmpty || one.isCreditNote || kind(of: id) != .invoice ? Self.word(one, kind(of: id)) : look.title) \(one.number)", state: isDraft ? say("Draft") : nil, facts: facts,
            partner: [one.partnerName, place].filter { !$0.isEmpty },
            own: [own.name, own.address, own.phone, own.fax, own.email, own.website, own.taxNumber].filter { !$0.isEmpty },
            rows: one.lines.map { line in
                PrintedPage.Row(
                    date: printedDay(line.date), text: line.text, quantity: AmountText.typed(line.quantity), price: price(line.price),
                    discount: line.discount.map { discount in
                        discount.isPercent ? AmountText.typed(discount.amount) + "%" : price(discount.amount)
                    } ?? "", isTaxed: line.tax != nil, amount: money(line.amount), unit: line.action,
                    taxRate: line.tax.flatMap { rate(of: $0) } ?? "", tax: line.taxAmount.map(money) ?? "",
                    whole: Self.sum([line.amount] + [line.taxAmount].compactMap(\.self)).map(text) ?? "", takenOff: takenOff(line).map(text) ?? "")
            }, sums: sums, left: .init(name: word(.due), value: isDraft ? money(due) : openText(one)), notes: withNotes ? one.notes : "")
        (page.style, page.parts, page.more) = (look.style, look.parts, look.more ?? .init())
        // Whoever sends a bill has said so already.
        if kind(of: id) == .invoice {
            if !look.payable.isEmpty { page.closing.append([look.payable, own.name].filter { !$0.isEmpty }.joined(separator: " ")) }
            if !look.contact.isEmpty { page.closing.append([look.contact, own.contact, own.phone, own.email].filter { !$0.isEmpty }.joined(separator: " ")) }
            if one.posted != nil, Self.sum([one.open])?.num == 0, !page.more.received.isEmpty { page.closing.append(page.more.received) }
            page.closing.append(look.closing)
            if page.more.saysDay { page.closing.append(say("Printed on \(printedDay(when.dayOf(clock.now())))")) }
            (page.logo, page.logoHeight) = (look.logo, look.logoHeight ?? page.logoHeight)
        }
        return page
    }

    /// "8.25%"
    private func rate(of tax: TaxChoice) -> String? { rate(tax.id)?.parts.map(text).joined(separator: " + ") }

    public func savePage(_ page: PageChoices) async -> Bool { await run { _ = try await $0.call(SavePageChoices(page: page)) } }

    public func saveRules(_ rules: BusinessRulesCard) async -> Bool { await run { _ = try await $0.call(SaveBusinessRules(rules)) } }
    public func saveOwn(_ card: BusinessCard) async -> Bool { await run { _ = try await $0.call(SaveBusinessCard(card: card)) } }
}
