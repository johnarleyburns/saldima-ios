// SPDX-License-Identifier: AGPL-3.0-only
import SaldimaBook
import SaldimaClient
import SaldimaCore

/// The numbers of the charts.
extension LocalBook {
    func chart(_ call: RunChart) async throws -> RunChart.Reply {
        let store = try opened().store
        let book = try await store.reportBook(), currency = try await currency(of: store), all = try await Self.withPaths(store.accounts())
        let choices = call.choices, (from, to) = (call.from.rawValue, call.to.rawValue)
        let step = Self.step(choices.step)
        let part: ReportPart
        switch call.report {
        case .netWorth: return try reply(book.netWorth(from: from, to: to, step), [:], currency, book, to)
        case .incomeAndExpenses: return try reply(book.incomeAndExpenses(from: from, to: to, step), [:], currency, book, to)
        case .assetChart: part = .assets
        case .liabilityChart: part = .liabilities
        case .incomeChart: part = .income
        case .expenseChart: part = .expenses
        default: throw Self.invalid(say("This report is not a chart."))
        }
        let isFlow = part == .income || part == .expenses
        var options = ChartOptions()
        (options.levels, options.accounts, options.hasLongNames, options.step) = (choices.levels, choices.accounts, choices.hasLongNames, step)
        options.maximum = choices.maximum ?? (choices.isDivided ? 7 : 8)
        options.average = isFlow ? choices.average.map(Self.step) : nil
        options.order = switch choices.order {
        case .amount: .amount
        case .code: .code
        case .name: .name
        }
        let data = try choices.isDivided ? book.shares(part, from: isFlow ? from : nil, to: to, options) : book.overTime(part, from: from, to: to, options)
        // Two accounts with one name are told apart by what they are in.
        var uses: [String: Int] = [:]
        for line in data.series { if case .account(let id) = line.name, let one = all.first(where: { $0.account.guid == id }) { uses[one.account.name, default: 0] += 1 } }
        let names = Dictionary(uniqueKeysWithValues: all.map { ($0.account.guid, choices.hasLongNames || uses[$0.account.name, default: 0] > 1 ? $0.path : $0.account.name) })
        return try reply(data, names, currency, book, to)
    }

    private func reply(_ data: ChartData, _ names: [Guid: String], _ currency: String, _ book: ReportBook, _ to: String) throws -> RunChart.Reply {
        .init(
            currency: currency,
            points: try data.points.map { point in
                guard let to = Day(point.to) else { throw ClientError.badReply }
                return .init(from: point.from.flatMap(Day.init), to: to)
            },
            series: try data.series.map { line in
                let kind: RunChart.Series.Kind, name: String
                switch line.name {
                case .account(let id): (kind, name) = (.account(id), names[id] ?? "")
                case .part(let part): (kind, name) = (.part(Self.part(part)), "")
                case .other: (kind, name) = (.other, "")
                case .net: (kind, name) = (.net, "")
                }
                return .init(kind: kind, name: name, amounts: try line.amounts.map(Self.cents), shares: line.shares.map { Double($0.num) / Double($0.denom) })
            },
            totals: try data.totals.map(Self.cents), complete: !book.leavesSomeOut(until: to))
    }

    private static func step(_ step: ChartChoices.Step) -> ChartOptions.Step {
        switch step {
        case .day: .day
        case .week: .week
        case .twoWeeks: .twoWeeks
        case .month: .month
        case .quarter: .quarter
        case .halfYear: .halfYear
        case .year: .year
        }
    }
}
