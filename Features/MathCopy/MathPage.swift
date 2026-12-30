import Foundation

/// Only value data in page coordinates survives a scan. No PDFPage, font, content stream
/// or parser is retained by the cache.
struct MathPage: Sendable {
    struct Letter: Sendable {
        let bounds: CGRect
        let text: String
        let original: String
    }

    struct Part: Sendable {
        let ids: [Int]
        let bounds: CGRect
        let tex: String
        let kind: MathKind
        let fence: String?
        let rows: [[Part]]

        init(_ element: MathElement) throws {
            ids = element.glyphs
            bounds = element.bounds
            tex = try MathWriter.write([element])
            kind = element.kind
            fence = MathSymbols.fences.contains(element.char) ? element.char : nil
            var inside = element.base.rows
            if !element.sub.isEmpty { inside.append(element.sub) }
            if !element.sup.isEmpty { inside.append(element.sup) }
            if element.hasScripts && element.base.tex == nil { inside.append([MathElement(element.base)]) }
            rows = try inside.map { try $0.map(Part.init) }
        }
    }

    struct Run: Sendable {
        let ids: [Int]
        let bounds: CGRect
        var tex: String?
        var semantic = false
        var rows: [[Part]] = []
        var issue: MathIssue?
        var display = false
        var opens = false
        var continues = false

        init(_ elements: [MathElement]) {
            ids = elements.flatMap(\.glyphs)
            bounds = elements.extent
        }

        mutating func recognize(_ elements: [MathElement], line: MathLine, shapes: [MathShape],
                                display: Bool, balanced: Bool, tag: String? = nil) {
            self.display = display
            if elements.count == 1, let element = elements.first, !element.hasScripts,
               element.issue == nil, let block = element.base.semanticDisplay {
                let base = element.base
                tex = base.tex
                self.display = block || display
                semantic = true
                return
            }
            do {
                try line.check(elements, unused: shapes, balanced: balanced)
                let wraps = line.wrapsNext && elements.last?.base === line.elements.last?.base
                let tex = try MathWriter.write(elements, continuing: wraps)
                rows = [try elements.map(Part.init)]
                self.tex = tex + (tag.map { " \\tag{\($0)}" } ?? "")
                opens = elements.last?.kind.isSign == true || elements.last?.kind == .punctuation
                continues = elements.first?.kind == .relation || (elements.first?.kind == .binary &&
                    elements.count > 1 && elements[1].left - elements[0].right > 0.12 * line.size)
            } catch { issue = error as? MathIssue ?? .incompleteStructure }
        }
    }

    struct Line: Sendable {
        var runs: [Run]
        let bounds: CGRect
        let size: CGFloat
        let baseline: CGFloat
        let block: Int
        var cell: MathGrid.Cell?
        var wrapsNext = false
    }

    let letters: [Letter]
    let lines: [Line]
    let bounds: CGRect
    let complete: Bool
    let wrappedFences: [WrappedFence]

    init(_ ink: MathDrawing) throws {
        var drawing = ink
        drawing.identifyMathSubsets()
        drawing.identifyTextItalics()
        let given = drawing.givenFormulas()
        let covered = Set(given.flatMap(\.glyphs))
        var result: [Line] = []
        for (block, indices) in drawing.textBlocks().enumerated() where !indices.isEmpty {
            try Task.checkCancellation()
            let region = indices.reduce(CGRect.null) { $0.union(drawing.glyphs[$1].bounds) }.insetBy(dx: -20, dy: -20)
            let exact = given.filter { box in box.glyphs.first.map(indices.contains) == true }
            let shapes = drawing.shapes.filter { s in
                region.intersects(s.bounds) && !exact.contains(where: { $0.bounds.insetBy(dx: -1, dy: -1).contains(s.bounds) })
            }
            for zone in drawing.regions(in: indices, shapes: shapes) {
                let frame = zone.cell?.bounds ?? zone.ids.reduce(CGRect.null) { $0.union(drawing.glyphs[$1].bounds) }
                    .insetBy(dx: -20, dy: -20)
                let regionShapes = shapes.filter { s in
                    zone.cell == nil ? frame.intersects(s.bounds) : frame.insetBy(dx: 0.3, dy: 0.3).contains(s.bounds)
                }
                let tags = exact.filter { box in box.glyphs.first.map(zone.ids.contains) == true }
                let parser = try MathParser(drawing, indices: zone.ids.filter { !covered.contains($0) },
                                            shapes: regionShapes, given: tags)
                let lines = try parser.pageLines()
                MathLine.findClashes(lines)
                let unused = parser.shapes.filter { $0.bounds.width < drawing.bounds.width * 0.9 }
                var part = Self.read(lines, page: zone.cell?.bounds ?? drawing.bounds, block: block, shapes: unused)
                if let cell = zone.cell {
                    for i in part.indices {
                        part[i].cell = cell
                        for j in part[i].runs.indices { part[i].runs[j].display = false }
                    }
                }
                result += part
            }
        }
        self.letters = drawing.glyphs.map { g in
            let raw = g.text.isEmpty ? g.char : g.text
            let text = g.char.isEmpty ? raw : g.char == "∙" ? "•" : g.char
            return Letter(bounds: g.bounds, text: text, original: raw)
        }
        self.bounds = drawing.bounds
        self.lines = result
        self.wrappedFences = Self.fencesAcrossLines(result)
        self.complete = drawing.complete && !letters.contains { $0.text.isEmpty }
    }

