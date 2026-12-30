import Foundation

extension MathParser {
    /// Collect full-size baselines first. The smaller marks belong to the closest row.
    func lines(_ boxes: [MathBox], size: CGFloat) -> [[MathBox]] {
        guard !boxes.isEmpty else { return [] }
        var rows: [(y: CGFloat, boxes: [MathBox])] = []
        var small = [MathBox]()
        for b in boxes.sorted(by: { $0.centered == $1.centered ? $0.left < $1.left : !$0.centered }) {
            let y = b.baseline(at: size)
            // A row may consist entirely of fractions whose children are in
            // script size. The fraction rule still sits on the full-size axis.
            let large = b.centered && MathSymbols.large.contains(b.char)
            if (b.size < 0.87 * size && !(b.centered && b.kind == .inner)) || ((!b.centered || large) && rows.contains(where: {
                abs($0.y - y) > (large ? 0.16 : 0.1) * size && abs($0.y - y) < 0.55 * size
            })) { small.append(b); continue }
            if let index = rows.firstIndex(where: { abs($0.y - y) < (b.centered ? 0.16 : 0.06) * size + slack }) {
                rows[index].boxes.append(b)
            } else { rows.append((y, [b])) }
        }
        guard !rows.isEmpty else { return [small] }
        for b in small {
            let y = b.y - 0.1 * size
            let index = rows.indices.min { abs(y - rows[$0].y) < abs(y - rows[$1].y) }!
            rows[index].boxes.append(b)
        }
        return rows.sorted { $0.y > $1.y }.map(\.boxes)
    }

    func matrices(in boxes: [MathBox], depth: Int) throws -> [MathBox] {
        var current = boxes
        let openers = boxes.filter {
            $0.tall && (MathSymbols.opening.contains($0.char) || MathSymbols.bars.contains($0.char))
        }.sorted { $0.left > $1.left }
        guard openers.count <= 256 else { throw MathIssue.tooComplex }
        var used = Set<MathBox>()
        for open in openers where !used.contains(open) && current.contains(open) {
            let close = current.filter { b in
                b !== open && b.tall && !used.contains(b) && b.left >= open.right - 0.1 * open.size &&
                (MathSymbols.bars.contains(open.char) ? b.char == open.char : MathSymbols.closing.contains(b.char)) &&
                abs(b.top - open.top) < 0.2 * open.size + slack && abs(b.bottom - open.bottom) < 0.2 * open.size + slack
            }.min { $0.left < $1.left }
            guard close != nil || open.char == "{" else { continue }
            let right = close?.left ?? .infinity
            var inside = current.filter {
                $0 !== open && $0 !== close && $0.mid > open.right - 0.1 * $0.size && $0.mid < right &&
                $0.y > open.bottom - 0.2 * open.size && $0.y < open.top - 0.1 * open.size
            }
            guard !inside.isEmpty else { continue }
            guard inside.count <= 1000 else { throw MathIssue.tooComplex }
            if close == nil { inside = caseContents(open, inside) }
            let size = inside.lineSize
            let rows = lines(inside, size: size)
            guard rows.count >= 2 else {
                if let close { used.insert(close) }
                continue
            }
            let all = [open] + inside + (close.map { [$0] } ?? [])
            let box = MathBox(merging: all)
            box.kind = .inner
            box.y = open.bounds.midY
            box.centered = true
            box.math = true
            box.size = size
            do {
                if let issue = box.issue { throw issue }
                let baselines = rows.map { line in
                    line.first { !$0.centered && $0.size > 0.87 * size }?.y ?? line[0].baseline(at: size)
                }
                let steps = zip(baselines, baselines.dropFirst()).map { ($0 - $1) / size }
                guard steps.allSatisfy({ $0 > 0.7 }) else { throw MathIssue.conflictingInk }
                let cuts = try columnCuts(rows, size: size, cases: close == nil)
                guard rows.count * (cuts.count + 1) <= 1024 else { throw MathIssue.tooComplex }
                var cells = [[String]]()
                for line in rows {
                    var columns = [[MathBox]](repeating: [], count: cuts.count + 1)
                    for b in line { columns[cuts.firstIndex(where: { $0 > b.mid }) ?? cuts.count].append(b) }
                    cells.append(try columns.map { cell in
                        if cell.isEmpty { return "" }
                        let elements = try row(cell, depth: depth + 1)
                        box.rows.append(elements)
                        return try MathWriter.write(elements)
                    })
                }
                let pair = (open.char + (close?.char ?? "")).replacingOccurrences(of: "∣", with: "|")
                    .replacingOccurrences(of: "∥", with: "‖")
                let small = !open.glyphs.isEmpty && size < 0.87 * open.size
                let body = MathWriter.rows(cells.map { $0.joined(separator: " & ") })
                let ruled = close.map { matrixRules(open, $0, cuts: cuts, size: size) } ?? []
                if pair == "()" && cells.count == 2 && cuts.isEmpty && steps[0] > (small ? 1.02 : 1.29) && steps[0] < 1.5 {
                    box.tex = "\\binom{\(cells[0][0])}{\(cells[1][0])}"
                } else if ruled.isEmpty, let env = MathSymbols.environments[pair] {
                    box.tex = "\\begin{\(env)} \(body) \\end{\(env)}"
                } else if let close, let left = MathSymbols.commands[open.char]?.name,
                          let right = MathSymbols.commands[close.char]?.name {
                    let env = ruled.isEmpty ? "matrix" : "array"
                    let spec = "c" + cuts.indices.map { ruled.contains($0) ? "|c" : "c" }.joined()
                    let columns = ruled.isEmpty ? "" : "{\(spec)}"
                    box.tex = "\\left\(left)\\begin{\(env)}\(columns) \(body) \\end{\(env)}\\right\(right)"
                } else { throw MathIssue.incompleteStructure }
            } catch {
                box.issue = error as? MathIssue ?? .incompleteStructure
                box.tex = ""
            }
            let gone = Set(all)
            current.removeAll { gone.contains($0) }
            current.append(box)
        }
        return current
    }

