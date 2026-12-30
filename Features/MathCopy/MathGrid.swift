import Foundation

/// A vertical rule may be made up of one short path for each row. Only a
/// continuous rule crossed by a horizontal rule is evidence of a grid.
struct MathGrid {
    let bounds: CGRect
    let columns: [CGFloat]
    let rows: [CGFloat]
    let rules: Set<MathShape>

    init?(_ shapes: [MathShape]) {
        guard shapes.count >= 2 && shapes.count < 2_048 else { return nil }
        let vertical = shapes.filter {
            $0.outline == nil && $0.bounds.width < 1.6 && $0.bounds.height > 5
        }.sorted {
            $0.bounds.midX == $1.bounds.midX ? $0.bounds.minY < $1.bounds.minY : $0.bounds.midX < $1.bounds.midX
        }
        guard !vertical.isEmpty else { return nil }
        var bars = [CGRect]()
        for shape in vertical {
            let r = shape.bounds
            if let last = bars.last, abs(r.midX - last.midX) < 0.35, r.minY < last.maxY + 1.5, r.maxY > last.minY - 1.5 {
                bars[bars.count - 1] = last.union(r)
            } else { bars.append(r) }
        }
        let horizontal = shapes.filter { $0.rule && $0.bounds.width > 28 }
        guard !horizontal.isEmpty, let bar = bars.filter({ bar in
            bar.height > 20 && horizontal.contains { $0.bounds.intersects(bar) }
        }).max(by: { $0.height < $1.height }) else { return nil }
        let lines = horizontal.filter { bar.intersects($0.bounds) }
        guard let main = lines.max(by: { $0.bounds.width < $1.bounds.width })?.bounds else { return nil }
        let across = lines.filter { abs($0.bounds.minX - main.minX) < 1 && abs($0.bounds.maxX - main.maxX) < 1 }
        let down = bars.filter {
            abs($0.minY - bar.minY) < 1 && abs($0.maxY - bar.maxY) < 1 &&
                $0.midX > main.minX + 1 && $0.midX < main.maxX - 1
        }
        guard !down.isEmpty else { return nil }
        columns = down.map(\.midX).sorted()
        rows = across.map { $0.bounds.midY }.filter { $0 > bar.minY + 1 && $0 < bar.maxY - 1 }.sorted(by: >)
        bounds = CGRect(x: main.minX, y: bar.minY, width: main.width, height: bar.height)
        rules = Set(across + vertical.filter { shape in down.contains { $0.contains(shape.bounds) } })
    }

    struct Cell: Equatable, Sendable {
        let row, column, columns: Int
        let bounds: CGRect
    }
}

extension MathDrawing {
    struct Region {
        let ids: [Int]
        var cell: MathGrid.Cell?
    }

    /// Partition a ruled text table before looking for fractions. Otherwise a
    /// horizontal border can capture the values of two unrelated cells.
    func regions(in ids: [Int], shapes: [MathShape]) -> [Region] {
        let whole = [Region(ids: ids)]
        guard let grid = MathGrid(shapes), !grid.rows.isEmpty, grid.columns.count >= 1,
              grid.bounds.width > 0.2 * bounds.width, grid.rows.count * grid.columns.count < 512 else { return whole }
        let xs = [grid.bounds.minX] + grid.columns + [grid.bounds.maxX]
        let breaks = rowBreaks(in: grid, ids: ids)
        guard breaks.count >= 2 else { return whole }
        let ys = [grid.bounds.maxY] + breaks + [grid.bounds.minY]
        let columns = xs.count - 1
        guard (ys.count - 1) * columns <= 512 else { return whole }
        var cells = [[Int]](repeating: [], count: (ys.count - 1) * columns)
        var before = [Int](), after = [Int]()
        var letters = 0
        for i in ids {
            let r = glyphs[i].bounds
            if r.midY > grid.bounds.maxY { before.append(i); continue }
            if r.midY < grid.bounds.minY { after.append(i); continue }
            guard r.midX >= grid.bounds.minX, r.midX <= grid.bounds.maxX else { return whole }
            let row = breaks.firstIndex { $0 < r.midY } ?? breaks.count
            let col = grid.columns.firstIndex { $0 > r.midX } ?? grid.columns.count
            cells[row * columns + col].append(i)
            if !glyphs[i].math && glyphs[i].char.isMathWord { letters += 1 }
        }
        guard letters >= 12, cells.filter({ !$0.isEmpty }).count * 2 >= cells.count else { return whole }
        var result = [Region]()
        if !before.isEmpty { result.append(Region(ids: before)) }
        for (i, members) in cells.enumerated() where !members.isEmpty {
            let row = i / columns, col = i % columns
            let rect = CGRect(x: xs[col], y: ys[row + 1], width: xs[col + 1] - xs[col], height: ys[row] - ys[row + 1])
            result.append(Region(ids: members, cell: .init(row: row, column: col, columns: columns, bounds: rect)))
        }
        if !after.isEmpty { result.append(Region(ids: after)) }
        return result
    }

