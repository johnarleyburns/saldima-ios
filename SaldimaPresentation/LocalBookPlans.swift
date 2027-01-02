// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

import SaldimaBook
import SaldimaClient
import SaldimaCore

/// Transactions that happen again and again.
extension LocalBook {
    /// How formulas are written here.
    static var hasDecimalComma: Bool { NumberHabits.current.decimal == "," }

    private var today: String { when.dayOf(clock.now()).rawValue }

    func plans() async throws -> ListPlans.Reply {
        let store = try opened().store, today = today
        let all = try await store.scheduledTransactions(), own = try await store.bookCurrency()?.code ?? "USD"
        var due: [ListPlans.Due] = [], soon: [ListPlans.Due] = []
        func one(_ found: DueScheduledInstance, count: Int) async throws -> ListPlans.Due {
            // Half of all that moves.
            let sides = try await store.sides(of: found, hasDecimalComma: Self.hasDecimalComma)
            let sum = try sides?.map(\.value).filter { $0.num > 0 }.reduce(Money.zero, Money.add)
            return .init(plan: found.scheduledTransactionGuid, day: try Self.day(found.date), count: count, amount: try sum.map(Self.cents), isPostponed: found.isPostponed)
        }
        let waiting = try await store.dueScheduledInstances(asOf: today)
        for found in waiting where found.isPostponed { due.append(try await one(found, count: 1)) }
        for (_, found) in Dictionary(grouping: waiting.filter { !$0.isPostponed }, by: \.scheduledTransactionGuid) {
            let waiting = found.filter { $0.action != .reminder }
            if let first = waiting.first {
                due.append(try await one(first, count: waiting.count))
            } else if let first = found.first {
                soon.append(try await one(first, count: 1))
            }
        }
        func order(_ list: [ListPlans.Due]) -> [ListPlans.Due] { list.sorted { ($0.day.rawValue, $0.plan.rawValue) < ($1.day.rawValue, $1.plan.rawValue) } }
        return .init(
            currency: own, plans: try all.map { try Self.plan($0, own) }, due: order(due), soon: order(soon))
    }

    func savePlan(_ call: SavePlan) async throws -> SavePlan.Reply {
        let store = try opened().store, plan = call.plan
        let there = try await store.scheduledTransaction(plan.id)
        // Sent twice.
        if call.isNew, there != nil { return .init(id: plan.id) }
        guard call.isNew || there != nil else { throw Self.gonePlan }
        let name = Self.words(plan.name), text = Self.words(plan.description)
        guard !name.isEmpty || !text.isEmpty else { throw Self.invalid(say("Add a description.")) }
        guard !plan.rules.isEmpty, plan.rules.allSatisfy({ (1...1000).contains($0.every) }) else { throw Self.invalid(say("Say how often it happens.")) }
        if case .on(let day) = plan.end, day < plan.start { throw Self.invalid(say("The last day is before the first one.")) }
        let own = try await currency(of: store)
        let sides: [ScheduledSplit] = if plan.sides.isEmpty, there?.isPlain == false {
            []
        } else if plan.sides.contains(where: \.isFormula) {
            try await formulas(plan.sides, in: store)
        } else {
            try await fixed(plan.sides, in: store, as: plan.currency ?? there?.currency ?? own)
        }
        let rules = plan.rules.map(Self.recurrence)
        let draft = ScheduledTransactionDraft(
            name: name.isEmpty ? text : name, enabled: plan.isOn, autoCreate: plan.entersItself, autoCreateNotify: there?.autoCreateNotify ?? false,
            advanceCreateDays: max(0, plan.daysAhead), advanceRemindDays: max(0, plan.remindDays), start: plan.start.rawValue,
            end: Self.end(plan.end), recurrence: rules[0], also: Array(rules.dropFirst()),
            templateSplits: sides,
            text: text.isEmpty ? name : text, number: Self.words(plan.number), notes: Self.words(plan.notes),
            currency: plan.currency ?? there.map(\.currency))
        try await saving {
            if call.isNew {
                try await store.createScheduledTransaction(draft, as: plan.id, ids: ids)
            } else {
                try await store.changeScheduledTransaction(plan.id, to: draft, ids: ids)
            }
        }
        return .init(id: plan.id)
    }

