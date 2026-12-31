// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

/// Days and seconds. Everything is counted as in Greenwich, so that no day has 23 hours.
enum SchemeDates {
    struct Parts: Equatable {
        var year = 1970, month = 1, day = 1, hour = 0, minute = 0, second = 0
    }

    static let day = 86_400

    /// Days since 1970, for any month and day, also a 14th month or a day 0.
    static func days(_ year: Int, _ month: Int, _ day: Int) -> Int {
        let months = year * 12 + month - 1, y = floor(months, 12), m = months - y * 12 + 1
        let shifted = m > 2 ? y : y - 1, era = floor(shifted, 400), inEra = shifted - era * 400
        return era * 146_097 + inEra * 365 + inEra / 4 - inEra / 100 + (153 * (m + (m > 2 ? -3 : 9)) + 2) / 5 + day - 1 - 719_468
    }

    private static func floor(_ value: Int, _ by: Int) -> Int { value >= 0 ? value / by : -((-value + by - 1) / by) }

    static func parts(_ time: Int) -> Parts {
        let days = floor(time, day), rest = time - days * day, z = days + 719_468, era = floor(z, 146_097), inEra = z - era * 146_097
        let y = (inEra - inEra / 1_460 + inEra / 36_524 - inEra / 146_096) / 365, inYear = inEra - (365 * y + y / 4 - y / 100), m = (5 * inYear + 2) / 153
        let month = m < 10 ? m + 3 : m - 9
        return Parts(
            year: y + era * 400 + (month <= 2 ? 1 : 0), month: month, day: inYear - (153 * m + 2) / 5 + 1, hour: rest / 3_600, minute: rest / 60 % 60, second: rest % 60)
    }

    static func time(_ parts: Parts) -> Int { days(parts.year, parts.month, parts.day) * day + parts.hour * 3_600 + parts.minute * 60 + parts.second }
    static func start(_ time: Int) -> Int { floor(time, day) * day }
    static func end(_ time: Int) -> Int { start(time) + day - 1 }
    /// A minute before eleven, which is the same day everywhere. GnuCash keeps days like this.
    static func neutral(_ time: Int) -> Int { start(time) + 39_540 }
    static func weekday(_ time: Int) -> Int { let days = floor(time, day) + 4; return days - floor(days, 7) * 7 }
    static func dayOfYear(_ time: Int) -> Int { floor(time, day) - days(parts(time).year, 1, 1) }
    static func length(_ month: Int, _ year: Int) -> Int { days(year, month + 1, 1) - days(year, month, 1) }

    /// "2026-02-05 10:59:00 +0000", or only the day.
    static func time(_ text: String) -> Int? {
        if text.utf8.count == 10, let day = plainDay(text) { return day }
        let halves = text.split(separator: " "), date = (halves.first ?? "").split(separator: "-").compactMap { Int($0) }
        guard date.count == 3 else { return nil }
        let clock = halves.count > 1 ? halves[1].split(separator: ":").compactMap { Int($0) } : []
        var time = time(Parts(year: date[0], month: date[1], day: date[2], hour: clock.first ?? 0, minute: clock.count > 1 ? clock[1] : 0, second: clock.count > 2 ? clock[2] : 0))
        if halves.count > 2, let zone = Int(halves[2]) { time -= (zone / 100 * 60 + zone % 100) * 60 }
        return time
    }

    /// "2026-02-05", quickly: a large book has a hundred thousand of them.
    private static func plainDay(_ text: String) -> Int? {
        var parts = [0, 0, 0], part = 0
        for byte in text.utf8 {
            if byte == 45 { part += 1 } else if (48...57).contains(byte), part < 3 { parts[part] = parts[part] * 10 + Int(byte) - 48 } else { return nil }
        }
        return part == 2 ? days(parts[0], parts[1], parts[2]) * day : nil
    }

    // MARK: As text

