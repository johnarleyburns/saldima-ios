// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Observation

import SaldimaBook
import SaldimaClient
import SaldimaCore

/// Buildings, machines and furniture, and what of them is an expense in a year.
@MainActor
@Observable
public final class DepreciationModel {
    /// One that is being typed.
    public struct Draft: Equatable, Identifiable, Sendable {
        public let id: Guid
        public let isNew: Bool
        public var name = ""
        /// As typed.
        public var cost = "", atOnce = ""
        public var since: Date
        public var kind = DepreciationKind.home
        public var years = 10
        public var allowance = 0
        public var isGone = false
        public var until: Date
        public var expense: Guid?
        public var writtenOff: Guid?
        /// Of a vehicle, in percent.
        public var use = 100
        public var isHeavy = false
        /// As typed, once it is gone. Nothing typed is not zero.
        public var soldFor = "", saleCosts = ""
    }

    public enum Side: Identifiable, Sendable {
        case expense, writtenOff

        public var id: Self { self }
    }

    public var year: Int
    public private(set) var trouble: LoadTrouble?
    public private(set) var isWorking = false
    public var problem: String?
    private var reply: ListAssets.Reply?
    private let tools: any ToolCaller
    private let overview: OverviewModel
    private let clock: any Clock
    private let ids: any IDGenerator
    private let when: WhenText
    private let changed: @MainActor () async -> Void

    init(tools: any ToolCaller, overview: OverviewModel, clock: any Clock, ids: any IDGenerator, when: WhenText, changed: @escaping @MainActor () async -> Void) {
        (self.tools, self.overview, self.clock, self.ids, self.when, self.changed) = (tools, overview, clock, ids, when, changed)
        // In spring it is mostly about the year that ended.
        let today = when.dayOf(clock.now()).rawValue
        year = (Int(today.prefix(4)) ?? 2_000) - (today.dropFirst(5) < "05" ? 1 : 0)
    }

    private var thisYear: Int { Int(when.dayOf(clock.now()).rawValue.prefix(4)) ?? year }

    public var isKnown: Bool { reply != nil }
    public var cards: [ListAssets.Card] { reply?.assets ?? [] }
    public var isMidQuarter: Bool { reply?.isMidQuarter == true }

    /// From the first one that came up to now.
    public var years: [Int] {
        let first = cards.compactMap { Int($0.asset.since.prefix(4)) }.min() ?? thisYear
        return (min(first, thisYear - 1, year)...max(thisYear, year)).reversed()
    }

    public func load() async {
        let year = year
        do {
            let found = try await tools.call(ListAssets(year))
            guard year == self.year else { return }
            (reply, trouble) = (found, nil)
        } catch {
            if let found = LoadTrouble(error) { trouble = found }
        }
    }

    // MARK: What it says

    public static func name(of kind: DepreciationKind) -> String {
        switch kind {
        case .home: say("House or apartment that is rented out (27.5 years)")
        case .building: say("Shop, office or other building (39 years)")
        case .five: say("Computers, and furniture or appliances of a rental (5 years)")
        case .vehicle: say("Car, van or truck (5 years)")
        case .seven: say("Office furniture and machines (7 years)")
        case .fifteen: say("Fences, driveways and gardens (15 years)")
        case .straight: say("The same each month, over years of your own")
        }
    }

    /// With the part that is for the business, if not all of it is.
    private static func name(of asset: DepreciatedAsset) -> String { name(of: asset.kind) + (asset.share < 100 ? ", \(asset.share)%" : "") }

    public func text(_ amount: Amount) -> String { AmountText.text(amount, currency: reply?.currency ?? "USD") }
    public var total: String { reply.map { text($0.total) } ?? "" }
    public var entered: String? { reply?.entered.map(text) }
    /// The book has nothing for the year, or something else.
    public var canEnter: Bool { !isWorking && reply.map { $0.entered == nil ? AmountText.direction($0.total) == .positive : $0.entered != $0.total } == true }

    public func detail(_ card: ListAssets.Card) -> String {
        let day = Day(card.asset.since).map(when.fullDay) ?? ""
        return [Self.name(of: card.asset), day, say("Depreciated so far") + ": " + text(card.sum)].joined(separator: " \u{B7} ")
    }

