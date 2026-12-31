// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

// A loan has powers in it, which no fraction can say. What comes out is only shown, and rounded to the cent. The answers were
// compared with those of GnuCash 5.16.

/// Any four of the five numbers of a loan give the fifth.
public struct LoanMath: Equatable, Sendable {
    public var times: Double
    /// For a year, in percent.
    public var rate: Double
    public var owed: Double
    /// What is paid each time.
    public var payment: Double
    /// Still owed after the last time.
    public var left: Double
    public var paymentsAYear: Int
    /// How often in a year interest is added. Nil for all the time.
    public var compounding: Int?
    public var isPaidAtStart: Bool

    public init(times: Double = 0, rate: Double = 0, owed: Double = 0, payment: Double = 0, left: Double = 0, paymentsAYear: Int = 12, compounding: Int? = 12, isPaidAtStart: Bool = false) {
        (self.times, self.rate, self.owed, self.payment, self.left) = (times, rate, owed, payment, left)
        (self.paymentsAYear, self.compounding, self.isPaidAtStart) = (paymentsAYear, compounding, isPaidAtStart)
    }

    /// The interest from one payment to the next.
    private func each(_ rate: Double) -> Double {
        guard let compounding else { return exp(rate / 100 / Double(paymentsAYear)) - 1 }
        return pow(1 + rate / 100 / Double(compounding), Double(compounding) / Double(paymentsAYear)) - 1
    }

    /// What one would be worth in the end, and what one paid each time would be.
    private func growth(_ rate: Double) -> (whole: Double, paid: Double) {
        let part = each(rate), whole = pow(1 + part, times)
        return (whole, abs(part) < 1e-12 ? times : (whole - 1) / part * (isPaidAtStart ? 1 + part : 1))
    }

    private static func usable(_ value: Double) -> Double? { value.isFinite && abs(value) < 1e15 ? value : nil }

    public var solvedPayment: Double? {
        let growth = growth(rate)
        return Self.usable((owed * growth.whole - left) / growth.paid)
    }

    public var solvedLeft: Double? {
        let growth = growth(rate)
        return Self.usable(owed * growth.whole - payment * growth.paid)
    }

    public var solvedOwed: Double? {
        let growth = growth(rate)
        return Self.usable((left + payment * growth.paid) / growth.whole)
    }

    public var solvedTimes: Double? {
        let part = each(rate)
        guard abs(part) > 1e-12 else { return Self.usable((owed - left) / payment).flatMap { $0 > 0 ? $0 : nil } }
        // What is paid for ever at this rate is worth so much today.
        let ever = payment * (isPaidAtStart ? 1 + part : 1) / part, ratio = (left - ever) / (owed - ever)
        guard ratio > 0 else { return nil }
        return Self.usable(log(ratio) / log(1 + part)).flatMap { $0 > 0 ? $0 : nil }
    }

    /// Found by halving, between nothing and a thousand percent.
    public var solvedRate: Double? {
        guard times > 0 else { return nil }
        func rest(_ rate: Double) -> Double {
            let growth = growth(rate)
            // By what it has grown, so that it stays small.
            return owed - (payment * growth.paid + left) / growth.whole
        }
        var low = 0.0, high = 1000.0
        let atLow = rest(low), atHigh = rest(high)
        if abs(atLow) < 1e-9 { return 0 }
        guard atLow.isFinite, atHigh.isFinite, (atLow < 0) != (atHigh < 0) else { return nil }
        for _ in 0..<200 {
            let middle = (low + high) / 2
            if (rest(middle) < 0) == (atLow < 0) { low = middle } else { high = middle }
        }
        return (low + high) / 2
    }
}
