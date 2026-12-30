import Foundation
import PDFKit

/// PDFKit's string/range API uses UTF-16 and includes inserted whitespace. Its
/// characterBounds API numbers ink in a different order (and misses some operators).
/// Snapshot the range geometry while on the main actor, then match by position.
struct MathPageText: Sendable {
    struct Unit: Sendable {
        let value: String
        var range: NSRange
        let bounds: CGRect
    }

    let string: String
    let units: [Unit]

    @MainActor
    init?(_ page: PDFPage) {
        let string = page.string ?? ""
        guard string.utf16.count <= 65_536 else { return nil }
        self.string = string
        var position = 0
        var units = [Unit]()
        units.reserveCapacity(string.utf16.count)
        for scalar in string.unicodeScalars {
            let range = NSRange(location: position, length: scalar.utf16.count)
            position += range.length
            if scalar.properties.isWhitespace || scalar.value == 0x200B { continue }
            if scalar.properties.isVariationSelector, let last = units.last, NSMaxRange(last.range) == range.location {
                units[units.count - 1].range.length += range.length
                continue
            }
            let bounds = page.selection(for: range)?.bounds(for: page) ?? .null
            units.append(Unit(value: String(scalar), range: range, bounds: bounds))
        }
        self.units = units
    }
}

struct MathTextIndex: Sendable {
    let text: String
    let ranges: [NSRange]
    let unavailable: IndexSet
    let content: IndexSet
    let unmatched: IndexSet

    private struct Cell: Hashable {
        var x: Int
        var y: Int

        init(_ x: CGFloat, _ y: CGFloat) {
            self.x = Int(min(max(floor(x / 16), -1e6), 1e6))
            self.y = Int(min(max(floor(y / 16), -1e6), 1e6))
        }
    }

    init(_ native: MathPageText, layout: MathPage) {
        text = native.string
        let letters = layout.letters
        let grid = Dictionary(grouping: letters.indices) { i in
            let r = letters[i].bounds
            return Cell(r.midX, r.midY)
        }
        var matches = [NSRange](repeating: NSRange(location: NSNotFound, length: 0), count: letters.count)
        var costs = [CGFloat](repeating: .infinity, count: letters.count)
        var content = IndexSet()
        var unmatched = IndexSet()
        var previous: Int?
        var i = 0
        while i < native.units.count {
            let unit = native.units[i]
            let r = unit.bounds
            defer { i += 1 }
            content.insert(integersIn: unit.range.location..<NSMaxRange(unit.range))
            guard !r.isNull && !r.isInfinite, r.midX.isFinite, r.midY.isFinite else {
                unmatched.insert(integersIn: unit.range.location..<NSMaxRange(unit.range))
                continue
            }
            var best: Int?
            var cost: CGFloat = .infinity
            let sameLine = i > 0 && abs(native.units[i - 1].bounds.minY - r.minY) < 0.1 &&
                abs(native.units[i - 1].bounds.maxY - r.maxY) < 0.1
            func consider(_ id: Int) {
                if costs[id] < 0.65 { return }
                let letter = letters[id]
                let b = letter.bounds
                let em = max(3, b.height, min(r.height, 14))
                // The raw ASCII code of an encoded glyph can also name its
                // neighbor. Require real horizontal overlap for that alias.
                let same = letter.text == unit.value ||
                    (letter.original.hasPrefix(unit.value) && min(r.maxX, b.maxX) - max(r.minX, b.minX) > 0.05) ||
                    (letter.text.utf8.count > 1 && letter.text.hasPrefix(unit.value))
                // Tall PDFKit bands sometimes reach two lines below the ink.
                // Follow the last matched baseline in such a band. A ligature
                // must beat a single matching letter on the neighboring line.
                var y = r.midY
                if r.height > 1.6 * em {
                    y = sameLine ? previous.map { letters[$0].bounds.midY } ?? y : r.maxY - 0.55 * em
                }
                let dy = abs(y - b.midY)
                let dx = min(abs(r.minX - b.minX), abs(r.midX - b.midX), abs(r.maxX - b.maxX),
                             abs(r.maxX - b.minX) + 0.18 * em)
                if dx > (same ? 0.7 : 0.25) * em || dy > r.height / 2 + em * (same ? 0.55 : 0.25) { return }
                let outside = max(0, max(b.minY - r.maxY, r.minY - b.maxY))
                let distance = (dx + dy * 0.5 + outside + min(abs(r.width - b.width), em) * 0.12) / em
                let score = distance + (same ? 0 : 0.8) - (previous == id - 1 ? 0.15 : 0)
                // A rotated margin label or tall matrix band can arrive first
                // and reach into the next word. A substantially closer match
                // must be able to claim its own glyph before the error spreads.
                if score < cost && (costs[id].isInfinite || (same && score < 0.35)) { best = id; cost = score }
            }
            if let previous, previous + 1 < letters.count { consider(previous + 1) }
            if cost > 0.02 {
                let center = Cell(r.midX, r.midY)
                let radiusX = min(5, 1 + Int(min(128, r.width) / 32))
                let radiusY = min(5, 1 + Int(min(128, r.height) / 32))
                for y in (center.y - radiusY)...(center.y + radiusY) {
                    for x in (center.x - radiusX)...(center.x + radiusX) {
                        var key = center
                        key.x = x
                        key.y = y
                        guard let ids = grid[key] else { continue }
                        for id in ids.prefix(128) { consider(id) }
                    }
                }
            }
            guard let best else {
                unmatched.insert(integersIn: unit.range.location..<NSMaxRange(unit.range))
                previous = nil
                continue
            }
            var range = unit.range
            // A single PDF character may expand to multiple UTF-16 units, e.g. "ffi".
            let value = letters[best].text
            let original = letters[best].original
            if value != unit.value, value.utf8.count > 1 || original.utf8.count > unit.value.utf8.count {
                let expanded = original.hasPrefix(unit.value) && original != unit.value ? original :
                    value.decomposedStringWithCompatibilityMapping
                var joined = unit.value
                var j = i
                while joined != expanded && expanded.hasPrefix(joined) && j + 1 < native.units.count &&
                        native.units[j + 1].range.location == NSMaxRange(native.units[j].range) {
                    j += 1
                    joined += native.units[j].value
                }
                if joined == expanded && j > i {
                    range = NSUnionRange(range, native.units[j].range)
                    content.insert(integersIn: range.location..<NSMaxRange(range))
                    i = j
                }
            }
            let prior = matches[best]
            if prior.length > 0 { unmatched.insert(integersIn: prior.location..<NSMaxRange(prior)) }
            matches[best] = range
            costs[best] = cost
            previous = best
        }
        self.ranges = matches
        self.content = content
        self.unmatched = unmatched
        unavailable = IndexSet(matches.indices.filter { matches[$0].length == 0 })
    }

