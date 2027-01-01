// SPDX-License-Identifier: AGPL-3.0-only

/// The names that a piece of a file can see.
final class SchemeScope {
    enum Slot {
        case local(Int)
        case macro(SchemeMacro)
    }

    var slots: [SchemeSymbol: Slot] = [:]
    /// How many values it keeps.
    var size = 0
    let parent: SchemeScope?

    init(_ parent: SchemeScope?) { self.parent = parent }

    @discardableResult
    func add(_ name: SchemeSymbol) -> Int {
        if case .local(let there) = slots[name] { return there }
        slots[name] = .local(size)
        size += 1
        return size - 1
    }
}

/// The values of the names of a scope, each time that it is gone through.
final class SchemePlace {
    var values: [SchemeValue?]
    let parent: SchemePlace?

    init(_ size: Int, _ parent: SchemePlace?) { (values, self.parent) = (Array(repeating: nil, count: size), parent) }
}

/// A name that all of a file can see.
final class SchemeGlobal {
    let name: String
    var value: SchemeValue?
    var macro: SchemeMacro?

    init(_ name: String) { self.name = name }
}

enum SchemeMacro {
    case special(SchemeCompiler.Form)
    case rules(SchemeRules)
    /// define-macro
    case procedure(SchemeValue)
}

final class SchemeLambda {
    struct Optional {
        let place: Int
        let usual: SchemeNode?
    }

    let name: String
    let required: Int
    let optional: [Optional]
    /// Where the rest goes.
    let rest: Int?
    let keys: [String: Optional]
    var size = 0
    var body = SchemeNode.constant(.unspecified)

    init(_ name: String, _ required: Int, _ optional: [Optional], _ rest: Int?, _ keys: [String: Optional]) {
        (self.name, self.required, self.optional, self.rest, self.keys) = (name, required, optional, rest, keys)
    }
}

/// What a file becomes before it is worked through.
indirect enum SchemeNode {
    case constant(SchemeValue)
    case local(Int, Int, String)
    case global(SchemeGlobal)
    case setLocal(Int, Int, SchemeNode)
    case setGlobal(SchemeGlobal, SchemeNode)
    case define(SchemeGlobal, SchemeNode)
    case branch(SchemeNode, SchemeNode, SchemeNode)
    case sequence([SchemeNode])
    case lambda(SchemeLambda)
    case call(SchemeNode, [SchemeNode])
    /// Values for names of their own, and what is done with them.
    case block([SchemeNode], SchemeBlock)
}

final class SchemeBlock {
    var size = 0
    var body = SchemeNode.constant(.unspecified)
}

/// Turns what was read into something that can be worked through. All names are found here, once.
final class SchemeCompiler {
    enum Form: String, CaseIterable {
        case quote, quasiquote, lambda, define, begin, let_ = "let", letrec, cond, `case`, and, or, when, unless, `do`, delay, receive, parameterize, assert, cut
        case if_ = "if", set = "set!", letStar = "let*", letrecStar = "letrec*", lambdaStar = "lambda*", defineStar = "define*", caseLambda = "case-lambda"
        case defineSyntax = "define-syntax", defineSyntaxRule = "define-syntax-rule", letSyntax = "let-syntax", letrecSyntax = "letrec-syntax", syntaxRules = "syntax-rules"
        case defineMacro = "define-macro", defineRecord = "define-record-type", defineValues = "define-values", letValues = "let-values", letStarValues = "let*-values", andLet = "and-let*"
        case defineModule = "define-module", useModules = "use-modules", condExpand = "cond-expand", export, evalWhen = "eval-when", definePublic = "define-public", else_ = "else", arrow = "=>", unquote
        case unquoteSplicing = "unquote-splicing", dots = "...", underscore = "_"
    }

    let symbols: SchemeSymbols
    private(set) var globals: [SchemeSymbol: SchemeGlobal] = [:]
    /// Calls what a file wrote with define-macro.
    var expand: (SchemeValue, [SchemeValue]) throws -> SchemeValue = { value, _ in value }

    init(_ symbols: SchemeSymbols) {
        self.symbols = symbols
        for form in Form.allCases { global(symbols[form.rawValue]).macro = .special(form) }
    }

    func global(_ name: SchemeSymbol) -> SchemeGlobal {
        let name = name.plain
        if let there = globals[name] { return there }
        let new = SchemeGlobal(name.name)
        globals[name] = new
        return new
    }

    // MARK: Names

    private enum Meaning {
        case local(Int, Int)
        case macro(SchemeMacro)
        case global(SchemeGlobal)
    }

    private func find(_ name: SchemeSymbol, _ scope: SchemeScope?) -> (SchemeScope, SchemeScope.Slot)? {
        var place = scope
        while let here = place {
            if let slot = here.slots[name] { return (here, slot) }
            place = here.parent
        }
        guard let origin = name.origin else { return nil }
        return find(origin.symbol, origin.scope)
    }