    private func fixed(_ sides: [Plan.Side], in store: BookStore, as code: String) async throws -> [ScheduledSplit] {
        guard sides.count >= 2, Set(sides.map(\.accountId)).count >= 2 else { throw Self.invalid(say("Choose two different accounts.")) }
        _ = try await check(sides.map(\.accountId), in: store, anyCurrency: true, shares: true)
        let splits = try sides.map { ScheduledSplit(accountGuid: $0.accountId, value: try Money.parse($0.amount.rawValue, in: code), memo: Self.words($0.memo)) }
        guard splits.allSatisfy({ $0.value.num != 0 }) else { throw Self.invalid(say("The amount must be more than zero.")) }
        guard try splits.reduce(Money.zero, { try Money.add($0, $1.value) }).num == 0 else { throw Self.unequal }
        return splits
    }

    private func formulas(_ sides: [Plan.Side], in store: BookStore) async throws -> [ScheduledSplit] {
        guard Set(sides.map(\.accountId)).count >= 2 else { throw Self.invalid(say("Choose two different accounts.")) }
        _ = try await check(sides.map(\.accountId), in: store, anyCurrency: true, shares: true)
        return try sides.map { side in
            let debit = Self.words(side.debit ?? ""), credit = Self.words(side.credit ?? "")
            for text in [debit, credit] where !text.isEmpty && !Self.isFormula(text) { throw Self.invalid(say("The app cannot work out \u{201C}\(text)\u{201D}.")) }
            return .init(accountGuid: side.accountId, value: .zero, memo: Self.words(side.memo), formula: .init(debit: debit, credit: credit))
        }
    }

    static func isFormula(_ text: String) -> Bool { (try? Formula(text)) != nil }

    /// What a formula without letters comes to.
    static func cents(of formula: String) -> Money? { try? Formula(formula, hasDecimalComma: hasDecimalComma).amount() }

    func deletePlan(_ id: Guid) async throws -> DeletePlan.Reply {
        let store = try opened().store
        guard try await store.scheduledTransaction(id) != nil else { throw Self.gonePlan }
        try await saving { try await store.deleteScheduledTransaction(id) }
        return .init(id: id)
    }

    func enterPlanned(_ call: EnterPlanned) async throws -> EnterPlanned.Reply {
        let store = try opened().store
        guard let plan = try await store.scheduledTransaction(call.plan) else { throw Self.gonePlan }
        // One that was decided already, or that has another before it, would be entered twice or leave a gap.
        let waiting = try await store.dueScheduledInstances(asOf: today).filter { $0.scheduledTransactionGuid == call.plan }
        guard let first = waiting.first(where: { $0.isPostponed && $0.date == call.day.rawValue }) ?? waiting.first(where: { !$0.isPostponed }), first.date == call.day.rawValue else {
            throw ToolFailure(code: .conflict, message: say("This has changed. Pull down to look again."), retryable: false)
        }
        if call.isSkipped {
            try await saving { try await store.skipScheduledInstance(plan.guid, date: first.date) }
            return .init(id: plan.guid)
        }
        guard plan.canEnter else { throw Self.invalid(Self.onlyDesktop) }
        _ = try await check((plan.templateSplits + plan.formulaSplits).map(\.accountGuid), in: store, anyCurrency: true, shares: true)
        let letters = call.letters.mapValues { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.value.isEmpty }
        do {
            try await store.check(first, letters: letters, hasDecimalComma: Self.hasDecimalComma)
        } catch FormulaError.unknown(let letter) {
            throw Self.invalid(say("Fill in \u{201C}\(letter)\u{201D} first."))
        } catch ScheduledTransactionError.noPrice(let unit, let other) {
            throw Self.noPrice(of: unit, in: other)
        } catch is FormulaError {
            throw Self.invalid(say("No amount comes out of that. Check the numbers."))
        }
        return .init(id: try await saving {
            try await store.approveScheduledInstance(plan.guid, date: first.date, letters: letters, hasDecimalComma: Self.hasDecimalComma, ids: ids)
        })
    }

