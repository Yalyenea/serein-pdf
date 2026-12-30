import Foundation

extension MathParser {
    /// A rule separates its two rows from adjacent fractions. Cross the horizontal extent only
    /// while the ink overlaps vertically. This also keeps a nearby text line out of the numerator.
    func beside(_ line: CGRect, above: Bool) -> [MathBox] {
        let y = line.midY
        let barriers = shapes.filter {
            $0.rule && $0.bounds.maxX > line.minX + 0.5 && $0.bounds.minX < line.maxX - 0.5 && abs($0.bounds.midY - y) > 0.5
        }
        let candidates = boxes.filter { b in
            guard b.mid >= line.minX - 0.05 * b.size, b.mid <= line.maxX + 0.05 * b.size else { return false }
            let mid = b.bounds.midY
            if above ? (b.bottom < y - 0.35 * b.size || mid < y) : (b.top > y + 0.35 * b.size || mid > y) { return false }
            return !barriers.contains { shape in
                let r = shape.bounds
                return r.minX < b.mid && r.maxX > b.mid && r.midY > min(y, mid) && r.midY < max(y, mid)
            }
        }
        func distance(_ b: MathBox) -> CGFloat { above ? b.bottom - y : y - b.top }
        guard let seed = candidates.min(by: { distance($0) < distance($1) }), distance(seed) <= seed.size else { return [] }
        let size = candidates.lineSize
        var row = [seed]
        var taken: Set<MathBox> = [seed]
        var extent = seed.bounds
        func large(_ b: MathBox) -> Bool { !b.centered && b.size > 0.87 * size }
        for _ in 0..<20 {
            let before = row.count
            for b in candidates where !taken.contains(b) && b.top >= extent.minY + 0.03 * b.size {
                if large(b) && row.contains(where: { large($0) && abs($0.y - b.y) > 0.6 * size }) { continue }
                let overlap = row.contains { $0.left < b.right - 0.02 && $0.right > b.left + 0.02 }
                if b.bottom > extent.maxY + (overlap ? -0.03 : 0.1) * b.size { continue }
                row.append(b)
                taken.insert(b)
                extent = extent.union(b.bounds)
            }
            if row.count == before { break }
        }
        return row
    }

    private func isolated(_ parts: [MathBox], at y: CGFloat) -> Bool {
        let own = Set(parts)
        let extent = parts.extent
        let em = parts.lineSize
        let neighbors = shapes.filter { s in
            s.rule && abs(s.bounds.midY - y) < 0.05 + slack && (s.bounds.minX >= extent.maxX || s.bounds.maxX <= extent.minX)
        }
        return !boxes.contains { b in
            !b.centered && b.size > 0.8 * em && !own.contains(b) &&
            b.left < extent.maxX + 0.45 * b.size && b.right > extent.minX - 0.45 * b.size &&
            parts.contains { !$0.centered && $0.size > 0.8 * b.size && abs($0.y - b.y) < 0.03 * $0.size + 0.05 } &&
            !neighbors.contains { $0.bounds.minX < b.mid && $0.bounds.maxX > b.mid }
        }
    }

