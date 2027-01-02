// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Observation

import SaldimaBook
import SaldimaClient
import SaldimaCore

/// How often something happens: the part of the form that only a plan has.
@MainActor
@Observable
public final class RepeatModel {
    public enum Often: Hashable, CaseIterable, Sendable {
        case once, daily, weekly, monthly, yearly
        /// Any rules at all, one below the other.
        case several

        public var title: String {
            switch self {
            case .once: say("Once")
            case .daily: say("Daily")
            case .weekly: say("Weekly")
            case .monthly: say("Monthly")
            case .yearly: say("Yearly")
            case .several: say("Several rules")
            }
        }
    }

    /// What stays the same from month to month.
    public enum Monthly: Hashable, Sendable {
        case sameDay, lastDay, sameWeekday, lastWeekday
    }

    public enum Ending: Hashable, CaseIterable, Sendable {
        case never, onDay, afterTimes

        public var title: String {
            switch self {
            case .never: say("Never")
            case .onDay: say("On a day")
            case .afterTimes: say("After a number of times")
            }
        }
    }

    /// Of a month, the second one. The last day is 0.
    public typealias DayNumber = Int

    struct Fields: Equatable {
        var often = Often.monthly
        var every = 1
        /// From Sunday on. Empty is the weekday of the first day.
        var weekdays: Set<Int> = []
        var monthly = Monthly.sameDay
        var second: DayNumber?
        var weekend = Plan.Rule.Weekend.none
        var ending = Ending.never
        var last: Day?
        var times = 12
        var entersItself = false
        var daysAhead = 0
        var remindDays = 0
        var isOn = true
        var name = ""
        var rules: [Plan.Rule] = []
    }

    var fields: Fields
    private var start: Fields
    let when: WhenText

    public init(when: WhenText) {
        (fields, start, self.when) = (Fields(), Fields(), when)
    }

    init(_ plan: Plan, when: WhenText) {
        var fields = Fields()
        let first = plan.start
        if let found = Self.read(plan.rules) { fields = found }
        switch plan.end {
        case .never: break
        case .on(let day): (fields.ending, fields.last) = (.onDay, day)
        case .after(let count): (fields.ending, fields.times) = (.afterTimes, count)
        }
        (fields.entersItself, fields.daysAhead, fields.remindDays) = (plan.entersItself, plan.daysAhead, plan.remindDays)
        (fields.isOn, fields.name) = (plan.isOn, plan.name == plan.description ? "" : plan.name)
        if fields.weekdays == [Self.weekday(first)] { fields.weekdays = [] }
        if Self.rules(fields, from: first) != plan.rules { (fields.often, fields.rules) = (.several, plan.rules) }
        (self.fields, start, self.when) = (fields, fields, when)
    }

    var hasChanges: Bool { fields != start }

    // MARK: The form

    public var often: Often {
        get { fields.often }
        set { fields.often = newValue }
    }

    /// Begins with what was chosen so far.
    public func choose(_ often: Often, from first: Day) {
        if often == .several, fields.often != .several { fields.rules = Self.rules(fields, from: first) }
        fields.often = often
    }

    public var rules: [Plan.Rule] { fields.rules }
    public func addRule(from first: Day) { fields.rules.append(.init(.month, start: first)) }

    /// The last one stays.
    public func removeRule(at place: Int) { if fields.rules.count > 1, fields.rules.indices.contains(place) { fields.rules.remove(at: place) } }

    public func change(_ place: Int, period: Plan.Rule.Period? = nil, every: Int? = nil, start: Date? = nil, weekend: Plan.Rule.Weekend? = nil) {
        guard fields.rules.indices.contains(place) else { return }
        let old = fields.rules[place], day = start.map(when.dayOf) ?? old.start
        var period = period ?? old.period
        let (number, length) = Self.place(day)
        // What a month can keep depends on the day it begins with.
        switch period {
        case .endOfMonth where number != length, .nthWeekday where number > 28, .lastWeekday where number <= length - 7: period = .month
        default: break
        }
        fields.rules[place] = .init(period, every: min(max(every ?? old.every, 1), 999), start: day, weekend: [.month, .endOfMonth, .year].contains(period) ? weekend ?? old.weekend : .none)
    }