    @MainActor
    static func offsets(of selection: PDFSelection, on page: PDFPage) -> IndexSet {
        var offsets = IndexSet()
        for i in 0..<selection.numberOfTextRanges(on: page) {
            let range = selection.range(at: i, on: page)
            if let valid = Range(range) { offsets.insert(integersIn: valid) }
        }
        return offsets
    }

    func selectedIDs(_ offsets: IndexSet) -> IndexSet {
        IndexSet(ranges.indices.filter { id in
            let range = ranges[id]
            return range.length > 0 && offsets.intersects(integersIn: range.location..<NSMaxRange(range))
        })
    }

    func offsets(for ids: some Sequence<Int>) -> IndexSet {
        var positions = IndexSet()
        for id in ids where ranges[id].length > 0 {
            positions.insert(integersIn: ranges[id].location..<NSMaxRange(ranges[id]))
        }
        return includingWhitespace(positions)
    }

    func includingWhitespace(_ positions: IndexSet) -> IndexSet {
        var filled = positions
        // Fill only whitespace. PDFKit frequently places limits *after* unrelated lines.
        var last: Int?
        for run in positions.rangeView {
            if let last, !content.intersects(integersIn: last..<run.lowerBound) {
                filled.insert(integersIn: last..<run.lowerBound)
            }
            last = run.upperBound
        }
        return filled
    }

    func original(_ offsets: IndexSet) -> String? {
        let source = text as NSString
        var result = ""
        for run in offsets.rangeView where run.upperBound <= source.length {
            if !result.isEmpty { result += "\n" }
            result += source.substring(with: NSRange(run))
        }
        return result.isEmpty ? nil : result
    }

    @MainActor
    func selection(for ids: IndexSet, on page: PDFPage) -> PDFSelection? {
        selection(at: offsets(for: ids), on: page)
    }

    @MainActor
    func selection(at offsets: IndexSet, on page: PDFPage) -> PDFSelection? {
        var pieces = [PDFSelection]()
        for run in offsets.rangeView {
            guard var piece = page.selection(for: NSRange(run)) else { return nil }
            // PDFKit can snap a range beginning just after a missing operator
            // back to the preceding prose letter. The following line boundary
            // may yield the exact same requested ink. Verify before using it.
            if piece.numberOfTextRanges(on: page) == 1 {
                let actual = piece.range(at: 0, on: page)
                if actual.location < run.lowerBound, content.intersects(integersIn: actual.location..<run.lowerBound) {
                    let start = run.lowerBound + (run.lowerBound - actual.location)
                    if start < NSMaxRange(actual),
                       let corrected = page.selection(for: NSRange(location: start, length: NSMaxRange(actual) - start)),
                       Self.offsets(of: corrected, on: page).intersection(content) == content.intersection(IndexSet(integersIn: run)) {
                        piece = corrected
                    }
                }
            }
            pieces.append(piece)
        }
        guard let first = pieces.first else { return nil }
        if pieces.count > 1 { first.add(Array(pieces.dropFirst())) }
        return first
    }
}
