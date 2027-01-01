// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

/// An amount of something: five dollars.
final class SchemeMonetary: SchemeThing {
    let commodity: SchemeValue
    let amount: SchemeValue
    init(_ commodity: SchemeValue, _ amount: SchemeValue) { (self.commodity, self.amount) = (commodity, amount) }
    override var name: String { "gnc-monetary \(amount.written)" }
    override func isSame(_ other: SchemeThing) -> Bool { (other as? SchemeMonetary).map { commodity.isEqual($0.commodity) && amount.isEqual($0.amount) } ?? false }
    override var hash: Int { amount.hash(.equal) }

    var isNegative: Bool { (try? SchemeNumbers.compare(amount, .int(0), "")) == -1 }
}

/// How the tags of a part look: "td" with align="right".
final class SchemeStyle: SchemeThing {
    struct Look {
        var tag: String?
        var attributes: [(name: String, value: String)] = []

        mutating func set(_ name: String, _ value: String) {
            if let place = attributes.firstIndex(where: { $0.name == name }) { attributes[place].value = value } else { attributes.append((name, value)) }
        }
    }

    var looks: [String: Look] = [:]
    override var name: String { "html-style" }

    /// 'attribute (list "align" "right") 'tag "th" …
    func set(_ markup: String, _ values: ArraySlice<SchemeValue>) {
        var look = looks[markup] ?? Look(), rest = values
        if case .thing(let other)? = rest.first, let given = (other as? SchemeStyle)?.looks[""] { look = given }
        while rest.count > 1, let key = rest.popFirst(), let value = rest.popFirst() {
            switch key.displayed {
            case "attribute":
                let pair = value.array ?? []
                if let name = pair.first { look.set(name.displayed, pair.count > 1 ? pair[1].displayed : "") }
            case "tag": look.tag = value.array?.first?.displayed ?? value.displayed
            default: break
            }
        }
        looks[markup] = look
    }
}

final class SchemeDocument: SchemeThing {
    var title = "", headline: String?, styleText = "", exportString = SchemeValue.bool(false)
    var objects: [SchemeValue] = []
    let style = SchemeStyle()
    override var name: String { "html-document" }
}

/// Text, and what is in a tag.
final class SchemeText: SchemeThing {
    /// Nil for no tag at all.
    var tag: String?
    var attributes: [(name: String, value: String)] = []
    var body: [SchemeValue]
    var end = "</"
    let style = SchemeStyle()

    init(_ tag: String?, _ body: [SchemeValue]) { (self.tag, self.body) = (tag, body) }
    override var name: String { "html-text" }
}

final class SchemeCell: SchemeThing {
    var rows: SchemeValue
    var columns: SchemeValue
    var tag: String
    var data: [SchemeValue]
    let style = SchemeStyle()

    init(_ rows: SchemeValue, _ columns: SchemeValue, _ tag: String, _ data: [SchemeValue]) { (self.rows, self.columns, self.tag, self.data) = (rows, columns, tag, data) }
    override var name: String { "html-table-cell" }
}

final class SchemeGrid: SchemeThing {
    struct Row {
        var cells: [SchemeValue?] = []
        var markup = "tr"
        var style: SchemeStyle?
        /// One that was only passed over on the way to a later one.
        var isThere = true
    }

    var caption: SchemeValue?
    var heads: [[SchemeValue]] = []
    var rows: [Row] = []
    var columns: [Int: SchemeStyle] = [:]
    var headStyle = SchemeStyle()
    let style = SchemeStyle()
    override var name: String { "html-table" }
    var width: Int { max(rows.map(\.cells.count).max() ?? 0, heads.map(\.count).max() ?? 0) }
}

/// Makes a page of HTML out of the parts, the way GnuCash's usual style sheet does.
struct SchemePainter {
    private var styles: [SchemeStyle] = []
    private static let cells = ["number-cell", "total-number-cell", "total-label-cell", "text-cell", "date-cell", "anchor-cell", "centered-label-cell"]
    private static let heads = ["number-header", "column-heading-left", "column-heading-center", "column-heading-right"]
    private static let rows = ["alternate-row", "primary-subheading", "secondary-subheading", "grand-total"]

