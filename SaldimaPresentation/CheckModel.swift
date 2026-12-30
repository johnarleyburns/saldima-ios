// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Observation

import SaldimaClient
import SaldimaCore

/// Prints checks: which payments, on which paper, and where on it.
@MainActor
@Observable
public final class CheckModel: Identifiable {
    public private(set) var trouble: LoadTrouble?
    public private(set) var checks: [CheckCard] = []
    public private(set) var isKnown = false
    public var picked: Set<Guid> = []
    public var choices = CheckChoices()
    /// The name and the address below it, for a window in the envelope. Only for a check by itself.
    public var address = ""
    public var problem: String?
    /// One payment that was chosen before.
    public let isSingle: Bool
    private let question: GetChecks
    private var saved = CheckChoices()
    private let tools: any ToolCaller
    private let ids: any IDGenerator
    private let when: WhenText

    private init(_ question: GetChecks, tools: any ToolCaller, ids: any IDGenerator, when: WhenText) {
        (self.question, self.tools, self.ids, self.when) = (question, tools, ids, when)
        isSingle = question.transaction != nil
    }

    convenience init(transaction: Guid, tools: any ToolCaller, ids: any IDGenerator, when: WhenText) { self.init(GetChecks(transaction: transaction), tools: tools, ids: ids, when: when) }
    convenience init(account: Guid, tools: any ToolCaller, ids: any IDGenerator, when: WhenText) { self.init(GetChecks(account: account), tools: tools, ids: ids, when: when) }

    public func load() async {
        guard !isKnown else { return }
        do {
            let reply = try await tools.call(question)
            (checks, choices, saved, isKnown, trouble) = (reply.checks, reply.choices, reply.choices, true, nil)
            if isSingle, let one = checks.first { picked = [one.id] }
            showAddress()
        } catch {
            if let found = LoadTrouble(error) { trouble = found }
        }
    }

    // MARK: Which

    public func turn(_ check: Guid) {
        if picked.remove(check) == nil { picked.insert(check) }
        showAddress()
    }

    public func title(_ check: CheckCard) -> String { check.payee.isEmpty ? say("No description") : check.payee }
    public func detail(_ check: CheckCard) -> String { [when.fullDay(check.day), check.number].filter { !$0.isEmpty }.joined(separator: " \u{B7} ") }
    public func amount(_ check: CheckCard) -> String { AmountText.text(check.amount, currency: check.currency) }

    /// The oldest first, as checks are numbered.
    private var chosen: [CheckCard] { checks.filter { picked.contains($0.id) }.reversed() }

    private func showAddress() {
        address = chosen.count == 1 ? chosen.first.map { ([$0.payee] + $0.address).joined(separator: "\n") } ?? "" : ""
    }

    // MARK: How

    public var layouts: [CheckLayout] { CheckLayout.usual + choices.own }
    public var layout: CheckLayout { layouts.first { $0.id == choices.layout } ?? CheckLayout.usual[0] }
    public var isOwn: Bool { choices.own.contains { $0.id == layout.id } }
    public var asksForAddress: Bool { layout.hasAddress && picked.count == 1 }

    /// "Top", "Middle", "Bottom", where a sheet has several.
    public var places: [String] {
        guard layout.perSheet > 1 else { return [] }
        return layout.places.map {
            switch $0 {
            case "Top": say("Top")
            case "Middle": say("Middle")
            case "Bottom": say("Bottom")
            default: $0
            }
        }
    }

    public func name(of style: CheckChoices.DateStyle) -> String {
        // The last day of a year tells which one is the month.
        let day = Day("2026-12-31") ?? when.dayOf(Date(timeIntervalSince1970: 0))
        return style == .pattern ? say("Another one") : text(day, style)
    }

    func text(_ day: Day, _ style: CheckChoices.DateStyle) -> String {
        switch style {
        case .local: formatted(day, when.locale) { $0.setLocalizedDateFormatFromTemplate("yyyyMMdd") }
        case .american: strftime("%m/%d/%Y", day)
        case .british: strftime("%d/%m/%Y", day)
        case .european: strftime("%d.%m.%Y", day)
        case .iso: day.rawValue
        case .words: formatted(day, when.locale) { $0.dateStyle = .long }
        case .pattern: strftime(choices.pattern, day)
        }
    }

    private func formatted(_ day: Day, _ locale: Locale, _ set: (DateFormatter) -> Void) -> String {
        let format = DateFormatter()
        (format.calendar, format.locale, format.timeZone) = (Calendar(identifier: .gregorian), locale, .gmt)
        set(format)
        return date(day).map(format.string) ?? day.rawValue
    }