    private func meaning(_ name: SchemeSymbol, _ scope: SchemeScope?) -> Meaning {
        guard let (owner, slot) = find(name, scope) else {
            let global = global(name)
            return global.macro.map { .macro($0) } ?? .global(global)
        }
        switch slot {
        case .macro(let macro): return .macro(macro)
        case .local(let index):
            var steps = 0, place = scope
            while let here = place, here !== owner { (steps, place) = (steps + 1, here.parent) }
            return .local(steps, index)
        }
    }

    /// Two names mean the same thing, for the words that a macro waits for.
    func isSame(_ one: SchemeSymbol, _ first: SchemeScope?, _ other: SchemeSymbol, _ second: SchemeScope?) -> Bool {
        let a = find(one, first), b = find(other, second)
        if let a, let b { return a.0 === b.0 && one.plain === other.plain }
        return a == nil && b == nil && one.plain === other.plain
    }

    private func form(_ value: SchemeValue, _ scope: SchemeScope?) -> Form? {
        if case .symbol(let name) = value, case .macro(.special(let form)) = meaning(name, scope) { return form }
        return nil
    }

    /// The language's own word, whatever a file made of it.
    private func core(_ form: Form) -> SchemeValue { core(form.rawValue) }
    private func core(_ name: String) -> SchemeValue { .symbol(SchemeSymbol(name, origin: (symbol: symbols[name], scope: nil))) }

    // MARK: Everything

    private func trouble(_ message: String, _ value: SchemeValue) -> SchemeError {
        .init(key: "syntax-error", message: "\(message): \(String(value.written.prefix(200)))")
    }

    private func items(_ value: SchemeValue, _ least: Int = 0) throws -> [SchemeValue] {
        guard let found = value.array, found.count >= least else { throw trouble("this is not written in the right way", value) }
        return found
    }

    private func name(_ value: SchemeValue) throws -> SchemeSymbol {
        guard case .symbol(let name) = value else { throw trouble("a name is missing", value) }
        return name
    }

    /// One line of a file.
    func compileTop(_ value: SchemeValue) throws -> SchemeNode { try compile(value, nil) }

    func compile(_ value: SchemeValue, _ scope: SchemeScope?, _ depth: Int = 0) throws -> SchemeNode {
        guard depth < 600 else { throw trouble("too much inside each other", .unspecified) }
        switch value {
        case .symbol(let name):
            switch meaning(name, scope) {
            case .local(let steps, let index): return .local(steps, index, name.name)
            case .global(let global): return .global(global)
            case .macro: throw trouble("this word cannot stand alone", value)
            }
        case .pair(let pair):
            if case .symbol(let name) = pair.car, case .macro(let macro) = meaning(name, scope) {
                if case .special(let form) = macro { return try special(form, value, scope, depth + 1) }
                return try compile(expanded(macro, value, scope), scope, depth + 1)
            }
            let parts = try items(value)
            return .call(try compile(parts[0], scope, depth + 1), try parts.dropFirst().map { try compile($0, scope, depth + 1) })
        // Also what #nil is read as, which stands for itself.
        case .null: return .constant(.null)
        default: return .constant(value)
        }
    }

    private func expanded(_ macro: SchemeMacro, _ value: SchemeValue, _ scope: SchemeScope?) throws -> SchemeValue {
        switch macro {
        case .special: value
        case .rules(let rules): try rules.expand(value, scope, self)
        case .procedure(let procedure): try expand(procedure, Array(items(value).dropFirst()))
        }
    }

    /// Without the marks that macros leave on names.
    static func plain(_ value: SchemeValue) -> SchemeValue {
        switch value {
        case .symbol(let name): return .symbol(name.plain)
        case .pair:
            var found: [SchemeValue] = [], rest = value
            while case .pair(let pair) = rest {
                found.append(plain(pair.car))
                rest = pair.cdr
            }
            return .list(found, end: plain(rest))
        case .vector(let vector): return .vector(SchemeVector(vector.items.map(plain)))
        default: return value
        }
    }

    // MARK: The words of the language

