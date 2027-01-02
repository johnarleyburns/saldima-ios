// SPDX-License-Identifier: AGPL-3.0-only
#if DEBUG
import Foundation
import Synchronization
import UIKit

import SaldimaClient
import SaldimaPresentation

/// Answers like Claude's service would, but only by copying lines that have a day, some
/// words and an amount, in this order. If the PDF was read out of order, nothing adds up.
struct TapTestAssistant: HTTPTransport {
    func send(_ request: HTTPRequest) async throws -> HTTPResponse {
        if request.url.host() == TapTestGermanBank.host { return TapTestGermanBank.answer(request) }
        if request.url.host() == "www.alphavantage.co" { return try Self.price(request.url) }
        guard request.url.host() == "api.anthropic.com" else { throw URLError(.notConnectedToInternet) }
        if request.method == .get {
            return HTTPResponse(status: 200, body: Data(#"{"data":[{"id":"claude-sonnet-0","display_name":"Pretend model","created_at":"2026-01-01T00:00:00Z"}]}"#.utf8))
        }
        let body = try JSONSerialization.jsonObject(with: request.body) as? [String: Any]
        let content = (body?["messages"] as? [[String: Any]])?.first?["content"] as? String ?? ""
        let material = try JSONSerialization.jsonObject(with: Data(content.utf8)) as? [String: Any]
        let text = try material?["question"] == nil ? Self.read(material?["statement"] as? String ?? "") : Self.answer(material ?? [:])
        let reply = ["content": [["type": "text", "text": text]], "stop_reason": "end_turn"] as [String: Any]
        return HTTPResponse(status: 200, body: try JSONSerialization.data(withJSONObject: reply))
    }

    /// Looks at the entries of one account, says what the app added up, and proposes one more.
    private static func answer(_ material: [String: Any]) throws -> String {
        let accounts = (material["accounts"] as? [[String: Any]] ?? []).map { (number: $0["number"] as? Int ?? 0, name: $0["name"] as? String ?? "") }
        func number(_ name: String) -> Int { accounts.first { $0.name.hasSuffix(name) }?.number ?? 0 }
        var reply: [String: Any] = ["looks": [Any](), "answer": "", "entries": [Any]()]
        if (material["question"] as? String)?.contains("auditor") == true {
            let found = (material["looked_up"] as? [[String: Any]])?.first?["findings"] as? [[String: Any]] ?? []
            if let one = found.first(where: { $0["problem"] as? String == "unplaced" }), let entry = one["entry"] as? Int {
                reply["answer"] = "\(one["text"] as? String ?? "") has no category. It looks like rent."
                reply["changes"] = [["entry": entry, "from": number("Imbalance-USD"), "to": number("Rent")]]
            } else {
                reply["looks"] = [["what": "audit", "from": NSNull(), "to": NSNull(), "words": NSNull(), "account": NSNull()] as [String: Any]]
            }
        } else if let found = (material["looked_up"] as? [[String: Any]])?.first {
            let lines = found["lines"] as? [[String: Any]] ?? [], sum = lines.first { ($0["name"] as? String)?.hasSuffix("Rent") == true }?["amount"] as? String ?? "nothing"
            reply["answer"] = "You paid $\(sum) of rent. I prepared one more."
            reply["entries"] = [["day": WhenText().dayOf(TapTestBook.clock.now()).rawValue, "text": "Studio rent", "amount": "1450.00", "from": number("Business Checking"), "to": number("Rent")] as [String: Any]]
        } else {
            reply["looks"] = [["what": "entries", "from": NSNull(), "to": NSNull(), "words": NSNull(), "account": number("Rent")] as [String: Any]]
        }
        return String(decoding: try JSONSerialization.data(withJSONObject: reply), as: UTF8.self)
    }

    /// Every share costs 131.25 today, and every currency 1.1825.
    private static func price(_ url: URL) throws -> HTTPResponse {
        let today = WhenText().dayOf(TapTestBook.clock.now()).rawValue
        let reply = url.query()?.contains("GLOBAL_QUOTE") == true
            ? ["Global Quote": ["05. price": "131.2500", "07. latest trading day": today]]
            : ["Realtime Currency Exchange Rate": ["5. Exchange Rate": "1.18250000", "6. Last Refreshed": today + " 00:00:01"]]
        return HTTPResponse(status: 200, body: try JSONSerialization.data(withJSONObject: reply))
    }

    private static func read(_ text: String) throws -> String {
        var reply: [String: Any] = ["account": "held", "start": "", "end": "", "opening": "", "closing": ""]
        var rows: [[String: String]] = []
        for line in text.split(separator: "\n") {
            if let match = line.wholeMatch(of: /(\d{4}-\d\d-\d\d) (.+) (-?)([\d,]+\.\d\d)/) {
                rows.append([
                    "date": String(match.output.1), "text": String(match.output.2),
                    "amount": String(match.output.4.filter { $0 != "," }), "change": match.output.3.isEmpty ? "up" : "down",
                ])
            } else if let match = line.wholeMatch(of: /(Opening|Closing) balance ([\d,]+\.\d\d)/) {
                reply[match.output.1.lowercased()] = String(match.output.2)
            } else if let match = line.wholeMatch(of: /From (\S+) to (\S+)/) {
                (reply["start"], reply["end"]) = (String(match.output.1), String(match.output.2))
            }
        }
        reply["transactions"] = rows
        return String(decoding: try JSONSerialization.data(withJSONObject: reply), as: UTF8.self)
    }

    /// One column after the other, as many banks write their PDFs.
    @MainActor static func pdf() -> Data {
        UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 612, height: 792)).pdfData { page in
            page.beginPage()
            func draw(_ lines: [String], x: CGFloat, y: CGFloat) {
                for (index, line) in lines.enumerated() {
                    (line as NSString).draw(
                        at: CGPoint(x: x, y: y + CGFloat(index) * 24), withAttributes: [.font: UIFont.systemFont(ofSize: 11)])
                }
            }
            draw(["River Bank", "Account 4417 1234 5678 9113", "From 2026-11-01 to 2026-11-30"], x: 50, y: 50)
            draw(["Opening balance", "2026-11-03", "2026-11-14", "2026-11-20", "Closing balance"], x: 50, y: 160)
            draw(["Paper House", "Acme payout", "Ferry ticket"], x: 160, y: 184)
            draw(["1,000.00", "-61.37", "1,740.25", "-18.40", "2,660.48"], x: 470, y: 160)
        }
    }

    actor Secret: AssistantSecret {
        private var kept: String?

        func keep(_ text: String) { kept = text }
        func text() -> String? { kept }
        func forget() { kept = nil }
    }
}

/// Gives without money.
final class TapTestTips: TipStore {
    private let given = Mutex(false)

    func tips() async throws -> [Tip] { [Tip(id: Tip.products[0], name: "Supporter", price: "$9.99")] }
    func give(_ id: String) async throws -> TipResult {
        given.withLock { $0 = true }
        return .given
    }
    var hasGiven: Bool { given.withLock { $0 } }
}
#endif