    /// A cases environment is open on the right. The rest of the equation resumes on
    /// the brace's math axis, usually after a quad or the thin blank at the end of the array.
    private func caseContents(_ open: MathBox, _ inside: [MathBox]) -> [MathBox] {
        let size = inside.lineSize
        let axis = open.bounds.midY - 0.25 * size
        let sorted = inside.ordered()
        func onAxis(_ b: MathBox) -> Bool { abs(b.y - axis) < 0.08 * size + slack }
        func main(_ b: MathBox) -> Bool { !b.centered && b.size > 0.87 * size }
        var end = sorted[0].right
        for i in 1..<sorted.count {
            let current = sorted[i]
            defer { end = max(end, current.right) }
            let gap = (current.left - end) / size
            guard gap > 0.06 else { continue }
            let tail = sorted[i...].filter(main)
            guard !tail.isEmpty, tail.allSatisfy(onAxis) else { continue }
            let before = Array(sorted[..<i])
            let rows = lines(before, size: size)
            guard rows.count > 1 else { continue }
            let middle = before.contains { main($0) && onAxis($0) }
            var threshold: CGFloat = middle ? 1.25 : 0.72
            let punctuation = current.kind == .punctuation || current.char == "."
            if current.kind.isSign || punctuation {
                let lasts = rows.compactMap { $0.max { $0.right < $1.right } }
                let ends = punctuation && middle && lasts.contains { $0.kind == .punctuation || $0.char == "." }
                let reach = lasts.reduce(end) { max($0, $1.right + ($1.size > 0.87 * size ? MathWriter.lean($1) : 0.05) * size) }
                let extra = (current.left - reach) / size - (punctuation ? 0 : current.kind == .binary ? 0.22 : 0.28)
                let own = middle && !punctuation && extra > min(max(0.12, 1.2 / size), 0.15) + 0.013 + slack / size
                if !ends && extra > (own ? 0.36 : max(0.07, slack / size)) { threshold = 0 }
            }
            if gap >= threshold { return before }
        }
        return sorted
    }

    func columnCuts(_ rows: [[MathBox]], size: CGFloat, cases: Bool) throws -> [CGFloat] {
        let spans = rows.flatMap { line -> [CGRect] in
            let ordered = line.ordered()
            return ordered.enumerated().map { i, box in
                var r = box.bounds
                if i > 0 && box.char == "(" && i + 1 < ordered.count && ordered[i + 1].char == "mod" {
                    r = r.union(ordered[i - 1].bounds)
                }
                return r
            }
        }.sorted { $0.minX < $1.minX }
        func free(_ x: CGFloat) -> Bool {
            rows.allSatisfy { line in
                let row = line.filter { $0.centered || $0.size > 0.87 * size }.ordered()
                guard let i = row.firstIndex(where: { $0.left > x }), i > 0 else { return false }
                let a = row[i - 1], b = row[i]
                let after = i + 1 < row.count ? row[i + 1].left - b.right : CGFloat.infinity
                func lone(_ b: MathBox) -> Bool { b.kind.isSign && !["⟹", "⟸", "⟺"].contains(b.char) }
                if (i == 1 && lone(a)) || (i + 1 == row.count && lone(b)) || (lone(a) && lone(b) && after > 0.2 * size) { return true }
                let sign = b.kind == .binary && after < 0.1 * size
                return ![.binary, .relation, .punctuation, .op, .open].contains(a.kind) &&
                    (sign || ![.binary, .relation, .punctuation, .close].contains(b.kind)) && b.char != "mod"
            }
        }
        var cuts = [CGFloat]()
        var end = spans[0].maxX
        for r in spans {
            let gap = (r.minX - end) / size
            let x = (r.minX + end) / 2
            if gap > 0.72 { cuts.append(x) }
            else if !cases && gap > 0.2 && free(x) {
                guard gap > 0.35 else { throw MathIssue.ambiguousColumns }
                cuts.append(x)
            }
            if cases && !cuts.isEmpty { break }
            end = max(end, r.maxX)
        }
        return cuts
    }

    private func matrixRules(_ open: MathBox, _ close: MathBox, cuts: [CGFloat], size: CGFloat) -> Set<Int> {
        var ruled = Set<Int>()
        for (i, cut) in cuts.enumerated() {
            let lines = shapes.filter {
                let r = $0.bounds
                return r.minX > open.right && r.maxX < close.left && r.width < 0.12 * size && abs(r.midX - cut) < 0.6 * size &&
                    r.maxY < open.top + 0.3 * size && r.minY > open.bottom - 0.3 * size
            }
            if lines.reduce(0, { $0 + $1.bounds.height }) >= 0.75 * open.bounds.height {
                let used = Set(lines)
                shapes.removeAll(where: used.contains)
                ruled.insert(i)
            }
        }
        return ruled
    }
}
