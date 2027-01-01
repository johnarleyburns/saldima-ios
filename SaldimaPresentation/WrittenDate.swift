// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

import SaldimaClient
import SaldimaCore

/// Dates on checks and invoices, as somebody wants them.
extension WhenText {
    func text(_ day: Day, _ style: CheckChoices.DateStyle, _ pattern: String) -> String {
        switch style {
        case .local: formatted(day, locale) { $0.setLocalizedDateFormatFromTemplate("yyyyMMdd") }
        case .american: strftime("%m/%d/%Y", day)
        case .british: strftime("%d/%m/%Y", day)
        case .european: strftime("%d.%m.%Y", day)
        case .iso: day.rawValue
        case .words: formatted(day, locale) { $0.dateStyle = .long }
        case .pattern: strftime(pattern, day)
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
                text += letters[sign].map { letters in formatted(day, locale) { $0.dateFormat = letters } } ?? (sign == "%" ? "%" : "%\(sign)")
                isMark = false
            } else if sign == "%" { isMark = true } else { text.append(sign) }
        }
        return text
    }
}
