// SPDX-License-Identifier: AGPL-3.0-only
import SwiftUI

import SaldimaPresentation

/// The tabs of an open book.
struct HomeView: View {
    enum Place: Hashable {
        case accounts, review, receipts, more, find
    }

    let app: AppModel
    let session: Session
    @State private var place = Place.accounts

    var body: some View {
        TabView(selection: $place) {
            Tab("Accounts", systemImage: "building.columns", value: Place.accounts) {
                AccountsView(app: app, session: session) { place = .review }
            }
            Tab("Review", systemImage: "checkmark.circle", value: Place.review) {
                ReviewView(app: app, session: session)
            }
            .badge(session.review.pending + session.plans.waiting)
            Tab("Receipts", systemImage: "receipt", value: Place.receipts) {
                ReceiptsView(app: app, session: session)
            }
            Tab("More", systemImage: "square.grid.2x2", value: Place.more) {
                MoreView(app: app, session: session)
            }
            Tab("Find", systemImage: "magnifyingglass", value: Place.find, role: .search) {
                FindView(app: app, session: session)
            }
        }
        // Checking the bank can be started on any tab.
        .sheet(isPresented: Binding(get: { session.talk.question != nil && !session.talk.isInline }, set: { if !$0 { session.talk.giveUp() } })) {
            BankQuestionView(app: app, talk: session.talk)
        }
    }
}