    private func date(_ day: Day) -> Date? {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        let parts = day.rawValue.split(separator: "-").compactMap { Int($0) }
        return parts.count == 3 ? calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2])) : nil
    }

    /// The letters that GnuCash knows, too: %d %e %m %b %B %y %Y %a %A.
    private func strftime(_ pattern: String, _ day: Day) -> String {
        let letters: [Character: String] = ["d": "dd", "e": "d", "m": "MM", "b": "MMM", "B": "MMMM", "y": "yy", "Y": "yyyy", "a": "EEE", "A": "EEEE"]
        var text = "", isMark = false
        for sign in pattern {
            if isMark {
                text += letters[sign].map { letters in formatted(day, when.locale) { $0.dateFormat = letters } } ?? (sign == "%" ? "%" : "%\(sign)")
                isMark = false
            } else if sign == "%" { isMark = true } else { text.append(sign) }
        }
        return text
    }

    /// "MMDDYYYY"
    private func dateHint(_ day: Day) -> String {
        switch choices.dates {
        case .american: "MMDDYYYY"
        case .british, .european: "DDMMYYYY"
        case .iso: "YYYYMMDD"
        case .local, .words, .pattern: ""
        }
    }

    // MARK: On paper

    public var sheets: [[CheckText]] { layout.sheets(chosen.map(texts), from: places.isEmpty ? 0 : choices.place) }

    /// For the file.
    public var fileName: String { chosen.count == 1 ? chosen.first.map(title) ?? say("Checks") : say("Checks") }

    private func texts(_ check: CheckCard) -> CheckTexts {
        let coins = Money.coins(of: check.currency), money = (try? Money.parseHalfUp(check.amount.rawValue, fraction: coins)) ?? .zero
        let own = asksForAddress ? address.split(separator: "\n", omittingEmptySubsequences: false).map(String.init) : []
        return CheckTexts(
            lines: [
                .payee: [check.payee], .date: [text(check.day, choices.dates)], .notes: [check.notes], .number: [check.number], .memo: [check.memo], .action: [check.action],
                .words: [AmountInWords.text(money, coins: coins, language: when.locale.language.languageCode?.identifier ?? "en")], .amount: [plain(check)], .address: own,
                .splitAccounts: check.sides.map(\.account), .splitAmounts: check.sides.map { AmountText.text($0.amount, currency: check.currency) }, .splitMemos: check.sides.map(\.memo),
            ], dateFormat: dateHint(check.day))
    }

    /// Without the sign of the currency, which is printed on the paper.
    private func plain(_ check: CheckCard) -> String {
        AmountText.text(check.amount, currency: check.currency).filter { !$0.isLetter && $0.unicodeScalars.allSatisfy { $0.properties.generalCategory != .currencySymbol } }
            .trimmingCharacters(in: .whitespaces)
    }

    // MARK: Changing how

    /// When the options are left.
    public func keep() async {
        guard choices != saved else { return }
        do {
            _ = try await tools.call(SaveCheckChoices(choices: choices))
            (saved, problem) = (choices, nil)
        } catch {
            problem = if case .refused(let message) = LoadTrouble(error) { message } else { say("That was not saved. Please try again.") }
        }
    }

    /// A copy of the one that is chosen, to be moved about.
    public func makeOwn() {
        var new = layout
        (new.id, new.title) = (ids.guid().rawValue, say("Own layout"))
        choices.own.append(new)
        choices.layout = new.id
    }

    public func change(_ layout: CheckLayout) {
        guard let place = choices.own.firstIndex(where: { $0.id == layout.id }) else { return }
        choices.own[place] = layout
    }

    public func deleteOwn() {
        choices.own.removeAll { $0.id == choices.layout }
        choices.layout = CheckLayout.usual[0].id
    }

    /// A check format of desktop GnuCash.
    public func takeIn(_ file: Data) {
        guard let text = String(data: file, encoding: .utf8), var layout = try? CheckLayout.read(text) else { return problem = say("This is not a check format of GnuCash.") }
        if CheckLayout.usual.contains(where: { $0.id == layout.id }) { layout.id = ids.guid().rawValue }
        choices.own.removeAll { $0.id == layout.id }
        choices.own.append(layout)
        (choices.layout, problem) = (layout.id, nil)
    }

    public static func title(of kind: CheckLayout.Kind) -> String {
        switch kind {
        case .payee: say("Payee")
        case .date: say("Date")
        case .notes: say("Notes")
        case .number: say("Number")
        case .memo: say("Memo")
        case .action: say("Action")
        case .words: say("Amount in words")
        case .amount: say("Amount")
        case .address: say("Address")
        case .splitAccounts: say("Categories")
        case .splitAmounts: say("Amounts of the categories")
        case .splitMemos: say("Memos of the categories")
        case .text: say("Text")
        }
    }
}
