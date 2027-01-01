// SPDX-License-Identifier: AGPL-3.0-only
import SaldimaCore

final class SchemeOption: SchemeThing {
    let section: String
    let title: String
    let key: String
    let explanation: String
    let kind: ReportChoice.Kind
    var usual: SchemeValue
    var value: SchemeValue
    /// What each key of a choice is.
    var keys: [String: SchemeValue] = [:]
    /// Its keys are currencies or shares.
    var isUnit = false

    init(_ section: String, _ title: String, _ key: String, _ explanation: String, _ kind: ReportChoice.Kind, _ value: SchemeValue) {
        (self.section, self.title, self.key, self.explanation, self.kind, usual, self.value) = (section, title, key, explanation, kind, value, value)
    }

    override var name: String { "Option \(section)/\(title)" }
}

final class SchemeOptionBase: SchemeThing {
    private(set) var options: [SchemeOption] = []
    override var name: String { "OptionDB" }

    func put(_ option: SchemeOption) {
        options.removeAll { $0.section == option.section && $0.title == option.title }
        options.append(option)
    }

    func find(_ section: String, _ title: String) -> SchemeOption? { options.first { $0.section == section && $0.title == title } }
    /// By page, and by key inside it.
    var sorted: [SchemeOption] { options.enumerated().sorted { ($0.element.section, $0.element.key, $0.offset) < ($1.element.section, $1.element.key, $1.offset) }.map(\.element) }
}

struct SchemeOptions {
    let desk: SchemeDesk
    let machine: SchemeMachine

    // MARK: Values

    /// What is put in when it fits. Nil when it does not.
    private func fitting(_ value: SchemeValue, _ option: SchemeOption) -> SchemeValue? {
        switch option.kind {
        case .flag: return .bool(value.isTrue)
        case .text, .color: if case .string = value { return value } else { return nil }
        case .number(let from, let to, _):
            guard let real = try? SchemeNumbers.real(value, ""), real >= from, real <= to else { return nil }
            return .real(real)
        case .one:
            guard option.isUnit else { return option.keys[Self.key(value)] }
            if case .string(let text) = value {
                return (desk.find("CURRENCY", text.text) ?? desk.book.securities.first { $0.ref.id == text.text }.map { desk.commodity($0.ref) }).map(SchemeValue.thing)
            }
            return SchemeLibrary.maybe(value, SchemeCommodity.self) == nil ? nil : value
        case .several:
            let list = value.array ?? [value], known = list.compactMap { option.keys[$0.displayed] }
            return known.count == list.count ? .list(known) : nil
        case .day:
            guard case .pair(let pair) = value, ["absolute", "relative"].contains(pair.car.displayed) else { return nil }
            return value
        case .account(let types): return SchemeLibrary.maybe(value, SchemeAccount.self).flatMap { types.isEmpty || types.contains($0.row.type) ? value : nil }
        case .accounts(let types):
            return value.array.map { list in .list(list.filter { one in SchemeLibrary.maybe(one, SchemeAccount.self).map { types.isEmpty || types.contains($0.row.type) } ?? false }) }
        case .size:
            var plain = value
            if case .pair(let pair) = value { plain = pair.cdr }
            guard let real = try? SchemeNumbers.real(plain, "") else { return nil }
            return .pair(SchemePair(.symbol(machine.symbols[real > 100 ? "pixels" : "percent"]), Int(exactly: real).map(SchemeValue.int) ?? .real(real)))
        case .hidden: return value
        }
    }

    /// For the person who chooses.
    func choice(_ option: SchemeOption) -> ReportChoice {
        ReportChoice(section: option.section, name: option.title, key: option.key, explanation: option.explanation, kind: option.kind, value: shown(option))
    }

    private func shown(_ option: SchemeOption) -> ReportChoice.Value {
        switch option.kind {
        case .flag: return .flag(option.value.isTrue)
        case .text, .color: return .text(option.value.displayed)
        case .number: return (try? SchemeNumbers.real(option.value, "")).map(ReportChoice.Value.number) ?? .none
        case .one: return .one(Self.key(option.value))
        case .several: return .several((option.value.array ?? []).map(\.displayed))
        case .day:
            guard case .pair(let pair) = option.value else { return .none }
            if pair.car.displayed == "relative" { return .day(pair.cdr.displayed) }
            guard case .int(let time) = pair.cdr else { return .none }
            return .day(SchemeDates.text(time, "%F", desk.locale))
        case .account: return .accounts(SchemeLibrary.maybe(option.value, SchemeAccount.self).map { [$0.row.guid] } ?? [])
        case .accounts: return .accounts((option.value.array ?? []).compactMap { SchemeLibrary.maybe($0, SchemeAccount.self)?.row.guid })
        case .size:
            guard case .pair(let pair) = option.value, let real = try? SchemeNumbers.real(pair.cdr, "") else { return .none }
            return .number(real)
        case .hidden: return .none
        }
    }