    private func special(_ form: Form, _ whole: SchemeValue, _ scope: SchemeScope?, _ depth: Int) throws -> SchemeNode {
        let parts = try items(whole)
        func compile(_ value: SchemeValue, in other: SchemeScope? = nil) throws -> SchemeNode { try self.compile(value, other ?? scope, depth) }
        func need(_ least: Int) throws { if parts.count < least { throw trouble("something is missing", whole) } }
        switch form {
        case .quote:
            try need(2)
            return .constant(Self.plain(parts[1]))
        case .quasiquote:
            try need(2)
            return try compile(quasi(parts[1], 1, scope))
        case .if_:
            try need(3)
            return .branch(try compile(parts[1]), try compile(parts[2]), parts.count > 3 ? try compile(parts[3]) : .constant(.unspecified))
        case .set:
            try need(3)
            let name = try name(parts[1]), value = try compile(parts[2])
            switch meaning(name, scope) {
            case .local(let steps, let index): return .setLocal(steps, index, value)
            case .global(let global): return .setGlobal(global, value)
            case .macro: throw trouble("this word cannot be changed", whole)
            }
        case .define, .defineStar, .definePublic:
            try need(2)
            // Within a body, they were taken out of it before.
            guard scope == nil else { throw trouble("a definition cannot be here", whole) }
            let (name, value) = try definition(whole)
            let global = global(name)
            global.macro = nil
            return .define(global, try value.map { try lambda(named: name.name, $0, scope, depth) } ?? .constant(.unspecified))
        case .begin:
            if scope == nil { return .sequence(try parts.dropFirst().map { try compile($0) }) }
            return .sequence(try parts.dropFirst().map { try compile($0) })
        case .lambda, .lambdaStar:
            try need(3)
            return .lambda(try lambda(name: "", parts[1], Array(parts.dropFirst(2)), isStar: form == .lambdaStar, scope, depth))
        case .let_:
            try need(3)
            if case .symbol(let loop) = parts[1] {
                try need(4)
                let pairs = try bindings(parts[2])
                let made = SchemeValue.list([core(.lambda), .list(pairs.map(\.0))] + parts.dropFirst(3))
                return try compile(.list([.list(core(.letrec), .list(.list(.symbol(loop), made)), .symbol(loop))] + pairs.map(\.1)))
            }
            let pairs = try bindings(parts[1]), block = SchemeBlock(), inner = SchemeScope(scope)
            let values = try pairs.map { try lambda(named: (try? name($0.0).name) ?? "", $0.1, scope, depth) }
            for pair in pairs { inner.add(try name(pair.0)) }
            block.body = try body(Array(parts.dropFirst(2)), inner, depth)
            block.size = inner.size
            return .block(values, block)
        case .letStar:
            try need(3)
            let pairs = try items(parts[1])
            guard pairs.count > 1 else { return try compile(.list([core(.let_), parts[1]] + parts.dropFirst(2))) }
            return try compile(.list(core(.let_), .list(pairs[0]), .list([core(.letStar), .list(Array(pairs.dropFirst()))] + parts.dropFirst(2))))
        case .letrec, .letrecStar:
            try need(3)
            let pairs = try bindings(parts[1])
            let defines = pairs.map { SchemeValue.list(core(.define), $0.0, $0.1) }
            return try compile(.list([core(.let_), .null] + defines + [.list([core(.let_), .null] + parts.dropFirst(2))]))
        case .cond: return try compile(cond(Array(parts.dropFirst()), whole, scope))
        case .case: return try compile(choice(parts, whole, scope))
        case .and:
            guard parts.count > 1 else { return .constant(.bool(true)) }
            let nodes = try parts.dropFirst().map { try compile($0) }
            return nodes.dropLast().reversed().reduce(nodes[nodes.count - 1]) { .branch($1, $0, .constant(.bool(false))) }
        case .or:
            guard parts.count > 1 else { return .constant(.bool(false)) }
            guard parts.count > 2 else { return try compile(parts[1]) }
            let kept = SchemeValue.symbol(symbols.fresh())
            return try compile(.list(core(.let_), .list(.list(kept, parts[1])), .list(core(.if_), kept, kept, .list([core(.or)] + parts.dropFirst(2)))))
        case .when, .unless:
            try need(3)
            let then = SchemeNode.sequence(try parts.dropFirst(2).map { try compile($0) }), nothing = SchemeNode.constant(.unspecified)
            return .branch(try compile(parts[1]), form == .when ? then : nothing, form == .when ? nothing : then)
        case .do: return try compile(loop(parts, whole))
        case .delay:
            try need(2)
            return try compile(.list(core("%make-promise"), .list(core(.lambda), .null, parts[1])))
        case .receive:
            try need(4)
            return try compile(.list(core("call-with-values"), .list(core(.lambda), .null, parts[2]), .list([core(.lambda), parts[1]] + parts.dropFirst(3))))
        case .letValues, .letStarValues:
            try need(3)
            let pairs = try items(parts[1])
            guard let first = pairs.first else { return try compile(.list([core(.let_), .null] + parts.dropFirst(2))) }
            let pair = try items(first, 2)
            return try compile(.list(core(.receive), pair[0], pair[1], .list([core(form), .list(Array(pairs.dropFirst()))] + parts.dropFirst(2))))
        case .parameterize:
            try need(3)
            let pairs = try bindings(parts[1])
            return try compile(.list(
                core("%parameterize"), .list([core("list")] + pairs.map(\.0)), .list([core("list")] + pairs.map(\.1)), .list([core(.lambda), .null] + parts.dropFirst(2))))
        case .assert:
            try need(2)
            return try compile(.list(core(.unless), parts[1], .list(core("error"), .text("Assertion failed:"), .list(core(.quote), parts[1]))))
        case .andLet:
            try need(2)
            return try compile(andLet(try items(parts[1]), Array(parts.dropFirst(2)), scope))
        case .cut: return try compile(cut(Array(parts.dropFirst()), whole))
        case .caseLambda:
            return try compile(.list([core("%case-lambda")] + parts.dropFirst().map { clause in
                let clause = try items(clause, 2)
                var least = 0, rest = clause[0]
                while case .pair(let pair) = rest { (least, rest) = (least + 1, pair.cdr) }
                var isExact = false
                if case .null = rest { isExact = true }
                return .list(core("list"), .int(least), .bool(isExact), .list([core(.lambda)] + clause))
            }))
        case .defineSyntax, .defineSyntaxRule, .defineMacro, .defineRecord, .defineValues:
            guard scope == nil else { throw trouble("a definition cannot be here", whole) }
            if form == .defineRecord { return try compile(record(parts, whole)) }
            if form == .defineValues { return try compile(severalValues(parts, whole)) }
            let (name, macro) = try newMacro(form, parts, whole, scope)
            global(name).macro = macro
            return .constant(.unspecified)
        case .letSyntax, .letrecSyntax:
            try need(3)
            let inner = SchemeScope(scope), block = SchemeBlock()
            for pair in try bindings(parts[1]) { inner.slots[try name(pair.0)] = .macro(try rules(pair.1, inner)) }
            block.body = try body(Array(parts.dropFirst(2)), inner, depth)
            block.size = inner.size
            return .block([], block)
        // All of it is there from the start, and everything can be seen.
        // A module can be in another file that somebody added.
        case .defineModule, .useModules:
            var names = form == .useModules ? Array(parts.dropFirst()) : []
            if form == .defineModule {
                for (place, part) in parts.enumerated() where place + 1 < parts.count { if case .keyword("use-module") = part { names.append(parts[place + 1]) } }
            }
            return .sequence(try names.map { try compile(.list(.symbol(symbols["%need-module"]), .list(core(.quote), $0))) } + [.constant(.unspecified)])
        case .export: return .constant(.unspecified)
        case .condExpand:
            for clause in parts.dropFirst() {
                let clause = try items(clause, 1)
                if fits(clause[0]) { return try compile(.list([core(.begin)] + clause.dropFirst())) }
            }
            return .constant(.unspecified)
        case .evalWhen: return .sequence(try parts.dropFirst(2).map { try compile($0) })
        case .else_, .arrow, .unquote, .unquoteSplicing, .dots, .underscore, .syntaxRules: throw trouble("this word cannot be here", whole)
        }
    }