    /// strftime, with the names of the language that is spoken.
    static func text(_ time: Int, _ format: String, _ locale: Locale) -> String {
        let parts = parts(time)
        func two(_ value: Int) -> String { value < 10 ? "0\(value)" : "\(value)" }
        func name(_ pattern: String) -> String {
            let words = DateFormatter()
            (words.locale, words.timeZone, words.dateFormat) = (locale, .gmt, pattern)
            return words.string(from: Date(timeIntervalSince1970: TimeInterval(time)))
        }
        var out = "", isMark = false
        for one in format {
            guard isMark else {
                if one == "%" { isMark = true } else { out.append(one) }
                continue
            }
            isMark = false
            switch one {
            case "Y": out += "\(parts.year)"
            case "y": out += two(parts.year % 100)
            case "m": out += two(parts.month)
            case "d": out += two(parts.day)
            case "e": out += parts.day < 10 ? " \(parts.day)" : "\(parts.day)"
            case "H": out += two(parts.hour)
            case "I": out += two((parts.hour + 11) % 12 + 1)
            case "M": out += two(parts.minute)
            case "S": out += two(parts.second)
            case "p": out += parts.hour < 12 ? "AM" : "PM"
            case "B": out += name("MMMM")
            case "b", "h": out += name("MMM")
            case "A": out += name("EEEE")
            case "a": out += name("EEE")
            case "j": out += String(repeating: "0", count: 3 - "\(dayOfYear(time) + 1)".count) + "\(dayOfYear(time) + 1)"
            case "u": out += "\((weekday(time) + 6) % 7 + 1)"
            case "w": out += "\(weekday(time))"
            case "s": out += "\(time)"
            case "x", "D": out += "\(two(parts.month))/\(two(parts.day))/\(two(parts.year % 100))"
            case "F": out += "\(parts.year)-\(two(parts.month))-\(two(parts.day))"
            case "T", "X": out += "\(two(parts.hour)):\(two(parts.minute)):\(two(parts.second))"
            case "R": out += "\(two(parts.hour)):\(two(parts.minute))"
            case "n": out += "\n"
            case "t": out += "\t"
            case "E", "O", "-": isMark = true
            default: out.append(one)
            }
        }
        return out
    }

    // MARK: Days with names

    /// "start-this-month" and the others. Nil when it is not known.
    static func named(_ name: String, now: Int) -> Int? {
        let today = parts(now), quarter = (today.month - 1) / 3 * 3 + 1
        func first(_ year: Int, _ month: Int) -> Int { days(year, month, 1) * day }
        func last(_ year: Int, _ month: Int) -> Int { days(year, month + 1, 1) * day - 1 }
        func away(_ months: Int) -> Int { self.moved(now, months: months) }
        switch name {
        case "today": return now
        case "start-this-month": return first(today.year, today.month)
        case "end-this-month": return last(today.year, today.month)
        case "start-prev-month": return first(today.year, today.month - 1)
        case "end-prev-month": return last(today.year, today.month - 1)
        case "start-next-month": return first(today.year, today.month + 1)
        case "end-next-month": return last(today.year, today.month + 1)
        case "start-current-quarter": return first(today.year, quarter)
        case "end-current-quarter": return last(today.year, quarter + 2)
        case "start-prev-quarter": return first(today.year, quarter - 3)
        case "end-prev-quarter": return last(today.year, quarter - 1)
        case "start-next-quarter": return first(today.year, quarter + 3)
        case "end-next-quarter": return last(today.year, quarter + 5)
        case "start-cal-year", "start-accounting-period": return first(today.year, 1)
        case "end-cal-year", "end-accounting-period": return last(today.year, 12)
        case "start-prev-year": return first(today.year - 1, 1)
        case "end-prev-year": return last(today.year - 1, 12)
        case "start-next-year": return first(today.year + 1, 1)
        case "end-next-year": return last(today.year + 1, 12)
        case "one-week-ago": return now - 7 * day
        case "one-week-ahead": return now + 7 * day
        case "one-month-ago": return away(-1)
        case "one-month-ahead": return away(1)
        case "three-months-ago": return away(-3)
        case "three-months-ahead": return away(3)
        case "six-months-ago": return away(-6)
        case "six-months-ahead": return away(6)
        case "one-year-ago": return away(-12)
        case "one-year-ahead": return away(12)
        default: return nil
        }
    }

    /// The 31st goes to the last day of a shorter month.
    static func moved(_ time: Int, months: Int) -> Int {
        let parts = parts(time), first = days(parts.year, parts.month + months, 1), next = days(parts.year, parts.month + months + 1, 1)
        return (first + min(parts.day, next - first) - 1) * day + time - start(time)
    }
}
