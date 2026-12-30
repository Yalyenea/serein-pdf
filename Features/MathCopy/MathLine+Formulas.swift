import Foundation

extension MathLine {
    struct Display {
        let elements: [MathElement]
        let tag: String?
    }

    func display(column: CGRect?, page: CGRect, lines: [MathLine], margins: [CGFloat]) -> Display? {
        guard !item, math.contains(true) else { return nil }
        // Bare entries of a sparse table can be farther apart than the
        // threshold for joining a line. They still share the same baseline.
        if elements.count == 1 && !elements[0].hasScripts && elements[0].base.tex == nil &&
            lines.contains(where: { $0 !== self && abs($0.y - y) < 0.12 * size }) { return nil }
        var start = 0, end = elements.count
        var tag: String?
        func number(_ from: Int, _ to: Int) -> String? {
            guard from + 2 < to, to - from <= 12, elements[from].char == "(", elements[to - 1].char == ")" else { return nil }
            let inner = Array(elements[(from + 1)..<(to - 1)])
            let raw = inner.map(\.char).joined()
            if inner.count == 1, inner[0].base.word, !inner[0].hasScripts,
               (2...5).contains(raw.count), raw.utf8.allSatisfy({ (65...90).contains($0) }),
               (from == 0 ? gap(to) : gap(from)) > 1.5 { return raw }
            guard raw.contains(where: \.isNumber), raw.allSatisfy({ $0.isNumber || $0 == "." || $0.isLetter || $0 == "′" }),
                  raw.filter(\.isLetter).count <= 2 else { return nil }
            if inner.contains(where: \.hasScripts) { return (try? MathWriter.write(inner)).map { "$\($0)$" } }
            return raw
        }
        if let i = elements.lastIndex(where: { $0.char == "(" }), i > 0,
           gap(i) > 2 || (gap(i) > 0.27 && margins.contains(where: { abs(bounds.maxX - $0) < 0.3 * size })),
           let number = number(i, end) {
            tag = number
            end = i
        } else if let i = elements.firstIndex(where: { $0.char == ")" }), i + 1 < end,
                  gap(i + 1) > 1.5, let number = number(0, i + 1) {
            start = i + 1
            tag = number
        }
        let part = Array(elements[start..<end])
        if part.count == 1 && [".", ",", ";", ":", "!", "?"].contains(part[0].char) { return nil }
        let frame = part.extent
        let kinds = MathWriter.normalized(part.map(\.kind))
        if roles[start] == .number && !math[start] && !kinds.contains(where: \.isSign) &&
            math[start..<end].filter({ $0 }).count == 1 { return nil }
        var depth = 0
        var prose = [MathElement]()
        var parts = [[Role]]()
        for (j, e) in part.enumerated() {
            let i = j + start
            if e.kind == .open { depth += 1 }
            if e.kind == .close { depth -= 1 }
            if j == 0 || gap(i) > 0.9 { parts.append([]) }
            parts[parts.count - 1].append(e.kind == .relation ? .sign : roles[i] == .word ? .word : .other)
            guard roles[i] == .word, !math[i], depth <= 0 else { continue }
            if i + 1 < end && elements[i + 1].kind == .open && gap(i + 1) < 0.2 { continue }
            if i > start && elements[i - 1].char.last?.isNumber == true && gap(i) < 0.5 &&
                (i + 1 == end || roles[i + 1] != .word) { continue }
            func isolated(_ step: Int) -> Bool {
                var k = i
                while (start..<end).contains(k + step) && roles[k + step] == .word { k += step }
                return abs(k - i) < 3 && (!(start..<end).contains(k + step) ||
                    elements[k + step].kind == .relation || gap(step < 0 ? k : k + 1) > 0.7)
            }
            if !isolated(-1) || !isolated(1) { prose.append(e) }
        }
        let pieces = parts.count
        let expressions = parts.filter { $0 != [.word] }
        let signs = expressions.filter { $0.contains(.sign) }
        if pieces > 2 && elements.filter({ ["↓", "↑"].contains($0.char) }).count >= 2 { return nil }
        if pieces > 3 && signs.count * 2 < expressions.count && !signs.contains([.sign]) { return nil }
        if pieces > 1 && part.allSatisfy({ !$0.hasScripts && !$0.char.isEmpty && $0.char.allSatisfy { $0.isNumber || ".,−+±%()".contains($0) } }) { return nil }
        guard (start..<end).contains(where: { roles[$0] == .math && (!Self.stray.contains(elements[$0].char) || elements[$0].hasScripts) }) else {
            return nil
        }
        let apart = !lines.contains { other in
            guard other !== self, other.bounds.maxX >= frame.minX, other.bounds.minX <= frame.maxX, other.words > 0 else { return false }
            let gap = other.y > y ? other.bounds.minY - frame.maxY : frame.minY - other.bounds.maxY
            return gap < (frame.height > 1.7 * size ? 0.3 : 0.55) * size
        }
        let linked = kinds.filter { $0 == .relation }.count >= 2 && prose.count <= 4 && roles[end - 1] != .word &&
            prose.allSatisfy { ["and", "or", "for", "almost", "every", "all", "with"].contains($0.char) }
        if !prose.isEmpty && tag == nil && !apart && !linked { return nil }
        let onPage = abs(frame.midX - page.midX) < 0.02 * page.width
        let proseWidth = prose.reduce(CGFloat.zero) { $0 + $1.bounds.width }
        let named = roles[start] == .word && part.count > 1 && part[1].kind == .open && gap(start + 1) < 0.2
        let filling = (math[start] || named) && part.count > 4 && kinds.contains(.relation) &&
            ((apart && (prose.isEmpty || (pieces > 1 && proseWidth < 0.3 * frame.width))) ||
             (linked && !prose.isEmpty && frame.width > 0.65 * (column?.width ?? page.width)))
        if !filling, let column {
            let left = frame.minX - column.minX, right = column.maxX - frame.maxX
            let centered = abs(left - right) < 0.06 * column.width + size || (onPage && left > 1.8 * size)
            if tag == nil && lines.contains(where: {
                $0.y > y && $0.y - y < 1.6 * size && $0.words > 1 &&
                $0.elements.prefix(3).contains { abs($0.left - frame.minX) < 0.2 * size }
            }) { return nil }
            if tag == nil && left < 0.3 * size && roles[start] == .word && !math[start] && !named { return nil }
            if tag != nil ? left < 0.5 * size : left < 1.2 * size && !(frame.width > 0.85 * column.width && prose.isEmpty && centered) { return nil }
            if !prose.isEmpty && tag == nil && (!centered || left < 1.8 * size) { return nil }
            if prose.isEmpty && tag == nil && !centered && left < 1.9 * size && right > 6 * size && part.count < 3 { return nil }
        } else if !filling && (!prose.isEmpty || (words > 0 && !(onPage && frame.width < 0.6 * page.width))) {
            return nil
        }
        if prose.count > 2 && proseWidth > 0.55 * frame.width { return nil }
        return Display(elements: part, tag: tag)
    }