    /// What a file can ask about the language.
    private func fits(_ wish: SchemeValue) -> Bool {
        if case .symbol(let name) = wish { return ["else", "guile", "guile-2", "guile-2.2", "guile-3", "r5rs", "r7rs", "full-unicode", "ratios"].contains(name.name) || name.name.hasPrefix("srfi-") }
        guard let parts = wish.array, case .symbol(let name)? = parts.first else { return false }
        switch name.name {
        case "and": return parts.dropFirst().allSatisfy(fits)
        case "or": return parts.dropFirst().contains(where: fits)
        case "not": return parts.count == 2 && !fits(parts[1])
        case "library": return true
        default: return false
        }
    }

    private func bindings(_ value: SchemeValue) throws -> [(SchemeValue, SchemeValue)] {
        try items(value).map { pair in
            if case .symbol = pair { return (pair, .unspecified) }
            let both = try items(pair, 1)
            return (both[0], both.count > 1 ? both[1] : .unspecified)
        }
    }

    // MARK: Definitions

    /// The name, and what it is.
    private func definition(_ whole: SchemeValue) throws -> (SchemeSymbol, SchemeValue?) {
        let parts = try items(whole, 2)
        guard case .pair(let head) = parts[1] else { return (try name(parts[1]), parts.count > 2 ? parts[2] : nil) }
        var isStar = false
        if case .symbol(let word) = parts[0] { isStar = word.plain.name == Form.defineStar.rawValue }
        let made = SchemeValue.list([core(isStar ? .lambdaStar : .lambda), head.cdr] + parts.dropFirst(2))
        // (define ((f a) b) …) makes a procedure that makes one.
        if case .pair = head.car { return try definition(.list(parts[0], head.car, made)) }
        return (try name(head.car), made)
    }

