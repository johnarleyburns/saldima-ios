// SPDX-License-Identifier: AGPL-3.0-only
import SwiftUI

import SaldimaClient
import SaldimaCore
import SaldimaPresentation

/// How often an entry happens. A part of the form for one.
struct RepeatSections: View {
    @Bindable var model: RepeatModel
    /// The first day.
    let first: Day

    var body: some View {
        Section {
            Picker("Repeats", selection: Binding(get: { model.often }, set: { model.choose($0, from: first) })) {
                ForEach(RepeatModel.Often.allCases, id: \.self) { Text($0.title) }
            }
            if model.often != .once, model.often != .several { Stepper(model.everyText, value: $model.every, in: 1...999) }
            if model.often == .weekly { weekdays }
            if model.often == .monthly { monthly }
            if model.often == .yearly || model.often == .monthly && [.sameDay, .lastDay].contains(model.monthly(from: first)) {
                weekend(model.weekend) { model.weekend = $0 }
            }
        }
        if model.often == .several { rules }
        if model.often != .once { ending }
        Section {
            Toggle("Enter without asking", isOn: $model.entersItself)
            DisclosureGroup("Ahead of time") {
                Stepper(model.daysAhead == 0 ? say("Due on its day") : say("Due \(count: model.daysAhead) days before"), value: $model.daysAhead, in: 0...365)
                Stepper(model.remindDays == 0 ? say("No reminder") : say("Shown \(count: model.remindDays) days before that"), value: $model.remindDays, in: 0...365)
            }
            Toggle("Active", isOn: $model.isOn)
        } footer: {
            Text("Without asking, it is entered when you open the app on or after its day.")
        }
    }

    private func weekend(_ now: Plan.Rule.Weekend, _ choose: @escaping (Plan.Rule.Weekend) -> Void) -> some View {
        Picker("On a weekend", selection: Binding(get: { now }, set: choose)) {
            ForEach(Plan.Rule.Weekend.allCases, id: \.self) { Text(model.title($0)) }
        }
    }

    @ViewBuilder private var rules: some View {
        ForEach(Array(model.rules.enumerated()), id: \.offset) { place, rule in
            Section {
                DatePicker("From", selection: Binding(get: { model.date(of: rule) }, set: { model.change(place, start: $0) }), displayedComponents: .date)
                Picker("Repeats", selection: Binding(get: { rule.period }, set: { model.change(place, period: $0) })) {
                    ForEach(model.periods(of: rule), id: \.self) { Text(model.title($0, of: rule)) }
                }
                if rule.period != .once { Stepper(model.everyText(rule), value: Binding(get: { rule.every }, set: { model.change(place, every: $0) }), in: 1...999) }
                if model.takesWeekend(rule) { weekend(rule.weekend) { model.change(place, weekend: $0) } }
                if model.rules.count > 1 { Button("Delete", role: .destructive) { model.removeRule(at: place) } }
            }
        }
        Section { Button("Add") { model.addRule(from: first) } }
    }

    private var weekdays: some View {
        ForEach(model.weekdays, id: \.index) { day in
            Button { model.turn(weekday: day.index, from: first) } label: {
                HStack {
                    Text(day.name).foregroundStyle(Color.primary)
                    Spacer()
                    if model.isOn(weekday: day.index, from: first) { Image(systemName: "checkmark").accessibilityHidden(true) }
                }
            }
            .accessibilityAddTraits(model.isOn(weekday: day.index, from: first) ? .isSelected : [])
        }
    }

    @ViewBuilder private var monthly: some View {
        Picker("Each time on", selection: Binding(get: { model.monthly(from: first) }, set: { model.choose($0) })) {
            ForEach(model.monthlyChoices(from: first), id: \.self) { Text(model.title($0, from: first)) }
        }
        if model.canHaveSecond(from: first) {
            Picker("And on", selection: $model.second) {
                ForEach([nil] + (1...31).map { $0 } + [0] as [Int?], id: \.self) { Text(model.secondTitle($0)) }
            }
        }
    }

    private var ending: some View {
        Section {
            Picker("Ends", selection: $model.ending) {
                ForEach(RepeatModel.Ending.allCases, id: \.self) { Text($0.title) }
            }
            switch model.ending {
            case .never: EmptyView()
            case .onDay:
                DatePicker("Last day", selection: Binding(get: { model.lastDate(from: first) }, set: { model.setLast($0) }), displayedComponents: .date)
            case .afterTimes:
                Stepper(say("\(count: model.times) more times"), value: $model.times, in: 1...9999)
            }
        }
    }
}
