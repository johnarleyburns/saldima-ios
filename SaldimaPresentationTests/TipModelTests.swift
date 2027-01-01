// SPDX-License-Identifier: AGPL-3.0-only
import Synchronization
import Testing

@testable import SaldimaPresentation

private final class FakeTips: TipStore {
    struct Trouble: Error {}
    private let answer: Result<TipResult, Trouble>
    private let given = Mutex(0)

    init(_ answer: Result<TipResult, Trouble>) { self.answer = answer }

    func tips() async throws -> [Tip] { [Tip(id: Tip.products[0], name: "Supporter", price: "$9.99")] }
    func give(_ id: String) async throws -> TipResult {
        let result = try answer.get()
        if result == .given { given.withLock { $0 += 1 } }
        return result
    }
    var hasGiven: Bool { given.withLock { $0 > 0 } }
}

@MainActor
@Suite("Tips")
struct TipModelTests {
    private func give(_ answer: Result<TipResult, FakeTips.Trouble>) async throws -> TipModel {
        let model = TipModel(FakeTips(answer))
        #expect(model.tips == nil && !model.hasGiven)
        await model.load()
        let tip = try #require(model.tips?.first)
        #expect(tip.price == "$9.99")
        await model.give(tip)
        #expect(!model.isWorking)
        return model
    }

    @Test("a gift is thanked for, and the next start knows it")
    func given() async throws {
        let model = try await give(.success(.given))
        #expect(model.hasGiven && model.notice == nil)
    }

    @Test("whoever thinks better of it hears nothing")
    func cancelled() async throws {
        let model = try await give(.success(.cancelled))
        #expect(!model.hasGiven && model.notice == nil)
    }

    @Test("waiting and trouble are told, and are no gift")
    func others() async throws {
        let waiting = try await give(.success(.waiting)), trouble = try await give(.failure(.init()))
        #expect(!waiting.hasGiven && waiting.notice == "Your tip waits until it is approved.")
        #expect(!trouble.hasGiven && trouble.notice == "That did not work. Please try again later.")
    }

    @Test("without a store there is an empty list")
    func none() async {
        let model = TipModel(NoTips())
        await model.load()
        #expect(model.tips == [])
    }
}
