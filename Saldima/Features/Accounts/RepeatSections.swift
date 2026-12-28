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
        if model.canChange {
            Section {
                Picker("Repeats", selection: $model.often) {
                    ForEach(RepeatModel.Often.allCases, id: \.self) { Text($0.title) }
                }
                if model.often != .once { Stepper(model.everyText, value: $model.every, in: 1...999) }
                if model.often == .weekly { weekdays }
                if model.often == .monthly { monthly }
                if model.often == .yearly || model.often == .monthly && [.sameDay, .lastDay].contains(model.monthly(from: first)) {
                    Picker("On a weekend", selection: $model.weekend) {
                        ForEach(Plan.Rule.Weekend.allCases, id: \.self) { Text(model.title($0)) }
                    }
                }
            }
        } else {
            Section {} footer: { Text("How often this one happens can only be changed in desktop GnuCash.") }
        }
        if model.often != .once || !model.canChange { ending }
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
