// SPDX-License-Identifier: AGPL-3.0-only
import Testing

@testable import SaldimaPresentation

@Suite("Every payment of a loan")
struct LoanPlanTests {
    @Test("it ends at nothing, and interest and the rest are what is paid")
    func plan() throws {
        var loan = LoanModel(perYear: 12)
        #expect(loan.plan(currency: "USD").isEmpty)
        (loan.owed, loan.percent, loan.payments) = ("1200", "12", "12")
        let plan = loan.plan(currency: "USD")
        // 1% of 1,200 is 12, and the payment is 106.62.
        #expect(plan.count == 12 && plan[0].interest == "$12.00" && plan[0].back == "$94.62" && plan[0].left == "$1,105.38")
        #expect(plan.last?.left == "$0.00" && loan.payment(currency: "USD") == "$106.62")
    }
}