    /// The tag of a markup, and everything it has.
    private func look(_ markup: String) -> SchemeStyle.Look {
        var look = SchemeStyle.Look()
        let plain = markup.hasSuffix("-neg") ? String(markup.dropLast(4)) : markup, isNegative = plain != markup
        if Self.cells.contains(plain) || Self.heads.contains(plain) {
            look.tag = Self.cells.contains(plain) ? "td" : "th"
            look.set("class", plain + (isNegative ? " neg" : ""))
        } else if Self.rows.contains(plain) {
            look.tag = "tr"
            look.set("bgcolor", "#ffffff")
        } else if plain == "normal-row" {
            look.tag = "tr"
        } else if plain == "table" {
            for (name, value) in [("cellspacing", "0.0"), ("cellpadding", "4.0"), ("border", "0.0")] { look.set(name, value) }
        } else if plain == "body" {
            look.set("bgcolor", "#ffffff")
        }
        for style in styles {
            guard let own = style.looks[markup] ?? (isNegative ? style.looks[plain] : nil) else { continue }
            if let tag = own.tag { look.tag = tag }
            for one in own.attributes { look.set(one.name, one.value) }
        }
        if look.tag == nil { look.tag = plain }
        return look
    }

    private func open(_ markup: String, _ more: [(name: String, value: String)] = []) -> String {
        var look = look(markup)
        for one in more { look.set(one.name, one.value) }
        return "<" + (look.tag ?? markup) + Self.text(look.attributes) + ">"
    }

    /// A value has its quotation marks written out, so that none can end early.
    private static func text(_ attributes: [(name: String, value: String)]) -> String {
        attributes.map { " \($0.name)=\"\($0.value.replacing("\"", with: "&quot;"))\"" }.joined()
    }

    private func close(_ markup: String) -> String { "</\(look(markup).tag ?? markup)>\n" }

    private func with(_ added: SchemeStyle?...) -> SchemePainter {
        var new = self
        new.styles += added.compactMap(\.self)
        return new
    }

    // MARK: Parts

    func paint(_ value: SchemeValue) throws -> String {
        switch value {
        case .string(let text): return text.text
        case .bool: return "<boolean> " + value.displayed
        case .int, .exact, .real:
            if case .real(let real) = value, !real.isFinite { return value.displayed }
            let (isMinus, text) = try SchemeLibrary.digits(value, places: 2, isFixed: true)
            return (isMinus ? "-" : "") + text
        case .thing(let thing):
            switch thing {
            case let text as SchemeText: return try paint(text)
            case let table as SchemeGrid: return try paint(table)
            case let cell as SchemeCell: return try paint(cell)
            case let chart as SchemeChart: return chart.drawn
            case let money as SchemeMonetary: return try SchemeLibrary.text(money.amount, SchemeLibrary.maybe(money.commodity, SchemeCommodity.self), isFixed: true)
            default: return "<generic> " + value.displayed
            }
        default: return "<generic> " + value.displayed
        }
    }

    private func paint(_ text: SchemeText) throws -> String {
        let inner = with(text.style), body = try text.body.map(inner.paint).joined()
        guard let tag = text.tag else { return body }
        if text.end == "/>" { return "<\(tag)\(Self.text(text.attributes)) />" }
        return inner.open(tag, text.attributes) + body + (text.end.isEmpty ? "" : inner.close(tag))
    }

    private func paint(_ cell: SchemeCell) throws -> String {
        var markup = cell.tag
        if !["td", "th"].contains(markup), cell.data.count == 1 {
            let isNegative = switch cell.data[0] {
            case .int, .exact, .real: try SchemeNumbers.compare(cell.data[0], .int(0), "cell") == -1
            case .thing(let thing): (thing as? SchemeMonetary)?.isNegative ?? false
            default: false
            }
            if isNegative { markup += "-neg" }
        }
        let inner = with(cell.style)
        return try inner.open(markup, [("rowspan", cell.rows.displayed), ("colspan", cell.columns.displayed)]) + cell.data.map(inner.paint).joined() + inner.close(markup)
    }

    /// What stands in a table without being a cell gets one.
    private func place(_ value: SchemeValue?, _ tag: String) throws -> String {
        guard let value, value.isTrue else { return open(tag) + " " + close(tag) }
        if case .thing(let thing) = value, let cell = thing as? SchemeCell { return try paint(cell) }
        return try open(tag) + paint(value) + close(tag)
    }

    private func paint(_ table: SchemeGrid) throws -> String {
        let whole = with(table.style)
        var out = whole.open("table")
        if let caption = table.caption, caption.isTrue { out += try whole.open("caption") + whole.paint(caption) + whole.close("caption") }
        if !table.heads.isEmpty {
            let heads = whole.with(table.headStyle)
            out += heads.open("thead")
            for row in table.heads {
                out += try heads.open("tr") + row.enumerated().map { try heads.with(table.columns[$0.offset]).place($0.element, "th") }.joined() + heads.close("tr")
            }
            out += heads.close("thead")
        }
        out += whole.open("tbody")
        for row in table.rows {
            let line = whole.with(row.style)
            out += line.open(row.markup)
            if row.isThere { out += try row.cells.enumerated().map { try line.with(table.columns[$0.offset]).place($0.element, "td") }.joined() }
            out += line.close(row.markup)
        }
        return out + whole.close("tbody") + whole.close("table")
    }

    // MARK: The page

    /// Everything between <body> and </body>, and what the file says about its own looks.
    func body(_ document: SchemeDocument) throws -> String {
        let inner = with(document.style), headline = document.headline ?? document.title
        return try (headline.isEmpty ? "" : "<h3>\(headline)</h3>\n") + document.objects.map(inner.paint).joined()
    }
}

