// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

import SaldimaClient
import SaldimaCore

/// Says when something happened, in the phone's own time and language habits.
public struct WhenText: Sendable {
    private let calendar: Calendar
    let locale: Locale

    /// The one that GnuCash uses, with the week as the phone has it.
    public static var bookCalendar: Calendar { gregorian(like: .autoupdatingCurrent) }

    private static func gregorian(like phone: Calendar) -> Calendar {
        var book = Calendar(identifier: .gregorian)
        (book.locale, book.timeZone) = (phone.locale, phone.timeZone)
        (book.firstWeekday, book.minimumDaysInFirstWeek) = (phone.firstWeekday, phone.minimumDaysInFirstWeek)
        return book
    }

    public init(calendar: Calendar = .autoupdatingCurrent, locale: Locale = .autoupdatingCurrent) {
        self.calendar = Self.gregorian(like: calendar)
        self.locale = locale
    }

    /// "today, 2:05 PM", "yesterday, 2:05 PM", or "Dec 21, 2:05 PM".
    public func moment(_ date: Date, now: Date) -> String {
        let time = date.formatted(style(time: .shortened))
        let days = calendar.dateComponents(
            [.day], from: calendar.startOfDay(for: date), to: calendar.startOfDay(for: now)
        ).day
        let day = switch days {
        case 0: say("today")
        case 1: say("yesterday")
        default: plainDay(date, now: now)
        }
        return "\(day), \(time)"
    }

    /// "Dec 21", or "Dec 21, 2025" when that is not this year.
    public func shortDay(_ date: Date, now: Date) -> String {
        plainDay(date, now: now)
    }

    /// The same for a day in the book, which has no time zone and never shifts.
    public func shortDay(_ day: Day, now: Date) -> String {
        guard let (date, year, utc) = parts(of: day) else { return day.rawValue }
        var style = Date.FormatStyle(locale: locale, calendar: utc, timeZone: .gmt)
            .month(.abbreviated).day()
        if year != calendar.component(.year, from: now) { style = style.year() }
        return date.formatted(style)
    }

    /// The day it is for the person holding the phone.
    public func dayOf(_ date: Date) -> Day {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        let text = String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 1, parts.day ?? 1)
        return Day(text) ?? Day("1970-01-01")!
    }

    /// Noon on that day, for a date picker.
    public func date(of day: Day) -> Date? {
        let numbers = day.rawValue.split(separator: "-").compactMap { Int($0) }
        return calendar.date(from: DateComponents(year: numbers[0], month: numbers[1], day: numbers[2], hour: 12))
    }

    /// Whether 03/04 is March 4 here.
    public var monthFirst: Bool {
        let order = DateFormatter.dateFormat(fromTemplate: "Md", options: 0, locale: locale) ?? "M/d"
        guard let month = order.firstIndex(of: "M"), let day = order.firstIndex(of: "d") else { return true }
        return month < day
    }

    /// "December 2026"
    public func month(of day: Day) -> String {
        guard let (date, _, utc) = parts(of: day) else { return String(day.rawValue.prefix(7)) }
        return date.formatted(
            Date.FormatStyle(locale: locale, calendar: utc, timeZone: .gmt).month(.wide).year())
    }

    /// Some days together. A whole month or year has a name of its own.
    func span(_ from: Day, _ to: Day) -> String {
        let (first, last) = (from.rawValue, to.rawValue)
        if first.hasSuffix("-01"), endsMonth(to), first.prefix(7) == last.prefix(7) { return month(of: from) }
        if first.hasSuffix("-01-01"), last.hasSuffix("-12-31"), first.prefix(4) == last.prefix(4) { return String(first.prefix(4)) }
        return from == to ? fullDay(from) : say("\(fullDay(from)) to \(fullDay(to))")
    }

    /// The same, short enough to stand above numbers.
    func column(_ from: Day, _ to: Day) -> String {
        let (first, last) = (from.rawValue, to.rawValue)
        if first.hasSuffix("-01"), endsMonth(to), first.prefix(7) == last.prefix(7), let (date, _, utc) = parts(of: from) {
            return date.formatted(Date.FormatStyle(locale: locale, calendar: utc, timeZone: .gmt).month(.abbreviated).year())
        }
        if from == to || first.hasSuffix("-01-01") && last.hasSuffix("-12-31") && first.prefix(4) == last.prefix(4) { return span(from, to) }
        // A line ends only between the two.
        return [date(of: to).map { shortDay(from, now: $0) } ?? fullDay(from), fullDay(to)].map { $0.replacing(" ", with: "\u{A0}") }.joined(separator: "\u{A0}\u{2013} ")
    }

    /// The days of a week in this person's order, with their number from Sunday on.
    var weekdays: [(index: Int, name: String, short: String)] {
        var named = Calendar(identifier: .gregorian)
        named.locale = locale
        return (0..<7).map { ($0 + calendar.firstWeekday - 1) % 7 }.map { ($0, named.standaloneWeekdaySymbols[$0], named.shortStandaloneWeekdaySymbols[$0]) }
    }

    /// Nothing of the month comes after this day.
    func endsMonth(_ day: Day) -> Bool {
        guard let (date, _, utc) = parts(of: day) else { return false }
        return utc.component(.day, from: date.addingTimeInterval(86400)) == 1
    }

    /// "Jan 1, 2026", for when the year is the point.
    public func fullDay(_ day: Day) -> String {
        guard let (date, _, utc) = parts(of: day) else { return day.rawValue }
        return date.formatted(
            Date.FormatStyle(locale: locale, calendar: utc, timeZone: .gmt).month(.abbreviated).day().year())
    }

    private func plainDay(_ date: Date, now: Date) -> String {
        let shown = style().month(.abbreviated).day()
        let sameYear = calendar.isDate(date, equalTo: now, toGranularity: .year)
        return date.formatted(sameYear ? shown : shown.year())
    }

    /// "Mon, Dec 21", with the year when it is not this one. A `Day` has no time
    /// zone, so this never shifts it.
    public func day(_ day: Day, now: Date) -> String {
        guard let (date, year, utc) = parts(of: day) else { return day.rawValue }
        var style = Date.FormatStyle(locale: locale, calendar: utc, timeZone: .gmt)
            .weekday(.abbreviated).month(.abbreviated).day()
        if year != calendar.component(.year, from: now) { style = style.year() }
        return date.formatted(style)
    }

    private func parts(of day: Day) -> (date: Date, year: Int, calendar: Calendar)? {
        let numbers = day.rawValue.split(separator: "-").compactMap { Int($0) }
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = .gmt
        guard numbers.count == 3,
              let date = utc.date(from: DateComponents(year: numbers[0], month: numbers[1], day: numbers[2]))
        else { return nil }
        return (date, numbers[0], utc)
    }

    private func style(time: Date.FormatStyle.TimeStyle? = nil) -> Date.FormatStyle {
        Date.FormatStyle(time: time, locale: locale, calendar: calendar, timeZone: calendar.timeZone)
    }
}
