// SPDX-License-Identifier: AGPL-3.0-only
import SaldimaBook
import SaldimaClient
import SaldimaCore

/// The reports about customers, vendors, employees and jobs.
extension LocalBook {
    func party(_ call: RunParty) async throws -> RunParty.Reply {
        let store = try opened().store
        let report = try await store.partyReport(
            on: call.party, isJob: call.isJob, from: call.from.rawValue, to: call.to.rawValue, isAgedByPosting: call.isAgedByPosting)
        return .init(
            currency: try await store.currency(ofParty: call.party), before: try Self.cents(report.before),
            lines: try report.lines.map { line in
                guard let day = Day(line.day) else { throw ClientError.badReply }
                let kind: RunParty.Line.Kind = switch line.kind {
                case .document: .document
                case .creditNote: .creditNote
                case .payment: .payment
                }
                return .init(
                    kind: kind, day: day, due: line.due.flatMap(Day.init), number: line.number, text: line.text, net: try line.net.map(Self.cents),
                    tax: try line.tax.map(Self.cents), amount: try Self.cents(line.amount), balance: try Self.cents(line.balance), paid: line.paid,
                    paidAmounts: try line.parts.map { try Self.cents($0.amount) }, isSettled: line.isSettled)
            },
            net: try Self.cents(report.net), tax: try Self.cents(report.tax), raised: try Self.cents(report.raised), lowered: try Self.cents(report.lowered),
            balance: try Self.cents(report.balance), ages: try ([report.ages.ahead, report.ages.notDue] + report.ages.late).map(Self.cents))
    }

    func aging(_ call: RunAging) async throws -> RunAging.Reply {
        let store = try opened().store, choices = call.choices, own = try await currency(of: store)
        let found = try await store.aging(
            ofReceivables: call.isReceivable, on: call.day.rawValue, isAgedByPosting: choices.isAgedByPosting, order: AgingOrder(rawValue: choices.order.rawValue) ?? .name,
            isDescending: choices.isDescending, showsSettled: choices.showsSettled)
        let rows = found.filter { choices.showsInactive || $0.partner.fields.isActive }
        func amounts(_ row: AgingRow) -> [Money] { [row.ages.ahead, row.ages.notDue] + row.ages.late + [row.total] }
        let codes = Set(rows.map(\.partner.currency)).sorted { ($0 == own ? "" : $0) < ($1 == own ? "" : $1) }
        return .init(groups: try codes.map { code in
            let these = rows.filter { $0.partner.currency == code }
            let total = try these.reduce([Money](repeating: .zero, count: 7)) { sum, row in try zip(sum, amounts(row)).map { try Money.add($0, $1) } }
            return .init(
                currency: code,
                rows: try these.map { row in
                    let fields = row.partner.fields
                    return .init(
                        partner: row.partner.id, name: fields.name, address: ([fields.contact] + fields.address + [fields.phone, fields.email]).filter { !$0.isEmpty },
                        amounts: try amounts(row).map(Self.cents))
                },
                total: try total.map(Self.cents))
        }, leftOut: found.filter { row in !choices.showsInactive && !row.partner.fields.isActive && amounts(row).contains { $0.num != 0 } }.count)
    }

    func customers(_ call: RunCustomers) async throws -> RunCustomers.Reply {
        let store = try opened().store, choices = call.choices
        let book = try await store.reportBook()
        let summary = try await store.customerSummary(
            from: call.from.rawValue, to: call.to.rawValue, incomes: choices.incomes, costs: choices.expenses, showsInactive: choices.showsInactive, showsUnused: choices.showsUnused)
        func row(_ row: CustomerSummary.Row) throws -> RunCustomers.Row {
            .init(customer: row.customer, name: row.name, sales: try Self.cents(row.sales), costs: try Self.cents(row.costs), profit: try Self.cents(row.profit), markup: row.markup)
        }
        func precedes(_ one: CustomerSummary.Row, _ other: CustomerSummary.Row) -> Bool {
            // What has no customer comes last among the names.
            if choices.order == .name, (one.customer == nil) != (other.customer == nil) { return other.customer == nil }
            func compare(_ one: Money, _ other: Money) -> Bool? {
                guard let gap = try? Money.subtract(one, other), gap.num != 0 else { return nil }
                return (gap.num < 0) != choices.isDescending
            }
            let result: Bool? = switch choices.order {
            case .name: nil
            case .profit: compare(one.profit, other.profit)
            case .sales: compare(one.sales, other.sales)
            case .costs: compare(one.costs, other.costs)
            case .markup: (one.markup ?? 0) == (other.markup ?? 0) ? nil : ((one.markup ?? 0) < (other.markup ?? 0)) != choices.isDescending
            }
            if let result { return result }
            let names = one.name.localizedCompare(other.name)
            return names == (choices.order == .name && choices.isDescending ? .orderedDescending : .orderedAscending)
        }
        return .init(
            currency: try await currency(of: store), rows: try summary.rows.sorted(by: precedes).map(row), total: try row(summary.total),
            complete: try !book.lacksPrices(on: call.to.rawValue, .nearest))
    }
}
