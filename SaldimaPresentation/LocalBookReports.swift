// SPDX-License-Identifier: AGPL-3.0-only
import SaldimaBook
import SaldimaClient
import SaldimaCore

/// The reports that GnuCash has too.
extension LocalBook {
    func report(_ call: RunReport) async throws -> RunReport.Reply {
        let store = try opened().store
        return .init(currency: try await currency(of: store), rows: [], complete: true)
    }
}