    private static func read(_ lines: [MathLine], page: CGRect, block: Int, shapes: [MathShape]) -> [Line] {
        let body = lines.filter { $0.words >= 3 }
        let ends = body.map { $0.bounds.maxX }
        let margins = ends.filter { x in ends.lazy.filter { abs($0 - x) < 0.6 }.prefix(3).count > 2 }
        let column = body.reduce(CGRect.null) { $0.union($1.bounds) }
        if !column.isNull {
            for (line, next) in zip(lines, lines.dropFirst()) { line.connect(to: next, column: column) }
        }
        var output = [Line]()
        var pending: [(MathLine, MathLine.Display)] = []
        func flush() {
            guard !pending.isEmpty else { return }
            defer { pending.removeAll(keepingCapacity: true) }
            if pending.count > 1 && pending.allSatisfy({ $0.1.tag == nil }),
               let combined = try? together(pending, shapes: shapes) {
                let middle = pending[pending.count / 2].0
                output.append(Line(runs: [combined], bounds: combined.bounds, size: middle.size, baseline: middle.y, block: block))
                return
            }
            for (line, display) in pending {
                var run = Run(line.elements)
                run.recognize(display.elements, line: line, shapes: shapes, display: true, balanced: true, tag: display.tag)
                output.append(Line(runs: [run], bounds: line.bounds, size: line.size, baseline: line.y, block: block))
            }
        }
        for (index, line) in lines.enumerated() {
            let hasColumn = body.contains { $0 !== line && $0.bounds.maxX >= line.bounds.minX && $0.bounds.minX <= line.bounds.maxX }
            var display = line.display(column: hasColumn ? column : nil, page: page, lines: lines, margins: margins)
            if display == nil && isMatrixRow(line, beside: lines, index: index) {
                display = MathLine.Display(elements: line.elements, tag: nil)
            }
            if display == nil, index + 1 < lines.count, line.words == 0, line.math.contains(true),
               !line.elements.contains(where: { $0.kind == .relation }) {
                let next = lines[index + 1]
                if next.elements.first?.kind == .relation, abs(next.bounds.minX - line.bounds.minX) < 0.4 * line.size,
                   (0.8...3).contains((line.y - next.y) / line.size), next.words == 0 {
                    display = MathLine.Display(elements: line.elements, tag: nil)
                }
            }
            if let display {
                if let last = pending.last?.0, last.y - line.y >= last.size * 4.5 { flush() }
                pending.append((line, display))
                continue
            }
            flush()
            var runs = [Run]()
            var i = 0
            for range in line.inlineRanges() {
                while i < range.lowerBound { runs.append(Run([line.elements[i]])); i += 1 }
                let part = Array(line.elements[range])
                var run = Run(part)
                let fromPrevious = range.lowerBound == 0 && index > 0 && lines[index - 1].wrapsNext
                let toNext = range.upperBound == line.elements.count && line.wrapsNext
                run.recognize(part, line: line, shapes: shapes, display: false, balanced: !fromPrevious && !toNext)
                runs.append(run)
                i = range.upperBound
            }
            while i < line.elements.count { runs.append(Run([line.elements[i]])); i += 1 }
            output.append(Line(runs: runs, bounds: line.bounds, size: line.size, baseline: line.y,
                               block: block, wrapsNext: line.wrapsNext))
        }
        flush()
        // A stranded limit or one cell of an unreadable array isn't a second formula.
        // Propagate uncertainty only through adjoining math, never through ordinary prose.
        var failed = [(CGRect, CGFloat, Bool)]()
        var candidates = [(Int, Int)]()
        for (i, line) in output.enumerated() {
            for (j, run) in line.runs.enumerated() {
                if run.issue != nil { failed.append((run.bounds, line.size, run.display || line.runs.count < 3)) }
                if run.tex != nil && !run.semantic { candidates.append((i, j)) }
            }
        }
        while let (bounds, em, alone) = failed.popLast() {
            for (i, j) in candidates {
                let line = output[i]
                let run = line.runs[j]
                guard run.tex != nil else { continue }
                let bare = run.display || line.runs.count < 3
                let size = max(em, line.size)
                let close = alone && bare
                let vicinity = bounds.insetBy(dx: (close ? -3 : -0.3) * size, dy: (close ? -0.6 : 0.05) * size)
                guard vicinity.intersects(run.bounds) else { continue }
                output[i].runs[j].tex = nil
                output[i].runs[j].issue = .incompleteStructure
                failed.append((run.bounds, line.size, bare))
            }
        }
        return output
    }

