import Foundation

extension MathDrawing {
    /// In papers set in Times or T1 prose, TeX often reserves a separate OT1
    /// subset for upright math. Small-cap CM headings and plot labels alone
    /// do not establish that the body uses another font.
    mutating func identifyMathSubsets() {
        let body = Set(fonts.indices.filter { i in
            let face = fonts[i]
            return !face.math && face.encoding != .ot1 && face.alphabet == .roman && !face.name.hasPrefix("CM")
        })
        var subsets = Set(fonts.indices.filter { fonts[$0].encoding == .ot1 })
        guard !subsets.isEmpty, !body.isEmpty,
              glyphs.lazy.filter({ body.contains($0.font) && $0.char.isLatinLetter }).prefix(80).count == 80 else { return }
        var length = 0
        for (i, g) in glyphs.enumerated() {
            guard subsets.contains(g.font), g.char.isLatinLetter else { length = 0; continue }
            if i == 0 || g.spaced || glyphs[i - 1].font != g.font || g.bounds.minX - glyphs[i - 1].bounds.maxX > 0.14 * g.size {
                length = 0
            }
            length += 1
            if length >= 6 { subsets.remove(g.font) }
        }
        for i in glyphs.indices where subsets.contains(glyphs[i].font) { glyphs[i].math = true }
    }

    /// mathptmx borrows the paper's italic text face for variables. Do not treat an italicized
    /// word as a sequence of variables, or an italic theorem as a single equation.
    mutating func identifyTextItalics() {
        guard !glyphs.contains(where: { $0.math && [.italic, .boldItalic].contains($0.alphabet) && $0.char.isLatinLetter }),
              glyphs.contains(where: { ($0.math && !["•", "∙", "*", "†", "‡"].contains($0.char)) ||
                (["=", "+"].contains($0.char) && fonts[$0.font].encoding == .ot1) }) else { return }
        func gap(_ i: Int) -> CGFloat {
            guard i >= 0 && i + 1 < glyphs.count else { return .infinity }
            let a = glyphs[i], b = glyphs[i + 1]
            guard abs(a.baseline - b.baseline) < 0.02 * a.size + 0.02 && abs(a.size - b.size) < 0.02 * a.size else { return .infinity }
            return (b.bounds.minX - a.bounds.maxX) / a.size
        }
        func italic(_ g: MathGlyph) -> Bool {
            guard !g.math, g.char.isLatinLetter, g.alphabet == .italic || g.alphabet == .boldItalic else { return false }
            let name = fonts[g.font].name
            return !name.hasPrefix("CM") && !name.hasPrefix("LM") && !name.hasPrefix("SF")
        }
        var i = 0
        while i < glyphs.count {
            let start = i, first = glyphs[i]
            i += 1
            guard italic(first) else { continue }
            while i < glyphs.count && !glyphs[i].spaced && glyphs[i].font == first.font &&
                italic(glyphs[i]) && abs(gap(i - 1)) < 0.13 { i += 1 }
            guard i - start <= 4 else { continue }
            let last = glyphs[i - 1]
            let before = start > 0 ? glyphs[start - 1] : nil, after = i < glyphs.count ? glyphs[i] : nil
            if (before?.font == first.font && abs(gap(start - 1)) < 0.13) ||
                (after?.font == first.font && abs(gap(i - 1)) < 0.13) { continue }
            let word = glyphs[start..<i].map(\.char).joined()
            let differential = word.count >= 2 && word.dropLast().last == "d" &&
                glyphs[max(0, start - 32)..<start].contains {
                    MathSymbols.integrals.contains($0.char) && $0.bounds.minX < first.bounds.minX &&
                    $0.bounds.minY < first.baseline && $0.bounds.maxY > first.baseline
                }
            if word.count > 3 && !differential { continue }
            if ["a", "A", "I"].contains(word) && gap(start - 1) > 0.2 && gap(i - 1) > 0.13 &&
                ![before, after].contains(where: { ["=", "<", ">", "≤", "≥", "+", "−", "∈", "→", "("].contains($0?.char) }) { continue }
            if i - start > 1 {
                if MathLine.shortWords.contains(word.lowercased()) { continue }
                func signNear(_ other: MathGlyph?) -> Bool {
                    guard let other, other.math || fonts[other.font].encoding == .ot1 ||
                        abs(other.size - first.size) > first.size * 0.1 else { return false }
                    let em = max(first.size, other.size)
                    let dx = max(first.bounds.minX - other.bounds.maxX, other.bounds.minX - last.bounds.maxX)
                    return dx < 0.35 * em && abs(first.baseline - other.baseline) < em
                }
                let rule = shapes.contains {
                    $0.rule && $0.bounds.minX < first.bounds.minX + 1 && $0.bounds.maxX > last.bounds.maxX - 1 &&
                    $0.bounds.width < last.bounds.maxX - first.bounds.minX + 2 * first.size &&
                    abs($0.bounds.midY - first.baseline) < 1.2 * first.size
                }
                var function = ""
                var j = start - 1
                while j >= 0 && glyphs[j].char.isLatinLetter && glyphs[j].alphabet == .roman &&
                    abs(gap(j)) < (j == start - 1 ? 0.35 : 0.13) {
                    function = glyphs[j].char + function
                    j -= 1
                }
                if !differential && !signNear(before) && !signNear(after) && !rule && MathSymbols.commands[function]?.kind != .op { continue }
            }
            for index in start..<i { glyphs[index].math = true }
        }
    }
}

