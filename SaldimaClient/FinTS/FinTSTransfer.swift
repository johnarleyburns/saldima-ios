// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

import SaldimaCore

/// One transfer in euros to an account in the euro payments area.
public struct FinTSTransfer: Equatable, Sendable {
    public let payee: String
    public let iban: Iban
    public let cents: Int64
    public let text: String
    /// Its own number, so that the bank can tell two alike ones apart. 35 letters at most.
    public let number: String

    /// Nil when there is nothing to pay or nobody to pay it to.
    public init?(payee: String, iban: Iban, cents: Int64, text: String, number: String) {
        let payee = Self.plain(payee, 70), text = Self.plain(text, 140)
        // Eleven digits are the most that a transfer can have.
        guard !payee.isEmpty, cents > 0, cents <= 99_999_999_999, !number.isEmpty, number.count <= 35 else { return nil }
        (self.payee, self.iban, self.cents, self.text, self.number) = (payee, iban, cents, text, number)
    }

    /// Only the letters that every bank takes, and the German ones. Others lose their accents.
    public static func plain(_ text: String, _ most: Int) -> String {
        let allowed = Set("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789/-?:().,'+ \u{E4}\u{F6}\u{FC}\u{DF}\u{C4}\u{D6}\u{DC}&")
        let others: [Character: String] = [
            "\u{F8}": "o", "\u{D8}": "O", "\u{E6}": "ae", "\u{C6}": "AE", "\u{153}": "oe", "\u{152}": "OE", "\u{142}": "l", "\u{141}": "L", "\u{111}": "d", "\u{110}": "D",
            "\u{131}": "i", "\u{2013}": "-", "\u{2014}": "-", "\u{2019}": "'",
        ]
        let known = text.precomposedStringWithCanonicalMapping.flatMap { letter -> [Character] in
            if allowed.contains(letter) { return [letter] }
            if letter.isWhitespace { return [" "] }
            if let known = others[letter] { return Array(known) }
            let bare = String(letter).folding(options: .diacriticInsensitive, locale: nil).filter { allowed.contains($0) }
            return bare.isEmpty ? (letter.isLetter || letter.isNumber ? ["."] : [" "]) : Array(bare)
        }
        return String(String(known).split(separator: " ").joined(separator: " ").prefix(most)).trimmingCharacters(in: .whitespaces)
    }

    private var amount: String { "\(cents / 100).\(String(100 + cents % 100).suffix(2))" }

    /// ISO 20022, as the Deutsche Kreditwirtschaft uses it. `kind` is "pain.001.001.09".
    func document(_ kind: String, from iban: String, bic: String, owner: String, at time: String) -> Data {
        func tag(_ name: String, _ inside: String...) -> String { "<\(name)>\(inside.joined())</\(name)>" }
        func safe(_ text: String) -> String { text.replacing("&", with: "&amp;").replacing("<", with: "&lt;").replacing(">", with: "&gt;") }
        let isNew = (Int(kind.suffix(2)) ?? 0) >= 9, owner = Self.plain(owner, 70), name = tag("Nm", safe(owner.isEmpty ? "NOTPROVIDED" : owner))
        // This day stands for "now".
        let day = "1999-01-01"
        let head = tag("GrpHdr", tag("MsgId", number), tag("CreDtTm", time), tag("NbOfTxs", "1"), tag("CtrlSum", amount), tag("InitgPty", name))
        let bank = bic.isEmpty ? tag("Othr", tag("Id", "NOTPROVIDED")) : tag(isNew ? "BICFI" : "BIC", safe(bic))
        let one = tag(
            "CdtTrfTxInf", tag("PmtId", tag("EndToEndId", "NOTPROVIDED")), tag("Amt", "<InstdAmt Ccy=\"EUR\">\(amount)</InstdAmt>"), tag("Cdtr", tag("Nm", safe(payee))),
            tag("CdtrAcct", tag("Id", tag("IBAN", self.iban.text))), text.isEmpty ? "" : tag("RmtInf", tag("Ustrd", safe(text))))
        let payment = tag(
            "PmtInf", tag("PmtInfId", number), tag("PmtMtd", "TRF"), tag("NbOfTxs", "1"), tag("CtrlSum", amount), tag("PmtTpInf", tag("SvcLvl", tag("Cd", "SEPA"))),
            tag("ReqdExctnDt", isNew ? tag("Dt", day) : day), tag("Dbtr", name), tag("DbtrAcct", tag("Id", tag("IBAN", iban))), tag("DbtrAgt", tag("FinInstnId", bank)),
            tag("ChrgBr", "SLEV"), one)
        return Data(("<?xml version=\"1.0\" encoding=\"UTF-8\"?><Document xmlns=\"urn:iso:std:iso:20022:tech:xsd:\(kind)\">" + tag("CstmrCdtTrfInitn", head, payment) + "</Document>").utf8)
    }
}