    /// Of Form 4797, whose numbers and words are English.
    public struct SaleLine: Equatable, Identifiable, Sendable {
        public let line: String, name: String, amount: String
        public var id: String { name }
    }

    public func lines(_ sale: ListAssets.Sale) -> [SaleLine] {
        var lines = [
            SaleLine(line: "20", name: "Gross sales price", amount: text(sale.price)), SaleLine(line: "21", name: "Cost plus expense of sale", amount: text(sale.cost)),
            SaleLine(line: "22", name: "Depreciation allowed or allowable", amount: text(sale.writtenOff)), SaleLine(line: "23", name: "Adjusted basis", amount: text(sale.basis)),
            SaleLine(line: "24", name: "Total gain or loss", amount: text(sale.gain)),
        ]
        func add(_ line: String, _ name: String, _ amount: Amount) {
            if AmountText.direction(amount) != .zero { lines.append(SaleLine(line: line, name: name, amount: text(amount))) }
        }
        add(sale.isShort ? "10" : "25b", sale.isShort ? "Ordinary gain or loss, held 1 year or less" : "Ordinary income from depreciation (section 1245)", sale.usual)
        add("", "Unrecaptured section 1250 gain, taxed at 25% or less", sale.building)
        add("2", "Section 1231 gain or loss", sale.rest)
        return lines
    }

    public var sold: [(name: String, lines: [SaleLine])] { cards.compactMap { card in card.sale.map { (card.asset.name, lines($0)) } } }

    /// What to know about a vehicle that is being typed.
    public func advice(_ draft: Draft) -> [String] {
        guard draft.kind == .vehicle else { return [] }
        var advice: [String] = []
        if draft.use <= 50 { advice.append(say("Used for the business half of the time or less, it has neither section 179 nor the special allowance.")) }
        if !draft.isHeavy {
            advice.append(say("Up to 6,000 pounds, the IRS limits what counts each year."))
            if draft.allowance == 100, draft.use > 50, when.dayOf(draft.since).rawValue >= "2023" {
                advice.append(say("With an allowance of 100%, what is over the limit of the first year counts only after the sixth."))
            }
        } else if draft.use > 50, let year = Int(when.dayOf(draft.since).rawValue.prefix(4)), let limit = DepreciationLimits.atOnce(in: year), let most = Amount("\(limit.heavy).00") {
            advice.append(say("For most SUVs, section 179 takes no more than \(AmountText.text(most, currency: "USD"))."))
        }
        return advice
    }

    /// For a tax program or whoever prepares the return.
    public var csv: String {
        var lines = [[say("Name"), say("Kind"), say("Cost"), say("In use since"), "Section 179", say("Special allowance"), String(year), say("Depreciated so far")].map(ReportModel.field)]
        for card in cards {
            let asset = card.asset
            let amounts = [asset.cost, asset.atOnce].map { (try? $0.written()) ?? "" }
            lines.append([ReportModel.field(asset.name), ReportModel.field(Self.name(of: asset)), amounts[0], asset.since, amounts[1], "\(asset.allowance)%", card.now.rawValue, card.sum.rawValue])
        }
        if !sold.isEmpty { lines += [[""], [ReportModel.field(say("Name")), "Form 4797", "", ReportModel.field(say("Amount"))]] }
        for card in cards {
            guard let sale = card.sale else { continue }
            for line in self.lines(sale) { lines.append([card.asset.name, line.line, line.name, line.amount].map(ReportModel.field)) }
        }
        return lines.map { $0.joined(separator: ",") }.joined(separator: "\n") + "\n"
    }

    // MARK: Accounts

    private var accounts: [Overview.Account] { overview.overview?.accounts.filter { !$0.hidden && !$0.placeholder } ?? [] }

    public func name(of account: Guid?) -> String { account.flatMap { id in overview.overview?.accounts.first { $0.id == id }?.name } ?? say("Choose") }

    public func title(of side: Side) -> String { side == .expense ? say("Expense") : say("Accumulated Depreciation") }

    public func choices(_ side: Side, search: String) -> CategoryList {
        overview.overview.map { side == .expense ? .costs($0, search: search) : .owned($0, search: search) } ?? CategoryList(nothing: ())
    }

