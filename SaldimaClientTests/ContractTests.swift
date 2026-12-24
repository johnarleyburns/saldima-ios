// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Testing

import SaldimaClient
import SaldimaCore
import SaldimaTestKit

private let idA = Guid(String(repeating: "a", count: 32))!
private let idB = Guid(String(repeating: "b", count: 32))!
private let picture = ReceiptImage(Data([1, 2, 3]), mimeType: .png)

/// Every tool, with a call that uses every input it has.
private let calls: [any ToolCall] = [
    GetOverview(),
    GetAccountActivity(accountId: idA, limit: 50, cursor: "next"),
    GetTransaction(transactionId: idA),
    ListBooks(),
    SwitchBook(bookId: "main"),
    SearchTransactions(
        query: "Harbor", accountId: idA, includeSubaccounts: true, from: Day("2026-01-01"),
        to: Day("2026-12-31"), minAmount: Amount("1.00"), maxAmount: Amount("99.00"),
        reconcileState: "n", hasDocLink: true, limit: 50),
    CreateBook(name: "Harbor Rentals", template: .propertyRental, currency: "USD", dryRun: true),
    ListBankLinks(),
    SyncBankLinks(linkIds: [idA]),
    ListPendingBankTransactions(linkId: idA, status: .skipped, limit: 10, cursor: "next"),
    CommitPendingBankTransactions(
        items: [.import(idA, to: idB), .match(idA, with: idB), .skip(idA), .restore(idA)],
        dryRun: true
    ),
    GetReceipt(transactionId: idA),
    CreateReceipt(
        idempotencyKey: "0123456789abcdef", image: picture, date: Day("2026-01-15")!,
        description: "Shop", amount: Amount("84.17")!, expenseAccountId: idA,
        paymentAccountId: idB, dryRun: true
    ),
    AttachReceipt(idempotencyKey: "0123456789abcdef", transactionId: idA, image: picture, replace: true),
    ClaimSimplefinToken(setupToken: "made-up-token"),
    CreateBankLink(connectionId: idA, simplefinAccountId: "acct-1", accountId: idB),
    DeleteBankLink(linkId: idA),
    GetSubscription(),
    RedeemAppStorePurchase(transactionId: "7101"),
    CreateExportLink(),
    DeleteSaldimaAccount(),
]

private typealias Object = [String: Any]

private func object(_ data: Data) throws -> Object {
    try #require(try JSONSerialization.jsonObject(with: data) as? Object)
}

private func decodeReply<Call: ToolCall>(of _: Call, from data: Data) throws {
    _ = try Contract.decoder().decode(Call.Reply.self, from: data)
}

private func call(_ tool: String) throws -> any ToolCall {
    try #require(calls.first { type(of: $0).name == tool })
}

/// The same reply with one field missing, for every field in it, however deep.
private func withoutEachField(_ value: Any, path: String = "") -> [(path: String, value: Any)] {
    if let fields = value as? Object {
        return fields.flatMap { key, inner in
            var rest = fields
            rest[key] = nil
            let deeper = withoutEachField(inner, path: "\(path).\(key)").map { change in
                var copy = fields
                copy[key] = change.value
                return (path: change.path, value: copy as Any)
            }
            return [(path: "\(path).\(key)", value: rest as Any)] + deeper
        }
    }
    if let rows = value as? [Any], let first = rows.first {
        return withoutEachField(first, path: "\(path)[]").map { change in
            (path: change.path, value: [change.value] + rows.dropFirst() as Any)
        }
    }
    return []
}

/// Whether the contract promises a value at this path. Replies may also hold
/// extras it does not mention.
private func isAlwaysThere(_ path: String, in schema: Object) -> Bool {
    var here = schema
    var required = true
    for step in path.split(separator: ".") {
        let name = step.replacingOccurrences(of: "[]", with: "")
        guard let next = (here["properties"] as? Object)?[name] as? Object else { return false }
        required = (here["required"] as? [String])?.contains(name) ?? false
        here = next
        if let choices = here["anyOf"] as? [Object] {
            guard step == path.split(separator: ".").last else {
                here = choices.first { $0["type"] as? String == "object" } ?? [:]
                continue
            }
            return false
        }
        if step.hasSuffix("[]") { here = here["items"] as? Object ?? [:] }
    }
    let canBeNull = (here["type"] as? [String])?.contains("null") ?? false
        || (here["enum"] as? [Any])?.contains { $0 is NSNull } ?? false
    return required && !canBeNull
}

@Suite("The contract")
struct ContractTests {
    @Test("covers exactly the tools the server promises")
    func names() throws {
        let contract = try object(ContractFixtures.data("contract"))
        #expect(contract["contractVersion"] as? Int == Contract.version)
        let tools = try #require(contract["tools"] as? [Object]).compactMap { $0["name"] as? String }
        #expect(tools.count == 21)
        #expect(Set(calls.map { type(of: $0).name }) == Set(tools))
    }