/// What the payee's bank says about the name.
public struct PayeeCheck: Equatable, Sendable {
    public enum Result: Equatable, Sendable {
        case match
        /// Nearly. With the name that the bank has, if it tells.
        case close(String)
        case noMatch
        /// With the reason, if there is one.
        case notPossible(String)
    }

    public let result: Result
    /// What the bank wants the person to read before going on.
    public let notice: String

    public init(result: Result, notice: String) { (self.result, self.notice) = (result, notice) }
}

/// From the bank's parameters for the check of names, HIVPPS.
struct NameCheckRules: Equatable, Sendable {
    let isStructured: Bool
    let reports: [String]
    /// Only these orders are checked.
    let orders: Set<String>

    init?(_ segment: FinTSSegment) {
        guard segment.groups.count > 3, segment.groups[3].count > 6 else { return nil }
        let values = segment.groups[3].map(\.text)
        (isStructured, reports, orders) = (values[1] == "J", values[5].split(separator: ";").map(String.init), Set(values.dropFirst(6)))
    }
}

/// A transfer that the bank has and waits for.
struct HandedIn: Sendable {
    let order: FinTSSegment
    var check: PayeeCheck?
    /// The bank's number for the check.
    var checkNumber: Data?
    /// The bank wants to hear that the person has seen the result, with the order once more or with the TAN.
    var isToBeRepeated = false, isToBeNamed = false
    var challenge: FinTSChallenge?
}

/// From "Messages - Geschäftsvorfälle" (HKCCS) and its supplement "Verification of Payee" 1.02 of October 19, 2026.
/// Nothing in here sends an order twice, except the one repetition that the check of names asks for, which names the first.
extension FinTSDialog {
    public enum Payment: Equatable, Sendable {
        /// The name is not the one of the account, or nobody could tell. Goes on with `goOn`.
        case check(PayeeCheck)
        /// Goes on with `release`.
        case confirm(FinTSChallenge, PayeeCheck?)
        case done
    }

    /// Whether this account can send money at all.
    public func canPay(from account: FinTSAccount) -> Bool {
        !account.iban.isEmpty && offered["HICCSS"]?.contains(1) == true && (account.allowed.isEmpty || account.allowed.contains("HKCCS")) && format != nil
    }

