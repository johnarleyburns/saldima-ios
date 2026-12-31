// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

/// A chart of a file, drawn as lines of the page itself, so that no program has to run in it.
final class SchemeChart: SchemeThing {
    struct Series {
        let name: String
        let values: [Double?]
        let colors: [String]
        let kind: String?
    }

    static let palette = ["#257de0", "#f47230", "#00b894", "#f2a600", "#ee7fac", "#6a5acd", "#2e8b57", "#b0563f"]

    var kind = "bar", title = "", side = "", bottom = "", symbol = "", labels: [String] = [], series: [Series] = [], isStacked = false
    override var name: String { "html-chart" }

    private static func safe(_ text: String) -> String {
        text.replacing("&", with: "&amp;").replacing("<", with: "&lt;").replacing(">", with: "&gt;").replacing("\"", with: "&quot;")
    }

    private static func short(_ value: Double) -> String { String(format: "%.1f", value) }

    private func color(_ place: Int, _ point: Int = 0) -> String {
        let colors = series.indices.contains(place) ? series[place].colors : []
        let named = colors.isEmpty ? "" : colors[point % colors.count]
        let isPlain = !named.isEmpty && named.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || "#(),.% ".contains($0)) }
        return isPlain ? named : Self.palette[(series.count > 1 ? place : point) % Self.palette.count]
    }

    private var isRound: Bool { kind == "pie" || kind == "doughnut" }

    /// What each colour stands for. A chart with one row of bars needs none.
    private var legend: String {
        let names = isRound ? labels.enumerated().map { ($0.element, color(0, $0.offset)) } : series.enumerated().map { ($0.element.name, color($0.offset)) }
        guard names.count > 1 || isRound else { return "" }
        return "<p class=\"legend\">" + names.map { "<span><i style=\"background:\($0.1)\"></i> \(Self.safe($0.0))</span> " }.joined() + "</p>\n"
    }

    var drawn: String {
        let head = title.isEmpty ? "" : "<h3>\(Self.safe(title))</h3>\n"
        return "<div class=\"chart\">\(head)\(isRound ? round : bars)\(legend)</div>\n"
    }

    private var round: String {
        let values = (series.first?.values ?? []).map { max($0 ?? 0, 0) }, all = values.reduce(0, +)
        guard all > 0 else { return "" }
        var out = "<svg viewBox=\"0 0 200 200\" role=\"img\" aria-label=\"\(Self.safe(title))\">", start = 0.0
        for (place, value) in values.enumerated() where value > 0 {
            let part = value / all, end = start + part
            func point(_ turn: Double) -> String { "\(Self.short(100 + 90 * sin(turn * 2 * .pi))) \(Self.short(100 - 90 * cos(turn * 2 * .pi)))" }
            out += part > 0.9999
                ? "<circle cx=\"100\" cy=\"100\" r=\"90\" fill=\"\(color(0, place))\"/>"
                : "<path d=\"M100 100 L\(point(start)) A90 90 0 \(part > 0.5 ? 1 : 0) 1 \(point(end)) Z\" fill=\"\(color(0, place))\" stroke=\"#fff\"/>"
            start = end
        }
        return out + "</svg>\n"
    }

    /// Bars and lines, with one scale for all.
    private var bars: String {
        let count = max(labels.count, series.map(\.values.count).max() ?? 0)
        guard count > 0 else { return "" }
        let (width, height, left, top) = (600.0, 300.0, 70.0, 10.0), wide = (width - left - 10) / Double(count), tall = height - top - 40
        var highest = 0.0, lowest = 0.0
        for point in 0..<count {
            let values = series.map { $0.values.indices.contains(point) ? $0.values[point] ?? 0 : 0 }
            highest = max(highest, isStacked ? values.filter { $0 > 0 }.reduce(0, +) : values.max() ?? 0)
            lowest = min(lowest, isStacked ? values.filter { $0 < 0 }.reduce(0, +) : values.min() ?? 0)
        }
        if highest == lowest { highest = 1 }
        // Steps of 1, 2 or 5 with zeros.
        let rough = (highest - lowest) / 5, ten = pow(10, floor(log10(rough))), step = [1, 2, 5, 10].map { $0 * ten }.first { $0 >= rough } ?? 10 * ten
        (highest, lowest) = (ceil(highest / step) * step, floor(lowest / step) * step)
        func y(_ value: Double) -> Double { top + tall * (highest - value) / (highest - lowest) }
        var out = "<svg viewBox=\"0 0 600 300\" role=\"img\" aria-label=\"\(Self.safe(title))\">", line = lowest
        while line <= highest + step / 2 {
            let places = step < 1 ? 2 : 0
            out += "<line x1=\"\(left)\" x2=\"590\" y1=\"\(Self.short(y(line)))\" y2=\"\(Self.short(y(line)))\" stroke=\"#8884\"/>"
            out += "<text x=\"\(left - 6)\" y=\"\(Self.short(y(line) + 4))\" text-anchor=\"end\">\(Self.safe(symbol))\(String(format: "%.\(places)f", line))</text>"
            line += step
        }
        let columns = series.enumerated().filter { ($0.element.kind ?? kind) != "line" }
        for point in 0..<count {
            var (up, down) = (0.0, 0.0)
            for (order, one) in columns.enumerated() {
                guard one.element.values.indices.contains(point), let value = one.element.values[point] else { continue }
                let from = isStacked ? (value >= 0 ? up : down) : 0
                if value >= 0 { up += value } else { down += value }
                let bar = wide * 0.8 / Double(isStacked ? 1 : max(columns.count, 1)), x = left + wide * (Double(point) + 0.1) + (isStacked ? 0 : bar * Double(order))
                let (high, low) = (y(max(from, from + value)), y(min(from, from + value)))
                out += "<rect x=\"\(Self.short(x))\" y=\"\(Self.short(high))\" width=\"\(Self.short(max(bar - 1, 0.5)))\" height=\"\(Self.short(low - high))\" fill=\"\(color(one.offset, series.count > 1 ? 0 : point))\"/>"
            }
        }
        for (place, one) in series.enumerated() where (one.kind ?? kind) == "line" {
            let points = one.values.enumerated().compactMap { point in point.element.map { "\(Self.short(left + wide * (Double(point.offset) + 0.5))),\(Self.short(y($0)))" } }
            out += "<polyline points=\"\(points.joined(separator: " "))\" fill=\"none\" stroke=\"\(color(place))\" stroke-width=\"2\"/>"
        }
        let every = max(1, (count + 7) / 8)
        for (place, label) in labels.enumerated() where place.isMultiple(of: every) {
            out += "<text x=\"\(Self.short(left + wide * (Double(place) + 0.5)))\" y=\"\(height - 14)\" text-anchor=\"middle\">\(Self.safe(label))</text>"
        }
        return out + "</svg>\n"
    }
}
