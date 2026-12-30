import Foundation

extension MathDrawing {
    /// Look for gutters supported by prose on both sides. As in reference previews,
    /// neighboring rows can vote together when columns have staggered baselines.
    func textBlocks() -> [[Int]] {
        let all = Array(glyphs.indices)
        let width = bounds.width
        guard glyphs.count >= 20, width > 0 else { return [all] }
        let sizes = glyphs.map(\.size).sorted()
        let em = sizes[sizes.count / 2]
        let gap = max(0.015 * width, 0.95 * em)
        var rows: [(y: CGFloat, ids: [Int])] = []
        let body = all.filter { !glyphs[$0].centered && glyphs[$0].size >= 0.85 * em }
        for i in body.sorted(by: { glyphs[$0].baseline > glyphs[$1].baseline }) {
            let y = glyphs[i].baseline
            if let last = rows.last, last.y - y < 0.25 * em { rows[rows.count - 1].ids.append(i) }
            else { rows.append((y, [i])) }
        }
        guard rows.count >= 3 else { return [all] }
        struct Span {
            var bounds: CGRect
            var letters: Int
        }
        func coalesce(_ items: [Span]) -> [Span] {
            var spans = [Span]()
            for item in items.sorted(by: { $0.bounds.minX < $1.bounds.minX }) {
                if let last = spans.last, item.bounds.minX - last.bounds.maxX < gap {
                    spans[spans.count - 1] = Span(bounds: last.bounds.union(item.bounds), letters: last.letters + item.letters)
                } else { spans.append(item) }
            }
            return spans
        }
        let spans = rows.map { row in
            coalesce(row.ids.map { i in
                let g = glyphs[i]
                return Span(bounds: g.bounds, letters: g.char.isMathWord && !g.math ? 1 : 0)
            })
        }
        struct Vote {
            let left: CGFloat
            let right: CGFloat
            let row: Int
        }
        var votes = [Vote]()
        let raised = glyphs.filter { $0.centered || $0.size < 0.85 * em || $0.bounds.height > 0.85 * em }
        func vote(_ spans: [Span], row: Int) {
            for (left, right) in zip(spans, spans.dropFirst()) {
                let x = left.bounds.maxX, y = right.bounds.minX
                if x > bounds.minX + 0.18 * width && y < bounds.maxX - 0.18 * width &&
                    left.bounds.width > 0.115 * width && right.bounds.width > 0.115 * width &&
                    left.letters >= 6 && right.letters >= 6 {
                    // A small inline fraction can look like a gap between two
                    // long prose spans when only the main baseline is visible.
                    let y0 = rows[row].y
                    if raised.contains(where: {
                        $0.bounds.midX > x && $0.bounds.midX < y &&
                        $0.bounds.maxY > y0 - 0.2 * em && $0.bounds.minY < y0 + 0.8 * em
                    }) { continue }
                    votes.append(Vote(left: x, right: y, row: row))
                }
            }
        }
        for i in rows.indices {
            vote(spans[i], row: i)
            if i > 0, rows[i - 1].y - rows[i].y < 1.15 * em, spans[i].count == 1, spans[i - 1].count == 1 {
                vote(coalesce(spans[i - 1] + spans[i]), row: i)
            }
        }
        guard votes.count >= 3 && votes.count <= 512 else { return [all] }
        var cuts = [CGFloat]()
        var divided = Set<Int>()
        var support = 0
        while votes.count >= 3 && cuts.count < 2 {
            var best = [Vote]()
            for vote in votes {
                let x = (vote.left + vote.right) / 2
                let agreeing = votes.filter { $0.left <= x - 0.45 * gap && $0.right >= x + 0.45 * gap }
                if agreeing.count > best.count { best = agreeing }
            }
            guard best.count >= 3, let left = best.map(\.left).max(), let right = best.map(\.right).min() else { break }
            let cut = (left + right) / 2
            if !cuts.isEmpty && (best.count * 2 < support || Set(best.map(\.row)).count < 3) { break }
            support = max(support, best.count)
            divided.formUnion(best.map(\.row))
            cuts.append(cut)
            votes.removeAll { abs(($0.left + $0.right) / 2 - cut) < 0.19 * width }
        }
        guard !cuts.isEmpty else { return [all] }
        cuts.sort()
        let spanning = Set(rows.indices.filter { i in
            spans[i].contains { s in cuts.contains { s.bounds.minX < $0 - 0.1 * em && s.bounds.maxX > $0 + 0.1 * em } }
        })
        // A lone gap in an otherwise full-width paragraph is not another
        // section of columns, even if it happens to line up with the gutter.
        let evidence = divided.union(spanning).sorted()
        divided.removeAll(keepingCapacity: true)
        for (a, b) in zip(evidence, evidence.dropFirst()) where !spanning.contains(a) && !spanning.contains(b) {
            divided.insert(a)
            divided.insert(b)
        }
        guard !divided.isEmpty else { return [all] }
        if spanning.count > 2 * support {
            let votes = divided.sorted()
            guard votes.indices.dropFirst(2).contains(where: { votes[$0] - votes[$0 - 2] <= 5 }) else { return [all] }
        }

        // Change reading order only at whitespace between contrary pieces of
        // evidence. Cutting an em-wide strip around each spanning baseline
        // would leave limits, numerators and matrix rows in separate columns.
        var anchors = divided.union(spanning).map { (y: rows[$0].y + 0.25 * em, across: spanning.contains($0)) }
        // A full-width table can be set entirely below the body size used
        // for gutter voting. Its rules still delimit a single reading region.
        if let grid = MathGrid(shapes), !grid.rows.isEmpty,
           cuts.contains(where: { grid.bounds.minX < $0 && $0 < grid.bounds.maxX }) {
            anchors.removeAll { (grid.bounds.minY...grid.bounds.maxY).contains($0.y) }
            anchors.append((grid.bounds.maxY, true))
            anchors.append((grid.bounds.minY, true))
        }
        anchors.sort { $0.y > $1.y }
        guard let last = anchors.last else { return [all] }
        let ink = glyphs.map(\.bounds).sorted { $0.minY < $1.minY }
        func boundary(after top: CGFloat, before bottom: CGFloat) -> CGFloat {
            var edge = bottom, largest: CGFloat = 0, cut = (top + bottom) / 2
            for box in ink where box.maxY > bottom {
                if box.minY >= top { break }
                if box.minY - edge > largest {
                    largest = box.minY - edge
                    cut = (box.minY + edge) / 2
                }
                edge = max(edge, box.maxY)
                if edge >= top { break }
            }
            return cut
        }
        var sections = [(lower: CGFloat, across: Bool)]()
        for (a, b) in zip(anchors, anchors.dropFirst()) where a.across != b.across {
            sections.append((boundary(after: a.y, before: b.y), a.across))
        }
        sections.append((-.infinity, last.across))
        let columns = cuts.count + 1
        var blocks = [[Int]](repeating: [], count: columns * sections.count)
        for i in all {
            let g = glyphs[i]
            let slot = sections.firstIndex { g.bounds.midY >= $0.lower } ?? sections.count - 1
            let side = sections[slot].across ? 0 : cuts.firstIndex { g.bounds.midX < $0 } ?? cuts.count
            blocks[slot * columns + side].append(i)
        }
        return blocks.filter { !$0.isEmpty }
    }
}
