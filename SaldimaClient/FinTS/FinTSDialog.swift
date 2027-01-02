// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

import SaldimaCore

/// Talks to one German bank with FinTS 3.0 and PIN/TAN. It reads, and it hands in a transfer that the person wrote (`FinTSTransfer.swift`).
/// From the public specification (fints.org): "Formals", "Messages" and "Sicherheitsverfahren PIN/TAN".
public actor FinTSDialog {
    public private(set) var access: FinTSAccess
    /// Known after `open`.
    public private(set) var accounts: [FinTSAccount] = []
    /// What the bank calls itself.
    public private(set) var name = ""
    private let pin: String
    private let product: String
    private let transport: any HTTPTransport
    let clock: any Clock
    private var dialog = "0"
    private var message = 0
    /// The newest version of each question that the bank answers, by the name of its parameters: "HISALS".
    var offered: [String: Set<Int>] = [:]
    /// Questions that need to be confirmed.
    var confirmed: Set<String> = []
    private var formats: [String] = []
    /// The kinds of transfer files that the bank takes.
    var transferFormats: [String] = []
    /// Whether the bank compares names, and how.
    var nameCheck: NameCheckRules?
    /// A transfer that the bank has, and that is not confirmed.
    var handedIn: HandedIn?
    /// What waits for the person.
    private var waiting: (question: FinTSSegment, collected: [FinTSSegment])?

    public init(_ access: FinTSAccess, pin: String, product: String, transport: any HTTPTransport, clock: any Clock) {
        (self.access, self.pin, self.product, self.transport, self.clock) = (access, pin, product, transport, clock)
    }

    public enum Step: Equatable, Sendable {
        case done
        case confirm(FinTSChallenge)
    }

    // MARK: The first time

    /// Gets a number for this phone, and the ways in which this person can confirm something.
    public func methods() async throws -> [FinTSMethod] {
        access.method = nil
        access.system = "0"
        let reply = try await start([FinTSSegment("HKSYN", 3, [["0"]])])
        if let number = reply.segments.first(where: { $0.type == "HISYN" })?.text(0), !number.isEmpty { access.system = number }
        let allowed = reply.codes.first { $0.code == "3920" }?.values ?? []
        let known = Self.methods(in: reply.segments)
        take(reply)
        await end()
        // 999 is the PIN alone, which is not enough any more.
        let mine = known.filter { allowed.contains($0.id) }
        guard !mine.isEmpty else { throw FinTSTrouble.refused(say("Your bank did not name a way to confirm access that Saldima knows.")) }
        return mine
    }

    /// The names of the person's phones or cards. Empty when the bank does not tell.
    public func media() async throws -> [String] {
        _ = try await start([], for: "HKTAB")
        guard let version = offered["HITABS"]?.filter({ [4, 5].contains($0) }).max() else {
            await end()
            return []
        }
        let list = try await ask([FinTSSegment("HKTAB", version, [["0"], ["A"]])])
        await end()
        let place = version == 5 ? 13 : 12
        return list.segments.filter { $0.type == "HITAB" }.flatMap { segment in
            segment.groups.dropFirst().compactMap { $0.indices.contains(place) ? $0[place].text : nil }.filter { !$0.isEmpty }
        }
    }

    public func choose(_ method: FinTSMethod, medium: String?) { (access.method, access.medium) = (method, medium) }

    // MARK: A visit

    /// Signs in. The bank wants it confirmed at least every 180 days.
    public func open() async throws -> Step {
        let reply = try await start([], for: "HKIDN")
        if let challenge = challenge(in: reply) {
            waiting = (FinTSSegment("HKIDN", 2), [])
            return .confirm(challenge)
        }
        return .done
    }

    /// With what was typed, or with nothing when it is confirmed elsewhere: then it asks as long as the person has not done it.
    /// Returns what was waiting for this, which is nothing after signing in.
    public func confirm(_ challenge: FinTSChallenge, tan: String = "", pause: @Sendable (Int) async throws -> Void) async throws -> Found? {
        guard waiting != nil else { throw FinTSTrouble.broken }
        return try await finish(try await answer(challenge, tan: tan, pause: pause))
    }

    /// The bank's answer once it is confirmed. `more` goes along with it.
    func answer(_ challenge: FinTSChallenge, tan: String, with more: [FinTSSegment] = [], pause: @Sendable (Int) async throws -> Void) async throws -> Reply {
        guard let method = access.method else { throw FinTSTrouble.broken }
        guard challenge.isDecoupled else {
            return try await ask(more + [tanSegment("2", reference: challenge.reference)], tan: tan.filter { !$0.isWhitespace })
        }
        var asked = 0, lost = 0
        try await pause(max(1, method.firstWait))
        while true {
            let reply: Reply
            do {
                reply = try await ask(more + [tanSegment("S", reference: challenge.reference)])
            } catch FinTSTrouble.unreachable where lost < 5 {
                // Going over to the bank's app can cut a question off. It is the same question again, and not the order.
                (lost, message) = (lost + 1, message - 1)
                try await pause(max(1, method.nextWait))
                continue
            } catch let trouble as FinTSTrouble where lost > 0 {
                // The bank may only object to being asked the same twice.
                throw trouble == .wrongPin || trouble == .blocked ? trouble : .unreachable
            }
            asked += 1
            if !reply.codes.contains(where: { $0.code == "3956" }) { return reply }
            guard asked < (method.mostQuestions == 0 ? 200 : method.mostQuestions) else { throw FinTSTrouble.tooLate }
            try await pause(max(1, method.nextWait))
        }
    }

    private func finish(_ reply: Reply) async throws -> Found? {
        guard let (question, collected) = waiting else { throw FinTSTrouble.broken }
        waiting = nil
        take(reply)
        if question.type == "HKIDN" { return nil }
        return try await more(question, collected: collected + reply.segments, mark: Self.mark(in: reply), hasMore: Self.mark(in: reply) != nil)
    }

    public func end() async {
        guard dialog != "0" else { return }
        // It is over for us, whatever the bank thinks.
        _ = try? await ask([FinTSSegment("HKEND", 1, [[.init(dialog)]])])
        (dialog, message, waiting, handedIn) = ("0", 0, nil, nil)
    }

    // MARK: Money

    public struct Balance: Equatable, Sendable {
        public let amount: String
        public let currency: String
        public let day: String
    }

    public func balance(of account: FinTSAccount) async throws -> Balance? {
        guard account.allowed.isEmpty || account.allowed.contains("HKSAL"), let version = offered["HISALS"]?.filter({ (5...7).contains($0) }).max() else { return nil }
        let reply = try await ask([FinTSSegment("HKSAL", version, [name(account, isInternational: version == 7), ["N"]])])
        guard let found = reply.segments.first(where: { $0.type == "HISAL" }) else { return nil }
        // Account, product, currency, and then what is booked: credit or debit, amount, currency, day.
        let amount = Self.plain(found.text(3, 1)), day = found.text(3, 3)
        guard !amount.isEmpty else { return nil }
        return Balance(amount: (found.text(3, 0) == "D" ? "-" : "") + amount, currency: found.text(3, 2), day: Self.day(day))
    }

    public enum Statement: Equatable, Sendable {
        case mt940(Data)
        case camt([Data])
    }

    public enum Found: Equatable, Sendable {
        case statement(Statement)
        /// Some banks want older entries confirmed.
        case confirm(FinTSChallenge)
    }

    /// Everything that is booked from that day on, "2027-05-01".
    public func entries(of account: FinTSAccount, from day: String) async throws -> Found {
        try await more(entriesQuestion(account, from: day), collected: [], mark: nil, hasMore: true)
    }

    /// Page after page.
    private func more(_ question: FinTSSegment, collected: [FinTSSegment], mark: String?, hasMore: Bool) async throws -> Found {
        var collected = collected, mark = mark, hasMore = hasMore, pages = 0
        while hasMore, pages < 200 {
            pages += 1
            var one = question
            if let mark { one.groups[question.groups.count - 1] = [.init(mark)] }
            var segments = [one]
            if confirmed.contains(question.type), access.method != nil { segments.append(tanSegment("4", for: question.type)) }
            let reply = try await ask(segments)
            if let challenge = challenge(in: reply) {
                waiting = (question, collected)
                return .confirm(challenge)
            }
            collected += reply.segments
            let next = Self.mark(in: reply)
            (hasMore, mark) = (next != nil && next != mark, next)
        }
        return .statement(Self.statement(collected))
    }

    /// Where the next page begins, if there is one.
    static func mark(in reply: Reply) -> String? { reply.codes.first { $0.code == "3040" }?.values.first.flatMap { $0.isEmpty ? nil : $0 } }

    private func entriesQuestion(_ account: FinTSAccount, from day: String) throws -> FinTSSegment {
        let start = day.filter(\.isNumber), end = Self.stamp(clock.now()).day
        let may = { (name: String) in account.allowed.isEmpty || account.allowed.contains(name) }
        // Account, all accounts, from, to, how many, where to go on.
        if may("HKCAZ"), offered["HICAZS"]?.contains(1) == true, !account.iban.isEmpty, let format = formats.first(where: { $0.contains("camt.052.001") }) {
            return FinTSSegment("HKCAZ", 1, [name(account, isInternational: true), [.init(format)], ["N"], [.init(start)], [.init(end)], [""], [""]])
        }
        guard may("HKKAZ"), let version = offered["HIKAZS"]?.filter({ (5...7).contains($0) }).max() else {
            throw FinTSTrouble.refused(say("This bank does not hand out the entries of this account."))
        }
        return FinTSSegment("HKKAZ", version, [name(account, isInternational: version == 7), ["N"], [.init(start)], [.init(end)], [""], [""]])
    }

    private static func statement(_ segments: [FinTSSegment]) -> Statement {
        let camt = segments.filter { $0.type == "HICAZ" }.flatMap { $0.groups.indices.contains(2) ? $0.groups[2].map(\.bytes) : [] }.filter { !$0.isEmpty }
        if !camt.isEmpty { return .camt(camt) }
        return .mt940(segments.filter { $0.type == "HIKAZ" }.compactMap { $0[0, 0]?.bytes }.reduce(Data(), +))
    }

    private func name(_ account: FinTSAccount, isInternational: Bool) -> [FinTSSegment.Element] {
        let old: [FinTSSegment.Element] = [.init(account.number), .init(account.part), "280", .init(account.bank)]
        return isInternational ? [.init(account.iban), .init(account.bic)] + old : old
    }

    // MARK: Messages

    struct Reply {
        let segments: [FinTSSegment]
        let codes: [FinTSCode]
    }

    /// Opens a dialog. `purpose` is what has to be confirmed for it, or nil for the PIN alone.
    private func start(_ more: [FinTSSegment], for purpose: String? = nil) async throws -> Reply {
        guard !product.isEmpty else { throw FinTSTrouble.noRegistration }
        (dialog, message, waiting) = ("0", 0, nil)
        var segments = [
            FinTSSegment("HKIDN", 2, [["280", .init(access.bank)], [.init(access.customer)], [.init(access.system)], ["1"]]),
            // Nothing is remembered about the bank or the person, so it tells all of it. 1 is German.
            FinTSSegment("HKVVB", 3, [["0"], ["0"], ["1"], [.init(product)], ["1.0"]]),
        ]
        if let purpose, access.method != nil { segments.append(tanSegment("4", for: purpose)) }
        let reply = try await ask(segments + more)
        take(reply)
        return reply
    }

    func take(_ reply: Reply) {
        for segment in reply.segments {
            if segment.type == "HIBPA", !segment.text(2).isEmpty { name = segment.text(2) }
            if segment.type.count == 6, segment.type.hasPrefix("HI"), segment.type.hasSuffix("S"), segment.type != "HIPINS" { offered[segment.type, default: []].insert(segment.version) }
            if segment.type == "HIPINS", segment.groups.count > 3 {
                // Lengths and names first, then pairs: a question, and whether it needs to be confirmed.
                let pairs = segment.groups[3].dropFirst(5).map(\.text)
                for (question, answer) in zip(pairs, pairs.dropFirst()) where question.count == 5 && question.hasPrefix("HK") && answer == "J" { confirmed.insert(question) }
            }
            if segment.type == "HISPAS" { transferFormats = segment.groups.flatMap { $0.map(\.text) }.filter { $0.contains("pain.001") } }
            if segment.type == "HIVPPS" { nameCheck = NameCheckRules(segment) }
            if segment.type == "HICAZS" { formats = segment.groups.flatMap { $0.map(\.text) }.filter { $0.contains("camt") } }
        }
        let found = reply.segments.filter { $0.type == "HIUPD" }.compactMap(Self.account)
        if !found.isEmpty { accounts = found }
    }

    private static func account(_ segment: FinTSSegment) -> FinTSAccount? {
        let number = segment.text(0, 0)
        guard !number.isEmpty else { return nil }
        // Account, IBAN, customer, kind, currency, two names, product, limit, and then what may be done.
        return FinTSAccount(
            iban: segment.text(1), bic: "", number: number, part: segment.text(0, 1), bank: segment.text(0, 3), owner: (segment.text(5) + " " + segment.text(6)).trimmingCharacters(in: .whitespaces),
            name: segment.text(7), currency: segment.text(4), allowed: Set(segment.groups.dropFirst(9).map { $0.first?.text ?? "" }.filter { $0.hasPrefix("HK") }))
    }

    static func methods(in segments: [FinTSSegment]) -> [FinTSMethod] {
        var found: [String: FinTSMethod] = [:]
        for segment in segments where segment.type == "HITANS" && [6, 7].contains(segment.version) && segment.groups.count > 3 {
            // One step allowed, several orders, hash, and then a fixed number of values for each way.
            let values = segment.groups[3].dropFirst(3).map(\.text), width = segment.version == 7 ? 26 : 21
            for start in stride(from: 0, to: values.count, by: width) {
                let one = Array(values[start..<min(start + width, values.count)])
                guard one.count > 18, one[0].count == 3 else { continue }
                func number(_ place: Int) -> Int { one.indices.contains(place) ? Int(one[place]) ?? 0 : 0 }
                let isDecoupled = segment.version == 7 && one[3].hasPrefix("Decoupled")
                let method = FinTSMethod(
                    id: one[0], name: one[5], version: segment.version, isDecoupled: isDecoupled, needsMedium: one[18] == "2",
                    firstWait: number(22), nextWait: number(23), mostQuestions: number(21))
                if (found[method.id]?.version ?? 0) < method.version { found[method.id] = method }
            }
        }
        return found.values.sorted { ($0.isDecoupled ? 0 : 1, $0.id) < ($1.isDecoupled ? 0 : 1, $1.id) }
    }

    /// 4 announces what is to be confirmed, 2 brings the TAN, and S asks whether it was confirmed elsewhere.
    func tanSegment(_ process: String, for question: String = "", reference: String = "") -> FinTSSegment {
        // Process, question, account, hash, reference, more to come, cancel, account for texts, class, its values, medium.
        FinTSSegment("HKTAN", access.method?.version ?? 6, [
            [.init(process)], [.init(question)], [""], [""], [.init(reference)], [.init(process == "4" ? "" : "N")], [""], [""], [""], [""],
            [.init(process == "4" ? access.medium ?? "" : "")],
        ])
    }

    func challenge(in reply: Reply) -> FinTSChallenge? {
        guard let method = access.method, let segment = reply.segments.last(where: { $0.type == "HITAN" }) else { return nil }
        let reference = segment.text(2), text = segment.text(3)
        // The bank says so when it trusts the phone for now.
        guard !reply.codes.contains(where: { $0.code == "3076" }), !reference.isEmpty, reference.lowercased() != "noref", text.lowercased() != "nochallenge" else { return nil }
        let isDecoupled = method.isDecoupled || reply.codes.contains { $0.code == "3955" }
        return FinTSChallenge(text: Self.readable(text), picture: segment[4, 0].flatMap { Self.picture($0.bytes) }, isDecoupled: isDecoupled, reference: reference)
    }

    /// Two bytes for the length of the kind, the kind, two for the length of the picture, and the picture.
    static func picture(_ data: Data) -> Data? {
        let bytes = [UInt8](data)
        guard bytes.count > 4 else { return nil }
        let kind = Int(bytes[0]) << 8 | Int(bytes[1])
        guard kind > 0, kind < 60, bytes.count > kind + 4, String(decoding: bytes[2..<(2 + kind)], as: UTF8.self).hasPrefix("image/") else { return nil }
        let count = Int(bytes[2 + kind]) << 8 | Int(bytes[3 + kind])
        return Data(bytes[(4 + kind)..<min(bytes.count, 4 + kind + count)])
    }

    /// It can have a few tags in it, for lines and lists.
    static func readable(_ text: String) -> String {
        text.replacing(#/<br\s*/?>|<li>/#.ignoresCase(), with: "\n").replacing(#/<[^>]*>/#, with: "").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// "1234,5" is 1234.5.
    private static func plain(_ amount: String) -> String {
        let text = amount.replacing(",", with: ".")
        return text.hasSuffix(".") ? String(text.dropLast()) : text
    }

    private static func day(_ digits: String) -> String {
        digits.count == 8 ? "\(digits.prefix(4))-\(digits.dropFirst(4).prefix(2))-\(digits.suffix(2))" : ""
    }

    static func stamp(_ date: Date) -> (day: String, time: String) {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Berlin") ?? .gmt
        let parts = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        func two(_ number: Int?) -> String { String(100 + (number ?? 0)).suffix(2).description }
        return ("\(parts.year ?? 0)\(two(parts.month))\(two(parts.day))", two(parts.hour) + two(parts.minute) + two(parts.second))
    }

    /// Signs and wraps the questions, sends them, and reads the answer.
    func ask(_ questions: [FinTSSegment], tan: String = "") async throws -> Reply {
        message += 1
        let now = Self.stamp(clock.now()), function = access.method?.id ?? "999", check = String(1_000_000 + Int(clock.now().timeIntervalSince1970) % 8_999_999)
        let profile: [FinTSSegment.Element] = ["PIN", access.method == nil ? "1" : "2"]
        let when: [FinTSSegment.Element] = ["1", .init(now.day), .init(now.time)], who: [FinTSSegment.Element] = ["1", "", .init(access.system)]
        func key(_ use: FinTSSegment.Element) -> [FinTSSegment.Element] { ["280", .init(access.bank), .init(access.user), use, "0", "0"] }
        var inner = [FinTSSegment("HNSHK", 4, [profile, [.init(function)], [.init(check)], ["1"], ["1"], who, ["1"], when, ["1", "999", "1"], ["6", "10", "16"], key("S")])]
        inner += questions
        inner.append(FinTSSegment("HNSHA", 2, [[.init(check)], [""], tan.isEmpty ? [.init(pin)] : [.init(pin), .init(tan)]]))
        for index in inner.indices { inner[index].number = index + 2 }
        let wrapped = inner.map(\.data).reduce(Data(), +)
        let rest = [
            FinTSSegment("HNVSK", 3, [profile, ["998"], ["1"], who, when, ["2", "2", "13", .init(binary: Data(repeating: 0, count: 8)), "5", "1"], key("V"), ["0"]], number: 998),
            FinTSSegment("HNVSD", 1, [[.init(binary: wrapped)]], number: 999),
            FinTSSegment("HNHBS", 1, [[.init(String(message))]], number: inner.count + 2),
        ].map(\.data).reduce(Data(), +)
        func head(_ size: Int) -> Data {
            let digits = String(size)
            return FinTSSegment("HNHBK", 3, [[.init(String(repeating: "0", count: 12 - digits.count) + digits)], ["300"], [.init(dialog)], [.init(String(message))]], number: 1).data
        }
        let whole = head(head(0).count + rest.count) + rest
        let response: HTTPResponse
        do {
            response = try await transport.send(HTTPRequest(post: access.address, headers: ["Content-Type": "application/octet-stream"], body: whole.base64EncodedData(), patience: 60))
        } catch let error as CancellationError {
            throw error
        } catch {
            throw FinTSTrouble.unreachable
        }
        guard response.status == 200 else { throw FinTSTrouble.unreachable }
        guard let data = Data(base64Encoded: response.body, options: .ignoreUnknownCharacters), var segments = try? FinTSSegment.read(data) else { throw FinTSTrouble.broken }
        if let inside = segments.first(where: { $0.type == "HNVSD" })?[0, 0]?.bytes {
            guard let opened = try? FinTSSegment.read(inside) else { throw FinTSTrouble.broken }
            segments = segments.filter { $0.type != "HNVSD" } + opened
        }
        if let given = segments.first(where: { $0.type == "HNHBK" })?.text(2), !given.isEmpty { dialog = given }
        let codes = segments.filter { ["HIRMG", "HIRMS"].contains($0.type) }.flatMap { segment in
            segment.groups.map { FinTSCode(code: $0.first?.text ?? "", text: $0.count > 2 ? $0[2].text : "", values: $0.dropFirst(3).map(\.text), segment: segment.reference) }
        }
        try Self.check(codes)
        return Reply(segments: segments, codes: codes)
    }

    private static func check(_ codes: [FinTSCode]) throws {
        let errors = codes.filter { $0.code.hasPrefix("9") }
        guard !errors.isEmpty else { return }
        let numbers = Set(errors.map(\.code))
        if !numbers.isDisjoint(with: ["9930", "9931", "9938", "3938"]) { throw FinTSTrouble.blocked }
        if numbers.contains("9942") || numbers.contains("9910") { throw FinTSTrouble.wrongPin }
        if numbers.contains("9941") { throw FinTSTrouble.wrongTan }
        if numbers.contains("9078") || errors.contains(where: { $0.text.localizedCaseInsensitiveContains("registrier") }) { throw FinTSTrouble.unknownProduct }
        // The bank has the same one already, and does not say what became of it.
        if numbers.contains("9390") { throw FinTSTrouble.uncertain }
        // The first one often only says that there are others.
        throw FinTSTrouble.refused(errors.map(\.text).last { !$0.isEmpty } ?? errors[0].code)
    }
}
