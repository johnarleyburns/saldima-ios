// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

import SaldimaBook
import SaldimaClient
import SaldimaCore

/// Transactions that happen again and again.
extension LocalBook {
    private var today: String { when.dayOf(clock.now()).rawValue }

    func plans() async throws -> ListPlans.Reply {
        let store = try opened().store, today = today
        let all = try await store.scheduledTransactions()
        var due: [ListPlans.Due] = [], soon: [ListPlans.Due] = []
        for (id, found) in Dictionary(grouping: try await store.dueScheduledInstances(asOf: today), by: \.scheduledTransactionGuid) {
            let waiting = found.filter { $0.action != .reminder }
            if let first = waiting.first {
                due.append(.init(plan: id, day: try Self.day(first.date), count: waiting.count))
            } else if let first = found.first {
                soon.append(.init(plan: id, day: try Self.day(first.date), count: 1))
            }
        }
        func order(_ list: [ListPlans.Due]) -> [ListPlans.Due] { list.sorted { ($0.day.rawValue, $0.plan.rawValue) < ($1.day.rawValue, $1.plan.rawValue) } }
        return .init(
            currency: try await store.bookCurrency()?.code ?? "USD", plans: try all.map(Self.plan), due: order(due), soon: order(soon))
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
        let sides = there?.isPlain == false ? [] : try await checked(plan.sides.map { .init(accountId: $0.accountId, amount: $0.amount, memo: $0.memo) }, in: store)
        let rules = plan.rules.map(Self.recurrence)
        let draft = ScheduledTransactionDraft(
            name: name.isEmpty ? text : name, enabled: plan.isOn, autoCreate: plan.entersItself, autoCreateNotify: there?.autoCreateNotify ?? false,
            advanceCreateDays: max(0, plan.daysAhead), advanceRemindDays: max(0, plan.remindDays), start: plan.start.rawValue,
            end: Self.end(plan.end), recurrence: rules[0], also: Array(rules.dropFirst()),
            templateSplits: sides.map { .init(accountGuid: $0.accountGuid, value: $0.value, memo: $0.memo) },
            text: text.isEmpty ? name : text, number: Self.words(plan.number), notes: Self.words(plan.notes))
        try await saving {
            if call.isNew {
                try await store.createScheduledTransaction(draft, as: plan.id, ids: ids)
            } else {
                try await store.changeScheduledTransaction(plan.id, to: draft, ids: ids)
            }
        }
        return .init(id: plan.id)
    }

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
        guard let first = try await store.dueScheduledInstances(asOf: today).first(where: { $0.scheduledTransactionGuid == call.plan }), first.date == call.day.rawValue else {
            throw ToolFailure(code: .conflict, message: say("This has changed. Pull down to look again."), retryable: false)
        }
        if call.isSkipped {
            try await saving { try await store.skipScheduledInstance(plan.guid, date: first.date) }
            return .init(id: plan.guid)
        }
        guard plan.isPlain else { throw Self.invalid(say("This one has a formula or another currency. Enter it in desktop GnuCash.")) }
        _ = try await checked(plan.templateSplits.map { .init(accountId: $0.accountGuid, amount: try Self.cents($0.value), memo: $0.memo) }, in: store)
        return .init(id: try await saving { try await store.approveScheduledInstance(plan.guid, date: first.date, ids: ids) })
    }

    func enterAutomatic() async throws -> EnterAutomatic.Reply {
        let store = try opened().store, today = today
        let plain = Set(try await store.scheduledTransactions().filter(\.isPlain).map(\.guid))
        let due = try await store.dueScheduledInstances(asOf: today).filter { plain.contains($0.scheduledTransactionGuid) && ($0.action == .autoPost || $0.action == .autoPostNotify) }
        guard !due.isEmpty else { return .init(entries: []) }
        _ = try await saving { try await store.processDueScheduledTransactions(asOf: today, ids: ids) }
        return .init(entries: try due.map { .init(name: $0.name, day: try Self.day($0.date)) })
    }

    // MARK: From one to the other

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

    private static func plan(_ one: ScheduledTransaction) throws -> Plan {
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
            sides: try one.templateSplits.map { .init(accountId: $0.accountGuid, amount: try cents($0.value), memo: $0.memo) }, isPlain: one.isPlain)
    }
}
