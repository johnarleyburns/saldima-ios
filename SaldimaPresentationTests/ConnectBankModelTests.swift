// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Synchronization
import Testing

import SaldimaClient
import SaldimaCore
@testable import SaldimaPresentation
import SaldimaTestKit

private func guid(_ letter: Character) -> Guid { Guid(String(repeating: letter, count: 32))! }

@MainActor
@Suite("Connecting a bank")
struct ConnectBankModelTests {
    @MainActor private final class Seen { var linked = 0, signedOut = 0 }
    private let seen = Seen()
    private let tools = FakeTools { _ in throw ClientError.badReply }

    private func model() -> ConnectBankModel {
        ConnectBankModel(
            tools: tools, onLinked: { [seen] in seen.linked += 1 }, onSignedOut: { [seen] in seen.signedOut += 1 })
    }

    private nonisolated static func claimed(_ banks: Int, _ accounts: [Character]) -> ClaimSimplefinToken.Reply {
        .init(
            connectionId: guid("c"),
            bankAccounts: (0..<banks).map { .init(simplefinAccountId: "bank-\($0)", name: "Bank \($0)", linked: false) },
            eligibleAccounts: accounts.map { .init(accountId: guid($0), path: "Assets:Bank:\($0)") })
    }

    private var sent: [String] { tools.calls.compactMap { ($0 as? ClaimSimplefinToken)?.setupToken } }

    @Test("one at the bank and one in the book need no choosing")
    func simple() async {
        tools.answer { call in
            call is ClaimSimplefinToken
                ? Self.claimed(1, ["a"]) as any Sendable : CreateBankLink.Reply(linkId: guid("d"))
        }
        let model = model()
        await model.paste("  token-1234\n")
        #expect(sent == ["token-1234"])
        #expect(model.step == .choosing)
        #expect(model.options(for: "bank-0").map(\.name) == ["Bank \u{203A} a"])
        #expect(model.canLink)
        await model.link()
        #expect(model.step == .done)
        #expect(seen.linked == 1)
        #expect(tools.calls.last as? CreateBankLink
            == CreateBankLink(connectionId: guid("c"), simplefinAccountId: "bank-0", accountId: guid("a")))
    }

    @Test("something else on the clipboard is not sent anywhere", arguments: ["", "short", "dear bank, hello there"])
    func notAToken(text: String) async {
        let model = model()
        await model.paste(text)
        #expect(tools.calls.isEmpty)
        #expect(model.problem != nil)
        #expect(!model.canTryAgain)
    }

    @Test("while the bank does not answer, the same token can be sent again", arguments: [
        ClientError.unreachable as any Error, ClientError.unavailable(status: 503),
        ToolFailure(code: .bankUnreachable, message: "SimpleFIN didn't answer.", retryable: true),
    ])
    func again(error: any Error) async {
        tools.answer { _ in throw error }
        let model = model()
        await model.paste("token-1234")
        #expect(model.step == .token)
        #expect(model.canTryAgain)
        tools.answer { _ in Self.claimed(1, ["a"]) }
        await model.tryAgain()
        #expect(sent == ["token-1234", "token-1234"])
        #expect(model.step == .choosing)
        #expect(!model.canTryAgain)
    }

    @Test("a token that was used up is let go")
    func used() async {
        tools.answer { _ in throw ToolFailure(code: .bankTokenUsed, message: "Already used.", retryable: false) }
        let model = model()
        await model.paste("token-1234")
        #expect(model.problem == "Already used.")
        #expect(!model.canTryAgain)
    }

    @Test("an account in the book goes to one at the bank, and a failure can be put right")
    func several() async {
        tools.answer { call in
            guard let link = call as? CreateBankLink else { return Self.claimed(3, ["a", "b"]) }
            if link.simplefinAccountId == "bank-1" {
                throw ToolFailure(code: .conflict, message: "Already linked.", retryable: false)
            }
            return CreateBankLink.Reply(linkId: guid("d"))
        }
        let model = model()
        await model.paste("token-1234")
        #expect(!model.canLink)
        model.choose(guid("a"), for: "bank-0")
        #expect(model.options(for: "bank-1").map(\.id) == [guid("b")])
        #expect(model.options(for: "bank-0").count == 2)
        model.choose(guid("b"), for: "bank-1")
        await model.link()
        #expect(model.step == .choosing)
        #expect(model.rows.map(\.isLinked) == [true, false, false])
        #expect(model.rows.map(\.problem) == [nil, "Already linked.", nil])
        #expect(seen.linked == 1)
        tools.answer { _ in CreateBankLink.Reply(linkId: guid("e")) }
        model.choose(guid("b"), for: "bank-1")
        #expect(model.rows[1].problem == nil)
        let before = tools.calls.count
        await model.link()
        // Only the one that was missing.
        #expect(tools.calls.count == before + 1)
        #expect(model.step == .done)
    }
}

@MainActor
@Suite("The account")
struct AccountModelTests {
    private let tools = FakeTools { _ in throw ClientError.notOffered }

    private func model() -> AccountModel {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        return AccountModel(
            tools: tools, when: WhenText(calendar: calendar, locale: Locale(identifier: "en_US")), onSignedOut: {})
    }

    private nonisolated static func paid(_ source: Subscription.Source, renews: Bool?) -> Subscription {
        Subscription(
            access: true, source: source, status: "active", renewsAt: Instant("2027-01-22T18:00:00Z"),
            willRenew: renews, appAccountToken: UUID(uuidString: "6F1C2F0E-6A53-4F55-9A39-0D5B0A6F1C11")!,
            productIds: [])
    }

    @Test("says who bills it and until when")
    func payment() async {
        let model = model()
        await model.load()
        #expect(model.payment == nil)
        #expect(!model.isBilledByApple)
        tools.answer { _ in Self.paid(.apple, renews: true) }
        await model.load()
        #expect(model.payment == .init(title: "Through Apple", detail: "Renews Jan 22, 2027"))
        #expect(model.isBilledByApple)
        tools.answer { _ in Self.paid(.apple, renews: false) }
        await model.load()
        #expect(model.payment?.detail == "Ends Jan 22, 2027")
        #expect(!model.isBilledByApple)
        tools.answer { _ in Self.paid(.stripe, renews: true) }
        await model.load()
        #expect(model.payment?.title == "By card")
        #expect(!model.isBilledByApple)
    }

    @Test("a download link is opened only when it is Saldima's own", arguments: [
        ("https://saldima.com/app/export/once/x", true), ("https://cedar.saldima.com/app/export/once/x", true),
        ("http://saldima.com/x", false), ("https://evilsaldima.com/x", false), ("https://saldima.com.evil.test/x", false),
    ])
    func export(address: String, isOurs: Bool) async throws {
        let url = try #require(URL(string: address))
        tools.answer { _ in
            CreateExportLink.Reply(url: url, expiresAt: Instant("2026-12-24T18:05:00Z")!, filename: "x.gnucash")
        }
        let model = model()
        #expect(await model.exportLink() == (isOurs ? url : nil))
        #expect((model.exportProblem == nil) == isOurs)
    }
}
