// SPDX-License-Identifier: AGPL-3.0-only

/// What happens next.
enum SchemeStep {
    case eval(SchemeNode, SchemePlace?)
    case value(SchemeValue)
    case apply(SchemeValue, [SchemeValue])
}

/// What waits for a value.
enum SchemeFrame {
    case branch(SchemeNode, SchemeNode, SchemePlace?)
    case sequence([SchemeNode], Int, SchemePlace?)
    case setLocal(SchemePlace, Int)
    case setGlobal(SchemeGlobal)
    case define(SchemeGlobal)
    /// The procedure and what it gets, one after the other.
    case call([SchemeNode], [SchemeValue], SchemePlace?)
    case block([SchemeNode], [SchemeValue], SchemeBlock, SchemePlace?)
    /// call-with-values
    case values(SchemeValue)
    case handlers(SchemeValue)
    case port(SchemePort)
    case promise(SchemePromise)
}

/// Works through a file. What waits is kept in a list and not on the stack of the phone, so that no file can
/// make the app crash by calling itself too often, and one that never ends is stopped.
final class SchemeMachine {
    let symbols = SchemeSymbols()
    let compiler: SchemeCompiler
    /// How much a file may do.
    private(set) var steps = 0
    var limit = 200_000_000
    private static let mostFrames = 2_000_000

    private var frames: [SchemeFrame] = []
    /// Who is told about a mistake, the nearest first.
    var handlers = SchemeValue.null
    /// What dynamic-wind has to undo, the innermost first.
    var winders = SchemeValue.null
    var port = SchemePort()
    /// A procedure of a file can keep the place it was made in, which keeps the procedure. This lets go of all of them.
    private var places: [WeakPlace] = []
    private var room = 1_024

    private struct WeakPlace {
        weak var place: SchemePlace?
    }

    init() throws {
        compiler = SchemeCompiler(symbols)
        SchemeBuiltins.add(to: self)
        compiler.expand = { [unowned self] procedure, values in try self.inside(.apply(procedure, values)) }
        _ = try run(SchemePrelude.text)
    }

    deinit {
        for one in places { one.place?.values = [] }
        for global in compiler.globals.values { global.value = nil }
    }

    // MARK: From outside

    /// All of a file. The value of its last line.
    @discardableResult
    func run(_ text: String) throws -> SchemeValue {
        var reader = SchemeReader(text, symbols), last = SchemeValue.unspecified
        while let one = try reader.next() { last = try inside(.eval(compiler.compileTop(one), nil)) }
        return last
    }

    func call(_ procedure: SchemeValue, _ values: [SchemeValue]) throws -> SchemeValue { try inside(.apply(procedure, values)) }

    func define(_ name: String, _ value: SchemeValue) {
        let global = compiler.global(symbols[name])
        (global.value, global.macro) = (value, nil)
    }

    func define(_ name: String, _ least: Int, _ most: Int?, _ body: @escaping ([SchemeValue], SchemeMachine) throws -> SchemeValue) {
        define(name, .builtin(SchemeBuiltin(name, least, most, .plain(body))))
    }

    func define(tail name: String, _ least: Int, _ most: Int?, _ body: @escaping ([SchemeValue], SchemeMachine) throws -> SchemeStep) {
        define(name, .builtin(SchemeBuiltin(name, least, most, .tail(body))))
    }

    func value(of name: String) -> SchemeValue? { compiler.global(symbols[name]).value }

    // MARK: Working

    func push(_ frame: SchemeFrame) { frames.append(frame) }
    func copyFrames() -> SchemeContinuation { SchemeContinuation(frames, handlers, port) }

    /// With a list of its own of what waits.
    private func inside(_ start: SchemeStep) throws -> SchemeValue {
        let (outer, outerHandlers, outerWinders, outerPort) = (frames, handlers, winders, port)
        (frames, handlers) = ([], .null)
        defer { (frames, handlers, winders, port) = (outer, outerHandlers, outerWinders, outerPort) }
        var step = start
        while true {
            do {
                while true {
                    switch step {
                    case .eval(let node, let place): step = try eval(node, place)
                    case .apply(let procedure, let values): step = try apply(procedure, values)
                    case .value(let value):
                        guard let frame = frames.popLast() else { return value }
                        step = try go(on: frame, value)
                    }
                }
            } catch let error as SchemeError {
                guard !error.isFinal, case .pair = handlers, let raise = self.value(of: "raise") else { throw error }
                step = .apply(raise, [Self.condition(error, symbols)])
            }
        }
    }