    /// So that a procedure knows its name.
    private func lambda(named name: String, _ value: SchemeValue, _ scope: SchemeScope?, _ depth: Int) throws -> SchemeNode {
        if case .pair(let pair) = value, let form = form(pair.car, scope), form == .lambda || form == .lambdaStar {
            let parts = try items(value, 3)
            return .lambda(try lambda(name: name, parts[1], Array(parts.dropFirst(2)), isStar: form == .lambdaStar, scope, depth + 1))
        }
        return try compile(value, scope, depth + 1)
    }

    private func lambda(name: String, _ wanted: SchemeValue, _ content: [SchemeValue], isStar: Bool, _ scope: SchemeScope?, _ depth: Int) throws -> SchemeLambda {
        let inner = SchemeScope(scope)
        var required = 0, optional: [SchemeLambda.Optional] = [], rest: Int?, keys: [String: SchemeLambda.Optional] = [:]
        var mode = "", place = wanted
        while case .pair(let pair) = place {
            place = pair.cdr
            if isStar, case .keyword(let word) = pair.car {
                mode = word
                continue
            }
            switch mode {
            case "optional", "key":
                var usual: SchemeNode?, one = pair.car
                if case .pair = one {
                    let both = try items(one, 2)
                    // What stands before it can be used.
                    (one, usual) = (both[0], try compile(both[1], inner, depth + 1))
                }
                let symbol = try self.name(one), made = SchemeLambda.Optional(place: inner.add(symbol), usual: usual)
                if mode == "key" { keys[symbol.plain.name] = made } else { optional.append(made) }
            case "rest": rest = inner.add(try self.name(pair.car))
            case "allow-other-keys": break
            default:
                inner.add(try self.name(pair.car))
                required += 1
            }
        }
        if case .null = place {} else { rest = inner.add(try self.name(place)) }
        let made = SchemeLambda(name, required, optional, rest, keys)
        made.body = try body(content, inner, depth + 1)
        made.size = inner.size
        return made
    }

    /// Definitions first, which may use each other.
    private func body(_ content: [SchemeValue], _ scope: SchemeScope, _ depth: Int) throws -> SchemeNode {
        var waiting = Array(content.reversed()), found: [(name: SchemeSymbol?, value: SchemeValue)] = []
        while let one = waiting.popLast() {
            guard case .pair(let pair) = one, case .symbol(let head) = pair.car, case .macro(let macro) = meaning(head, scope) else {
                found.append((nil, one))
                continue
            }
            guard case .special(let form) = macro else {
                waiting.append(try expanded(macro, one, scope))
                continue
            }
            switch form {
            case .begin: waiting.append(contentsOf: try items(pair.cdr).reversed())
            case .define, .defineStar, .definePublic:
                let (name, value) = try definition(one)
                scope.add(name)
                found.append((name, value ?? .unspecified))
            case .defineRecord: waiting.append(try record(items(one), one))
            case .defineValues: waiting.append(try severalValues(items(one), one))
            case .defineSyntax, .defineSyntaxRule, .defineMacro:
                let (name, macro) = try newMacro(form, items(one), one, scope)
                scope.slots[name] = .macro(macro)
            default: found.append((nil, one))
            }
        }
        let nodes = try found.map { one -> SchemeNode in
            guard let name = one.name else { return try compile(one.value, scope, depth + 1) }
            let value = try lambda(named: name.name, one.value, scope, depth + 1)
            return .setLocal(0, scope.add(name), value)
        }
        return nodes.count == 1 ? nodes[0] : .sequence(nodes)
    }

    private func newMacro(_ form: Form, _ parts: [SchemeValue], _ whole: SchemeValue, _ scope: SchemeScope?) throws -> (SchemeSymbol, SchemeMacro) {
        guard parts.count > 2 else { throw trouble("something is missing", whole) }
        switch form {
        case .defineSyntaxRule:
            guard case .pair(let head) = parts[1] else { throw trouble("a pattern is missing", whole) }
            return (try name(head.car), .rules(SchemeRules(words: [], dots: symbols["..."], rules: [(parts[1], parts[parts.count - 1])], scope: scope)))
        case .defineMacro:
            var (made, title) = (parts[2], parts[1])
            if case .pair(let head) = parts[1] { (title, made) = (head.car, .list([core(.lambda), head.cdr] + parts.dropFirst(2))) }
            // It is worked out before there is anything around it.
            return (try name(title), .procedure(try expand(.closure(SchemeClosure(try lambda(name: "", .null, [made], isStar: false, nil, 0), nil)), [])))
        default: return (try name(parts[1]), try rules(parts[2], scope))
        }
    }