extension MathParser {
    /// Connected components at the text baseline and the math axis, before classifying
    /// inline vs display math. The sweep stops below the tallest structure in reach.
    func pageLines() throws -> [MathLine] {
        var parent = Array(boxes.indices)
        func find(_ index: Int) -> Int {
            var i = index
            while parent[i] != i { parent[i] = parent[parent[i]]; i = parent[i] }
            return i
        }
        let order = boxes.indices.sorted { boxes[$0].y > boxes[$1].y }
        let reach = 1.6 * boxes.largestSize + slack + (boxes.map { $0.top - $0.y }.max() ?? 0)
        var comparisons = 0
        for (p, i) in order.enumerated() {
            let a = boxes[i]
            for j in order.dropFirst(p + 1) {
                let b = boxes[j]
                let em = max(a.size, b.size)
                if a.y - b.y > reach + max(0, a.y - a.bottom) { break }
                comparisons += 1
                guard comparisons <= 2_000_000 else { throw MathIssue.tooComplex }
                if max(a.left - b.right, b.left - a.right) > 3 * em { continue }
                let u = find(i), v = find(j)
                if u != v && linked(a, b) { parent[u] = v }
            }
        }
        var groups = [Int: [MathBox]]()
        for (i, b) in boxes.enumerated() { groups[find(i), default: []].append(b) }
        struct Part {
            var boxes: [MathBox]
            let y: CGFloat
            let size: CGFloat
            let loose: CGFloat
            var bounds: CGRect
        }
        var parts = groups.values.flatMap(separateBaselines).map { boxes -> Part in
            let em = boxes.lineSize
            let flat = boxes.first { !$0.centered && $0.size > 0.87 * em }
            return Part(boxes: boxes, y: flat?.y ?? boxes[0].baseline(at: em), size: em,
                        loose: flat == nil ? 0.08 * em : 0, bounds: boxes.extent)
        }
        parts.sort { $0.bounds.minX < $1.bounds.minX }
        var joined: [Part] = []
        for part in parts {
            if let index = joined.firstIndex(where: { other in
                abs(other.size - part.size) < 0.05 * other.size &&
                abs(other.y - part.y) < 0.04 * other.size + slack + other.loose + part.loose &&
                part.bounds.minX - other.bounds.maxX < 3 * other.size
            }) {
                joined[index].boxes += part.boxes
                joined[index].bounds = joined[index].bounds.union(part.bounds)
            } else { joined.append(part) }
        }
        // The right column of an aligned system and margin equation numbers can be
        // separated by an arbitrarily wide tab stop within the same text block.
        var merged = [Part]()
        for part in joined.sorted(by: { $0.bounds.minX < $1.bounds.minX }) {
            let first = part.boxes.min { $0.left < $1.left }!
            let tag = first.char == "(" && part.boxes.count <= 12 && part.boxes.contains { $0.char.first?.isNumber == true }
            if (first.kind == .relation || tag), let i = merged.lastIndex(where: {
                abs($0.y - part.y) < slack && abs($0.size - part.size) < 0.08 * part.size &&
                $0.bounds.maxX < part.bounds.minX && $0.boxes.contains(where: \.math)
            }) {
                merged[i].boxes += part.boxes
                merged[i].bounds = merged[i].bounds.union(part.bounds)
            } else { merged.append(part) }
        }
        return try merged.map { try MathLine(row($0.boxes, strict: false)) }.sorted {
            $0.y == $1.y ? $0.bounds.minX < $1.bounds.minX : $0.y > $1.y
        }
    }

