// SPDX-License-Identifier: AGPL-3.0-only
import Charts
import SwiftUI

import SaldimaClient
import SaldimaCore
import SaldimaPresentation

/// The picture of a report. Its numbers stand below it in words.
struct ReportChart: View {
    let picture: ReportModel.Picture
    let title: String
    @Environment(\.dynamicTypeSize) private var size
    @Environment(\.accessibilityDifferentiateWithoutColor) private var needsShapes

    private struct Mark: Identifiable {
        let id: Int
        let series: String
        let point: String
        let value: Double
    }

    private var marks: [Mark] {
        picture.series.flatMap { series in
            series.values.enumerated().map { index, value in
                Mark(id: series.id * 100_000 + index, series: series.name, point: String(picture.places?[index] ?? index), value: value)
            }
        }
    }

    /// Not more than there is room for. The chart asks for all of them, so the others stay empty.
    private var marked: [String] {
        // Large letters only have room at both ends.
        if size.isAccessibilitySize { return Array(Set([0, max(0, picture.labels.count - 1)])).sorted().map(String.init) }
        let most = 4, step = max(1, Int((Double(picture.labels.count) / Double(most)).rounded(.up)))
        return stride(from: 0, to: picture.labels.count, by: step).map(String.init)
    }

    var body: some View {
        Group {
            if picture.kind == .ring { ring } else { plot }
        }
        .chartForegroundStyleScale(domain: picture.series.map(\.name), range: picture.series.map(colour))
        .chartLegend(position: .bottom, alignment: .leading, spacing: Spacing.s)
        // Larger ones than this leave nothing of the picture. The numbers below it are as large as they should be.
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        .frame(height: size.isAccessibilitySize ? 340 : 260)
        .padding(.vertical, Spacing.s)
        // One thing to find, which VoiceOver can describe and play, and not a hundred thin ones.
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityAddTraits(.isImage)
        .accessibilityChartDescriptor(SpokenChart(picture: picture, title: title))
    }

    private var ring: some View {
        Chart(marks) { mark in
            SectorMark(angle: .value(mark.series, mark.value), innerRadius: .ratio(0.6), angularInset: 1)
                .foregroundStyle(by: .value(say("Name"), mark.series))
        }
    }

    private var plot: some View {
        Chart(marks) { mark in
            switch picture.kind {
            case .line:
                LineMark(x: .value(say("Day"), mark.point), y: .value(say("Amount"), mark.value)).foregroundStyle(by: .value(say("Name"), mark.series))
                if needsShapes {
                    // A shape for each line, for whoever cannot go by the colours.
                    PointMark(x: .value(say("Day"), mark.point), y: .value(say("Amount"), mark.value)).foregroundStyle(by: .value(say("Name"), mark.series))
                        .symbol(by: .value(say("Name"), mark.series)).symbolSize(50)
                } else {
                    PointMark(x: .value(say("Day"), mark.point), y: .value(say("Amount"), mark.value)).foregroundStyle(by: .value(say("Name"), mark.series)).symbolSize(16)
                }
            case .bars:
                BarMark(x: .value(say("Day"), mark.point), y: .value(say("Amount"), mark.value)).foregroundStyle(by: .value(say("Name"), mark.series))
                    .position(by: .value(say("Name"), mark.series))
            case .stackedBars, .ring:
                BarMark(x: .value(say("Day"), mark.point), y: .value(say("Amount"), mark.value)).foregroundStyle(by: .value(say("Name"), mark.series))
            }
        }
        .chartXScale(domain: picture.labels.indices.map(String.init))
        .chartXAxis {
            AxisMarks(values: marked) { value in
                if let point = value.as(String.self), marked.contains(point), let index = Int(point) {
                    AxisTick()
                    // As wide as it is, and not as its bar.
                    // The first one starts at its point, or a long one would be cut off.
                    AxisValueLabel(collisionResolution: .disabled) {
                        if index == 0, picture.labels.count > 12 || size.isAccessibilitySize && marked.count > 1 {
                            Text(picture.labels[index]).fixedSize().frame(width: 1, alignment: .leading)
                        } else if size.isAccessibilitySize, marked.count > 1 {
                            Text(picture.labels[index]).fixedSize().frame(width: 1, alignment: .trailing)
                        } else {
                            Text(picture.labels[index]).fixedSize()
                        }
                    }
                }
            }
        }
        .chartYAxis {
            AxisMarks { value in
                AxisGridLine()
                AxisValueLabel {
                    if let number = value.as(Double.self) {
                        if picture.isShare { Text(number, format: .percent.precision(.fractionLength(0))) } else { Text(number, format: .number.notation(.compactName)) }
                    }
                }
            }
        }
    }

