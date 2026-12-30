import Foundation

extension MathParser {
    func attachAccents() {
        let marks = boxes.filter { MathSymbols.accents[$0.char] != nil }.sorted { $0.y < $1.y }
        for mark in marks {
            let under = boxes.filter { b in
                b.top > mark.bottom - 0.75 * mark.size && b.top < mark.top + 0.4 * mark.size &&
                mark.y - b.y < 1.1 * mark.size && b.y <= mark.y + 0.05 * mark.size + slack &&
                b !== mark && b.kind != .punctuation && (b.math || b.char != ".") &&
                !b.centered && b.size >= mark.size * 0.95 &&
                MathSymbols.accents[b.char] == nil
            }
            var bases = under.filter { $0.mid > mark.left - 0.05 * mark.size && $0.mid < mark.right + 0.05 * mark.size }
            let extensionFont = mark.glyphs.first.map { drawing.fonts[drawing.glyphs[$0].font].encoding == .omx } ?? false
            let wide = mark.glyphs.isEmpty || extensionFont ||
                (mark.char.unicodeScalars.first?.properties.generalCategory == .nonspacingMark && mark.bounds.width > 0.6 * mark.size)
            func centered(_ row: [MathBox]) -> Bool {
                let depth = row.reduce(0) { $0 + ($1.kind == .open ? 1 : $1.kind == .close ? -1 : 0) }
                return depth == 0 && abs(mark.mid - row.extent.midX) < 0.04 * mark.size + slack
            }
            if wide && bases.count > 1 && !centered(bases) {
                let row = bases.ordered()
                if let shorter = [Array(row.dropLast()), Array(row.dropFirst())].first(where: { $0.count > 1 && centered($0) }) {
                    bases = shorter
                } else if mark.bounds.width < 0.7 * mark.size { bases = [] }
            }
            // A slanted variable puts the hat slightly to its right. The
            // overhang can just reach one side of the surrounding |...|.
            if bases.count > 1 && bases.filter({ MathSymbols.bars.contains($0.char) }).count == 1 {
                bases.removeAll { MathSymbols.bars.contains($0.char) }
            }
            if !wide || bases.count < 2 {
                let typed = ["^", "~", "\u{60}"].contains(mark.char)
                let nearest = under.filter {
                    $0.left - (typed ? 0 : 0.15) * $0.size <= mark.mid && $0.right + (typed ? 0 : 0.35) * $0.size >= mark.mid
                }.min { abs($0.mid - mark.mid) < abs($1.mid - mark.mid) }
                bases = nearest.map { [$0] } ?? []
            }
            guard let base = bases.first, let name = MathSymbols.accents[mark.char] else { continue }
            if !mark.math && !base.math {
                if !base.char.isMathLetter || boxes.contains(where: {
                    $0 !== base && $0 !== mark && !$0.math && abs($0.y - base.y) < 0.02 &&
                    $0.right > base.left - 0.12 * $0.size && $0.left < base.right + 0.12 * $0.size && $0.char.isMathWord
                }) { continue }
            }
            let through = name == "bar" && !mark.glyphs.isEmpty && bases.count == 1 &&
                base.char.isLatinLetter && "bdfhklt".contains(base.char) && mark.y - base.y < 0.1 * base.size
            var frame = bases.extent
            frame.size.height = max(mark.top, frame.maxY) - frame.minY
            build([mark] + bases, rows: [bases], anchor: base, bounds: frame) { rows in
                if through {
                    if rows[0] != "h" { throw MathIssue.conflictingInk }
                    return "\\hbar"
                }
                let prefix = wide && (name == "hat" || name == "tilde") ? "wide" : ""
                let inner = ["\\imath": "i", "\\jmath": "j"][rows[0]] ?? rows[0]
                return "\\\(prefix)\(name){\(inner)}"
            }
        }
        let arrows = ["⟶": "right", "⟵": "left", "⟷": "leftright"]
        for arrow in boxes where arrows[arrow.char] != nil {
            let under = boxes.filter {
                $0 !== arrow && $0.y < arrow.y && $0.size > 0.95 * arrow.size && $0.mid > arrow.left && $0.mid < arrow.right
            }
            guard let line = under.map(\.y).max() else { continue }
            let bases = under.filter { line - $0.y < 0.04 * $0.size + slack && !$0.centered }
            guard let main = bases.first, !bases.contains(where: { $0.kind == .relation }),
                  abs(bases.extent.midX - arrow.mid) <= 0.15 * arrow.size else { continue }
            let beside = boxes.contains {
                $0 !== arrow && arrows[$0.char] == nil && abs($0.y - arrow.y) < 0.1 * arrow.size &&
                $0.left < arrow.right + 0.6 * arrow.size && $0.right > arrow.left - 0.6 * arrow.size
            }
            guard !beside, (-0.15...0.3).contains((arrow.y - bases.extent.maxY) / arrow.size) else { continue }
            build([arrow] + bases, rows: [bases], anchor: main) { "\\over\(arrows[arrow.char]!)arrow{\($0[0])}" }
        }
    }