struct SchemePages {
    let desk: SchemeDesk
    let machine: SchemeMachine

    func add() {
        money()
        documents()
        texts()
        tables()
        charts()
    }

    private func money() {
        machine.define("gnc:make-gnc-monetary", 2, 2) { values, _ in
            guard SchemeNumbers.isNumber(values[1]) else { throw SchemeError.wrongType("gnc:make-gnc-monetary", values[1]) }
            return .thing(SchemeMonetary(values[0], values[1]))
        }
        machine.define("gnc:gnc-monetary?", 1, 1) { values, _ in .bool(SchemeLibrary.maybe(values[0], SchemeMonetary.self) != nil) }
        machine.define("gnc:gnc-monetary-commodity", 1, 1) { values, _ in try SchemeLibrary.thing(values[0], SchemeMonetary.self, "gnc:gnc-monetary-commodity").commodity }
        machine.define("gnc:gnc-monetary-amount", 1, 1) { values, _ in try SchemeLibrary.thing(values[0], SchemeMonetary.self, "gnc:gnc-monetary-amount").amount }
    }

    private func documents() {
        func document(_ value: SchemeValue, _ name: String) throws -> SchemeDocument { try SchemeLibrary.thing(value, SchemeDocument.self, name) }
        machine.define("gnc:make-html-document", 0, 0) { _, _ in .thing(SchemeDocument()) }
        machine.define("gnc:html-document?", 1, 1) { values, _ in .bool(SchemeLibrary.maybe(values[0], SchemeDocument.self) != nil) }
        let setters: [(String, (SchemeDocument, SchemeValue) -> Void)] = [
            ("title!", { $0.title = $1.isTrue ? $1.displayed : "" }), ("headline!", { $0.headline = $1.isTrue ? $1.displayed : nil }), ("style-text!", { $0.styleText = $1.isTrue ? $1.displayed : "" }),
            ("objects!", { $0.objects = $1.array ?? [] }), ("style-sheet!", { _, _ in }), ("export-string", { $0.exportString = $1 }), ("export-error", { _, _ in }),
        ]
        for (name, set) in setters {
            machine.define("gnc:html-document-set-" + name, 2, 2) { values, _ in
                set(try document(values[0], "gnc:html-document-set-" + name), values[1])
                return .unspecified
            }
        }
        let getters: [(String, (SchemeDocument) -> SchemeValue)] = [
            ("title", { .text($0.title) }), ("headline", { $0.headline.map(SchemeValue.text) ?? .bool(false) }), ("objects", { .list($0.objects) }), ("style-text", { .text($0.styleText) }), ("export-string", { $0.exportString }),
        ]
        for (name, part) in getters { machine.define("gnc:html-document-" + name, 1, 1) { values, _ in part(try document(values[0], "gnc:html-document-" + name)) } }
        machine.define("gnc:html-document-add-object!", 2, 2) { values, _ in
            try document(values[0], "gnc:html-document-add-object!").objects.append(values[1])
            return .unspecified
        }
        machine.define("gnc:html-document-append-objects!", 2, 2) { values, _ in
            try document(values[0], "gnc:html-document-append-objects!").objects += SchemeBuiltins.array(values[1], "gnc:html-document-append-objects!")
            return .unspecified
        }
        machine.define("gnc:html-document-set-style!", 2, nil) { values, _ in
            try document(values[0], "gnc:html-document-set-style!").style.set(values[1].displayed, values.dropFirst(2))
            return .unspecified
        }
        machine.define("gnc:html-document-render", 1, 2) { values, _ in .text(try SchemePainter().body(document(values[0], "gnc:html-document-render"))) }
        machine.define("gnc:make-html-markup-style-info", 0, nil) { values, _ in
            let style = SchemeStyle()
            style.set("", values[...])
            return .thing(style)
        }
    }

