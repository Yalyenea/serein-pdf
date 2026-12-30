import Foundation

/// Selection order is visual, including separate columns. The PDFKit text ranges
/// used to represent it can be discontinuous and in a different order.
extension MathPage {
    struct Slice {
        var ids = IndexSet()
        var rects = [CGRect]()
    }

    struct WrappedFence: Sendable {
        let opening: (line: Int, part: Part)
        let closing: (line: Int, part: Part)
    }

    static func fencePairs(in row: [Part]) -> [(Int, Int)] {
        var pairs = [(Int, Int)]()
        var stack = [Int]()
        for (i, item) in row.enumerated() {
            guard let fence = item.fence else { continue }
            if MathSymbols.opening.contains(fence) { stack.append(i) }
            else if MathSymbols.closing.contains(fence), let start = stack.last,
                    (row[start].fence == "⟨") == (fence == "⟩") {
                stack.removeLast()
                pairs.append((start, i))
            }
        }
        return pairs
    }

    // Keep both physical locations. A drag which crosses the opening
    // parenthesis ends at the closing parenthesis, not at the end of the
    // entire formula. A native text range cannot safely be enlarged like this.
    static func fencesAcrossLines(_ lines: [Line]) -> [WrappedFence] {
        var pairs = [WrappedFence]()
        for i in lines.indices where joins(lines, i) {
            if i > 0 && lines[i].runs.count == 1 && joins(lines, i - 1) { continue }
            var parts = [(line: Int, part: Part)]()
            var j = i
            repeat {
                let run = j == i ? lines[j].runs.last : lines[j].runs.first
                for part in run?.rows.first ?? [] where part.fence != nil { parts.append((j, part)) }
                if j > i && lines[j].runs.count != 1 { break }
                j += 1
            } while joins(lines, j - 1)
            for (a, b) in fencePairs(in: parts.map(\.part)) where parts[a].line != parts[b].line {
                pairs.append(WrappedFence(opening: parts[a], closing: parts[b]))
            }
        }
        return pairs
    }

    var improvesSelection: Bool {
        guard let first = lines.first else { return false }
        return first.block != lines.last?.block || lines.contains { line in
            line.runs.contains { $0.tex != nil || $0.issue != nil }
        }
    }

    /// Runs remain separate for dragging a subexpression on a single line.
    /// A double-click includes both sides of a verified line break.
    func formulaParts(line i: Int, run j: Int) -> [(Line, Run)] {
        var head = i, tail = i
        if j == 0 {
            while head > 0, Self.joins(lines, head - 1) {
                head -= 1
                if lines[head].runs.count != 1 { break }
            }
        }
        if j == lines[i].runs.count - 1 {
            while Self.joins(lines, tail) {
                tail += 1
                if lines[tail].runs.count != 1 { break }
            }
        }
        return (head...tail).map { index in
            let line = lines[index]
            let run = index == i ? j : index < i ? line.runs.count - 1 : 0
            return (line, line.runs[run])
        }
    }

    private static func joins(_ lines: [Line], _ i: Int) -> Bool {
        guard lines[i].wrapsNext, i + 1 < lines.count, lines[i].block == lines[i + 1].block,
              lines[i].cell == nil, let end = lines[i].runs.last, let start = lines[i + 1].runs.first else { return false }
        return !end.display && !start.display && end.opens && end.tex != nil && start.tex != nil
    }

    func formula(at point: CGPoint) -> Slice? {
        guard let i = nearestLine(to: point) else { return nil }
        let line = lines[i]
        for (j, run) in line.runs.enumerated() where run.tex != nil || run.issue != nil {
            let inset = 0.12 * line.size
            guard run.bounds.insetBy(dx: -inset, dy: -inset).contains(point) else { continue }
            let rects = segments(for: run.ids, in: run, line: line)
            if rects.contains(where: { $0.insetBy(dx: -inset, dy: 0).contains(point) }) {
                let parts = formulaParts(line: i, run: j)
                if parts.count == 1 { return Slice(ids: IndexSet(run.ids), rects: rects) }
                var regions = parts.flatMap { segments(for: $1.ids, in: $1, line: $0) }
                Self.trimOverlaps(&regions)
                return Slice(ids: IndexSet(parts.flatMap { $1.ids }), rects: regions)
            }
        }
        return nil
    }

    func nearText(_ point: CGPoint) -> Bool {
        // An indented first line can start a word's width from the gutter.
        let reach: CGFloat = lines.first?.block == lines.last?.block ? 1.5 : 3
        return lines.contains {
            $0.cell?.bounds.contains(point) == true || $0.bounds.insetBy(dx: -$0.size * reach, dy: -$0.size).contains(point)
        }
    }

