import Foundation

extension MathParser {
    private static let limitNames: Set<String> = [
        "lim", "limsup", "liminf", "sup", "inf", "max", "min", "arg", "argmax", "argmin", "det",
        "gcd", "Pr", "plim", "ess", "esssup", "essinf", "colim"
    ]

    /// Collect up to three centered rows. A label on a neighboring operator may touch this
    /// one, but it cannot change the center of a TeX limit.
    func label(on op: MathBox, above: Bool, excluding skip: Set<MathBox>, reach: CGFloat = 0.42,
               whole: Bool = false) throws -> [MathBox] {
        let size = op.size
        var result: [MathBox] = []
        var edge = above ? op.top : op.bottom
        for _ in 0..<3 {
            func gap(_ b: MathBox) -> CGFloat {
                let flat = result.isEmpty && !b.centered
                return above ? (flat ? min(b.bottom, b.y - 0.25 * b.size) : b.bottom) - edge :
                    edge - (flat ? max(b.top, b.y + 0.75 * b.size) : b.top)
            }
            let near = boxes.filter { b in
                b.size < size * 0.85 && abs(b.bounds.midY - edge) < 2.2 * size &&
                !skip.contains(b) && !result.contains(b) && !MathSymbols.large.contains(b.char)
            }
            let seeds = near.filter { b in
                guard b.right > op.left, b.left < op.right, gap(b) > -0.25 * size,
                      gap(b) < (result.isEmpty ? reach : 0.42) * size else { return false }
                return !boxes.contains { other in
                    other.left < b.right && other.right > b.left && MathSymbols.large.contains(other.char) &&
                    (above ? other.bottom >= op.top && other.bottom - b.top < gap(b) :
                        other.top <= op.bottom && b.bottom - other.top < gap(b))
                }
            }
            guard let seed = seeds.min(by: { abs($0.mid - op.mid) < abs($1.mid - op.mid) }) else { break }
            var row = [seed]
            var members: Set<MathBox> = [seed]
            var extent = seed.bounds
            var hasWord = seed.word && seed.alphabet == .roman
            while true {
                guard row.count <= 200 else { throw MathIssue.tooComplex }
                guard let next = near.first(where: { b in
                    let space: CGFloat = hasWord || (b.word && b.alphabet == .roman) ? 0.55 : 0.42
                    return !members.contains(b) && b.bottom <= extent.maxY - 0.02 && b.top >= extent.minY + 0.02 &&
                           max(b.left - extent.maxX, extent.minX - b.right) <= space * b.size
                }) else { break }
                hasWord = hasWord || (next.word && next.alphabet == .roman)
                row.append(next)
                members.insert(next)
                extent = extent.union(next.bounds)
            }
            let tolerance = 0.13 * size + slack
            if abs(extent.midX - op.mid) > tolerance {
                if whole { break }
                row = row.ordered()
                let pivot = row.firstIndex { $0.right > op.mid } ?? 0
                func longest(_ off: CGFloat, touching part: [MathBox] = []) -> [MathBox] {
                    var best = 0..<0
                    for i in 0...pivot {
                        var right = row[i].right
                        for j in i..<row.count {
                            right = max(right, row[j].right)
                            if j < pivot || j - i + 1 <= best.count { continue }
                            if !part.isEmpty && row[i] !== part.first && row[j] !== part.last { continue }
                            if abs((row[i].left + right) / 2 - op.mid) <= off { best = i..<(j + 1) }
                        }
                    }
                    return Array(row[best])
                }
                let best = longest(tolerance)
                guard !best.isEmpty else { break }
                // In a row of adjacent operators the closest centering can be
                // strictly inside the long run of mutually touching limits.
                let adjacent = boxes.contains { b in
                    !skip.contains(b) && (MathSymbols.large.contains(b.char) || Self.limitNames.contains(b.char)) &&
                        b.mid >= extent.minX && b.mid <= extent.maxX && abs(b.bounds.midY - op.bounds.midY) < 0.6 * size
                }
                let exact = adjacent ? longest(0.006 * size + slack) : longest(0.02 * size + slack, touching: best)
                row = exact.count > 1 ? exact : best
            }
            let first = row.min { $0.left < $1.left }!
            let attached = boxes.contains { b in
                !b.centered && b.size > 0.87 * size && first.left - b.right > -0.15 * size &&
                first.left - b.right < 0.2 * size && abs(first.y - b.y) < 0.6 * size &&
                !skip.contains(b) && !MathSymbols.large.contains(b.char)
            }
            if attached { break }
            result += row
            edge = above ? row.extent.maxY : row.extent.minY
        }
        return result
    }