    // MARK: Text

    private func texts() {
        func text(_ value: SchemeValue, _ name: String) throws -> SchemeText { try SchemeLibrary.thing(value, SchemeText.self, name) }
        machine.define("gnc:make-html-text", 0, nil) { values, _ in .thing(SchemeText(nil, values)) }
        machine.define("gnc:html-text?", 1, 1) { values, _ in .bool(SchemeLibrary.maybe(values[0], SchemeText.self) != nil) }
        machine.define("gnc:html-text-append!", 1, nil) { values, _ in
            try text(values[0], "gnc:html-text-append!").body += values.dropFirst()
            return .unspecified
        }
        machine.define("gnc:html-text-body", 1, 1) { values, _ in .list(try text(values[0], "gnc:html-text-body").body) }
        machine.define("gnc:html-text-set-body!", 1, nil) { values, _ in
            try text(values[0], "gnc:html-text-set-body!").body = Array(values.dropFirst())
            return .unspecified
        }
        machine.define("gnc:html-text-set-style!", 2, nil) { values, _ in
            try text(values[0], "gnc:html-text-set-style!").style.set(values[1].displayed, values.dropFirst(2))
            return .unspecified
        }
        for tag in ["p", "b", "i", "em", "tt", "h1", "h2", "h3"] { machine.define("gnc:html-markup-" + tag, 0, nil) { values, _ in .thing(SchemeText(tag, values)) } }
        for tag in ["br", "hr"] {
            machine.define("gnc:html-markup-" + tag, 0, 0) { _, _ in
                let made = SchemeText(tag, [])
                made.end = "/>"
                return .thing(made)
            }
        }
        for tag in ["ul", "ol"] {
            machine.define("gnc:html-markup-" + tag, 1, 1) { values, _ in
                .thing(SchemeText(tag, try SchemeBuiltins.array(values[0], "gnc:html-markup-" + tag).map { .thing(SchemeText("li", [$0])) }))
            }
        }
        machine.define("gnc:html-markup-anchor", 1, nil) { values, _ in
            let made = SchemeText("a", Array(values.dropFirst()))
            made.attributes = [("href", values[0].displayed)]
            return .thing(made)
        }
        /// ("width" "5") or (("width" "5") …)
        func attributes(_ values: some Sequence<SchemeValue>) -> [(name: String, value: String)] {
            values.compactMap { one in
                let pair = one.array ?? []
                return pair.count > 1 ? (pair[0].displayed, pair[1].displayed) : nil
            }
        }
        machine.define("gnc:html-markup-img", 1, nil) { values, _ in
            let made = SchemeText("img", [])
            (made.end, made.attributes) = ("/>", [("src", values[0].displayed)] + attributes(values.dropFirst()))
            return .thing(made)
        }
        machine.define("gnc:html-markup", 1, nil) { values, _ in .thing(SchemeText(values[0].displayed, Array(values.dropFirst()))) }
        for (name, end) in [("gnc:html-markup/no-end", ""), ("gnc:html-markup/open-tag-only", "/>")] {
            machine.define(name, 1, nil) { values, _ in
                let made = SchemeText(values[0].displayed, Array(values.dropFirst()))
                made.end = end
                return .thing(made)
            }
        }
        for (name, end) in [("gnc:html-markup/attr", "</"), ("gnc:html-markup/attr/no-end", "")] {
            machine.define(name, 2, nil) { values, _ in
                let made = SchemeText(values[0].displayed, Array(values.dropFirst(2))), given = values[1].array ?? []
                // "class=\"x\"", or lists of two.
                made.end = end
                made.attributes = attributes(given.first?.array == nil ? [values[1]] : given)
                return .thing(made)
            }
        }
        machine.define("gnc:html-markup/format", 1, nil) { values, _ in
            var parts: [SchemeValue] = [], rest = values.dropFirst()
            for (place, piece) in try SchemeBuiltins.string(values[0], "gnc:html-markup/format").text.replacing("~A", with: "~a").split(separator: "~a", omittingEmptySubsequences: false).enumerated() {
                if place > 0, let next = rest.popFirst() { parts.append(next) }
                parts.append(.text(String(piece)))
            }
            return .thing(SchemeText(nil, parts))
        }
        for tag in ["div", "span"] {
            machine.define("gnc:make-html-" + tag, 0, nil) { values, _ in
                let made = SchemeText(tag, values)
                made.attributes = [("class", "")]
                return .thing(made)
            }
            machine.define("gnc:make-html-\(tag)/markup", 1, nil) { values, _ in
                let made = SchemeText(tag, Array(values.dropFirst()))
                made.attributes = [("class", values[0].displayed)]
                return .thing(made)
            }
        }
        machine.define("gnc:html-string-sanitize", 1, 1) { values, _ in
            .text(try SchemeBuiltins.string(values[0], "gnc:html-string-sanitize").text.replacing("&", with: "&amp;").replacing("<", with: "&lt;").replacing(">", with: "&gt;"))
        }
        for (name, part) in [("gnc:default-html-string-renderer", 0), ("gnc:default-html-number-renderer", 0), ("gnc:default-html-gnc-monetary-renderer", 0)] {
            machine.define(name, 1, 2) { values, _ in .text(try SchemePainter().paint(values[part])) }
        }
        machine.define("%paint", 1, 1) { values, _ in .text(try SchemePainter().paint(values[0])) }
    }