    func set(_ option: SchemeOption, to value: ReportChoice.Value) {
        let new: SchemeValue? = switch value {
        case .flag(let flag): .bool(flag)
        case .text(let text): .text(text)
        case .number(let number): .real(number)
        case .one(let key): option.isUnit ? unit(key) : option.keys[key]
        case .several(let keys): .list(keys.compactMap { option.keys[$0] })
        case .day(let day):
            if let time = SchemeDates.time(day) {
                .pair(SchemePair(.symbol(machine.symbols["absolute"]), .int(time)))
            } else {
                .pair(SchemePair(.symbol(machine.symbols["relative"]), .symbol(machine.symbols[day])))
            }
        case .accounts(let guids):
            if case .account = option.kind { guids.first.flatMap { desk.accounts[$0] }.map(SchemeValue.thing) } else { .list(guids.compactMap { desk.accounts[$0] }.map(SchemeValue.thing)) }
        case .none: nil
        }
        if let new, let fits = fitting(new, option) { option.value = fits }
    }

    /// What a value is called where it is kept.
    private static func key(_ value: SchemeValue) -> String {
        guard case .thing(let thing) = value else { return value.displayed }
        return switch thing {
        case let unit as SchemeCommodity: key(unit)
        case let invoice as SchemeInvoice: invoice.row.id.description
        case let owner as SchemeOwner: owner.guid
        case let budget as SchemeBudget: budget.row.guid.description
        case let table as SchemeTaxTable: table.row.guid.description
        default: value.displayed
        }
    }

    /// One of these things, or none.
    private func pick(_ things: [(thing: SchemeThing, title: String)]) -> (kind: ReportChoice.Kind, keys: [String: SchemeValue], value: SchemeValue?) {
        var keys: [String: SchemeValue] = ["()": .null]
        for one in things { keys[Self.key(.thing(one.thing))] = .thing(one.thing) }
        return (.one([.init(key: "()", title: say("None"))] + things.map { .init(key: Self.key(.thing($0.thing)), title: $0.title) }), keys, .null)
    }

    /// "CURRENCY::EUR"
    private static func key(_ unit: SchemeCommodity) -> String { unit.ref.space + "::" + unit.ref.id }

    private func unit(_ key: String) -> SchemeValue? {
        guard let middle = key.range(of: "::") else { return nil }
        return desk.find(String(key[..<middle.lowerBound]), String(key[middle.upperBound...])).map(SchemeValue.thing)
    }

    /// Those of the book.
    private func units(_ all: Bool) -> [ReportChoice.Named] {
        let used = Set(desk.book.accounts.map(\.commodity) + [desk.currency.ref] + (all ? desk.book.securities.map(\.ref) : [])).filter { all || $0.space == "CURRENCY" }
        return used.map(desk.commodity).sorted { ($0.isCurrency ? 0 : 1, $0.ref.id) < ($1.isCurrency ? 0 : 1, $1.ref.id) }.map { .init(key: Self.key($0), title: "\($0.fullName) (\($0.ref.id))") }
    }

    // MARK: Words

