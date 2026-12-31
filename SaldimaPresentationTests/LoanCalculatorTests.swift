// SPDX-License-Identifier: AGPL-3.0-only
import Testing

@testable import SaldimaPresentation

/// GnuCash 5.16's loan calculator gave these answers.
@Suite("Loan calculator")
struct LoanCalculatorTests {
    typealias Field = LoanCalculator.Field

    private func loan(_ wanted: Field, _ given: [Field: String], compounding: Int? = 12, atStart: Bool = false) -> LoanCalculator {
        var loan = LoanCalculator(currency: "USD")
        (loan.wanted, loan.compounding, loan.isPaidAtStart) = (wanted, compounding, atStart)
        for (field, text) in given { loan[field] = text }
        return loan
    }

    @Test("each number follows from the others")
    func each() {
        let house: [Field: String] = [.times: "360", .rate: "6", .owed: "200000", .payment: "1199.10", .left: "0"]
        #expect(loan(.payment, house).answer == "$1,199.10")
        #expect(loan(.payment, house).paid == "$431,676.00")
        #expect(loan(.left, house).answer == "$1.06")
        #expect(loan(.times, house).answer == "360")
        #expect(loan(.rate, house).answer?.hasPrefix("5.99999") == true)
        #expect(loan(.owed, house).answer == "$199,999.82")
        let car: [Field: String] = [.times: "60", .rate: "9", .owed: "20,000", .payment: "350", .left: "5000"]
        #expect(loan(.payment, car).answer == "$348.88")
        #expect(loan(.left, car).answer == "$4,915.17")
        #expect(loan(.times, car).answer == "60")
    }

    @Test("paid at the start, and with interest added at other times")
    func options() {
        let car: [Field: String] = [.times: "60", .rate: "9", .owed: "20000", .payment: "350", .left: "5000"]
        #expect(loan(.payment, car, atStart: true).answer == "$346.28")
        // GnuCash stops looking a little early and says 9.33564. It is 9.3356342.
        #expect(loan(.rate, car, atStart: true).answer == "9.33563")
        #expect(loan(.payment, [.times: "360", .rate: "6", .owed: "200000"], compounding: nil).answer == "$1,201.03")
        let home: [Field: String] = [.times: "300", .rate: "5", .owed: "200000", .left: "0"]
        #expect(loan(.payment, home, compounding: 2).answer == "$1,163.21")
        #expect(loan(.left, [.times: "100", .rate: "5", .owed: "200000", .payment: "1500"], compounding: 2).answer == "$116,636.60")
        let small: [Field: String] = [.times: "60", .owed: "20000", .payment: "400", .left: "0"]
        #expect(loan(.rate, small, compounding: 2).answer == "7.53575")
        #expect(loan(.rate, small, compounding: nil).answer == "7.39725")
    }

    @Test("without interest it is a division, and what cannot be is said")
    func edges() {
        #expect(loan(.payment, [.times: "10", .rate: "0", .owed: "1000"]).answer == "$100.00")
        #expect(loan(.times, [.rate: "0", .owed: "1000", .payment: "100"]).answer == "10")
        #expect(loan(.payment, [.times: "10", .rate: "x", .owed: "1000"]).answer == nil)
        #expect(!loan(.payment, [.times: "10", .owed: "1000"]).isImpossible)
        // The interest is more than what is paid.
        let never = loan(.times, [.rate: "12", .owed: "1000", .payment: "5"])
        #expect(never.answer == nil && never.isImpossible)
        #expect(loan(.rate, [.times: "10", .owed: "1000", .payment: "50"]).isImpossible)
        #expect(loan(.rate, [.times: "10", .owed: "1000", .payment: "100"]).answer == "0.00000")
    }
}