    public func date(of rule: Plan.Rule) -> Date { when.date(of: rule.start) ?? .distantPast }
    public func takesWeekend(_ rule: Plan.Rule) -> Bool { [.month, .endOfMonth, .year].contains(rule.period) }
    public func everyText(_ rule: Plan.Rule) -> String { Self.text([rule]) }

    public func periods(of rule: Plan.Rule) -> [Plan.Rule.Period] {
        [.once, .day, .week] + monthlyChoices(from: rule.start).map { monthly -> Plan.Rule.Period in
            switch monthly {
            case .sameDay: .month
            case .lastDay: .endOfMonth
            case .sameWeekday: .nthWeekday
            case .lastWeekday: .lastWeekday
            }
        } + [.year]
    }

    public func title(_ period: Plan.Rule.Period, of rule: Plan.Rule) -> String {
        switch period {
        case .once: Often.once.title
        case .day: Often.daily.title
        case .week: Often.weekly.title
        case .year: Often.yearly.title
        case .month: Often.monthly.title + ": " + title(.sameDay, from: rule.start)
        case .endOfMonth: Often.monthly.title + ": " + title(.lastDay, from: rule.start)
        case .nthWeekday: Often.monthly.title + ": " + title(.sameWeekday, from: rule.start)
        case .lastWeekday: Often.monthly.title + ": " + title(.lastWeekday, from: rule.start)
        }
    }

    public var every: Int {
        get { fields.every }
        set { fields.every = min(max(newValue, 1), 999) }
    }

    /// "Every 2 weeks"
    public var everyText: String { Self.text(fields.often, fields.every) }

    static func text(_ often: Often, _ every: Int) -> String {
        switch (often, every) {
        case (.once, _), (.several, _): say("Once")
        case (.daily, 1): say("Every day")
        case (.daily, _): say("Every \(count: every) days")
        case (.weekly, 1): say("Every week")
        case (.weekly, _): say("Every \(count: every) weeks")
        case (.monthly, 1): say("Every month")
        case (.monthly, _): say("Every \(count: every) months")
        case (.yearly, 1): say("Every year")
        case (.yearly, _): say("Every \(count: every) years")
        }
    }

    /// The days of a week in this person's order.
    public var weekdays: [(index: Int, name: String)] { when.weekdays.map { ($0.index, $0.name) } }

    public func isOn(weekday: Int, from first: Day) -> Bool { Self.weekdays(fields, first).contains(weekday) }

    /// The last one cannot be taken off.
    public func turn(weekday: Int, from first: Day) {
        var days = Self.weekdays(fields, first)
        if days.contains(weekday) { days.remove(weekday) } else { days.insert(weekday) }
        if !days.isEmpty { fields.weekdays = days }
    }

    /// What can stay the same from month to month, when it begins on this day.
    public func monthlyChoices(from first: Day) -> [Monthly] {
        let (day, length) = Self.place(first)
        return [.sameDay] + (day == length ? [.lastDay] : []) + (day <= 28 ? [.sameWeekday] : []) + (day > length - 7 ? [.lastWeekday] : [])
    }

    /// The chosen one, or the plain one when the first day has moved away from it.
    public func monthly(from first: Day) -> Monthly { Self.monthly(fields, first) }
    public func choose(_ monthly: Monthly) { fields.monthly = monthly }

    public func title(_ monthly: Monthly, from first: Day) -> String {
        let day = Self.place(first).day, name = when.weekdays.first { $0.index == Self.weekday(first) }?.name ?? ""
        return switch monthly {
        case .sameDay: say("Day \(count: day)")
        case .lastDay: say("Last day")
        case .lastWeekday: say("Last \(name)")
        case .sameWeekday:
            switch (day - 1) / 7 {
            case 0: say("First \(name)")
            case 1: say("Second \(name)")
            case 2: say("Third \(name)")
            default: say("Fourth \(name)")
            }
        }
    }