    private func nearestLine(to point: CGPoint, preferred: Int? = nil) -> Int? {
        var best: Int?
        var distance = CGFloat.infinity
        var insideCell = false
        for (i, line) in lines.enumerated() {
            // Cell padding belongs to that cell. The distance cap for prose
            // margins would otherwise tie all short entries in a sparse row.
            if line.cell?.bounds.contains(point) == true {
                if !insideCell { insideCell = true; distance = .infinity }
            } else if insideCell { continue }
            let frame = line.bounds
            let dy = max(frame.minY - point.y, point.y - frame.maxY, 0)
            let dx = max(frame.minX - point.x, point.x - frame.maxX, 0)
            // A short final line must remain reachable from the margin. Hold the
            // original column over the gutter until the pointer reaches new ink.
            let penalty = preferred != nil && line.block != preferred && dx > 0 ? line.size * 1.3 : 0
            let limit: CGFloat = preferred == line.block ? 0.4 : 1.5
            let cost = dy + min(limit * line.size, dx * 0.28) + penalty +
                0.08 * min(abs(frame.midY - point.y), line.size)
            if cost < distance { distance = cost; best = i }
        }
        return best
    }

    /// Either end can be nil for the open edge of a multi-page selection.
    func slice(from anchor: CGPoint?, to focus: CGPoint?) -> Slice? {
        guard !lines.isEmpty else { return nil }
        var start = anchor, end = focus
        var first = anchor.flatMap { nearestLine(to: $0) } ?? 0
        var last = focus.flatMap { nearestLine(to: $0) } ?? lines.count - 1
        if let anchor, let focus {
            // Either endpoint may be in the gutter, including the anchor
            // of a reversed drag. Prefer the column with the closer edge.
            func edgeDistance(_ point: CGPoint, _ index: Int) -> CGFloat {
                let line = lines[index]
                return max(0, line.bounds.minX - point.x, point.x - line.bounds.maxX) / line.size
            }
            let a = edgeDistance(anchor, first), b = edgeDistance(focus, last)
            if b > 0 && (a < b || (a == b && first < last)) {
                last = nearestLine(to: focus, preferred: lines[first].block) ?? last
            } else if a > 0 {
                first = nearestLine(to: anchor, preferred: lines[last].block) ?? first
            }
        }
        if first > last || (first == last && (start?.x ?? -.infinity) > (end?.x ?? .infinity)) {
            swap(&first, &last)
            swap(&start, &end)
        }
        func includes(_ edge: (line: Int, part: Part)) -> Bool {
            let x = edge.part.bounds.midX
            return first <= edge.line && edge.line <= last &&
                (edge.line != first || x >= (start?.x ?? -.infinity)) &&
                (edge.line != last || x < (end?.x ?? .infinity))
        }
        for pair in wrappedFences {
            let a = pair.opening, b = pair.closing
            guard includes(a) != includes(b) else { continue }
            if includes(a) {
                last = b.line
                end = CGPoint(x: b.part.bounds.maxX, y: b.part.bounds.midY)
            } else {
                first = a.line
                start = CGPoint(x: a.part.bounds.minX, y: a.part.bounds.midY)
            }
        }
        var selection = Slice()
        for i in first...last {
            let line = lines[i]
            let left = i == first ? start : nil
            let right = i == last ? end : nil
            let x0 = left?.x ?? -.infinity, x1 = right?.x ?? .infinity
            var segments = [CGRect]()
            for run in line.runs {
                guard run.bounds.maxX > x0 && run.bounds.minX < x1 else { continue }
                let ids: [Int]
                if x0 <= run.bounds.minX && x1 >= run.bounds.maxX {
                    ids = run.ids
                } else if run.tex != nil || run.issue != nil {
                    ids = selectedMath(run, left: left, right: right)
                } else {
                    ids = run.ids.filter { (x0..<x1).contains(letters[$0].bounds.midX) }
                }
                guard !ids.isEmpty else { continue }
                for id in ids { selection.ids.insert(id) }
                for frame in self.segments(for: ids, in: run, line: line) {
                    if let previous = segments.last, frame.minX - previous.maxX < 1.15 * line.size,
                       frame.minY < previous.maxY, frame.maxY > previous.minY {
                        segments[segments.count - 1] = previous.union(frame)
                    } else { segments.append(frame) }
                }
            }
            selection.rects += segments
        }
        guard !selection.ids.isEmpty else { return nil }
        Self.trimOverlaps(&selection.rects)
        return selection
    }

