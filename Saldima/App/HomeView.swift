// SPDX-License-Identifier: AGPL-3.0-only
import SwiftUI

import SaldimaPresentation

/// The tabs of an open book.
struct HomeView: View {
    enum Place: Hashable {
        case accounts, receipts
    }

    let app: AppModel
    let session: Session
    @State private var place = Place.accounts

    var body: some View {
        TabView(selection: $place) {
            Tab("Accounts", systemImage: "building.columns", value: Place.accounts) {
                AccountsView(app: app, session: session)
            }
            Tab("Receipts", systemImage: "receipt", value: Place.receipts) {
                ReceiptsView(app: app, session: session)
            }
        }
    }
}
