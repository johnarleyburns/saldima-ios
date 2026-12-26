// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

import SaldimaBook
import SaldimaCore
@testable import SaldimaPresentation
import SaldimaTestKit

/// Made-up statements the way they look on paper, and a model that can read them, or
/// can get them wrong the ways that real ones do.
enum PretendModel {
    struct Line {
        let day: String
        let text: String
        /// How the printed balance changes, in cents.
        let cents: Int64
    }

    enum Mistake: CaseIterable, Sendable { case leavesOneOut, doublesOne, misreadsOne, turnsOneRound, makesOneFit, readsWrongBalance }

    static func money(_ cents: Int64) -> String {
        let plain = StatementReader.text(cents).replacing("-", with: "")
        let parts = plain.split(separator: ".")
        var whole = "", count = 0
        for digit in parts[0].reversed() {
            if count > 0, count % 3 == 0 { whole.append(",") }
            whole.append(digit)
            count += 1
        }
        return (cents < 0 ? "-" : "") + String(whole.reversed()) + "." + parts[1]
    }

    /// A file that `FakePages` can read.
    static func pdf(from start: String, to end: String, opening: Int64, _ lines: [Line], isOwed: Bool = false, perPage: Int = 40) -> Data {
        var balance = opening
        var pages = ["River Bank\nJane Example, 12 Hill Road\nAccount 4417 1234 5678 9113 \(isOwed ? "Credit card" : "Checking")\nPeriod \(start) to \(end)\nOpening balance \(money(opening))\n"]
        for (index, line) in lines.enumerated() {
            if index > 0, index % perPage == 0 { pages.append("") }
            balance += line.cents
            pages[pages.count - 1] += "\(line.day) | \(line.text) | \(line.cents < 0 ? "-" : "+") | \(money(abs(line.cents))) | \(money(balance))\n"
        }
        pages[pages.count - 1] += "Closing balance \(money(balance))\n"
        return Data(("%PDF-1.7\n" + pages.joined(separator: "\u{C}")).utf8)
    }

    /// Reads one part of it. `mistake` is made on the third line.
    static func answer(_ question: AssistantQuestion, _ mistake: Mistake? = nil) throws -> String {
        let material = try JSONSerialization.jsonObject(with: Data(question.material.utf8)) as? [String: Any]
        let text = material?["statement"] as? String ?? ""
        var reply: [String: Any] = ["account": "held", "start": "", "end": "", "opening": "", "closing": ""]
        var rows: [[String: String]] = []
        for line in text.split(separator: "\n") {
            let cells = line.split(separator: "|").map { $0.trimmingCharacters(in: .whitespaces) }
            let last = line.split(separator: " ").last.map(String.init) ?? ""
            if cells.count == 5 {
                rows.append(["date": cells[0], "text": cells[1], "amount": cells[3].replacing(",", with: ""), "change": cells[2] == "+" ? "up" : "down"])
            } else if line.hasPrefix("Opening") {
                reply["opening"] = last
            } else if line.hasPrefix("Closing") {
                reply["closing"] = last
            } else if line.hasPrefix("Period") {
                let words = line.split(separator: " ")
                (reply["start"], reply["end"]) = (String(words[1]), String(words[3]))
            } else if line.hasSuffix("Credit card") {
                reply["account"] = "owed"
            }
        }
        if let mistake, rows.count > 3 {
            switch mistake {
            case .leavesOneOut: rows.remove(at: 2)
            case .doublesOne: rows.insert(rows[2], at: 2)
            case .misreadsOne: rows[2]["amount"] = "1" + rows[2]["amount"]!
            case .turnsOneRound: rows[2]["change"] = rows[2]["change"] == "up" ? "down" : "up"
            case .makesOneFit:
                rows.remove(at: 2)
                rows.append(["date": rows[2]["date"]!, "text": "Adjustment", "amount": "987654321.09", "change": "up"])
            case .readsWrongBalance: reply["closing"] = "1" + (reply["closing"] as? String ?? "")
            }
        }
        reply["transactions"] = rows
        return String(decoding: try JSONSerialization.data(withJSONObject: reply), as: UTF8.self)
    }
}