    /// The 20th beside the 5th, for whoever is paid twice a month. Nil is none, 0 the last day, and -1 to -7 the last Sunday to Saturday.
    public var second: Int? {
        get { fields.second }
        set { fields.second = newValue }
    }

    public func secondTitle(_ day: Int?) -> String {
        switch day {
        case nil: say("None")
        case 0: say("Last day")
        case let day? where day < 0: say("Last \(when.weekdays.first { $0.index == -day - 1 }?.name ?? "")")
        case let day?: say("Day \(count: day)")
        }
    }

    public var secondChoices: [Int] { Array(1...31) + [0] + when.weekdays.map { -$0.index - 1 } }

    public func canHaveSecond(from first: Day) -> Bool { fields.often == .monthly && monthly(from: first) != .sameWeekday }

    public var weekend: Plan.Rule.Weekend {
        get { fields.weekend }
        set { fields.weekend = newValue }
    }

    public func title(_ weekend: Plan.Rule.Weekend) -> String {
        switch weekend {
        case .none: say("Leave it")
        case .back: say("Friday before")
        case .forward: say("Monday after")
        }
    }

    public var ending: Ending {
        get { fields.ending }
        set { fields.ending = newValue }
    }

    public func lastDate(from first: Day) -> Date {
        when.date(of: fields.last ?? Self.moved(first, years: 1)) ?? .distantFuture
    }

    public func setLast(_ date: Date) { fields.last = when.dayOf(date) }

    public var times: Int {
        get { fields.times }
        set { fields.times = min(max(newValue, 1), 9999) }
    }

    public var entersItself: Bool {
        get { fields.entersItself }
        set { fields.entersItself = newValue }
    }

    public var daysAhead: Int {
        get { fields.daysAhead }
        set { fields.daysAhead = min(max(newValue, 0), 365) }
    }

    public var remindDays: Int {
        get { fields.remindDays }
        set { fields.remindDays = min(max(newValue, 0), 365) }
    }

    public var isOn: Bool {
        get { fields.isOn }
        set { fields.isOn = newValue }
    }

    /// The name of the plan, when that is not what its transactions say.
    public var name: String {
        get { fields.name }
        set { fields.name = newValue }
    }

    // MARK: Rules

    func rules(from first: Day) -> [Plan.Rule] { Self.rules(fields, from: first) }

    func end(from first: Day) -> Plan.End {
        switch fields.ending {
        case .never: .never
        case .onDay: .on(fields.last ?? Self.moved(first, years: 1))
        case .afterTimes: .after(fields.times)
        }
    }

    /// So many a year. Nil when that is no whole number.
    var timesPerYear: Int? {
        let times = switch fields.often {
        case .once, .several: 0
        case .daily: 365
        case .weekly: 52 * max(1, fields.weekdays.count)
        case .monthly: 12 * (fields.second == nil ? 1 : 2)
        case .yearly: 1
        }
        return times > 0 && times.isMultiple(of: fields.every) ? times / fields.every : nil
    }

