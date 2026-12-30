// SPDX-License-Identifier: AGPL-3.0-only
import Testing

@testable import SaldimaBook

@Suite("Finding what makes up a balance")
struct AutoClearTests {
    @Test("the only combination is found")
    func only() {
        #expect(AutoClear.find([100, 250, -75, 1300], sum: 1225) == .only([2, 3]))
        #expect(AutoClear.find([100, 250], sum: 350) == .only([0, 1]))
        #expect(AutoClear.find([], sum: 0) == .only([]))
        #expect(AutoClear.find([5], sum: 0) == .only([]))
    }

    @Test("two ways are none, and what cannot be reached is not")
    func others() {
        #expect(AutoClear.find([100, 100], sum: 100) == .several)
        #expect(AutoClear.find([100, 200, 300], sum: 300) == .several)
        #expect(AutoClear.find([50, -50], sum: 0) == .several)
        #expect(AutoClear.find([100, 250], sum: 99) == .none)
        #expect(AutoClear.find([], sum: 1) == .none)
        #expect(AutoClear.find((0..<40).map { Int64(1) << $0 }, sum: 77, limit: 1000) == .tooMany)
    }

    /// Against trying every combination one by one.
    @Test("it agrees with trying them all")
    func all() {
        var seed: UInt64 = 7
        func next(_ below: UInt64) -> Int64 {
            seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Int64((seed >> 33) % below)
        }
        for _ in 0..<150 {
            let amounts = (0..<8).map { _ in next(40) - 15 }, wanted = next(60) - 20
            let fitting = (0..<256).map { bits in (0..<8).filter { bits >> $0 & 1 == 1 } }.filter { places in places.reduce(0) { $0 + amounts[$1] } == wanted }
            let expected: AutoClear.Answer = fitting.isEmpty ? .none : fitting.count > 1 ? .several : .only(fitting[0])
            #expect(AutoClear.find(amounts, sum: wanted) == expected, "\(amounts) \(wanted)")
        }
    }
}