    private func colour(_ series: ReportModel.Picture.Series) -> Color {
        switch series.colour {
        case .one(let index): ChartPalette.categorical[index % ChartPalette.categorical.count]
        case .rest: ChartPalette.other
        case .good: ChartPalette.income
        case .bad: ChartPalette.expense
        }
    }
}

/// The same picture for someone who hears it.
private struct SpokenChart: AXChartDescriptorRepresentable {
    let picture: ReportModel.Picture
    let title: String

    func makeChartDescriptor() -> AXChartDescriptor {
        let isShare = picture.isShare, isRing = picture.kind == .ring
        var points: [String] = []
        for name in isRing ? picture.series.map(\.name) : picture.labels where !points.contains(name) { points.append(name) }
        let values = picture.series.flatMap(\.values), low = min(0, values.min() ?? 0), high = max(values.max() ?? 0, low + 1)
        let series = isRing
            ? [AXDataSeriesDescriptor(name: title, isContinuous: false, dataPoints: picture.series.map { AXDataPoint(x: $0.name, y: $0.values.first ?? 0) })]
            : picture.series.map { one in
                AXDataSeriesDescriptor(name: one.name, isContinuous: picture.kind == .line, dataPoints: one.values.enumerated().map { index, value in
                    let place = picture.places?[index] ?? index
                    return AXDataPoint(x: picture.labels.indices.contains(place) ? picture.labels[place] : "", y: value)
                })
            }
        return AXChartDescriptor(
            title: title, summary: nil,
            xAxis: AXCategoricalDataAxisDescriptor(title: isRing ? say("Name") : say("Day"), categoryOrder: points),
            yAxis: AXNumericDataAxisDescriptor(title: say("Amount"), range: low...high, gridlinePositions: []) { value in
                isShare ? value.formatted(.percent.precision(.fractionLength(0))) : value.formatted(.number.precision(.fractionLength(0...2)))
            },
            additionalAxes: [], series: series)
    }
}

/// What can be chosen for a chart.
struct ChartOptionsForm: View {
    @Bindable var model: ReportModel
    let accounts: [Overview.Account]

    private var isOverTime: Bool { model.chartView == .overTime }

