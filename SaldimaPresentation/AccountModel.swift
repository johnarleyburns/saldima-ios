// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Observation

import SaldimaClient
import SaldimaCore

/// The account behind the books: how it is paid for, and taking a copy away.
@MainActor
@Observable
public final class AccountModel {
    public struct Payment: Equatable, Sendable {
        public let title: String
        /// "Renews Jan 22, 2027"
        public let detail: String?
    }

    /// Nil until it is known, and while the server does not tell.
    public private(set) var subscription: Subscription?
    public private(set) var isExporting = false
    public private(set) var exportProblem: String?

    private let tools: any ToolCaller
    private let when: WhenText
    private let onSignedOut: @MainActor () -> Void

    public init(tools: any ToolCaller, when: WhenText = WhenText(), onSignedOut: @escaping @MainActor () -> Void) {
        self.tools = tools
        self.when = when
        self.onSignedOut = onSignedOut
    }

    public func load() async {
        do {
            subscription = try await tools.call(GetSubscription())
        } catch ClientError.signedOut {
            onSignedOut()
        } catch {
            // Only a line in Settings. It is better missing than wrong.
        }
    }

    public var payment: Payment? {
        guard let subscription, subscription.status.isEmpty else { return nil }
        let title = switch subscription.source {
        case .apple: "Through Apple"
        case .stripe: "By card"
        case .ungated: "Included"
        case .none: "None"
        case .unknown: subscription.access ? "Active" : "None"
        }
        let detail = subscription.renewsAt.map { date in
            "\(subscription.willRenew == false ? "Ends" : "Renews") \(when.fullDay(when.dayOf(date.date)))"
        }
        return Payment(title: title, detail: detail)
    }

    /// Apple goes on billing after the account is gone. Only the person can stop that.
    public var isBilledByApple: Bool {
        subscription?.source == .apple && subscription?.access == true && subscription?.willRenew != false
    }

    /// A link that downloads the whole book, once, within five minutes.
    public func exportLink() async -> URL? {
        guard !isExporting else { return nil }
        isExporting = true
        exportProblem = nil
        defer { isExporting = false }
        do {
            let url = try await tools.call(CreateExportLink()).url
            // The link is the permission, so it goes nowhere else.
            guard url.scheme == "none", let host = url.host(),
                  host == "saldima.com" || host.hasSuffix(".saldima.com")
            else { throw ClientError.badReply }
            return url
        } catch ClientError.signedOut {
            onSignedOut()
        } catch {
            exportProblem = switch LoadTrouble(error) {
            case .offline: "No connection. Try again when you are online."
            case .refused(let message): message
            default: "Your book could not be downloaded. Please try again."
            }
        }
        return nil
    }
}