    static let conditions = SchemeRecordType("&exception", ["key", "args"])

    /// What a file gets to see of a mistake.
    private static func condition(_ error: SchemeError, _ symbols: SchemeSymbols) -> SchemeValue {
        .record(SchemeRecord(conditions, [.symbol(symbols[error.key]), .list(.bool(false), .text(error.message), .null, .bool(false))]))
    }

    private func count() throws {
        steps += 1
        if steps > limit { throw SchemeError(key: "too-long", message: "It takes too long, and was stopped.", isFinal: true) }
        if frames.count > Self.mostFrames { throw SchemeError(key: "stack-overflow", message: "It calls itself too often, and was stopped.", isFinal: true) }
    }

    /// Known without waiting for anything, or nil.
    @inline(__always)
    private func known(_ node: SchemeNode, _ place: SchemePlace?) throws -> SchemeValue? {
        switch node {
        case .constant(let value): return value
        case .local(let steps, let index, let name):
            var place = place
            for _ in 0..<steps { place = place?.parent }
            guard let value = place?.values[index] else { throw SchemeError(key: "unbound-variable", message: "\(name) has no value yet") }
            return value
        case .global(let global):
            guard let value = global.value else { throw SchemeError(key: "unbound-variable", message: "Unbound variable: \(global.name)") }
            return value
        case .lambda(let lambda):
            if let place { keep(place) }
            return .closure(SchemeClosure(lambda, place))
        default: return nil
        }
    }

    private func keep(_ place: SchemePlace) {
        if places.last?.place === place { return }
        if places.count >= room {
            places.removeAll { $0.place == nil }
            room = max(1_024, places.count * 2)
        }
        places.append(WeakPlace(place: place))
    }

    private func eval(_ node: SchemeNode, _ place: SchemePlace?) throws -> SchemeStep {
        try count()
        if let value = try known(node, place) { return .value(value) }
        switch node {
        case .branch(let test, let then, let other):
            if let value = try known(test, place) { return .eval(value.isTrue ? then : other, place) }
            frames.append(.branch(then, other, place))
            return .eval(test, place)
        case .sequence(let nodes):
            guard let first = nodes.first else { return .value(.unspecified) }
            if nodes.count > 1 { frames.append(.sequence(nodes, 1, place)) }
            return .eval(first, place)
        case .setLocal(let steps, let index, let value):
            var owner = place
            for _ in 0..<steps { owner = owner?.parent }
            guard let owner else { return .value(.unspecified) }
            frames.append(.setLocal(owner, index))
            return .eval(value, place)
        case .setGlobal(let global, let value):
            frames.append(.setGlobal(global))
            return .eval(value, place)
        case .define(let global, let value):
            frames.append(.define(global))
            return .eval(value, place)
        case .call(let head, let rest): return try collect([head] + rest, [], place)
        case .block(let nodes, let block): return try collect(nodes, [], block, place)
        case .constant, .local, .global, .lambda: return .value(.unspecified)
        }
    }

    private func collect(_ nodes: [SchemeNode], _ found: [SchemeValue], _ place: SchemePlace?) throws -> SchemeStep {
        var found = found
        found.reserveCapacity(nodes.count)
        while found.count < nodes.count {
            guard let value = try known(nodes[found.count], place) else {
                let next = nodes[found.count]
                frames.append(.call(nodes, found, place))
                return .eval(next, place)
            }
            found.append(value)
        }
        let head = found.removeFirst()
        return .apply(head, found)
    }

    private func collect(_ nodes: [SchemeNode], _ found: [SchemeValue], _ block: SchemeBlock, _ place: SchemePlace?) throws -> SchemeStep {
        var found = found
        while found.count < nodes.count {
            guard let value = try known(nodes[found.count], place) else {
                let next = nodes[found.count]
                frames.append(.block(nodes, found, block, place))
                return .eval(next, place)
            }
            found.append(value)
        }
        let inner = SchemePlace(block.size, place)
        for (index, value) in found.enumerated() { inner.values[index] = value }
        return .eval(block.body, inner)
    }

