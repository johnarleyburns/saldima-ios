// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Observation

import SaldimaClient
import SaldimaCore

/// Transactions that happen again and again: all of them, and the ones whose day has come.
@MainActor
@Observable
public final class PlansModel {
    public struct Row: Equatable, Identifiable, Sendable {
        public let plan: Plan
        public let title: String
        public let subtitle: String
        public let amount: String
        /// The day to enter, for one that is due.
        public fileprivate(set) var day: Day?
        /// Everything about it is known, and it can be entered with one touch.
        public var isReady = false
        public var id: String { plan.id.rawValue + (day?.rawValue ?? "") }
        public var spoken: String { "\(title), \(AmountText.spoken(amount)), \(subtitle)" }
    }

    public private(set) var trouble: LoadTrouble?
    public private(set) var isWorking = false
    public var problem: String?
    /// What was entered without asking, until it is entered again.
    public private(set) var entered: String?

    /// What was typed for the letters of one that is due.
    private var letters: [String: [String: String]] = [:]
    private var known: (book: String, reply: ListPlans.Reply)?
    private let tools: any ToolCaller
    private let overview: OverviewModel
    private let clock: any Clock
    private let when: WhenText
    @ObservationIgnored var onChange: @MainActor () async -> Void = {}

    public init(tools: any ToolCaller, overview: OverviewModel, clock: any Clock, when: WhenText) {
        (self.tools, self.overview, self.clock, self.when) = (tools, overview, clock, when)
    }

    // MARK: What shows

    private var reply: ListPlans.Reply? {
        // Nothing of another book.
        guard let known, let book = overview.overview?.book.id, known.book == book else { return nil }
        return known.reply
    }

    public var isKnown: Bool { reply != nil }
    public var isUsed: Bool { reply?.plans.isEmpty == false }

    /// How many plans wait for a decision.
    public var waiting: Int { reply?.due.count ?? 0 }

    public var summary: String {
        guard let reply else { return "" }
        if reply.due.count == 1 { return say("1 is due") }
        if reply.due.count > 1 { return say("\(count: reply.due.count) are due") }
        guard let next = reply.plans.filter(\.isOn).compactMap({ plan in plan.next.map { ($0, plan.name) } }).min(by: { $0 < $1 }) else { return say("Nothing planned") }
        return say("Next: \(next.1), \(when.shortDay(next.0, now: clock.now()))")
    }

    public var due: [Row] {
        guard let reply else { return [] }
        return reply.due.compactMap { one in
            reply.plans.first { $0.id == one.plan }.map { plan in
                let day = when.shortDay(one.day, now: clock.now())
                return row(plan, one.count == 1 ? day : say("\(day), and \(count: one.count - 1) more"), due: one)
            }
        }
    }

    public var soon: [Row] {
        guard let reply else { return [] }
        return reply.soon.compactMap { one in reply.plans.first { $0.id == one.plan }.map { plan in
            var found = row(plan, when.shortDay(one.day, now: clock.now()), due: one)
            (found.day, found.isReady) = (nil, false)
            return found
        } }
    }

    public var all: [Row] {
        guard let reply else { return [] }
        return reply.plans.sorted { ($0.isOn ? 0 : 1, $0.next?.rawValue ?? "9", $0.name) < ($1.isOn ? 0 : 1, $1.next?.rawValue ?? "9", $1.name) }.map { plan in
            let often = RepeatModel.text(plan.rules)
            let next = !plan.isOn ? say("Off") : plan.next.map { say("next \(when.shortDay($0, now: clock.now()))") } ?? say("finished")
            return row(plan, "\(often) \u{B7} \(next)")
        }
    }

    private func row(_ plan: Plan, _ subtitle: String, due: ListPlans.Due? = nil) -> Row {
        // Half of all that moves.
        let sum = BusinessModel.sum(plan.sides.map(\.amount).filter { !$0.rawValue.hasPrefix("-") })
        let amount = due.map(\.amount) ?? (plan.canEnter && !plan.sides.contains(where: \.isFormula) ? sum.flatMap { try? $0.formatted(fraction: 100) }.flatMap(Amount.init) : nil)
        return Row(
            plan: plan, title: plan.name, subtitle: subtitle,
            amount: amount.map { AmountText.text($0, currency: plan.currency ?? reply?.currency ?? "USD") } ?? "", day: due?.day, isReady: due?.amount != nil)
    }

    // MARK: Doing

    public func load() async {
        guard let book = overview.overview?.book.id else { return }
        do {
            let found = try await tools.call(ListPlans())
            guard overview.overview?.book.id == book else { return }
            (known, trouble) = ((book, found), nil)
        } catch {
            if let found = LoadTrouble(error) { trouble = found }
        }
    }

    /// When the app is opened. Trouble is no reason to stop anybody here: the plans stay due.
    func enterAutomatic() async {
        guard let found = try? await tools.call(EnterAutomatic()).entries, !found.isEmpty else { return }
        entered = found.count == 1
            ? say("\(found[0].name), \(when.shortDay(found[0].day, now: clock.now())), was entered by itself.")
            : say("\(count: found.count) scheduled transactions were entered by themselves.")
        await onChange()
        await load()
    }

    public subscript(_ letter: String, of row: Row) -> String {
        get { letters[row.id]?[letter] ?? "" }
        set { letters[row.id, default: [:]][letter] = newValue }
    }

    /// Every letter that it asks for has something.
    public func canEnter(_ row: Row) -> Bool {
        row.plan.canEnter && row.plan.asks.allSatisfy { !self[$0, of: row].trimmingCharacters(in: .whitespaces).isEmpty }
    }

    public func enter(_ row: Row) async { await decide(row, isSkipped: false) }
    public func skip(_ row: Row) async { await decide(row, isSkipped: true) }

    /// Everything that is due, the oldest first.
    public func enterAll() async {
        guard !isWorking else { return }
        (isWorking, problem) = (true, nil)
        while problem == nil, let row = due.first(where: \.isReady) { await send(row, isSkipped: false) }
        isWorking = false
        await onChange()
    }

    /// So many can be entered at once.
    public var ready: Int { reply?.due.filter { $0.amount != nil }.map(\.count).reduce(0, +) ?? 0 }

    public func delete(_ plan: Plan) async {
        problem = nil
        do {
            _ = try await tools.call(DeletePlan(id: plan.id))
        } catch {
            problem = text(of: error)
        }
        await load()
    }

    private func decide(_ row: Row, isSkipped: Bool) async {
        guard !isWorking else { return }
        (isWorking, problem) = (true, nil)
        await send(row, isSkipped: isSkipped)
        isWorking = false
        if !isSkipped { await onChange() }
    }

    private func send(_ row: Row, isSkipped: Bool) async {
        guard let day = row.day else { return }
        do {
            _ = try await tools.call(EnterPlanned(plan: row.plan.id, day: day, isSkipped: isSkipped, letters: isSkipped ? [:] : letters[row.id] ?? [:]))
            letters[row.id] = nil
        } catch {
            problem = text(of: error)
        }
        await load()
    }

    private func text(of error: any Error) -> String {
        if case .refused(let message) = LoadTrouble(error) { message } else { say("That was not saved. Please try again.") }
    }
}