    private static func rules(_ fields: Fields, from first: Day) -> [Plan.Rule] {
        let every = max(fields.every, 1)
        switch fields.often {
        case .once: return [.init(.once, start: first)]
        case .several: return fields.rules.isEmpty ? [.init(.month, start: first)] : fields.rules
        case .daily: return [.init(.day, every: every, start: first)]
        case .yearly: return [.init(.year, every: every, start: first, weekend: fields.weekend)]
        case .weekly:
            let own = weekday(first)
            return weekdays(fields, first).map { ($0 - own + 7) % 7 }.sorted().map { .init(.week, every: every, start: moved(first, days: $0)) }
        case .monthly:
            let monthly = monthly(fields, first), length = place(first).length
            let rule: Plan.Rule = switch monthly {
            case .sameDay: .init(.month, every: every, start: first, weekend: fields.weekend)
            case .lastDay: .init(.endOfMonth, every: every, start: first, weekend: fields.weekend)
            case .sameWeekday: .init(.nthWeekday, every: every, start: first)
            case .lastWeekday: .init(.lastWeekday, every: every, start: first)
            }
            guard let second = fields.second, monthly != .sameWeekday else { return [rule] }
            if second < 0 {
                let own = -second - 1
                guard let start = (0...62).lazy.map({ moved(first, days: $0) }).first(where: { weekday($0) == own && place($0).day > place($0).length - 7 }), start != first else { return [rule] }
                return [rule, .init(.lastWeekday, every: every, start: start, weekend: fields.weekend)]
            }
            if second == 0 {
                guard monthly != .lastDay else { return [rule] }
                return [rule, .init(.endOfMonth, every: every, start: moved(first, days: length - place(first).day), weekend: fields.weekend)]
            }
            // From the first month that has such a day, and not before the first one.
            guard let start = (1...62).lazy.map({ moved(first, days: $0) }).first(where: { place($0).day == second }), second != place(first).day else { return [rule] }
            return [rule, .init(.month, every: every, start: start, weekend: fields.weekend)]
        }
    }

    /// What the form would have to say for these. The caller looks whether it comes to the same.
    private static func read(_ rules: [Plan.Rule]) -> Fields? {
        guard let first = rules.first else { return nil }
        var fields = Fields()
        (fields.every, fields.weekend) = (first.every, first.weekend)
        switch first.period {
        case .once: fields.often = .once
        case .day: fields.often = .daily
        case .year: fields.often = .yearly
        case .week: (fields.often, fields.weekdays) = (.weekly, Set(rules.map { weekday($0.start) }))
        case .month: fields.monthly = .sameDay
        case .endOfMonth: fields.monthly = .lastDay
        case .nthWeekday: fields.monthly = .sameWeekday
        case .lastWeekday: fields.monthly = .lastWeekday
        }
        if fields.often == .monthly, rules.count == 2 { fields.second = rules[1].period == .endOfMonth ? 0 : rules[1].period == .lastWeekday ? -weekday(rules[1].start) - 1 : place(rules[1].start).day }
        return fields
    }

    private static func monthly(_ fields: Fields, _ first: Day) -> Monthly {
        let (day, length) = place(first)
        return switch fields.monthly {
        case .lastDay where day != length: .sameDay
        case .sameWeekday where day > 28: .sameDay
        case .lastWeekday where day <= length - 7: .sameDay
        default: fields.monthly
        }
    }

    private static func weekdays(_ fields: Fields, _ first: Day) -> Set<Int> { fields.weekdays.isEmpty ? [weekday(first)] : fields.weekdays }

    // MARK: Days

    private static let utc: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        return calendar
    }()

    private static func date(_ day: Day) -> Date {
        let numbers = day.rawValue.split(separator: "-").compactMap { Int($0) }
        return utc.date(from: DateComponents(year: numbers[0], month: numbers[1], day: numbers[2])) ?? .distantPast
    }

    /// 0 is Sunday.
    static func weekday(_ day: Day) -> Int { utc.component(.weekday, from: date(day)) - 1 }

    private static func place(_ day: Day) -> (day: Int, length: Int) {
        let date = date(day)
        return (utc.component(.day, from: date), utc.range(of: .day, in: .month, for: date)?.count ?? 30)
    }

    private static func moved(_ day: Day, days: Int = 0, years: Int = 0) -> Day {
        guard let date = utc.date(byAdding: DateComponents(year: years, day: days), to: date(day)) else { return day }
        let parts = utc.dateComponents([.year, .month, .day], from: date)
        return Day(String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 1, parts.day ?? 1)) ?? day
    }

    /// "Every month", for a list. Several rules are told by the first.
    static func text(_ rules: [Plan.Rule]) -> String {
        guard let rule = rules.first else { return "" }
        let often: Often = switch rule.period {
        case .once: .once
        case .day: .daily
        case .week: .weekly
        case .month, .endOfMonth, .nthWeekday, .lastWeekday: .monthly
        case .year: .yearly
        }
        return text(often, rule.every)
    }
}