    private func rules(_ value: SchemeValue, _ scope: SchemeScope?) throws -> SchemeMacro {
        var parts = try items(value, 2)
        guard form(parts[0], scope) == .syntaxRules else { throw trouble("only syntax-rules can make new words here", value) }
        var dots = symbols["..."]
        if case .symbol(let own) = parts[1] {
            dots = own
            parts.remove(at: 1)
        }
        guard parts.count > 1 else { throw trouble("something is missing", value) }
        return .rules(SchemeRules(
            words: try items(parts[1]).map(name), dots: dots,
            rules: try parts.dropFirst(2).map { rule in
                let both = try items(rule, 2)
                return (both[0], both[both.count - 1])
            }, scope: scope))
    }

    private func record(_ parts: [SchemeValue], _ whole: SchemeValue) throws -> SchemeValue {
        guard parts.count > 3 else { throw trouble("something is missing", whole) }
        let title: SchemeValue = if case .pair(let pair) = parts[1] { pair.car } else { parts[1] }
        let fields = try parts.dropFirst(4).map { try items($0, 1) }
        func quoted(_ value: SchemeValue) -> SchemeValue { .list(core(.quote), value) }
        var made: [SchemeValue] = [core(.begin), .list(core(.define), title, .list(core("%make-record-type"), quoted(title), quoted(.list(fields.map { $0[0] }))))]
        if case .pair(let maker) = parts[2] {
            made.append(.list(core(.define), maker.car, .list(core("%record-maker"), title, quoted(maker.cdr))))
        } else if case .symbol = parts[2] {
            made.append(.list(core(.define), parts[2], .list(core("%record-maker"), title, quoted(.list(fields.map { $0[0] })))))
        }
        if case .symbol = parts[3] { made.append(.list(core(.define), parts[3], .list(core("%record-test"), title))) }
        for field in fields {
            if field.count > 1 { made.append(.list(core(.define), field[1], .list(core("%record-reader"), title, quoted(field[0])))) }
            if field.count > 2 { made.append(.list(core(.define), field[2], .list(core("%record-writer"), title, quoted(field[0])))) }
        }
        return .list(made)
    }

    private func severalValues(_ parts: [SchemeValue], _ whole: SchemeValue) throws -> SchemeValue {
        guard parts.count > 2 else { throw trouble("something is missing", whole) }
        var names: [SchemeValue] = [], rest = parts[1]
        while case .pair(let pair) = rest {
            names.append(pair.car)
            rest = pair.cdr
        }
        if case .null = rest {} else { names.append(rest) }
        let kept = names.map { _ in SchemeValue.symbol(symbols.fresh()) }
        var wanted = SchemeValue.null
        if case .null = rest { wanted = .list(kept) } else { wanted = .list(Array(kept.dropLast()), end: kept[kept.count - 1]) }
        let sets = zip(names, kept).map { SchemeValue.list(core(.set), $0, $1) }
        return .list([core(.begin)] + names.map { .list(core(.define), $0, .bool(false)) } + [.list([core(.receive), wanted, parts[2]] + (sets.isEmpty ? [.unspecified] : sets))])
    }

    // MARK: Words that stand for others

    private func quasi(_ value: SchemeValue, _ level: Int, _ scope: SchemeScope?) throws -> SchemeValue {
        switch value {
        case .pair(let pair):
            if let form = form(pair.car, scope), [.unquote, .quasiquote].contains(form), case .pair(let next) = pair.cdr {
                if form == .unquote, level == 1 { return next.car }
                return .list(core("list"), .list(core(.quote), pair.car), try quasi(next.car, form == .unquote ? level - 1 : level + 1, scope))
            }
            if case .pair(let inner) = pair.car, form(inner.car, scope) == .unquoteSplicing, case .pair(let next) = inner.cdr, level == 1 {
                if case .null = pair.cdr { return next.car }
                return .list(core("append"), next.car, try quasi(pair.cdr, level, scope))
            }
            return .list(core("cons"), try quasi(pair.car, level, scope), try quasi(pair.cdr, level, scope))
        case .vector(let vector): return .list(core("list->vector"), try quasi(.list(vector.items), level, scope))
        case .symbol, .null: return .list(core(.quote), value)
        default: return value
        }
    }

    private func cond(_ clauses: [SchemeValue], _ whole: SchemeValue, _ scope: SchemeScope?) throws -> SchemeValue {
        guard let first = clauses.first else { return .unspecified }
        let parts = try items(first, 1), rest = Array(clauses.dropFirst())
        if form(parts[0], scope) == .else_ { return .list([core(.begin)] + parts.dropFirst()) }
        let other: SchemeValue = rest.isEmpty ? .unspecified : .list([core(.cond)] + rest)
        if parts.count == 1 { return .list(core(.or), parts[0], other) }
        if parts.count == 3, form(parts[1], scope) == .arrow {
            let kept = SchemeValue.symbol(symbols.fresh())
            return .list(core(.let_), .list(.list(kept, parts[0])), .list(core(.if_), kept, .list(parts[2], kept), other))
        }
        return .list(core(.if_), parts[0], .list([core(.begin)] + parts.dropFirst()), other)
    }