    func inlineRanges() -> [Range<Int>] {
        // Cells in a numeric table may all be typeset in a math font.
        if elements.count > 2 && elements.allSatisfy({ !$0.hasScripts && $0.char.first?.isNumber == true }) &&
            elements.indices.dropFirst().allSatisfy({ gap($0) > 0.7 }) { return [] }
        var result = [Range<Int>]()
        // A comma in the italic math font gets thin math spacing within a
        // list. A normal inter-word space after it can separate two formulas.
        let spaces = elements.indices.dropFirst().filter { i in
            (roles[i] == .word || roles[i - 1] == .word) && (0.22...0.65).contains(gap(i))
        }.map(gap)
        var i = 0
        while i < elements.count {
            guard math[i] else { i += 1; continue }
            var start = i
            var depth = 0
            i += 1
            while i < elements.count && math[i] {
                let a = elements[i - 1], b = elements[i]
                if a.kind == .open { depth += 1 }
                if a.kind == .close { depth -= 1 }
                if depth == 0, a.char == ",", a.base.math, b.base.math,
                   gap(i) > 0.22, spaces.contains(where: { abs($0 - gap(i)) < 0.025 }) { break }
                let loose = a.kind.isSign || b.kind.isSign || a.kind == .punctuation || b.kind == .punctuation ||
                    MathSymbols.bars.contains(a.char) || MathSymbols.bars.contains(b.char) ||
                    a.char == "mod" || b.char == "mod" || (b.char == "(" && i + 1 < elements.count && elements[i + 1].char == "mod")
                let afterGroup = a.kind == .close && b.char.isLatinLetter && i + 1 < elements.count && elements[i + 1].kind == .relation
                let unit = (a.char.last?.isNumber == true || afterGroup) &&
                    !a.hasScripts && b.base.alphabet == .roman && b.char.isMathWord
                let limit: CGFloat = loose ? 1.2 : unit ? 0.5 : a.kind == .op || a.kind == .inner ? 0.45 : a.hasScripts ? 0.35 : 0.29
                if gap(i) > limit || (b.kind == .binary && !a.kind.isSign && gap(i) > 0.5 && gap(i + 1) < 0.12) { break }
                i += 1
            }
            var end = i
            func punctuation(_ index: Int) -> Bool {
                !elements[index].base.math && [",", ".", ";", ":"].contains(elements[index].char)
            }
            while start < end && punctuation(start) { start += 1 }
            while end > start && punctuation(end - 1) { end -= 1 }
            if end == start + 1 && [".", ",", ";", ":", "!", "?"].contains(elements[start].char) { continue }
            if elements[start..<end].contains(where: { !Self.stray.contains($0.char) || $0.hasScripts }) { result.append(start..<end) }
        }
        return result
    }