    func extendBars() {
        let bars = boxes.filter { b in
            guard b.math, MathSymbols.bars.contains(b.char), !b.centered, !b.tall, let glyph = b.glyphs.first else { return false }
            let face = drawing.fonts[drawing.glyphs[glyph].font]
            return face.encoding == nil && !face.snapped
        }.ordered()
        func grow(_ bar: MathBox, over bounds: CGRect) {
            let axis = bar.y + 0.25 * bar.size
            let half = max(bounds.maxY - axis, axis - bounds.minY)
            if half > 0.6 * bar.size {
                bar.bounds.origin.y = axis - half
                bar.bounds.size.height = half * 2
            }
        }
        // OpenType math fonts can draw a normal and a stretched bar with exactly the
        // same advance. The offset of a script outside the closing bar disambiguates it.
        for bar in bars {
            guard let script = boxes.first(where: { b in
                let x = (b.left - bar.right) / bar.size
                let y = (b.y - bar.y) / bar.size
                return b.tex == nil && b.size < 0.8 * bar.size && x > -0.05 && x < 0.15 &&
                    (y > 0.6 || y < -0.4) && abs(y) < 3
            }) else { continue }
            let axis = bar.y + 0.25 * bar.size
            let half = script.y > axis ? script.y - axis + 0.2 * script.size : axis - script.y - 0.1 * script.size
            let extent = CGRect(x: bar.left, y: axis - half, width: bar.bounds.width, height: half * 2)
            if let partner = bars.last(where: {
                $0.right < bar.left && $0.char == bar.char && abs($0.y - bar.y) < 0.02 * bar.size
            }), boxes.contains(where: {
                $0.left > partner.left && $0.right < bar.right && $0.top - axis > 0.7 * bar.size && $0.top < extent.maxY + bar.size
            }) { grow(partner, over: extent) }
            grow(bar, over: extent)
        }
        for bar in bars {
            if let next = bars.first(where: {
                $0.left > bar.right && $0.char == bar.char && abs($0.y - bar.y) < 0.02 * bar.size
            }) {
                let between = boxes.filter { $0.left >= bar.right - 0.1 && $0.right <= next.left + 0.1 && abs($0.y - bar.y) < 3 * bar.size }
                let size = between.largestSize
                let rows = between.filter { !$0.centered && $0.size > 0.87 * size }
                if rows.count > 1 && rows.allSatisfy({ abs($0.y - bar.y) > 0.3 * bar.size }) {
                    grow(bar, over: between.extent)
                    grow(next, over: between.extent)
                    continue
                }
            }
            let beside = boxes.filter {
                $0.tex != nil && $0.centered && abs($0.y - bar.y - 0.25 * bar.size) < 0.05 * bar.size &&
                min(abs(bar.left - $0.right), abs($0.left - bar.right)) < 0.35 * bar.size
            }
            if !beside.isEmpty { grow(bar, over: beside.extent) }
        }
    }
}