    private func selectedMath(_ run: Run, left: CGPoint?, right: CGPoint?) -> [Int] {
        let x0 = left?.x ?? -.infinity, x1 = right?.x ?? .infinity
        // Once a drag crosses one side of a pair, include the other side.
        // Selecting just the expression inside the pair still works.
        func chosenParts(_ row: [Part]) -> [Int] {
            guard var start = row.firstIndex(where: { (x0..<x1).contains($0.bounds.midX) }),
                  var end = row.lastIndex(where: { (x0..<x1).contains($0.bounds.midX) }) else { return [] }
            for (from, i) in Self.fencePairs(in: row) {
                if from < start && (start...end).contains(i) { start = from }
                if i > end && (start...end).contains(from) { end = i }
            }
            return row[start...end].flatMap(\.ids)
        }
        // The row containing both ends wins. Crossing a rule or the edge of a
        // matrix selects the enclosing object, not a broken pair of delimiters.
        func parts(_ rows: [[Part]]) -> [Int]? {
            if let left, let right {
                for row in rows {
                    let bounds = row.reduce(CGRect.null) { $0.union($1.bounds) }.insetBy(dx: -0.7, dy: -0.7)
                    if bounds.contains(left) && bounds.contains(right) {
                        if let child = row.first(where: { $0.bounds.minX <= x0 && $0.bounds.maxX >= x1 }),
                           let inner = parts(child.rows) { return inner }
                        return chosenParts(row)
                    }
                }
            }
            return nil
        }
        if let inner = parts(run.rows) { return inner }
        if run.rows.count == 1, let row = run.rows.first {
            var chosen = chosenParts(row)
            let members = Set(row.flatMap(\.ids))
            chosen += run.ids.filter { !members.contains($0) && (x0..<x1).contains(letters[$0].bounds.midX) }
            return chosen
        }
        return (x0..<x1).contains(run.bounds.midX) ? run.ids : []
    }

    private func segments(for ids: [Int], in run: Run, line: Line) -> [CGRect] {
        let full = ids.count == run.ids.count
        let em = line.size
        let boxes: [CGRect]
        // Keep the whitespace between a display and its number clear.
        if full && run.display && run.rows.count == 1 && run.rows[0].flatMap(\.ids).count < ids.count {
            let equation = run.rows[0].reduce(CGRect.null) { $0.union($1.bounds) }
            let tag = ids.lazy.map { letters[$0].bounds }.filter { !$0.intersects(equation) }
                .reduce(CGRect.null) { $0.union($1) }
            boxes = tag.isNull ? [run.bounds] : [equation, tag].sorted { $0.minX < $1.minX }
        } else {
            boxes = [full ? run.bounds : ids.reduce(CGRect.null) { $0.union(letters[$1].bounds) }]
        }
        return boxes.compactMap { ink in
            guard !ink.isEmpty && !ink.isNull else { return nil }
            let onLine = full || (run.tex == nil && run.issue == nil)
            let bottom = onLine ? min(ink.minY - 0.05 * em, line.baseline - 0.2 * em) : ink.minY - 0.08 * em
            let top = onLine ? max(ink.maxY + 0.05 * em, line.baseline + 0.8 * em) : ink.maxY + 0.08 * em
            let rect = CGRect(x: ink.minX, y: bottom, width: ink.width, height: top - bottom).intersection(bounds)
            return rect.isEmpty ? nil : rect
        }
    }

    // The overlay and actual PDF annotations must agree. Adjacent lines share
    // the overlap, so no strip gets a second coating of translucent color.
    static func trimOverlaps(_ rects: inout [CGRect]) {
        guard rects.count > 1 else { return }
        // Reading order can put dozens of table cells between two visually
        // adjacent rows. Sweep by height, retaining the original output order.
        let order = rects.indices.sorted { rects[$0].maxY > rects[$1].maxY }
        var active = [Int]()
        for i in order {
            let top = rects[i].maxY
            active.removeAll { rects[$0].isEmpty || rects[$0].minY >= top }
            for j in active {
                let a = rects[j], b = rects[i]
                let overlap = a.intersection(b)
                guard !overlap.isEmpty else { continue }
                if a.contains(b) { rects[i] = .null; break }
                if b.contains(a) { rects[j] = .null; continue }
                if overlap.height > 0.65 * min(a.height, b.height) && overlap.width < min(a.width, b.width) {
                    let (left, right) = a.midX < b.midX ? (j, i) : (i, j)
                    let edge = rects[right].maxX
                    rects[left].size.width = overlap.midX - rects[left].minX
                    rects[right].origin.x = overlap.midX
                    rects[right].size.width = edge - overlap.midX
                } else {
                    let (upper, lower) = a.midY > b.midY ? (j, i) : (i, j)
                    let edge = rects[upper].maxY
                    rects[lower].size.height = overlap.midY - rects[lower].minY
                    rects[upper].origin.y = overlap.midY
                    rects[upper].size.height = edge - overlap.midY
                }
            }
            if !rects[i].isEmpty { active.append(i) }
        }
        rects.removeAll { $0.isEmpty }
    }
}