    func enterAutomatic() async throws -> EnterAutomatic.Reply {
        let store = try opened().store, today = today
        let ready = Set(try await store.scheduledTransactions().filter { $0.canEnter && $0.asks.isEmpty }.map(\.guid))
        var due: [DueScheduledInstance] = []
        for one in try await store.dueScheduledInstances(asOf: today) where ready.contains(one.scheduledTransactionGuid) && (one.action == .autoPost || one.action == .autoPostNotify) {
            // Without a price for another currency it waits.
            if try await store.sides(of: one, hasDecimalComma: Self.hasDecimalComma) != nil { due.append(one) }
        }
        guard !due.isEmpty else { return .init(entries: []) }
        _ = try await saving { try await store.processDueScheduledTransactions(asOf: today, hasDecimalComma: Self.hasDecimalComma, ids: ids) }
        return .init(entries: try due.map { .init(name: $0.name, day: try Self.day($0.date)) })
    }

    // MARK: From one to the other

    static var onlyDesktop: String { say("This one has a formula that the app cannot read. Enter it in desktop GnuCash.") }

    private static var gonePlan: ToolFailure { ToolFailure(code: .notFound, message: say("This is no longer in your book."), retryable: false) }

    private static func words(_ text: String) -> String { String(text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(500)) }

    private static func day(_ text: String) throws -> Day {
        guard let day = Day(text) else { throw ClientError.badReply }
        return day
    }

    private static func recurrence(_ rule: Plan.Rule) -> Recurrence {
        let period: PeriodType = switch rule.period {
        case .once: .once
        case .day: .day
        case .week: .week
        case .month: .month
        case .endOfMonth: .endOfMonth
        case .nthWeekday: .nthWeekday
        case .lastWeekday: .lastWeekday
        case .year: .year
        }
        return Recurrence(periodType: period, multiplier: rule.every, start: rule.start.rawValue, weekendAdjust: WeekendAdjust(rawValue: rule.weekend.rawValue) ?? .none)
    }

    private static func end(_ end: Plan.End) -> ScheduledEndCondition? {
        switch end {
        case .never: nil
        case .on(let day): .date(day.rawValue)
        case .after(let count): .occurrences(count)
        }
    }

    private static func plan(_ one: ScheduledTransaction, _ own: String) throws -> Plan {
        let end: Plan.End = switch one.end {
        case .date(let day): .on(try Self.day(day))
        case .occurrences(let count): .after(one.remaining ?? count)
        case nil: .never
        }
        let rules = try one.recurrences.map { rule in
            Plan.Rule(
                .init(rawValue: rule.periodType.rawValue) ?? .once, every: rule.multiplier, start: try day(rule.start),
                weekend: .init(rawValue: rule.weekendAdjust.rawValue) ?? .none)
        }
        return Plan(
            id: one.guid, name: one.name, description: one.text, number: one.number, notes: one.notes, isOn: one.enabled,
            entersItself: one.autoCreate, daysAhead: one.advanceCreateDays, remindDays: one.advanceRemindDays, start: try day(one.start),
            next: try one.nextDay().map(day), end: end, rules: rules,
            sides: try (one.templateSplits + one.formulaSplits).map {
                .init(accountId: $0.accountGuid, amount: try cents($0.value), memo: $0.memo, debit: $0.formula?.debit, credit: $0.formula?.credit)
            }, isPlain: one.isPlain, canEnter: one.canEnter, asks: one.asks, currency: one.currency == own ? nil : one.currency)
    }
}
