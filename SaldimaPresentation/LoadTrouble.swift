// SPDX-License-Identifier: AGPL-3.0-only
import SaldimaClient
import SaldimaCore

/// Why a screen could not get what it wanted, in terms a person can act on.
public enum LoadTrouble: Error, Equatable, Sendable {
    case offline
    case serverBusy
    /// The server's own sentence.
    case refused(String)
    case unexpected

    /// Before "from yesterday", over numbers that may be old.
    var short: String {
        switch self {
        case .offline: say("Offline.")
        case .serverBusy: say("Saldima is not answering.")
        default: say("Could not update.")
        }
    }

    /// Nil when it is not trouble to show here: the person gave up, or the
    /// sign-in is over, which changes the whole app.
    init?(_ error: any Error) {
        switch error {
        case is CancellationError: return nil
        case ClientError.unreachable: self = .offline
        case ClientError.unavailable: self = .serverBusy
        case let failure as ToolFailure:
            self = .refused(failure.message)
        default: self = .unexpected
        }
    }
}