    /// A superscript or an integral limit can touch a word in the line above.
    /// Connected components then contain two overlapping paragraphs. In math,
    /// only full-sized words support a baseline. Several indices can spell the
    /// same label, so counting smaller words can tear a whole superscript off.
    private func separateBaselines(_ group: [MathBox]) -> [[MathBox]] {
        let em = group.lineSize
        let plain = !group.contains(where: \.math)
        let body = group.filter { !$0.centered && (plain || $0.size > 0.87 * em) }
        guard let first = body.first, body.count >= 4,
              body.contains(where: { abs($0.y - first.y) > 0.45 * em }) else { return [group] }
        var levels = [(y: CGFloat, size: CGFloat, words: Int)]()
        for box in body.sorted(by: { $0.y > $1.y }) where box.word && !box.math {
            if let i = levels.indices.last, levels[i].y - box.y < 0.08 * em + slack {
                levels[i].words += 1
                levels[i].size = max(levels[i].size, box.size)
            } else { levels.append((box.y, box.size, 1)) }
        }
        // A small byline tucked under a large title can be mistaken for
        // a subscript. Measure the gap in the em of the lower line.
        let prose = levels.filter { $0.words >= ($0.size > 0.87 * em ? 2 : 3) }
        guard prose.count >= 2, zip(prose, prose.dropFirst()).allSatisfy({
            $0.y - $1.y > 0.78 * (plain ? $1.size : em)
        }) else { return [group] }
        let rows = prose.map(\.y)
        var parts = [[MathBox]](repeating: [], count: rows.count)
        for (i, box) in group.enumerated() {
            var y = box.baseline(at: em) - (box.char == "′" ? 0.4 * em : 0)
            // A script of a script can be nearer the neighboring line. If
            // drawn immediately after its parent, follow that parent's row.
            if i > 0 && box.size < 0.62 * em {
                let prior = group[i - 1]
                if (0.62...0.85).contains(prior.size / em), abs(prior.right - box.left) < 0.15 * em,
                   abs(box.y - prior.y) < 0.45 * em {
                    y = prior.baseline(at: em)
                }
            }
            let index = rows.indices.min { abs(rows[$0] - y) < abs(rows[$1] - y) }!
            parts[index].append(box)
        }
        return parts
    }

    private func linked(_ a: MathBox, _ b: MathBox) -> Bool {
        let (left, right) = a.left <= b.left ? (a, b) : (b, a)
        let gap = right.left - left.right
        let size = max(a.size, b.size)
        func beside(_ tall: MathBox, _ small: MathBox) -> Bool {
            let integral = MathSymbols.integrals.contains(tall.char)
            guard tall.bounds.height / tall.size >= (tall.centered ? 0.95 : 1.05),
                  small.size <= (integral ? 0.94 : tall.centered ? 0.86 : 0.8) * max(tall.size, 1),
                  small.left >= tall.left else { return false }
            let dx = (small.left - tall.right) / tall.size
            return dx < (integral ? 0.6 : 0.35) && dx > (integral ? -1 : -0.6) &&
                small.y < tall.top + 0.1 * small.size && small.y > tall.bottom - 0.6 * small.size
        }
        if a.centered && b.centered { return abs(a.y - b.y) < 0.1 * size + slack && gap < 2.5 * size }
        if a.centered != b.centered {
            let (axis, flat) = a.centered ? (a, b) : (b, a)
            let off = axis.baseline(at: flat.size) - flat.y
            if beside(axis, flat) { return true }
            if abs(off) < 0.12 * flat.size + slack && gap < 2.5 * flat.size &&
                (flat.size > 0.95 * axis.size || gap < 0.5 * flat.size) { return true }
            return left === flat && axis.size < 0.85 * flat.size && gap < 0.3 * flat.size &&
                off > -0.8 * flat.size && off < 0.85 * flat.size
        }
        if abs(a.y - b.y) < 0.04 * size + slack && gap < 3 * size { return true }
        let (big, small) = a.size >= b.size ? (a, b) : (b, a)
        guard small.size <= (small.math && big.math ? 0.87 : 0.82) * size else { return false }
        let off = (small.y - big.y) / size
        let near = small.left - big.right < 0.4 * size && small.left > big.left - 0.1 * size && small.left - big.right > -0.6 * size
        if big.tex != nil {
            return near && small.y < max(big.top, big.y + 0.5 * size) + 0.1 * small.size &&
                small.y > min(big.bottom - 0.4 * small.size, big.y - 0.5 * size)
        }
        return beside(big, small) || (near && off < (small.char == "′" ? 0.8 : 0.66) && off > -0.58)
    }
}
