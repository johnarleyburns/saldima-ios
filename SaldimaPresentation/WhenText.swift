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
        default: date.formatted(style().month(.abbreviated).day())
        }
        return "\(day), \(time)"
    }

    /// "Mon, Dec 21", with the year when it is not this one. A `Day` has no time
    /// zone, so this never shifts it.
    public func day(_ day: Day, now: Date) -> String {
        let numbers = day.rawValue.split(separator: "-").compactMap { Int($0) }
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = .gmt
        guard numbers.count == 3,
              let date = utc.date(from: DateComponents(year: numbers[0], month: numbers[1], day: numbers[2]))
        else { return day.rawValue }
        var style = Date.FormatStyle(locale: locale, calendar: utc, timeZone: .gmt)
            .weekday(.abbreviated).month(.abbreviated).day()
        if numbers[0] != calendar.component(.year, from: now) { style = style.year() }
        return date.formatted(style)
    }

    private func style(time: Date.FormatStyle.TimeStyle? = nil) -> Date.FormatStyle {
        Date.FormatStyle(time: time, locale: locale, calendar: calendar, timeZone: calendar.timeZone)
    }
}
