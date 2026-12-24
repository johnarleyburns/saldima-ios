// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Observation

import SaldimaClient
import SaldimaCore

/// Asks the banks for anything new. It records nothing: that is what Review is for.
@MainActor
@Observable
public final class BankModel {
    public private(set) var isRefreshing = false
    /// What the last refresh found, one line for each thing worth saying.
    public private(set) var outcome: [String] = []
    public private(set) var hasFailures = false
    /// The linked accounts. Nil until they are known.
    public private(set) var links: [LinkedBank]?
    public private(set) var linksTrouble: LoadTrouble?
    public private(set) var removeProblem: String?

    public struct LinkedBank: Equatable, Identifiable, Sendable {
        public let id: Guid
        public let account: String
        /// "My Bank Checking · Checked today, 2:05 PM"
        public let detail: String
        /// Bank transactions that nobody has reviewed. They go when the link does.
        public let waiting: Int
    }

    private let clock: any Clock
    private let when: WhenText
    private let tools: any ToolCaller
    private let overview: OverviewModel
    private let review: ReviewModel
    private let onSignedOut: @MainActor () -> Void

    public init(
        tools: any ToolCaller, overview: OverviewModel, review: ReviewModel, clock: any Clock,
        when: WhenText = WhenText(),
        onSignedOut: @escaping @MainActor () -> Void
    ) {
        self.tools = tools
        self.overview = overview
        self.review = review
        self.clock = clock
        self.when = when
        self.onSignedOut = onSignedOut
    }

    /// Banks can be slow, so asking again while it runs does nothing.
    public func refresh() async {
        guard !isRefreshing else { return }
        isRefreshing = true
        outcome = []
        hasFailures = false
        let book = overview.overview?.book.id
        defer { isRefreshing = false }
        do {
            let reply = try await tools.call(SyncBankLinks())
            let failed = reply.results.filter { $0.status == .failed }
            let names = failed.isEmpty ? [:] : await accountNames()
            guard book == overview.overview?.book.id else { return }
            hasFailures = !failed.isEmpty
            outcome = Self.words(for: reply, names)
        } catch ClientError.signedOut {
            return onSignedOut()
        } catch {
            guard book == overview.overview?.book.id, let trouble = LoadTrouble(error) else { return }
            hasFailures = true
            outcome = [Self.explanation(of: trouble)]
            return
        }
        await review.load()
        await overview.refreshAfterChange()
    }

    public func loadLinks() async {
        let book = overview.overview?.book.id
        do {
            let found = try await tools.call(ListBankLinks()).links
            guard book == overview.overview?.book.id else { return }
            linksTrouble = nil
            links = found.map { link in
                let checked = link.lastSyncedAt.map { "Checked \(when.moment($0.date, now: clock.now()))" }
                return LinkedBank(
                    id: link.id, account: link.accountName,
                    detail: "\(link.bankAccountName) \u{B7} \(checked ?? "Never checked")",
                    waiting: link.pending)
            }
        } catch ClientError.signedOut {
            onSignedOut()
        } catch {
            if let trouble = LoadTrouble(error) { linksTrouble = trouble }
        }
    }

    public func connecting() -> ConnectBankModel {
        ConnectBankModel(
            tools: tools,
            onLinked: { [weak self] in
                guard let self else { return }
                await self.overview.refreshAfterChange()
                await self.loadLinks()
                await self.refresh()
            },
            onSignedOut: onSignedOut)
    }

    /// Stops asking one bank. What was recorded stays in the book.
    public func remove(_ id: Guid) async {
        removeProblem = nil
        do {
            _ = try await tools.call(DeleteBankLink(linkId: id))
        } catch ClientError.signedOut {
            return onSignedOut()
        } catch let failure as ToolFailure where failure.code == .notFound {
            // It is gone already, which is what was wanted.
        } catch {
            removeProblem = switch LoadTrouble(error) {
            case .offline: "No connection. Try again when you are online."
            case .refused(let message): message
            default: "The bank was not removed. Please try again."
            }
            return
        }
        links?.removeAll { $0.id == id }
        await review.load()
        await overview.refreshAfterChange()
    }

    private func accountNames() async -> [Guid: String] {
        let links = (try? await tools.call(ListBankLinks()))?.links ?? []
        return Dictionary(links.map { ($0.id, $0.accountName) }, uniquingKeysWith: { first, _ in first })
    }

    private static func words(for reply: SyncBankLinks.Reply, _ names: [Guid: String]) -> [String] {
        let new = reply.results.reduce(0) { $0 + $1.new }
        let failed = reply.results.filter { $0.status == .failed }
        var lines: [String] = []
        if new > 0 {
            lines.append(new == 1 ? "1 new transaction" : "\(new) new transactions")
        } else if reply.results.contains(where: { $0.status == .synced }) {
            lines.append("Nothing new")
        } else if reply.results.contains(where: { $0.status == .skippedRecent }) {
            lines.append("Checked less than 15 minutes ago")
        }
        lines += failed.map { result in
            "\(names[result.linkId] ?? "A bank account"): \(result.message ?? "The bank did not answer.")"
        }
        return lines
    }

    private static func explanation(of trouble: LoadTrouble) -> String {
        switch trouble {
        case .offline: "No connection. Try again when you are online."
        case .refused(let message): message
        case .serverBusy: "Saldima is not answering. Try again in a minute."
        default: "The bank could not be checked. Please try again."
        }
    }
}