    private var format: (sent: String, kind: String)? {
        let known = transferFormats.compactMap { sent in (sent.firstMatch(of: #/pain\.001\.\d{3}\.\d{2}/#)).map { (sent: sent, kind: String($0.output)) } }
        return ["pain.001.001.09", "pain.001.001.03", "pain.001.003.03"].lazy.compactMap { kind in known.first { $0.kind == kind } }.first
    }

    public func pay(_ transfer: FinTSTransfer, from account: FinTSAccount, pause: @Sendable (Int) async throws -> Void) async throws -> Payment {
        guard canPay(from: account), let format, access.method != nil else { throw FinTSTrouble.refused(say("Your bank does not take transfers from this account over FinTS.")) }
        let bic = try await bic(of: account), now = Self.stamp(clock.now())
        func part(_ text: String, _ start: Int, _ count: Int) -> Substring { text.dropFirst(start).prefix(count) }
        let time = "\(part(now.day, 0, 4))-\(part(now.day, 4, 2))-\(part(now.day, 6, 2))T\(part(now.time, 0, 2)):\(part(now.time, 2, 2)):\(part(now.time, 4, 2))"
        let document = transfer.document(format.kind, from: account.iban, bic: bic, owner: account.owner, at: time)
        var waiting = HandedIn(order: FinTSSegment("HKCCS", 1, [[.init(account.iban), .init(bic)], [.init(format.sent)], [.init(binary: document)]]))
        let rules = nameCheck.flatMap { $0.orders.contains("HKCCS") ? $0 : nil }
        func question(_ number: Data? = nil, _ mark: String? = nil) -> FinTSSegment {
            FinTSSegment("HKVPP", 1, [(rules?.reports ?? []).map { .init($0) }, number.map { [.init(binary: $0)] } ?? [""], [""], [.init(mark ?? "")]])
        }
        var reply = try await sending { try await ask([waiting.order, tanSegment("4", for: "HKCCS")] + (rules == nil ? [] : [question()])) }
        var codes = Set(reply.codes.map(\.code)), reports: [FinTSSegment] = []
        waiting.challenge = challenge(in: reply)
        if let rules {
            var asked = 0
            while true {
                let found = reply.segments.last { $0.type == "HIVPP" }
                if let found { reports.append(found) }
                if let number = found?[0, 0]?.bytes, !number.isEmpty {
                    waiting.checkNumber = number
                    break
                }
                // Not ready yet.
                guard let mark = Self.mark(in: reply) else { break }
                guard asked < 60 else { throw FinTSTrouble.tooLate }
                asked += 1
                let polling = reports.last { !$0.text(2).isEmpty }?[2, 0]?.bytes
                try await pause(max(1, Int(found?.text(7) ?? "") ?? 2))
                // The order stays where it is. Only the result is asked for.
                reply = try await ask([question(polling, mark)])
                codes.formUnion(reply.codes.map(\.code))
                if let later = challenge(in: reply) { waiting.challenge = later }
            }
            waiting.check = Self.check(reports, isStructured: rules.isStructured)
        }
        // What happens next is told by the codes alone, never by the result.
        if codes.contains("3945") {
            (waiting.isToBeRepeated, waiting.challenge) = (true, nil)
        } else if waiting.challenge == nil {
            guard Self.isTaken(reply, codes) else { throw FinTSTrouble.uncertain }
            return .done
        } else {
            waiting.isToBeNamed = waiting.checkNumber != nil && !codes.contains("3091")
        }
        handedIn = waiting
        // The bank needs no consent for a name that is right, and none where it says that it takes the risk.
        if let check = waiting.check, check.result != .match { return .check(check) }
        if rules != nil, waiting.check == nil, !codes.contains("3091") {
            let check = PayeeCheck(result: .notPossible(""), notice: "")
            handedIn?.check = check
            return .check(check)
        }
        return try await goOn()
    }

    /// The person has seen the result and wants it sent.
    public func goOn() async throws -> Payment {
        guard var waiting = handedIn else { throw FinTSTrouble.broken }
        if waiting.isToBeRepeated {
            guard let number = waiting.checkNumber else { throw FinTSTrouble.broken }
            // Once, whatever comes of it.
            handedIn = nil
            let order = waiting.order, reply = try await sending { try await ask([order, seen(number), tanSegment("4", for: "HKCCS")]) }
            (waiting.isToBeRepeated, waiting.isToBeNamed, waiting.challenge) = (false, false, challenge(in: reply))
            guard waiting.challenge != nil else {
                guard Self.isTaken(reply, Set(reply.codes.map(\.code))) else { throw FinTSTrouble.uncertain }
                return .done
            }
            handedIn = waiting
        }
        guard let challenge = waiting.challenge else { throw FinTSTrouble.broken }
        return .confirm(challenge, waiting.check)
    }

    /// With what was typed, or waiting for the bank's app.
    public func release(tan: String = "", pause: @Sendable (Int) async throws -> Void) async throws {
        guard let waiting = handedIn, let challenge = waiting.challenge else { throw FinTSTrouble.broken }
        handedIn = nil
        let extra = waiting.isToBeNamed ? waiting.checkNumber.map { [seen($0)] } ?? [] : []
        let reply = try await sending { try await answer(challenge, tan: tan, with: extra, pause: pause) }
        // It has to say so about the order itself, and not ask for something to confirm again.
        guard reply.codes.contains(where: { $0.segment != nil && $0.code.hasPrefix("0") && $0.code != "0030" }), !reply.codes.contains(where: { ["0030", "3955", "3956"].contains($0.code) })
        else { throw FinTSTrouble.uncertain }
    }

    private func seen(_ number: Data) -> FinTSSegment { FinTSSegment("HKVPA", 1, [[.init(binary: number)]]) }

    /// From here on the bank may act, so silence is not the same as no. What it refuses, it has not done.
    private func sending(_ work: () async throws -> Reply) async throws -> Reply {
        do {
            return try await work()
        } catch let trouble as FinTSTrouble where ![.unreachable, .broken, .tooLate].contains(trouble) {
            throw trouble
        } catch {
            throw FinTSTrouble.uncertain
        }
    }

    /// Small amounts can go without being confirmed, if the bank likes.
    private static func isTaken(_ reply: Reply, _ codes: Set<String>) -> Bool {
        codes.contains("3076") || reply.codes.contains { $0.segment != nil && ["0010", "0020"].contains($0.code) }
    }

    /// The accounts do not come with the number of their bank.
    private func bic(of account: FinTSAccount) async throws -> String {
        guard account.bic.isEmpty, offered["HISPAS"] != nil, !confirmed.contains("HKSPA") else { return account.bic }
        do {
            let reply = try await ask([FinTSSegment("HKSPA", 1)])
            // For each account: whether it takes part, IBAN, BIC, and the old numbers.
            return reply.segments.filter { $0.type == "HISPA" }.flatMap(\.groups).first { $0.count > 2 && $0[1].text == account.iban }?[2].text ?? ""
        } catch FinTSTrouble.refused {
            return ""
        }
    }

    // MARK: The result

    static func check(_ reports: [FinTSSegment], isStructured: Bool) -> PayeeCheck? {
        var result: PayeeCheck.Result?, notice = ""
        for segment in reports {
            // Number, valid until, number for asking again, kind of report, report, result for one, notice, seconds to wait.
            if let words = segment[6, 0]?.text, !words.isEmpty { notice = isStructured ? readable(words) : words }
            if segment.groups.indices.contains(5), !segment.text(5, 4).isEmpty {
                result = Self.result(segment.text(5, 4), name: segment.text(5, 2).isEmpty ? segment.text(5, 3) : segment.text(5, 2), reason: segment.text(5, 5)) ?? result
            } else if let report = segment[4, 0]?.bytes, !report.isEmpty {
                result = Self.result(in: String(decoding: report, as: UTF8.self)) ?? result
            }
        }
        if let result { return PayeeCheck(result: result, notice: notice) }
        return notice.isEmpty ? nil : PayeeCheck(result: .notPossible(""), notice: notice)
    }

    private static func result(_ code: String, name: String, reason: String) -> PayeeCheck.Result? {
        switch code {
        case "RCVC": .match
        case "RVMC": .close(name)
        case "RVNM", "RVCM": .noMatch
        case "RVNA": .notPossible(reason)
        // Still waiting, or nothing that is known.
        default: nil
        }
    }

    /// A pain.002. For one transfer, whatever it says about any of them is about this one.
    private static func result(in report: String) -> PayeeCheck.Result? {
        func all(_ tag: String) -> [String] {
            guard let pattern = try? Regex("<(?:\\w+:)?\(tag)>([^<]*)</", as: (Substring, Substring).self) else { return [] }
            return report.matches(of: pattern).map {
                $0.output.1.replacing("&lt;", with: "<").replacing("&gt;", with: ">").replacing("&quot;", with: "\"").replacing("&apos;", with: "'").replacing("&amp;", with: "&")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }
        let words = all("AddtlInf").joined(separator: " ")
        for tag in ["TxSts", "DtldSts", "PmtInfSts", "GrpSts"] {
            let codes = all(tag)
            // The worst one counts.
            for code in ["RVNM", "RVMC", "RVNA", "RVCM", "RCVC"] where codes.contains(code) { return result(code, name: words, reason: words) }
        }
        return nil
    }
}