    // MARK: Tables

    private func tables() {
        func table(_ value: SchemeValue, _ name: String) throws -> SchemeGrid { try SchemeLibrary.thing(value, SchemeGrid.self, name) }
        func cell(_ value: SchemeValue, _ name: String) throws -> SchemeCell { try SchemeLibrary.thing(value, SchemeCell.self, name) }
        let one = SchemeValue.int(1)
        machine.define("gnc:make-html-table-cell", 0, nil) { values, _ in .thing(SchemeCell(one, one, "td", values)) }
        machine.define("gnc:make-html-table-cell/markup", 1, nil) { values, _ in .thing(SchemeCell(one, one, values[0].displayed, Array(values.dropFirst()))) }
        machine.define("gnc:make-html-table-cell/size", 2, nil) { values, _ in .thing(SchemeCell(values[0], values[1], "td", Array(values.dropFirst(2)))) }
        machine.define("gnc:make-html-table-cell/size/markup", 3, nil) { values, _ in .thing(SchemeCell(values[0], values[1], values[2].displayed, Array(values.dropFirst(3)))) }
        machine.define("gnc:make-html-table-cell/min-width", 1, nil) { values, _ in
            let made = SchemeCell(one, one, "td", Array(values.dropFirst()))
            made.style.set("td", [.symbol(machine.symbols["attribute"]), .list(.text("style"), .text("min-width:\(values[0].displayed)px"))])
            return .thing(made)
        }
        machine.define("gnc:make-html-table-header-cell", 0, nil) { values, _ in .thing(SchemeCell(one, one, "th", values)) }
        machine.define("gnc:make-html-table-header-cell/markup", 1, nil) { values, _ in .thing(SchemeCell(one, one, values[0].displayed, Array(values.dropFirst()))) }
        machine.define("gnc:make-html-table-header-cell/size", 2, nil) { values, _ in .thing(SchemeCell(values[0], values[1], "th", Array(values.dropFirst(2)))) }
        machine.define("gnc:html-table-cell?", 1, 1) { values, _ in .bool(SchemeLibrary.maybe(values[0], SchemeCell.self) != nil) }
        let getters: [(String, (SchemeCell) -> SchemeValue)] = [("rowspan", \.rows), ("colspan", \.columns), ("tag", { .text($0.tag) }), ("data", { .list($0.data) })]
        for (name, part) in getters { machine.define("gnc:html-table-cell-" + name, 1, 1) { values, _ in part(try cell(values[0], "gnc:html-table-cell-" + name)) } }
        let setters: [(String, (SchemeCell, SchemeValue) -> Void)] = [("rowspan!", { $0.rows = $1 }), ("colspan!", { $0.columns = $1 }), ("tag!", { $0.tag = $1.displayed })]
        for (name, set) in setters {
            machine.define("gnc:html-table-cell-set-" + name, 2, 2) { values, _ in
                set(try cell(values[0], "gnc:html-table-cell-set-" + name), values[1])
                return .unspecified
            }
        }
        machine.define("gnc:html-table-cell-append-objects!", 1, nil) { values, _ in
            try cell(values[0], "gnc:html-table-cell-append-objects!").data += values.dropFirst()
            return .unspecified
        }
        machine.define("gnc:html-table-cell-set-style!", 2, nil) { values, _ in
            try cell(values[0], "gnc:html-table-cell-set-style!").style.set(values[1].displayed, values.dropFirst(2))
            return .unspecified
        }

        machine.define("gnc:make-html-table", 0, 0) { _, _ in .thing(SchemeGrid()) }
        machine.define("gnc:html-table?", 1, 1) { values, _ in .bool(SchemeLibrary.maybe(values[0], SchemeGrid.self) != nil) }
        machine.define("gnc:html-table-num-rows", 1, 1) { values, _ in .int(try table(values[0], "gnc:html-table-num-rows").rows.count) }
        machine.define("gnc:html-table-num-columns", 1, 1) { values, _ in .int(try table(values[0], "gnc:html-table-num-columns").width) }
        machine.define("gnc:html-table-caption", 1, 1) { values, _ in try table(values[0], "gnc:html-table-caption").caption ?? .bool(false) }
        machine.define("gnc:html-table-set-caption!", 2, 2) { values, _ in
            try table(values[0], "gnc:html-table-set-caption!").caption = values[1]
            return .unspecified
        }
        machine.define("gnc:html-table-set-col-headers!", 2, 2) { values, _ in
            try table(values[0], "gnc:html-table-set-col-headers!").heads = [SchemeBuiltins.array(values[1], "gnc:html-table-set-col-headers!")]
            return .unspecified
        }
        machine.define("gnc:html-table-set-multirow-col-headers!", 2, 2) { values, _ in
            try table(values[0], "gnc:html-table-set-multirow-col-headers!").heads = SchemeBuiltins.array(values[1], "headers").map { try SchemeBuiltins.array($0, "headers") }
            return .unspecified
        }
        func cells(_ value: SchemeValue) -> [SchemeValue?] { value.array ?? [value] }
        for (name, isFirst) in [("gnc:html-table-append-row!", false), ("gnc:html-table-prepend-row!", true)] {
            machine.define(name, 2, 2) { values, _ in
                let table = try table(values[0], name)
                table.rows.insert(.init(cells: cells(values[1])), at: isFirst ? 0 : table.rows.count)
                return .int(table.rows.count)
            }
        }
        for (name, isFirst) in [("gnc:html-table-append-row/markup!", false), ("gnc:html-table-prepend-row/markup!", true)] {
            machine.define(name, 3, 3) { values, _ in
                let table = try table(values[0], name)
                table.rows.insert(.init(cells: cells(values[2]), markup: values[1].displayed), at: isFirst ? 0 : table.rows.count)
                return .unspecified
            }
        }
        func row(_ table: SchemeGrid, _ value: SchemeValue, _ name: String) throws -> Int {
            let place = try SchemeBuiltins.int(value, name)
            guard (0..<1_000_000).contains(place) else { throw SchemeError.range(name, value) }
            while table.rows.count <= place { table.rows.append(.init(isThere: false)) }
            return place
        }
        func put(_ table: SchemeGrid, _ line: SchemeValue, _ column: SchemeValue, _ made: SchemeValue, _ name: String) throws {
            let place = try row(table, line, name), column = try SchemeBuiltins.int(column, name)
            guard (0..<10_000).contains(column) else { throw SchemeError.range(name, .int(column)) }
            while table.rows[place].cells.count <= column { table.rows[place].cells.append(nil) }
            table.rows[place].cells[column] = made
            table.rows[place].isThere = true
        }
        machine.define("gnc:html-table-set-cell!", 3, nil) { values, _ in
            let data = Array(values.dropFirst(3))
            let made: SchemeValue = if data.count == 1, SchemeLibrary.maybe(data[0], SchemeCell.self) != nil { data[0] } else { .thing(SchemeCell(one, one, "td", data)) }
            try put(table(values[0], "gnc:html-table-set-cell!"), values[1], values[2], made, "gnc:html-table-set-cell!")
            return .unspecified
        }
        machine.define("gnc:html-table-set-cell/tag!", 4, nil) { values, _ in
            try put(table(values[0], "gnc:html-table-set-cell/tag!"), values[1], values[2], .thing(SchemeCell(one, one, values[3].displayed, Array(values.dropFirst(4)))), "gnc:html-table-set-cell/tag!")
            return .unspecified
        }
        machine.define("gnc:html-table-get-cell", 3, 3) { values, _ in
            let table = try table(values[0], "gnc:html-table-get-cell"), row = try SchemeBuiltins.int(values[1], "gnc:html-table-get-cell"), column = try SchemeBuiltins.int(values[2], "gnc:html-table-get-cell")
            guard table.rows.indices.contains(row), table.rows[row].cells.indices.contains(column) else { return .bool(false) }
            return table.rows[row].cells[column] ?? .bool(false)
        }
        machine.define("gnc:html-table-append-ruler!", 2, 2) { values, _ in
            let line = SchemeText("hr", [])
            line.end = "/>"
            try table(values[0], "gnc:html-table-append-ruler!").rows.append(.init(cells: [.thing(SchemeCell(one, values[1], "td", [.thing(line)]))]))
            return .unspecified
        }
        machine.define("gnc:html-table-set-style!", 2, nil) { values, _ in
            try table(values[0], "gnc:html-table-set-style!").style.set(values[1].displayed, values.dropFirst(2))
            return .unspecified
        }
        machine.define("gnc:html-table-set-col-headers-style!", 2, nil) { values, _ in
            try table(values[0], "gnc:html-table-set-col-headers-style!").headStyle.set(values[1].displayed, values.dropFirst(2))
            return .unspecified
        }
        machine.define("gnc:html-table-set-col-style!", 3, nil) { values, _ in
            let table = try table(values[0], "gnc:html-table-set-col-style!"), column = try SchemeBuiltins.int(values[1], "column"), style = table.columns[column] ?? SchemeStyle()
            style.set(values[2].displayed, values.dropFirst(3))
            table.columns[column] = style
            return .unspecified
        }
        func look(_ table: SchemeGrid, _ place: Int, _ values: ArraySlice<SchemeValue>) {
            let style = table.rows[place].style ?? SchemeStyle()
            if let markup = values.first { style.set(markup.displayed, values.dropFirst()) }
            table.rows[place].style = style
        }
        machine.define("gnc:html-table-set-row-style!", 3, nil) { values, _ in
            let table = try table(values[0], "gnc:html-table-set-row-style!")
            look(table, try row(table, values[1], "gnc:html-table-set-row-style!"), values.dropFirst(2))
            return .unspecified
        }
        machine.define("gnc:html-table-set-last-row-style!", 2, nil) { values, _ in
            let table = try table(values[0], "gnc:html-table-set-last-row-style!")
            if !table.rows.isEmpty { look(table, table.rows.count - 1, values.dropFirst()) }
            return .unspecified
        }
        machine.define("gnc:html-table-set-row-markup!", 3, 3) { values, _ in
            let table = try table(values[0], "gnc:html-table-set-row-markup!"), place = try row(table, values[1], "gnc:html-table-set-row-markup!")
            table.rows[place].markup = values[2].displayed
            return .unspecified
        }
    }