    /// With Times, math variables and ordinary italics can share the exact
    /// same face. Require a second matching row before inferring a matrix.
    private static func isMatrixRow(_ line: MathLine, beside lines: [MathLine], index: Int) -> Bool {
        func variables(_ row: MathLine) -> Bool {
            row.elements.count >= 2 &&
                row.elements.allSatisfy { $0.base.alphabet == .italic && $0.char.isLatinLetter } &&
                row.elements.indices.dropFirst().allSatisfy { row.gap($0) > 0.72 }
        }
        guard line.words == 0 && variables(line) else { return false }
        for j in [index - 1, index + 1] where lines.indices.contains(j) {
            let other = lines[j]
            if abs(line.y - other.y) <= 1.45 * line.size && line.elements.count == other.elements.count &&
                variables(other) && zip(line.elements, other.elements).allSatisfy({
                    abs($0.bounds.midX - $1.bounds.midX) < 0.15 * line.size
                }) { return true }
        }
        return false
    }

    private static func together(_ group: [(MathLine, MathLine.Display)], shapes: [MathShape]) throws -> Run? {
        let rows = group.map { $0.1.elements }
        let size = group[0].0.size
        let signs = rows.compactMap { row in row.firstIndex { $0.kind == .relation } }
        var result = Run(rows.flatMap { $0 })
        for (line, display) in group { try line.check(display.elements, unused: shapes, balanced: false) }
        if signs.count == rows.count && zip(rows, signs).allSatisfy({ abs($0[$1].left - rows[0][signs[0]].left) < 0.12 * size + 0.8 }) {
            let text = try zip(rows, signs).map { row, i in
                let left = try MathWriter.write(Array(row[..<i]))
                let right = try MathWriter.write(Array(row[i...]))
                return (left.isEmpty ? "" : left + " ") + "&" + right
            }
            result.tex = "\\begin{aligned} \(MathWriter.rows(text)) \\end{aligned}"
        } else if rows.dropFirst().allSatisfy({ row in
            row.first?.kind.isSign == true && abs(row.extent.minX - rows[0].extent.minX) < 0.45 * size
        }) {
            let text = try rows.map { "&" + (try MathWriter.write($0)) }
            result.tex = "\\begin{aligned} \(MathWriter.rows(text)) \\end{aligned}"
        } else {
            guard group[0].0.y - group[1].0.y <= 1.45 * size else { return nil }
            let spans = rows.flatMap { $0 }.sorted { $0.left < $1.left }
            var end = spans[0].right
            var cuts = [CGFloat]()
            for item in spans {
                if item.left - end > 0.72 * size { cuts.append((item.left + end) / 2) }
                end = max(end, item.right)
            }
            guard !cuts.isEmpty && cuts.count <= 16 else { return nil }
            var lines = [String]()
            for row in rows {
                var cells = [[MathElement]](repeating: [], count: cuts.count + 1)
                for item in row { cells[cuts.firstIndex { $0 > item.bounds.midX } ?? cuts.count].append(item) }
                if cells.contains(where: \.isEmpty) { return nil }
                lines.append(try cells.map { try MathWriter.write($0) }.joined(separator: " & "))
            }
            result.tex = "\\begin{matrix} \(MathWriter.rows(lines)) \\end{matrix}"
        }
        result.display = true
        result.rows = try rows.map { try $0.map(Part.init) }
        return result
    }
}