    func readRules() {
        // A nested fraction is always narrower than its parent. For equal-width rules the
        // one at a neighboring sign's axis is the outer bar, so read that one last.
        var lines = shapes.filter { $0.rule || (slack > 0.5 && $0.outline == "√") }.sorted { $0.bounds.width < $1.bounds.width }
        for shape in lines where shape.rule {
            let r = shape.bounds
            let similar = lines.filter {
                $0.rule && abs($0.bounds.minX - r.minX) < 0.5 && abs($0.bounds.maxX - r.maxX) < 0.5 &&
                $0.bounds.midY <= r.midY && r.midY - $0.bounds.midY < 28
            }.sorted { $0.bounds.midY > $1.bounds.midY }
            guard similar.count >= 2, similar.count <= 3 else { continue }
            let level = similar.filter { s in
                boxes.contains { b in
                    !b.centered && abs(b.y + b.size * 0.25 - s.bounds.midY) < 0.04 * b.size + slack &&
                    b.left < r.maxX + 3 * b.size && b.right > r.minX - 3 * b.size
                }
            }
            if let last = similar.count == 3 ? similar[1] : (level.count == 1 ? level[0] : nil),
               let index = lines.firstIndex(of: last), let end = lines.lastIndex(where: similar.contains), end > index {
                lines.insert(lines.remove(at: index), at: end)
            }
        }
        for shape in lines {
            let r = shape.bounds
            let y = shape.rule ? r.midY : r.maxY
            let sign = shape.rule ? boxes.first { b in
                b.char == "√" && abs(b.right - r.minX) < 0.04 * b.size + 0.05 &&
                    (b.centered || hangs(b) ? abs(b.top - y) < 0.15 * b.size : y > b.y && y < b.y + 5 * b.size)
            } : nil
            if sign != nil || !shape.rule {
                if readRoot(r, sign: sign, y: y) { shapes.removeAll { $0 == shape } }
                continue
            }
            let above = beside(r, above: true), below = beside(r, above: false)
            let n = above.largestSize, d = below.largestSize
            let em = max(n, d)
            guard em > 0 else { continue }
            let alike = n > 0.8 * d && d > 0.8 * n
            func fits(_ parts: [MathBox]) -> Bool {
                let bounds = parts.extent
                return !parts.isEmpty && abs(bounds.midX - r.midX) < 0.12 * em + slack && bounds.width < r.width + 0.14 * em + slack
            }
            func wide(_ parts: [MathBox]) -> Bool { parts.extent.width > r.width - 0.45 * em - slack }
            if alike && fits(above) && fits(below) && (wide(above) || wide(below)) &&
                isolated(above, at: y) && isolated(below, at: y) {
                // A booktabs rule can also have centered rows above and below.
                // Widely separated values and a text label indicate columns.
                let rows = [above, below]
                if r.width > 8 * em && rows.contains(where: { row in
                    row.contains { $0.word && !$0.math && $0.char.count > 2 } &&
                        (row.allSatisfy { $0.word || $0.char.first?.isNumber == true } ||
                         below.allSatisfy { $0.char.first?.isNumber == true })
                }) && rows.contains(where: { parts in
                    let main = parts.filter { $0.size >= 0.85 * em }.ordered()
                    return zip(main, main.dropFirst()).contains { $1.left - $0.right > em }
                }) { continue }
                let all = above + below
                var frame = all.extent
                frame.origin.x = r.minX - 0.12 * em
                frame.size.width = r.width + 0.24 * em
                let bar = MathBox(char: "", bounds: frame, size: em, y: y, centered: true)
                build(all, rows: [above, below], anchor: bar, bounds: frame, kind: .inner) {
                    "\\frac{\($0[0])}{\($0[1])}"
                }
                shapes.removeAll { $0 == shape }
                continue
            }
            for (parts, other, over) in [(below, above, true), (above, below, false)] {
                guard fits(parts), wide(parts), !(alike && fits(other)), let main = parts.mainBox else { continue }
                let s = parts.extent
                guard (over ? y - s.maxY : s.minY - y) <= 0.4 * em else { continue }
                let flat = parts.filter { $0.size > 0.87 * em }.ordered()
                guard parts.filter({ !$0.math && $0.word }).count <= 1,
                      !zip(flat, flat.dropFirst()).contains(where: { $1.left - $0.right > 1.5 * em }) else { continue }
                let math = over || parts.contains { $0.math || ($0.char.isMathLetter && $0.alphabet != .roman) }
                build(parts, rows: [parts], anchor: main, bounds: s.union(r), math: math) {
                    "\\\(over ? "overline" : "underline"){\($0[0])}"
                }
                shapes.removeAll { $0 == shape }
                break
            }
        }
    }

    private func hangs(_ box: MathBox) -> Bool { abs(box.top - box.y - 0.04 * box.size) < 0.01 }

    private func readRoot(_ rule: CGRect, sign: MathBox?, y: CGFloat) -> Bool {
        let from: CGFloat, bottom: CGFloat
        if let sign {
            from = rule.minX
            bottom = sign.centered || hangs(sign) ? sign.bottom : 2 * sign.y + 0.5 * sign.size - y
        } else {
            let em = boxes.filter {
                !$0.centered && $0.mid > rule.minX && $0.mid < rule.maxX && $0.y < y && $0.y > rule.minY - 1
            }.largestSize
            from = rule.minX + 0.72 * em
            bottom = rule.minY
        }
        guard from < rule.maxX else { return false }
        let line = CGRect(x: from, y: y, width: rule.maxX - from, height: 0)
        var inside = beside(line, above: false).filter { $0 !== sign }
        for b in boxes where b !== sign && b.left > from && b.right < rule.maxX + 0.5 && b.top < y && b.bottom > bottom {
            if !inside.contains(b) { inside.append(b) }
        }
        guard let main = inside.mainBox else { return false }
        let size = inside.largestSize
        let left = sign?.left ?? rule.minX, right = sign?.right ?? rule.minX + 0.8 * size
        var index = boxes.filter { b in
            b !== sign && b.size < 0.8 * size && b.right > left + 0.12 * size && b.right < right &&
            b.left > left - 1.5 * size && b.y > (sign == nil ? rule.minY : inside[0].y) &&
            b.y < y - 0.05 * size && !inside.contains(b)
        }.ordered()
        while let first = index.first, index.count < 64, let previous = boxes.last(where: { b in
            b.left < first.left && abs(first.left - b.right) < 0.25 * first.size && abs(b.y - first.y) < 0.6 * first.size &&
            b.size < 1.2 * first.size && b.size > 0.6 * first.size && !b.centered && !inside.contains(b)
        }) { index.insert(previous, at: 0) }
        let all = (sign.map { [$0] } ?? []) + inside + index
        var frame = all.extent.union(rule)
        let start = min(left, (index.first?.left ?? .infinity) - 0.28 * size)
        frame.origin.x = start
        frame.size.width = rule.maxX - start
        build(all, rows: index.isEmpty ? [inside] : [inside, index], anchor: main, bounds: frame) {
            "\\sqrt\(MathWriter.option($0.count > 1 ? $0[1] : "")){\($0[0])}"
        }
        return true
    }
}