    static func findClashes(_ lines: [MathLine]) {
        for (i, a) in lines.enumerated() {
            for b in lines.dropFirst(i + 1) {
                let size = max(a.size, b.size)
                if a.y - b.y > 5 * size { break }
                // Affiliation numbers can sit just above the left edge of a name.
                if a.size < 0.85 * b.size, a.elements.count == 1, b.words >= 2,
                   (0.2...0.7).contains((a.y - b.y) / b.size),
                   abs(b.bounds.minX - a.bounds.maxX) < 0.2 * b.size,
                   !a.elements[0].hasScripts, a.elements[0].char.first?.isNumber == true,
                   a.elements[0].char.allSatisfy({ $0.isNumber || $0 == "," }) {
                    a.math[0] = false
                }
                if a.bounds.maxX < b.bounds.minX || b.bounds.maxX < a.bounds.minX { continue }
                let small = [a, b].contains { (line: MathLine) -> Bool in
                    line.size < 0.86 * size && line.elements.count < 12 && line.words == 0
                }
                let threshold = (small ? 0.35 : -0.15) * size
                if a.bounds.minY - b.bounds.maxY > threshold { continue }
                for p in a.elements {
                    for q in b.elements {
                        if q.left > p.right + 0.3 * size { break }
                        if p.left > q.right + 0.3 * size || p.base.bottom - q.base.top > threshold { continue }
                        a.clashes.append(p.bounds)
                        b.clashes.append(q.bounds)
                    }
                }
            }
        }
    }

    func check(_ part: [MathElement], unused: [MathShape], balanced: Bool) throws {
        let extent = part.extent
        if clashes.contains(where: { $0.minX < extent.maxX + size * 0.5 && $0.maxX > extent.minX - size * 0.5 }) {
            throw MathIssue.conflictingInk
        }
        var depth = 0, angles = 0, bars = 0
        for e in part {
            if let issue = e.issue { throw issue }
            if e.char == "⟨" { angles += 1 }
            else if e.char == "⟩" { angles -= 1 }
            else if MathSymbols.opening.contains(e.char) { depth += 1 }
            else if MathSymbols.closing.contains(e.char) { depth -= 1 }
            else if e.char == "|" || e.char == "∣" { bars += 1 }
            if e.char == "√" && e.base.tex == nil { throw MathIssue.missingRule }
        }
        if balanced && (depth != 0 || abs(angles) > bars) { throw MathIssue.unmatchedFence }
        let body = part.map(\.base).extent
        for shape in unused {
            let r = shape.bounds
            let over: CGFloat = shape.rule && r.minX > extent.minX - 1 && r.maxX < extent.maxX + 1 ? 0.3 * size : 1
            if r.minX < extent.maxX && r.maxX > extent.minX && r.minY < body.maxY + over && r.maxY > body.minY - over {
                // Shaded theorem boxes are painted before their contents.
                // A stroke through the formula or a later fill still conflicts.
                if let first = shape.firstGlyphAfterFill, r.contains(extent),
                   part.allSatisfy({ $0.glyphs.allSatisfy { $0 >= first } }) {
                    // A plot panel has independent graphics inside its frame.
                    let artwork = unused.contains { other in
                        let b = other.bounds
                        return !other.rule && b.width > 2 * size && b.height > 2 * size &&
                            b.width < 0.95 * r.width && r.contains(b)
                    }
                    if !artwork { continue }
                }
                throw MathIssue.conflictingInk
            }
        }
    }
}