    /// Beside which a new one belongs.
    public func parent(for side: Side) -> Overview.Account? {
        let type = side == .expense ? "EXPENSE" : "ASSET", all = overview.overview?.accounts.filter { $0.type == type } ?? []
        return all.first { one in !all.contains { $0.id == one.parentId } }
    }

    /// The same as for the last one, or the one that has the name.
    private func usual(_ side: Side) -> Guid? {
        if let last = cards.last?.asset { return side == .expense ? last.expense : last.writtenOff }
        let names = side == .expense ? [say("Depreciation"), "Depreciation"] : [say("Accumulated Depreciation"), "Accumulated Depreciation"]
        return accounts.first { $0.type == (side == .expense ? "EXPENSE" : "ASSET") && names.contains($0.name) }?.id
    }

    // MARK: Changes

    public func newDraft() -> Draft {
        Draft(id: ids.guid(), isNew: true, since: clock.now(), until: clock.now(), expense: usual(.expense), writtenOff: usual(.writtenOff))
    }

    public func draft(of asset: DepreciatedAsset) -> Draft {
        func typed(_ amount: Money) -> String { amount.num == 0 ? "" : AmountText.typed((try? amount.written()) ?? "") }
        func date(_ day: String?) -> Date? { day.flatMap(Day.init).flatMap(when.date) }
        return Draft(
            id: asset.id, isNew: false, name: asset.name, cost: typed(asset.cost), atOnce: typed(asset.atOnce), since: date(asset.since) ?? clock.now(), kind: asset.kind, years: asset.years,
            allowance: asset.allowance, isGone: asset.until != nil, until: date(asset.until) ?? clock.now(), expense: asset.expense, writtenOff: asset.writtenOff, use: asset.share, isHeavy: asset.isHeavy == true, soldFor: asset.soldFor.map { AmountText.typed((try? $0.written()) ?? "") } ?? "", saleCosts: asset.saleCosts.map(typed) ?? "")
    }

    public func save(_ draft: Draft) async -> Bool {
        let currency = reply?.currency ?? "USD"
        func money(_ text: String) -> Money? {
            if text.trimmingCharacters(in: .whitespaces).isEmpty { return .zero }
            return AmountText.read(text, in: currency).flatMap { try? Money.parseExact($0.rawValue) }
        }
        guard let cost = money(draft.cost), let atOnce = money(draft.atOnce), let soldFor = money(draft.soldFor), let saleCosts = money(draft.saleCosts) else {
            problem = say("That is not an amount.")
            return false
        }
        guard let expense = draft.expense, let writtenOff = draft.writtenOff else {
            problem = say("Choose an account.")
            return false
        }
        // What does not belong to its kind is not kept.
        let isVehicle = draft.kind == .vehicle, isQuick = draft.kind.isAmerican && !draft.kind.isBuilding && !(isVehicle && draft.use <= 50)
        var asset = DepreciatedAsset(
            id: draft.id, name: draft.name, cost: cost, since: when.dayOf(draft.since).rawValue, kind: draft.kind, years: draft.years, atOnce: isQuick ? atOnce : .zero,
            allowance: isQuick ? draft.allowance : 0, until: draft.isGone ? when.dayOf(draft.until).rawValue : nil, expense: expense, writtenOff: writtenOff, use: isVehicle ? draft.use : nil, isHeavy: isVehicle ? draft.isHeavy : nil)
        if draft.isGone, !draft.soldFor.trimmingCharacters(in: .whitespaces).isEmpty { (asset.soldFor, asset.saleCosts) = (soldFor, saleCosts) }
        return await run { [asset] in _ = try await $0.call(SaveAsset(asset)) }
    }

    public func delete(_ id: Guid) async -> Bool { await run { _ = try await $0.call(DeleteAsset(id)) } }

    public func enter() async { _ = await run { [year] in _ = try await $0.call(EnterDepreciation(year)) } }

    private func run(_ work: (any ToolCaller) async throws -> Void) async -> Bool {
        guard !isWorking else { return false }
        isWorking = true
        defer { isWorking = false }
        do {
            try await work(tools)
            problem = nil
            await load()
            await changed()
            return true
        } catch {
            problem = if case .refused(let message) = LoadTrouble(error) { message } else { say("That was not saved. Please try again.") }
            return false
        }
    }
}