    private func choice(_ parts: [SchemeValue], _ whole: SchemeValue, _ scope: SchemeScope?) throws -> SchemeValue {
        guard parts.count > 1 else { throw trouble("something is missing", whole) }
        let kept = SchemeValue.symbol(symbols.fresh())
        let clauses = try parts.dropFirst(2).map { clause -> SchemeValue in
            let one = try items(clause, 2), isArrow = one.count == 3 && form(one[1], scope) == .arrow
            let test: SchemeValue = form(one[0], scope) == .else_ ? core(.else_) : .list(core("memv"), kept, .list(core(.quote), one[0]))
            return .list([test] + (isArrow ? [.list(one[2], kept)] : Array(one.dropFirst())))
        }
        return .list(core(.let_), .list(.list(kept, parts[1])), .list([core(.cond)] + clauses))
    }

    private func loop(_ parts: [SchemeValue], _ whole: SchemeValue) throws -> SchemeValue {
        guard parts.count > 2 else { throw trouble("something is missing", whole) }
        let again = SchemeValue.symbol(symbols.fresh()), names = try items(parts[1]).map { try items($0, 2) }, end = try items(parts[2], 1)
        let next = SchemeValue.list([again] + names.map { $0.count > 2 ? $0[2] : $0[0] })
        return .list(
            core(.let_), again, .list(names.map { .list($0[0], $0[1]) }),
            .list(core(.if_), end[0], end.count > 1 ? .list([core(.begin)] + end.dropFirst()) : .unspecified, .list([core(.begin)] + parts.dropFirst(3) + [next])))
    }

    private func andLet(_ clauses: [SchemeValue], _ content: [SchemeValue], _ scope: SchemeScope?) throws -> SchemeValue {
        guard let first = clauses.first else { return content.isEmpty ? .bool(true) : .list([core(.let_), .null] + content) }
        let rest = Array(clauses.dropFirst()), isLast = rest.isEmpty && content.isEmpty
        let next: SchemeValue = .list([core(.andLet), .list(rest)] + content)
        if case .symbol = first { return isLast ? first : .list(core(.if_), first, next, .bool(false)) }
        let parts = try items(first, 1)
        if parts.count == 1 { return isLast ? parts[0] : .list(core(.if_), parts[0], next, .bool(false)) }
        return .list(core(.let_), .list(.list(parts[0], parts[1])), isLast ? parts[0] : .list(core(.if_), parts[0], next, .bool(false)))
    }

    private func cut(_ parts: [SchemeValue], _ whole: SchemeValue) throws -> SchemeValue {
        var wanted: [SchemeValue] = [], call: [SchemeValue] = [], rest: SchemeValue?
        for part in parts {
            if case .symbol(let name) = part, name.plain.name == "<>" {
                let new = SchemeValue.symbol(symbols.fresh())
                wanted.append(new)
                call.append(new)
            } else if case .symbol(let name) = part, name.plain.name == "<...>" {
                rest = .symbol(symbols.fresh())
            } else {
                call.append(part)
            }
        }
        guard !call.isEmpty else { throw trouble("something is missing", whole) }
        if let rest { return .list(core(.lambda), .list(wanted, end: rest), .list([core("apply")] + call + [rest])) }
        return .list(core(.lambda), .list(wanted), .list(call))
    }
}

/// What syntax-rules says: patterns, and what each becomes.
final class SchemeRules {
    private indirect enum Found {
        case one(SchemeValue)
        case many([[SchemeSymbol: Found]])
    }

    private let words: [SchemeSymbol]
    private let dots: SchemeSymbol
    private let rules: [(pattern: SchemeValue, template: SchemeValue)]
    private let scope: SchemeScope?

    init(words: [SchemeSymbol], dots: SchemeSymbol, rules: [(SchemeValue, SchemeValue)], scope: SchemeScope?) {
        (self.words, self.dots, self.rules, self.scope) = (words, dots, rules.map { (pattern: $0.0, template: $0.1) }, scope)
    }

    func expand(_ value: SchemeValue, _ from: SchemeScope?, _ compiler: SchemeCompiler) throws -> SchemeValue {
        guard case .pair(let whole) = value else { return value }
        for rule in rules {
            guard case .pair(let pattern) = rule.pattern else { continue }
            var found: [SchemeSymbol: Found] = [:]
            guard match(pattern.cdr, whole.cdr, from, compiler, &found) else { continue }
            var renamed: [SchemeSymbol: SchemeSymbol] = [:]
            return try fill(rule.template, found, &renamed)
        }
        throw SchemeError(key: "syntax-error", message: "no rule fits: \(String(value.written.prefix(200)))")
    }