    func add() {
        let desk = desk
        func text(_ value: SchemeValue) -> String { if case .string(let text) = value { text.text } else { value.isTrue && value.array == nil ? value.displayed : "" } }
        /// (register base section name key explanation value more …)
        func kind(_ name: String, _ more: Int, _ make: @escaping (_ usual: SchemeValue, _ more: [SchemeValue]) throws -> (kind: ReportChoice.Kind, keys: [String: SchemeValue], value: SchemeValue?)) {
            machine.define(name, 5, 6 + more) { values, _ in
                let base = try SchemeLibrary.thing(values[0], SchemeOptionBase.self, name)
                let made = try make(values.count > 5 ? values[5] : .bool(false), Array(values.dropFirst(6)))
                let option = SchemeOption(text(values[1]), text(values[2]), text(values[3]), text(values[4]), made.kind, values.count > 5 ? values[5] : .bool(false))
                (option.keys, option.isUnit) = (made.keys, ["gnc-register-currency-option", "gnc-register-commodity-option"].contains(name))
                var fits = fitting(option.value, option)
                if let made = made.value, case .accounts(let types) = option.kind, !types.isEmpty, case .null? = fits { fits = made }
                option.value = fits ?? made.value ?? option.value
                option.usual = option.value
                base.put(option)
                return .unspecified
            }
        }
        func names(_ list: SchemeValue, _ name: String) throws -> (named: [ReportChoice.Named], keys: [String: SchemeValue]) {
            var named: [ReportChoice.Named] = [], keys: [String: SchemeValue] = [:]
            for one in try SchemeBuiltins.array(list, name) {
                guard case .vector(let vector) = one, vector.items.count > 1 else { throw SchemeError.wrongType(name, one) }
                named.append(.init(key: vector.items[0].displayed, title: vector.items[1].displayed))
                keys[vector.items[0].displayed] = vector.items[0]
            }
            return (named, keys)
        }
        func accountTypes(_ list: SchemeValue?) -> Set<String> {
            Set((list?.array ?? []).compactMap { if case .int(let place) = $0, SchemeDesk.types.indices.contains(place) { SchemeDesk.types[place] } else { nil } })
        }

        for name in ["gnc-register-simple-boolean-option", "gnc-register-complex-boolean-option"] { kind(name, 1) { _, _ in (.flag, [:], nil) } }
        for name in ["gnc-register-string-option", "gnc-register-font-option", "gnc-register-date-format-option", "gnc-register-counter-format-option"] {
            kind(name, 1) { _, _ in (.text(lines: false), [:], .text("")) }
        }
        kind("gnc-register-text-option", 0) { _, _ in (.text(lines: true), [:], .text("")) }
        kind("gnc-register-color-option", 0) { _, _ in (.color, [:], .text("000000")) }
        kind("gnc-register-number-range-option", 3) { _, more in
            let limits = try more.map { try SchemeNumbers.real($0, "gnc-register-number-range-option") }
            guard limits.count == 3 else { throw SchemeError(key: "wrong-number-of-args", message: "gnc-register-number-range-option") }
            return (.number(from: limits[0], to: limits[1], step: limits[2]), [:], .real(limits[0]))
        }
        kind("gnc-register-number-plot-size-option", 0) { _, _ in (.size, [:], nil) }
        for name in ["gnc-register-multichoice-option", "gnc-register-multichoice-callback-option"] {
            kind(name, 2) { _, more in
                let (named, keys) = try names(more.first ?? .null, name)
                return (.one(named), keys, named.first.flatMap { keys[$0.key] })
            }
        }
        kind("gnc-register-list-option", 1) { _, more in
            let (named, keys) = try names(more.first ?? .null, "gnc-register-list-option")
            return (.several(named), keys, .null)
        }
        for (name, usual) in [("gnc-register-start-date-option", "start-accounting-period"), ("gnc-register-end-date-option", "end-accounting-period")] {
            kind(name, 1) { _, _ in (.day(nil), [:], .pair(SchemePair(.symbol(machine.symbols["relative"]), .symbol(machine.symbols[usual])))) }
        }
        kind("gnc-register-date-option", 1) { _, _ in (.day(nil), [:], .pair(SchemePair(.symbol(machine.symbols["relative"]), .symbol(machine.symbols["today"])))) }
        // Its days come in the place of a value, and whether any other day may be chosen after them.
        kind("gnc-register-date-option-set", 1) { days, more in
            let days = days.array ?? [], any = more.first?.isTrue ?? false
            return (.day(any ? nil : days.map(\.displayed)), [:], days.last.map { .pair(SchemePair(.symbol(machine.symbols["relative"]), $0)) })
        }
        kind("gnc-register-currency-option", 0) { _, _ in (.one(units(false)), [:], .thing(desk.currency)) }
        kind("gnc-register-commodity-option", 0) { _, _ in (.one(units(true)), [:], .thing(desk.currency)) }
        kind("gnc-register-account-list-option", 0) { _, _ in (.accounts(types: []), [:], .null) }
        func first(_ types: Set<String>) -> SchemeAccount? { desk.root.descendants.first { types.isEmpty || types.contains($0.row.type) } }
        // Nothing chosen is the first that fits.
        kind("gnc-register-account-list-limited-option", 1) { _, more in
            let types = accountTypes(more.first)
            return (.accounts(types: types), [:], .list(first(types).map { [.thing($0)] } ?? []))
        }
        kind("gnc-register-account-sel-limited-option", 1) { _, more in
            let types = accountTypes(more.first)
            return (.account(types: types), [:], SchemeLibrary.maybe(first(types)))
        }
        kind("gnc-register-invoice-option", 0) { _, _ in pick(desk.trade.invoices.map { ($0, "\($0.row.number), \($0.owner.title)") }) }
        kind("gnc-register-owner-option", 1) { _, more in
            let wanted = more.first.flatMap { if case .int(let type) = $0 { type } else { nil } }
            return pick(desk.trade.owners.filter { wanted == nil || $0.type == wanted }.map { ($0, $0.title) })
        }
        kind("gnc-register-budget-option", 0) { _, _ in pick(desk.trade.budgets.map { ($0, $0.row.name) }) }
        kind("gnc-register-taxtable-option", 0) { _, _ in pick(desk.trade.tables.filter { !$0.row.invisible }.map { ($0, $0.row.name) }) }
        machine.define("gnc-register-internal-option", 4, 4) { values, _ in
            let option = SchemeOption(text(values[1]), text(values[2]), "", "", .hidden, values[3])
            (option.value, option.usual) = (values[3], values[3])
            try SchemeLibrary.thing(values[0], SchemeOptionBase.self, "gnc-register-internal-option").put(option)
            return .unspecified
        }
        for name in ["pixmap", "query", "report-placement", "counter", "invoice-print-report"] {
            kind("gnc-register-\(name)-option", 2) { _, _ in (.hidden, [:], nil) }
        }

        machine.define("gnc-new-optiondb", 0, 0) { _, _ in .thing(SchemeOptionBase()) }
        machine.define("gnc:optiondb", 1, 1) { values, _ in values[0] }
        for name in ["gnc-optiondb-lookup-value", "gnc:lookup-option"] {
            machine.define(name, 3, 3) { values, _ in
                let option = try SchemeLibrary.thing(values[0], SchemeOptionBase.self, name).find(text(values[1]), text(values[2]))
                if name == "gnc:lookup-option" { return option.map(SchemeValue.thing) ?? .bool(false) }
                return option?.value ?? .bool(false)
            }
        }
        func set(_ option: SchemeOption?, _ value: SchemeValue) { if let option, let fits = fitting(value, option) { option.value = fits } }
        machine.define("gnc-set-option", 4, 4) { values, _ in
            set(try SchemeLibrary.thing(values[0], SchemeOptionBase.self, "gnc-set-option").find(text(values[1]), text(values[2])), values[3])
            return .unspecified
        }
        machine.define("gnc:option-set-value", 2, 2) { values, _ in
            set(try SchemeLibrary.thing(values[0], SchemeOption.self, "gnc:option-set-value"), values[1])
            return .unspecified
        }
        machine.define("gnc:option-set-default-value", 2, 2) { values, _ in
            let option = try SchemeLibrary.thing(values[0], SchemeOption.self, "gnc:option-set-default-value")
            set(option, values[1])
            option.usual = option.value
            return .unspecified
        }
        let parts: [(String, (SchemeOption) -> SchemeValue)] = [
            ("value", \.value), ("default-value", \.usual), ("section", { .text($0.section) }), ("name", { .text($0.title) }),
        ]
        for (name, part) in parts {
            machine.define("gnc:option-" + name, 1, 1) { values, _ in part(try SchemeLibrary.thing(values[0], SchemeOption.self, "gnc:option-" + name)) }
        }
        machine.define("%options", 1, 1) { values, _ in .list(try SchemeLibrary.thing(values[0], SchemeOptionBase.self, "gnc:options-for-each").sorted.map(SchemeValue.thing)) }
        machine.define("%take-option", 3, 3) { values, _ in
            // Made on its own, the old way: (base with only this one, …).
            let base = try SchemeLibrary.thing(values[0], SchemeOptionBase.self, "gnc:register-option"), one = try SchemeLibrary.thing(values[1], SchemeOptionBase.self, "gnc:register-option")
            one.options.forEach(base.put)
            return .unspecified
        }
        machine.define("gnc:unregister-option", 3, 3) { _, _ in .unspecified }
        machine.define("gnc-optiondb-set-option-selectable-by-name", 4, 4) { _, _ in .unspecified }
        machine.define("%color", 2, 2) { values, _ in
            let digits = (SchemeLibrary.maybe(values[0], SchemeOption.self)?.value ?? values[0]).displayed.filter(\.isHexDigit)
            return .text((values[1].isTrue ? "#" : "") + digits.prefix(6))
        }
    }
}
