// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Observation

import SaldimaClient
import SaldimaCore

/// What a bank wants from the person before it goes on.
public enum BankQuestion: Equatable, Sendable {
    case pin
    /// A code that the bank sent, or that a device made out of the picture.
    case tan(text: String, picture: Data?)
    /// It is confirmed in the bank's own app. Nothing to answer here.
    case app(text: String)
    case method([String])
    case device([String])
    /// The name of the payee is not the one of the account, or nobody could tell. Any answer is yes.
    case payee(String, PayeeCheck)
}

/// Puts a bank's questions to the person. Every answer can also be that they do not want to.
public protocol BankAsker: Sendable {
    /// For a list, the answer is the place in it. Throws `CancellationError` when the person gives up.
    func ask(_ question: BankQuestion, of bank: String) async throws -> String
    /// Shows that the bank's app is waited for, until `stopWaiting`.
    func startWaiting(_ text: String, for bank: String) async
    /// Throws `CancellationError` when the person gave up in the meantime.
    func checkWaiting() async throws
    func stopWaiting() async
}

/// One question at a time, on whatever screen is in front.
@MainActor
@Observable
public final class BankTalkModel: BankAsker {
    public private(set) var question: BankQuestion?
    public private(set) var bank = ""
    /// A screen shows the questions itself, so nothing has to come up over it.
    public var isInline = false
    @ObservationIgnored private var answer: CheckedContinuation<String, any Error>?
    @ObservationIgnored private var hasGivenUp = false

    public init() {}

    public func ask(_ question: BankQuestion, of bank: String) async throws -> String {
        giveUp()
        (self.question, self.bank) = (question, bank)
        defer { self.question = nil }
        return try await withCheckedThrowingContinuation { answer = $0 }
    }

    public func reply(_ text: String) {
        answer?.resume(returning: text)
        answer = nil
    }

    /// Also when the book is locked: nobody is there to answer any more.
    public func giveUp() {
        hasGivenUp = true
        if case .app = question { question = nil }
        answer?.resume(throwing: CancellationError())
        answer = nil
    }

    public func startWaiting(_ text: String, for bank: String) { (question, self.bank, hasGivenUp) = (.app(text: text), bank, false) }

    public func checkWaiting() throws { if hasGivenUp { throw CancellationError() } }

    public func stopWaiting() { if case .app = question { question = nil } }
}