    /// A table may rule only its header and footer. Inside a tall band
    /// require a common baseline across most columns before inserting a break.
    private func rowBreaks(in grid: MathGrid, ids: [Int]) -> [CGFloat] {
        let inside = ids.map { glyphs[$0] }.filter { !$0.centered && grid.bounds.contains($0.bounds) }
        guard !inside.isEmpty else { return grid.rows }
        let em = inside.map(\.size).sorted()[inside.count / 2]
        var votes = [(y: CGFloat, columns: Set<Int>)]()
        for g in inside.sorted(by: { $0.baseline > $1.baseline }) where g.size > em * 0.86 {
            let col = grid.columns.firstIndex { $0 > g.bounds.midX } ?? grid.columns.count
            if let prior = votes.last, prior.y - g.baseline < 0.18 * em {
                votes[votes.count - 1].columns.insert(col)
            } else { votes.append((g.baseline, [col])) }
        }
        let full = votes.filter { $0.columns.count * 4 >= 3 * (grid.columns.count + 1) }
        var cuts = grid.rows
        for (a, b) in zip(full, full.dropFirst()) where a.y - b.y > 0.86 * em {
            if !grid.rows.contains(where: { $0 < a.y && $0 > b.y }) {
                cuts.append((a.y + b.y) / 2 + 0.25 * em)
            }
        }
        return cuts.sorted(by: >)
    }
}

extension MathParser {
    /// Unfenced arrays can have blank cells. Require visible row and column
    /// dividers and align the cell centers independently of PDF drawing order.
    func readRuledArray() {
        guard let grid = MathGrid(shapes), !grid.rows.isEmpty else { return }
        let inside = boxes.filter { grid.bounds.contains(CGPoint(x: $0.mid, y: $0.bounds.midY)) }
        guard inside.count >= 4 && inside.count < 256, inside.contains(where: \.math),
              inside.allSatisfy({ !$0.word && grid.bounds.insetBy(dx: -1, dy: -1).contains($0.bounds) }) else { return }
        let size = inside.lineSize
        let rows = lines(inside, size: size)
        guard rows.count >= 2, let cuts = try? columnCuts(rows, size: size, cases: false),
              cuts.count >= grid.columns.count, cuts.count <= 24, rows.count <= 32 else { return }
        let vertical = Set(cuts.indices.filter { i in grid.columns.contains { abs(cuts[i] - $0) < 0.45 * size } })
        let horizontal = Set(grid.rows.map { y in rows.prefix { $0.extent.midY > y }.count })
        guard vertical.count == grid.columns.count, horizontal.count == grid.rows.count,
              !horizontal.contains(0), !horizontal.contains(rows.count) else { return }
        let table = MathBox(merging: inside)
        table.centered = true
        table.kind = .inner
        table.bounds = grid.bounds
        table.y = grid.bounds.midY
        var cells = [[String]]()
        for line in rows {
            var entries = [[MathBox]](repeating: [], count: cuts.count + 1)
            for b in line { entries[cuts.firstIndex(where: { $0 > b.mid }) ?? cuts.count].append(b) }
            var values = [String]()
            for entry in entries {
                guard !entry.isEmpty else { values.append(""); continue }
                guard let elements = try? row(entry), let value = try? MathWriter.write(elements) else { return }
                table.rows.append(elements)
                values.append(value)
            }
            cells.append(values)
        }
        table.tex = MathWriter.array(cells, vertical: vertical, horizontal: horizontal)
        shapes.removeAll(where: grid.rules.contains)
        replace(inside, with: table)
    }
}