    // MARK: Charts

    private func charts() {
        func chart(_ value: SchemeValue, _ name: String) throws -> SchemeChart { try SchemeLibrary.thing(value, SchemeChart.self, name) }
        machine.define("gnc:make-html-chart", 0, 0) { _, _ in .thing(SchemeChart()) }
        machine.define("gnc:html-chart?", 1, 1) { values, _ in .bool(SchemeLibrary.maybe(values[0], SchemeChart.self) != nil) }
        func words(_ value: SchemeValue) -> [String] { (value.array ?? [value]).filter(\.isTrue).map(\.displayed) }
        let setters: [(String, (SchemeChart, SchemeValue) -> Void)] = [
            ("type!", { $0.kind = $1.displayed }), ("title!", { $0.title = words($1).joined(separator: ", ") }), ("data-labels!", { $0.labels = ($1.array ?? []).map(\.displayed) }),
            ("stacking?!", { $0.isStacked = $1.isTrue }), ("y-axis-label!", { $0.side = words($1).joined() }), ("x-axis-label!", { $0.bottom = words($1).joined() }),
            ("currency-symbol!", { $0.symbol = words($1).joined() }), ("width!", { _, _ in }), ("height!", { _, _ in }), ("format-style!", { _, _ in }), ("grid?!", { _, _ in }), ("currency-iso!", { _, _ in }),
            ("axes-display!", { _, _ in }), ("custom-x-axis-ticks?!", { _, _ in }), ("custom-y-axis-ticks?!", { _, _ in }), ("x-axis-type!", { _, _ in }),
        ]
        for (name, set) in setters {
            machine.define("gnc:html-chart-set-" + name, 2, 2) { values, _ in
                set(try chart(values[0], "gnc:html-chart-set-" + name), values[1])
                return .unspecified
            }
        }
        machine.define("gnc:html-chart-set!", 3, 3) { _, _ in .unspecified }
        machine.define("gnc:html-chart-clear-data-series!", 1, 1) { values, _ in
            try chart(values[0], "gnc:html-chart-clear-data-series!").series = []
            return .unspecified
        }
        machine.define("gnc:html-chart-add-data-series!", 4, nil) { values, _ in
            let numbers = (values[2].array ?? []).map { one in
                let plain = SchemeLibrary.maybe(one, SchemeMonetary.self)?.amount ?? one
                return (try? SchemeNumbers.real(plain, "chart")).flatMap { $0.isFinite ? $0 : nil }
            }
            let colors = (values[3].array ?? [values[3]]).map { $0.isTrue ? $0.displayed : "" }
            var kind: String?, rest = values.dropFirst(4)
            while rest.count > 1, let key = rest.popFirst(), let value = rest.popFirst() { if key.displayed == "type" { kind = value.displayed } }
            try chart(values[0], "gnc:html-chart-add-data-series!").series.append(.init(name: values[1].displayed, values: numbers, colors: colors, kind: kind))
            return .unspecified
        }
        machine.define("gnc:assign-colors", 1, 1) { values, _ in
            .list((0..<max(0, try SchemeBuiltins.int(values[0], "gnc:assign-colors"))).map { .text(SchemeChart.palette[$0 % SchemeChart.palette.count]) })
        }
    }
}
