// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

import SaldimaClient

/// Says when something happened, in the phone's own time and language habits.
public struct WhenText: Sendable {
    private let calendar: Calendar
    private let locale: Locale

    public init(calendar: Calendar = .autoupdatingCurrent, locale: Locale = .autoupdatingCurrent) {
        self.calendar = calendar
        self.locale = locale
    }

    /// "today, 2:05 PM", "yesterday, 2:05 PM", or "Dec 21, 2:05 PM".
    public func moment(_ date: Date, now: Date) -> String {
        let time = date.formatted(style(time: .shortened))
        let days = calendar.dateComponents(
            [.day], from: calendar.startOfDay(for: date), to: calendar.startOfDay(for: now)
        ).day
        let day = switch days {
        case 0: "today"
        case 1: "yesterday"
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