    private func go(on frame: SchemeFrame, _ value: SchemeValue) throws -> SchemeStep {
        switch frame {
        case .branch(let then, let other, let place): return .eval(value.isTrue ? then : other, place)
        case .sequence(let nodes, let next, let place):
            if next + 1 < nodes.count { frames.append(.sequence(nodes, next + 1, place)) }
            return .eval(nodes[next], place)
        case .setLocal(let place, let index):
            place.values[index] = value
            return .value(.unspecified)
        case .setGlobal(let global):
            guard global.value != nil else { throw SchemeError(key: "unbound-variable", message: "Unbound variable: \(global.name)") }
            global.value = value
            return .value(.unspecified)
        case .define(let global):
            global.value = value
            return .value(.unspecified)
        case .call(let nodes, var found, let place):
            found.append(value)
            return try collect(nodes, found, place)
        case .block(let nodes, var found, let block, let place):
            found.append(value)
            return try collect(nodes, found, block, place)
        case .values(let consumer):
            if case .values(let values) = value { return .apply(consumer, values) }
            return .apply(consumer, [value])
        case .handlers(let old):
            handlers = old
            return .value(value)
        case .port(let old):
            port = old
            return .value(value)
        case .promise(let promise):
            // It may have been forced while it was worked out.
            if !promise.isKnown { (promise.content, promise.isKnown) = (value, true) }
            return .value(promise.content)
        }
    }

    private func apply(_ procedure: SchemeValue, _ values: [SchemeValue]) throws -> SchemeStep {
        switch procedure {
        case .builtin(let builtin):
            try count()
            guard values.count >= builtin.least, builtin.most.map({ values.count <= $0 }) ?? true else { throw Self.wrongCount(procedure) }
            switch builtin.body {
            case .plain(let body): return .value(try body(values, self))
            case .tail(let body): return try body(values, self)
            }
        case .closure(let closure): return try enter(closure, values)
        case .continuation(let continuation):
            (frames, handlers, port) = (continuation.frames, continuation.handlers, continuation.port)
            return .value(values.count == 1 ? values[0] : .values(values))
        case .parameter(let parameter): return .value(parameter.value)
        default: throw SchemeError(key: "misc-error", message: "Wrong type to apply: \(String(procedure.written.prefix(200)))")
        }
    }

    private static func wrongCount(_ procedure: SchemeValue) -> SchemeError {
        .init(key: "wrong-number-of-args", message: "Wrong number of arguments to \(procedure.written)")
    }

    private func enter(_ closure: SchemeClosure, _ values: [SchemeValue]) throws -> SchemeStep {
        let lambda = closure.lambda, place = SchemePlace(lambda.size, closure.place)
        guard values.count >= lambda.required else { throw Self.wrongCount(.closure(closure)) }
        for index in 0..<lambda.required { place.values[index] = values[index] }
        if lambda.optional.isEmpty, lambda.keys.isEmpty {
            if let rest = lambda.rest {
                place.values[rest] = .list(values[lambda.required...])
            } else if values.count > lambda.required {
                throw Self.wrongCount(.closure(closure))
            }
            return .eval(lambda.body, place)
        }
        var next = lambda.required, missing: [SchemeLambda.Optional] = []
        for one in lambda.optional {
            // A keyword is the start of the others.
            if next < values.count, lambda.keys.isEmpty || !values[next].isKeyword {
                place.values[one.place] = values[next]
                next += 1
            } else {
                missing.append(one)
            }
        }
        if let rest = lambda.rest { place.values[rest] = .list(values[next...]) }
        if !lambda.keys.isEmpty {
            var given: Set<String> = [], index = next
            while index + 1 < values.count {
                guard case .keyword(let name) = values[index] else { throw Self.wrongCount(.closure(closure)) }
                if let one = lambda.keys[name] {
                    place.values[one.place] = values[index + 1]
                    given.insert(name)
                }
                index += 2
            }
            missing += lambda.keys.filter { !given.contains($0.key) }.values.sorted { $0.place < $1.place }
        } else if next < values.count, lambda.rest == nil {
            throw Self.wrongCount(.closure(closure))
        }
        for one in missing where one.usual == nil { place.values[one.place] = .bool(false) }
        let waiting = missing.compactMap { one in one.usual.map { SchemeNode.setLocal(0, one.place, $0) } }
        return .eval(waiting.isEmpty ? lambda.body : .sequence(waiting + [lambda.body]), place)
    }
}

extension SchemeValue {
    fileprivate var isKeyword: Bool { if case .keyword = self { true } else { false } }
}