    func attachLimits() {
        let words = boxes.filter { $0.alphabet == .roman && Self.limitNames.contains($0.char) }
        let operators = boxes.filter { MathSymbols.large.contains($0.char) || ($0.kind == .relation && $0.math) || $0.char == "=" }
        for op in operators + words where boxes.contains(op) {
            let size = op.size
            let word = Self.limitNames.contains(op.char)
            let big = MathSymbols.large.contains(op.char)
            var parts = [op]
            do {
                if word, let next = words.first(where: {
                    $0.left > op.right && $0.left - op.right < 0.25 * size && abs($0.y - op.y) < 0.02 && boxes.contains($0)
                }) {
                    let pair = MathBox(merging: [op, next])
                    let low = try label(on: pair, above: false, excluding: [op, next])
                    let apart = [op, next].allSatisfy { name in
                        let under = low.filter { ($0.mid < (op.right + next.left) / 2) == (name === op) }
                        return !under.isEmpty && abs(under.extent.midX - name.mid) < 0.06 * size + slack
                    }
                    if !low.isEmpty && !apart { parts.append(next) }
                }
                // The period of "min." can belong to the operator. Its lower
                // limit is centered under the entire abbreviation in that case.
                if word, parts.count == 1, let period = boxes.first(where: {
                    $0.char == "." && abs($0.left - op.right) < 0.04 * size && abs($0.y - op.y) < 0.02
                }) {
                    let pair = MathBox(merging: [op, period])
                    let low = try label(on: pair, above: false, excluding: [op, period])
                    if !low.isEmpty && abs(low.extent.midX - pair.mid) < 0.05 * size { parts.append(period) }
                }
                let base = parts.count == 1 ? op : MathBox(merging: parts)
                let skip = Set(parts)
                let below = try label(on: base, above: false, excluding: skip, whole: !word && !big)
                let above = word ? [] : try label(on: base, above: true, excluding: skip, whole: !big)
                guard !below.isEmpty || !above.isEmpty else { continue }
                if !big && (below + above).contains(where: {
                    $0.bottom <= base.top - 0.2 * size && $0.top >= base.bottom + 0.2 * size
                }) { continue }
                let integral = MathSymbols.integrals.contains(op.char)
                if integral && [below, above].contains(where: { side in
                    !side.isEmpty && boxes.contains { b in
                        !b.centered && b.size < size * 0.87 && !side.contains(b) &&
                        side.contains { b.left > $0.left && abs(b.left - $0.right) < 0.12 * size && abs(b.y - $0.y) < 0.5 * $0.size }
                    }
                }) { continue }
                let low = lines(below, size: below.largestSize)
                let high = lines(above, size: above.largestSize)
                build(parts + below + above, rows: low + high, anchor: op, kind: big || word ? .op : .relation) { rows in
                    func text(_ values: ArraySlice<String>) -> String {
                        values.count > 1 ? "\\substack{\(MathWriter.rows(Array(values)))}" : values.first ?? ""
                    }
                    let sub = text(rows.prefix(low.count)), sup = text(rows.dropFirst(low.count))
                    let scripts = (sub.isEmpty ? "" : "_{\(sub)}") + (sup.isEmpty ? "" : "^{\(sup)}")
                    if word {
                        let name = parts.map(\.char).joined()
                        if name.hasSuffix(".") { return "\\underset{\(sub)}{\\mathrm{\(name)}}" }
                        let command = MathSymbols.commands[name]?.name ?? "\\operatorname*{\(parts.map(\.char).joined(separator: "\\,"))}"
                        return command + scripts
                    }
                    guard let command = MathSymbols.commands[op.char]?.name else { throw MathIssue.unknownGlyph }
                    if big { return command + (integral ? "\\limits" : "") + scripts }
                    if !sup.isEmpty && (op.char == "⟶" || op.char == "⟵") {
                        return (op.char == "⟶" ? "\\xrightarrow" : "\\xleftarrow") + MathWriter.option(sub) + "{\(sup)}"
                    }
                    var tex = command
                    if !sup.isEmpty { tex = "\\overset{\(sup)}{\(tex)}" }
                    if !sub.isEmpty { tex = "\\underset{\(sub)}{\(tex)}" }
                    return tex
                }
            } catch { op.issue = .tooComplex }
        }
    }

    func combineBraceTips() {
        let tips = boxes.filter { $0.char == "⏞" || $0.char == "⏟" }.ordered()
        var remaining = Set(tips)
        for first in tips where remaining.remove(first) != nil {
            let drawn = first.glyphs.isEmpty
            let extensible = first.glyphs.first.map { drawing.fonts[drawing.glyphs[$0].font].encoding == .omx } ?? false
            var row = [first]
            for next in tips where remaining.contains(next) && next.left > first.left {
                guard abs(next.y - first.y) < (drawn ? 0.4 : 0.05) * first.size else { continue }
                let right = row.last!.right
                if !drawn && !extensible {
                    if next.left >= right - 0.01 { continue }
                } else if !drawn, let i = shapes.firstIndex(where: {
                    $0.rule && abs($0.bounds.minX - right) < 0.5 && abs($0.bounds.maxX - next.left) < 0.5 &&
                    $0.bounds.maxY > first.bottom - 1 && $0.bounds.minY < first.top + 1
                }) { shapes.remove(at: i) }
                else if abs(next.left - right) > 1.5 { continue }
                row.append(next)
                remaining.remove(next)
                if (drawn && row.count == 3) || (extensible && row.count == 4) { break }
            }
            if row.count > 1 { replace(row, with: MathBox(merging: row, char: first.char)) }
        }
    }

    func attachBraces() {
        for brace in boxes where brace.char == "⏞" || brace.char == "⏟" {
            let over = brace.char == "⏞"
            let line = CGRect(x: brace.left, y: over ? brace.bottom : brace.top, width: brace.bounds.width, height: 0)
            let content = beside(line, above: !over).filter { $0 !== brace }
            guard let main = content.mainBox else { continue }
            let size = content.largestSize
            brace.size = size
            guard let label = try? label(on: brace, above: over, excluding: Set([brace] + content), reach: 0.8) else {
                brace.issue = .tooComplex
                continue
            }
            shapes.removeAll { s in
                s.rule && s.bounds.minX > brace.left - 1 && s.bounds.maxX < brace.right + 1 &&
                s.bounds.minY > brace.bottom - 0.4 * size && s.bounds.maxY < brace.top + 0.4 * size
            }
            build([brace] + content + label, rows: label.isEmpty ? [content] : [content, label], anchor: main) { parts in
                let prefix = over ? "\\overbrace" : "\\underbrace"
                return prefix + "{\(parts[0])}" + (parts.count == 2 ? (over ? "^" : "_") + "{\(parts[1])}" : "")
            }
        }
    }
}