    var body: some View {
        if model.isOfAccounts {
            Section {
                Picker("Show", selection: $model.chart.view) {
                    Text("How it changed").tag(ChartChoices.View.overTime)
                    Text("How it is divided").tag(ChartChoices.View.divided)
                    if model.isFlow { Text("Days of the week").tag(ChartChoices.View.weekdays) }
                }
            }
        }
        if isOverTime, model.report != .priceChart {
            Section {
                Picker("Drawn as", selection: $model.chart.look) {
                    Text("Bars").tag(ChartChoices.Look.bars)
                    Text("Line").tag(ChartChoices.Look.line)
                }
                Picker("A point for each", selection: $model.chart.step) { steps }
                if model.hasNet {
                    Toggle(both, isOn: $model.chart.hasBoth)
                    Toggle(net, isOn: $model.chart.hasNet)
                } else if model.isOfAccounts {
                    if model.chart.look == .bars { Toggle("Accounts on top of each other", isOn: $model.chart.isStacked) }
                    Toggle("Percent of the whole", isOn: $model.chart.hasShares)
                }
            }
        }
        if model.isOfAccounts || model.hasNet || model.report == .averageBalance || model.report == .cashFlowChart || model.report == .balanceForecast {
            Section {
                NavigationLink {
                    ReportAccountsView(accounts: accounts, chosen: $model.chart.accounts)
                } label: {
                    LabeledContent("Accounts", value: model.chart.accounts.map { "\($0.count)" } ?? say("Usual", about: "accounts of a report"))
                }
                if model.chart.accounts != nil, model.report == .averageBalance || model.chartView == .weekdays { Toggle("And the accounts in them", isOn: $model.chart.includesChildren) }
                if model.report == .averageBalance {
                    Toggle("Leave out what stays between them", isOn: $model.chart.leavesOutInner)
                }
            }
        }
        if model.report == .securities {
            Section {
                NavigationLink {
                    ReportAccountsView(accounts: accounts, chosen: $model.chart.accounts)
                } label: {
                    LabeledContent("Accounts", value: model.chart.accounts.map { "\($0.count)" } ?? say("Usual", about: "accounts of a report"))
                }
                Picker("At most", selection: Binding(get: { model.chart.maximum ?? 7 }, set: { model.chart.maximum = $0 })) {
                    ForEach(2..<25) { Text($0, format: .number).tag($0) }
                }
                Picker("In order of", selection: $model.chart.order) {
                    Text(ReportModel.name(of: ChartChoices.Order.amount)).tag(ChartChoices.Order.amount)
                    Text("Symbol").tag(ChartChoices.Order.code)
                    Text(ReportModel.name(of: ChartChoices.Order.name)).tag(ChartChoices.Order.name)
                }
                Toggle("Full names", isOn: $model.chart.hasLongNames)
            }
        }
        if model.report == .priceChart {
            Section {
                Picker("Prices", selection: $model.chart.quotes) {
                    ForEach(ChartChoices.Quotes.allCases) { Text(ReportModel.name(of: $0)).tag($0) }
                }
                Picker("Priced in", selection: $model.priceCurrency) {
                    ForEach(model.units.filter(\.isCurrency)) { Text(model.name(of: $0)).tag(UnitCard?.some($0)) }
                }
                Toggle("The other way round", isOn: $model.chart.isTurned)
            } footer: {
                Text("What was paid is only known of shares. For currencies, take the prices in the book.")
            }
        }
        if model.report == .balanceForecast {
            Section {
                Toggle("The least it will be from then on", isOn: $model.chart.hasLowest)
                AmountField(title: say("Reserve"), currency: model.chartCurrency, amount: $model.chart.reserve)
                AmountField(title: say("Goal"), currency: model.chartCurrency, amount: $model.chart.goal)
            } footer: {
                Text("What should always be left, and what you are saving for on top of it. Each is drawn as a line.")
            }
        }
        if model.isOfAccounts, model.chartView != .weekdays {
            Section {
                Picker("Levels", selection: $model.chart.levels) {
                    Text("All").tag(Int?.none)
                    ForEach(1..<7) { Text($0, format: .number).tag(Int?.some($0)) }
                }
                Picker("Accounts at most", selection: Binding(get: { model.chart.maximum ?? (isOverTime ? 8 : 7) }, set: { model.chart.maximum = $0 })) {
                    ForEach(2..<25) { Text($0, format: .number).tag($0) }
                }
                Picker("In order of", selection: $model.chart.order) {
                    ForEach(ChartChoices.Order.allCases) { Text(ReportModel.name(of: $0)).tag($0) }
                }
                Toggle("Names with all they are in", isOn: $model.chart.hasLongNames)
                if model.isFlow {
                    Picker("Average for each", selection: $model.chart.average) {
                        Text("None").tag(ChartChoices.Step?.none)
                        ForEach(ChartChoices.Step.allCases.filter { [.day, .week, .month, .year].contains($0) }) { Text(ReportModel.name(of: $0)).tag(ChartChoices.Step?.some($0)) }
                    }
                }
            }
        }
    }

    private var both: String {
        switch model.report {
        case .netWorth: say("Assets and liabilities")
        case .cashFlowChart: say("Money in and out")
        default: say("Income and expenses")
        }
    }

    private var net: String {
        switch model.report {
        case .netWorth: say("Net worth")
        case .cashFlowChart: say("Difference")
        default: say("Net profit")
        }
    }

    private var steps: some View { ForEach(ChartChoices.Step.allCases) { Text(ReportModel.name(of: $0)).tag($0) } }
}

/// An amount that need not be there.
private struct AmountField: View {
    let title: String
    let currency: String
    @Binding var amount: Amount?
    @State private var text = ""

    var body: some View {
        LabeledContent(title) {
            TextField(say("None"), text: $text)
                .keyboardType(.decimalPad)
                .multilineTextAlignment(.trailing)
        }
        .onAppear { text = amount.map { AmountText.typed($0.rawValue) } ?? "" }
        .onChange(of: text) { amount = AmountText.read(text, in: currency) }
        // Taken back with all the others.
        .onChange(of: amount) { if amount == nil, AmountText.read(text, in: currency) != nil { text = "" } }
    }
}