    @Test("sends what each tool accepts, and nothing else")
    func inputs() throws {
        let contract = try object(ContractFixtures.data("contract"))
        for tool in try #require(contract["tools"] as? [Object]) {
            let name = try #require(tool["name"] as? String)
            let schema = try #require(tool["inputSchema"] as? Object)
            let sent = try object(Contract.encoder().encode(try call(name)))
            let known = Set((schema["properties"] as? Object ?? [:]).keys)
            // Our samples use every input, so a missing one is a missing feature.
            #expect(Set(sent.keys) == known, "\(name)")
        }
    }

    @Test("offers exactly the starting accounts the server knows")
    func templates() throws {
        let contract = try object(ContractFixtures.data("contract"))
        let tool = try #require((contract["tools"] as? [Object])?.first { $0["name"] as? String == "create_book" })
        let inputs = (tool["inputSchema"] as? Object)?["properties"] as? Object
        let known = try #require((inputs?["template"] as? Object)?["enum"] as? [String])
        #expect(BookTemplate.allCases.map(\.rawValue) == known)
    }

    @Test("a decision about a bank transaction carries exactly what it needs")
    func commitItems() throws {
        let sent = try object(Contract.encoder().encode(try call("commit_pending_bank_transactions")))
        let items = try #require(sent["items"] as? [[String: String]])
        #expect(items == [
            ["id": idA.rawValue, "action": "import", "account_id": idB.rawValue],
            ["id": idA.rawValue, "action": "match", "transaction_id": idB.rawValue],
            ["id": idA.rawValue, "action": "skip"],
            ["id": idA.rawValue, "action": "restore"],
        ])
    }

    @Test("an input that is not given is left out, not sent as null")
    func optionalInputs() throws {
        let sent = try object(Contract.encoder().encode(GetAccountActivity(accountId: idA)))
        #expect(Array(sent.keys) == ["account_id"])
    }

    @Test("every recorded reply decodes, refusals included")
    func replies() throws {
        let replies = try ContractFixtures.replies()
        for reply in replies {
            if reply.isError {
                let failure = try Contract.decoder().decode(ToolFailure.self, from: reply.json)
                #expect(failure.code != .unknown, "\(reply.tool)")
                #expect(!failure.message.isEmpty)
            } else {
                #expect(throws: Never.self, "\(reply.tool)") {
                    try decodeReply(of: try call(reply.tool), from: reply.json)
                }
            }
        }
        #expect(Set(replies.filter { !$0.isError }.map(\.tool)).count == 21)
    }

    @Test("ignores a field it does not know")
    func extraField() throws {
        for reply in try ContractFixtures.replies() where !reply.isError {
            var fields = try object(reply.json)
            fields["brand_new"] = ["anything": 1]
            let data = try JSONSerialization.data(withJSONObject: fields)
            #expect(throws: Never.self, "\(reply.tool)") {
                try decodeReply(of: try call(reply.tool), from: data)
            }
        }
    }

    @Test("refuses a reply with a promised field missing, unless it may be null")
    func missingField() throws {
        let contract = try object(ContractFixtures.data("contract"))
        let tools = try #require(contract["tools"] as? [Object])
        var refused = 0
        for reply in try ContractFixtures.replies() where !reply.isError {
            let tool = try #require(tools.first { $0["name"] as? String == reply.tool })
            let schema = try #require(tool["outputSchema"] as? Object)
            for change in withoutEachField(try object(reply.json)) {
                let data = try JSONSerialization.data(withJSONObject: change.value)
                let decoded = (try? decodeReply(of: try call(reply.tool), from: data)) != nil
                #expect(
                    decoded == !isAlwaysThere(change.path, in: schema),
                    "\(reply.tool)\(change.path)"
                )
                refused += decoded ? 0 : 1
            }
        }
        #expect(refused > 100)
    }

    @Test("a server this app is too old for says so")
    func newerServer() throws {
        let fields: Object = ["contract_version": 2, "everything_else": "different"]
        let data = try JSONSerialization.data(withJSONObject: fields)
        #expect(throws: ContractError.appTooOld(serverVersion: 2)) {
            try Contract.decoder().decode(Overview.self, from: data)
        }
    }

    @Test("a word the server adds later does not break the rest")
    func newWord() throws {
        let json = #"{"error":{"code":"brand_new","message":"No.","retryable":false}}"#
        let failure = try Contract.decoder().decode(ToolFailure.self, from: Data(json.utf8))
        #expect(failure == ToolFailure(code: .unknown, message: "No.", retryable: false))
    }

    @Test("a reply survives being kept and read back")
    func roundTrip() throws {
        let overview = try Contract.decoder().decode(
            Overview.self, from: ContractFixtures.reply("get_overview"))
        let kept = try Contract.encoder().encode(overview)
        #expect(try Contract.decoder().decode(Overview.self, from: kept) == overview)
    }
}

@Suite("Contract values")
struct ContractValueTests {
    @Test("amounts stay exactly as written, and junk is refused")
    func amounts() {
        for text in ["0", "-130.37", "84.10", "1234567.891"] {
            #expect(Amount(text)?.rawValue == text)
        }
        for text in ["", "+1", "1,000.00", "$5", "1e3", "1.", ".5", "NaN"] {
            #expect(Amount(text) == nil, "\(text)")
        }
    }

    @Test("days are days")
    func days() throws {
        #expect(Day("2026-01-15")?.rawValue == "2026-01-15")
        #expect(try #require(Day("2025-12-31")) < #require(Day("2026-01-01")))
        for text in ["2026-1-5", "2026-13-01", "2026-00-10", "2026-01-32", "20260115", "2026-01-15T00:00:00Z"] {
            #expect(Day(text) == nil, "\(text)")
        }
    }

    @Test("times are read with or without fractions of a second")
    func instants() {
        #expect(Instant("2026-01-15T12:00:00.000Z")?.date == Date(timeIntervalSince1970: 1_768_478_400))
        #expect(Instant("2026-01-15T12:00:00Z")?.date == Date(timeIntervalSince1970: 1_768_478_400))
        #expect(Instant("yesterday") == nil)
    }

    @Test("a decoding error never repeats the text it could not read")
    func privateErrors() {
        do {
            _ = try Contract.decoder().decode([Amount].self, from: Data(#"["secret 12"]"#.utf8))
            Issue.record("decoded junk")
        } catch {
            #expect(!"\(error)".contains("secret"))
        }
    }
}