    private func isDots(_ value: SchemeValue) -> Bool {
        if case .symbol(let name) = value { return name === dots || name.plain === dots.plain }
        return false
    }

    private func match(_ pattern: SchemeValue, _ value: SchemeValue, _ from: SchemeScope?, _ compiler: SchemeCompiler, _ found: inout [SchemeSymbol: Found]) -> Bool {
        switch pattern {
        case .symbol(let name):
            if words.contains(name) {
                guard case .symbol(let given) = value else { return false }
                return compiler.isSame(given, from, name, scope)
            }
            if name.plain.name != "_" { found[name] = .one(value) }
            return true
        case .pair(let pair):
            guard case .pair(let next) = pair.cdr, isDots(next.car) else {
                guard case .pair(let given) = value, match(pair.car, given.car, from, compiler, &found) else { return false }
                return match(pair.cdr, given.cdr, from, compiler, &found)
            }
            // As many as leave enough for what comes behind.
            var behind = 0, rest = next.cdr
            while case .pair(let one) = rest { (behind, rest) = (behind + 1, one.cdr) }
            var given: [SchemeValue] = [], tail = value
            while case .pair(let one) = tail {
                given.append(one.car)
                tail = one.cdr
            }
            guard given.count >= behind else { return false }
            var many: [[SchemeSymbol: Found]] = []
            for one in given.dropLast(behind) {
                var inner: [SchemeSymbol: Found] = [:]
                guard match(pair.car, one, from, compiler, &inner) else { return false }
                many.append(inner)
            }
            for name in names(pair.car) { found[name] = .many(many) }
            return match(next.cdr, .list(Array(given.suffix(behind)), end: tail), from, compiler, &found)
        case .vector(let vector):
            guard case .vector(let given) = value else { return false }
            return match(.list(vector.items), .list(given.items), from, compiler, &found)
        default: return pattern.isEqual(value)
        }
    }

    private func names(_ pattern: SchemeValue) -> [SchemeSymbol] {
        switch pattern {
        case .symbol(let name): words.contains(name) || isDots(pattern) || name.plain.name == "_" ? [] : [name]
        case .pair(let pair): names(pair.car) + names(pair.cdr)
        case .vector(let vector): vector.items.flatMap(names)
        default: []
        }
    }

    private func fill(_ template: SchemeValue, _ found: [SchemeSymbol: Found], _ renamed: inout [SchemeSymbol: SchemeSymbol]) throws -> SchemeValue {
        switch template {
        case .symbol(let name):
            if let there = found[name] {
                guard case .one(let value) = there else { throw SchemeError(key: "syntax-error", message: "\(name.plain.name) needs ... behind it") }
                return value
            }
            if let there = renamed[name] { return .symbol(there) }
            let new = SchemeSymbol(name.name, origin: (symbol: name, scope: scope))
            renamed[name] = new
            return .symbol(new)
        case .pair(let pair):
            // (... ...) is the dots themselves.
            if isDots(pair.car), case .pair(let next) = pair.cdr { return try fill(next.car, found.filter { !isDots(.symbol($0.key)) }, &renamed) }
            guard case .pair(let next) = pair.cdr, isDots(next.car) else {
                return .pair(SchemePair(try fill(pair.car, found, &renamed), try fill(pair.cdr, found, &renamed)))
            }
            var depth = 1, rest = next.cdr
            while case .pair(let more) = rest, isDots(more.car) { (depth, rest) = (depth + 1, more.cdr) }
            let items = try repeated(pair.car, depth, found, &renamed)
            return .list(items, end: try fill(rest, found, &renamed))
        case .vector(let vector): return .vector(SchemeVector(try fill(.list(vector.items), found, &renamed).array ?? []))
        default: return template
        }
    }

    private func repeated(_ template: SchemeValue, _ depth: Int, _ found: [SchemeSymbol: Found], _ renamed: inout [SchemeSymbol: SchemeSymbol]) throws -> [SchemeValue] {
        let used = names(template).compactMap { name -> (SchemeSymbol, [[SchemeSymbol: Found]])? in
            if case .many(let many)? = found[name] { return (name, many) }
            return nil
        }
        guard let count = used.map(\.1.count).max() else { throw SchemeError(key: "syntax-error", message: "nothing to repeat before ...") }
        return try (0..<count).flatMap { place -> [SchemeValue] in
            var inner = found
            for (name, many) in used where place < many.count { inner[name] = many[place][name] }
            return depth > 1 ? try repeated(template, depth - 1, inner, &renamed) : [try fill(template, inner, &renamed)]
        }
    }
}
