import Foundation

struct MathCopyResult: Sendable {
    var text = ""
    var recognized = 0
    var preserved = 0

    fileprivate func textWithMath() -> String {
        recognized == 0 && text.contains("$") ? text.replacingOccurrences(of: "$", with: "\\$") : text
    }

    mutating func append(_ page: Self, separate: Bool = false) {
        if page.text.isEmpty { return }
        // A price in one paragraph can open a math span in a later paragraph
        // or even on the next page. Plain selections stay byte-for-byte plain.
        if recognized == 0 && page.recognized > 0 { text = textWithMath() }
        if !text.isEmpty {
            if separate || text.hasSuffix("$$") || page.text.hasPrefix("$$") || text.last.map({ ".!?:。！？".contains($0) }) == true {
                text += "\n\n"
            } else {
                Self.joinLine(&text, next: page.text)
            }
        }
        text += recognized > 0 ? page.textWithMath() : page.text
        recognized += page.recognized
        preserved += page.preserved
    }

    static func joinLine(_ text: inout String, next: String) {
        guard let last = text.last, let first = next.first else { return }
        if last == "\u{ad}" { text.removeLast(); return }
        if last == "-" && first.isLetter {
            let left = text.dropLast().suffix(32).reversed().prefix(while: \.isLetter)
            let name = String(left.reversed())
            let right = String(next.prefix(while: \.isLetter))
            let compound = ["non", "self", "well", "ill", "quasi", "single", "double", "first", "second", "two", "three"]
                .contains(name.lowercased()) || ["based", "dimensional", "order", "term", "level", "scale", "wise", "driven", "dependent", "valued", "free"].contains(right)
            if ["and", "or", "to"].contains(right) { text += " " }
            else if name.count > 1 && name.last?.isLowercase == true && first.isLowercase && !compound { text.removeLast() }
            return
        }
        if last.isWhitespace || first.isWhitespace || (last.isCJKText && first.isCJKText) { return }
        text += " "
    }
}

private extension Character {
    var isCJKText: Bool {
        guard let code = unicodeScalars.first?.value else { return false }
        return (0x3000...0x30FF).contains(code) || (0x3400...0x9FFF).contains(code) || (0xFF01...0xFF65).contains(code)
    }
}

extension MathPage {
    /// A partial copy may descend into one child row. It may not quietly erase a selected
    /// radical, delimiter, equation number, or half of another structure.
    private func part(_ rows: [[Part]], selected: Set<Int>, unavailable: IndexSet, continuing: Bool = false) -> String? {
        guard !selected.isEmpty else { return nil }
        let hits = rows.filter { $0.contains { $0.ids.contains(where: selected.contains) } }
        guard hits.count == 1, let row = hits.first, selected.isSubset(of: row.flatMap(\.ids)) else { return nil }
        let indices = row.indices.filter { row[$0].ids.contains(where: selected.contains) }
        guard let start = indices.first, let end = indices.last else { return nil }
        let chosen = row[start...end]
        if Self.fencePairs(in: row).contains(where: { chosen.indices.contains($0) != chosen.indices.contains($1) }) { return nil }
        if chosen.allSatisfy({ item in item.ids.allSatisfy { selected.contains($0) || unavailable.contains($0) } }) {
            var output = ""
            let kinds = MathWriter.normalized(chosen.map(\.kind), continuing: continuing && end == row.count - 1)
            for (i, piece) in chosen.enumerated() {
                if i > 0 && (kinds[i].isSign || kinds[i - 1].isSign || kinds[i - 1] == .punctuation) { output += " " }
                MathWriter.append(piece.tex, to: &output)
            }
            return output
        }
        if start == end { return part(row[start].rows, selected: selected, unavailable: unavailable) }
        return nil
    }

    func copy(selected: IndexSet? = nil, unavailable: IndexSet = [], original: (([Int]) -> String?)? = nil) -> MathCopyResult {
        func write(_ lines: ArraySlice<Line>, table: Bool = false) -> MathCopyResult {
            copyLines(lines, selected: selected, unavailable: unavailable, table: table, original: original)
        }
        guard lines.contains(where: { $0.cell != nil }) else { return write(lines[...]) }
        var remaining = lines[...]
        var output = MathCopyResult()
        while let first = remaining.first {
            if first.cell == nil {
                let prose = remaining.prefix { $0.cell == nil }
                output.append(write(prose), separate: true)
                remaining = remaining.dropFirst(prose.count)
                continue
            }
            var groups = [(MathGrid.Cell, ArraySlice<Line>)]()
            while let line = remaining.first, let cell = line.cell, line.block == first.block {
                let group = remaining.prefix { $0.cell == cell }
                if let selected {
                    if group.contains(where: { $0.runs.contains { $0.ids.contains(where: selected.contains) } }) {
                        groups.append((cell, group))
                    }
                } else { groups.append((cell, group)) }
                remaining = remaining.dropFirst(group.count)
            }
            guard let start = groups.first?.0, let end = groups.last?.0 else { continue }
            if groups.count == 1 { output.append(write(groups[0].1), separate: true); continue }
            var table = [[String]](repeating: [String](repeating: "", count: start.columns), count: end.row - start.row + 1)
            var block = MathCopyResult()
            let cells = groups.map { cell, group in
                let result = write(group, table: true)
                block.recognized += result.recognized
                block.preserved += result.preserved
                return (cell, result)
            }
            for (cell, copy) in cells {
                let content = block.recognized > 0 ? copy.textWithMath() : copy.text
                table[cell.row - start.row][cell.column] = content.replacingOccurrences(of: "\n", with: " ")
            }
            if start.row == 0 { table.insert(Array(repeating: "---", count: start.columns), at: 1) }
            block.text = table.map { "| " + $0.joined(separator: " | ") + " |" }.joined(separator: "\n")
            output.append(block, separate: true)
        }
        return output
    }

    private func copyLines(_ lines: ArraySlice<Line>, selected: IndexSet?, unavailable: IndexSet, table: Bool,
                           original: (([Int]) -> String?)?) -> MathCopyResult {
        var result = MathCopyResult()
        var previous: Line?
        var priorFormula: Run?
        var fragments: [(text: String, math: Bool)] = []
        var lastRun: Run?
        var previousLineStart = 0
        func flush() {
            guard !fragments.isEmpty else { return }
            for (value, math) in fragments {
                result.text += !math && result.recognized > 0 ? value.replacingOccurrences(of: "$", with: "\\$") : value
            }
        }
        for line in lines {
            var first = true
            for run in line.runs {
                var tex = run.tex
                let ids: [Int]
                if let selected {
                    ids = run.ids.filter { selected.contains($0) }
                    if ids.isEmpty { continue }
                    let cutFence = tex != nil && wrappedFences.contains { pair in
                        let a = pair.opening.part.ids, b = pair.closing.part.ids
                        return (a.contains(where: selected.contains) != b.contains(where: selected.contains)) &&
                            ids.contains { a.contains($0) || b.contains($0) }
                    }
                    if cutFence { tex = nil }
                    else if tex != nil && run.ids.contains(where: { !selected.contains($0) && !unavailable.contains($0) }) {
                        tex = part(run.rows, selected: Set(ids), unavailable: unavailable, continuing: line.wrapsNext && run.opens)
                    }
                } else { ids = run.ids }
                let value: String
                if let tex, !tex.isEmpty {
                    let delimiter = run.display ? "$$" : "$"
                    // A pipe inside a formula still ends a Markdown table cell.
                    // Doubling the backslash of \| would turn a norm into a line break.
                    let formula = !table ? tex : tex
                        .replacingOccurrences(of: "\\|", with: "\\Vert ")
                        .replacingOccurrences(of: "|", with: "\\vert ")
                    value = delimiter + formula + delimiter
                    result.recognized += 1
                } else if run.tex != nil || run.issue != nil || ids.contains(where: { letters[$0].text.isEmpty }) {
                    value = original?(ids) ?? ids.sorted().map { letters[$0].original }.joined()
                    result.preserved += 1
                } else {
                    value = ids.map { letters[$0].text }.joined()
                }
                guard let initial = value.first else { continue }
                let display = run.display && tex != nil
                if let last = lastRun, let previous, let lastText = fragments.last?.text, let final = lastText.last {
                    if display || priorFormula?.display == true {
                        fragments.append(("\n\n", false))
                    } else if first {
                        let continues = line.cell == nil && priorFormula != nil && tex != nil &&
                            (priorFormula?.opens == true || run.continues)
                        let dy = previous.baseline - line.baseline
                        if continues && dy > 0.5 * line.size && previous.block == line.block {
                            result.recognized -= 1
                            fragments[fragments.count - 1].text.removeLast()
                            fragments.append((" " + value.dropFirst(), true))
                            priorFormula = run
                            lastRun = run
                            first = false
                            continue
                        }
                        let ends = lastText.last.map { ".!?。！？".contains($0) } == true
                        let paragraph = previous.bounds.minY - line.bounds.maxY > 0.8 * line.size ||
                            (dy > 1.65 * line.size && ends) || (line.block != previous.block && ends)
                        if paragraph { fragments.append(("\n\n", false)) }
                        else if abs(dy) < 0.1 * line.size { fragments.append((" ", false)) }
                        else {
                            var tail = lastText
                            if lastText == "-" && fragments.count > previousLineStart + 1 && fragments[fragments.count - 2].math == false {
                                tail = fragments[fragments.count - 2].text + lastText
                            }
                            let length = tail.count
                            MathCopyResult.joinLine(&tail, next: value)
                            if tail.count < length {
                                fragments[fragments.count - 1].text.removeLast()
                            } else if tail.count > length { fragments.append((" ", false)) }
                        }
                    } else {
                        let space = run.bounds.minX - last.bounds.maxX
                        let separated = space > 0.11 * line.size || (space >= 0 && ",;:!?)]}".contains(final) && initial.isLetter)
                        if separated && !",.;:!?)]}，。；：！？、）】".contains(initial) &&
                            !"([{（【".contains(final) && !(final.isCJKText && initial.isCJKText) {
                            fragments.append((" ", false))
                        }
                    }
                }
                if first { previousLineStart = fragments.count }
                let text = table && tex == nil ? value.replacingOccurrences(of: "|", with: "\\|") : value
                fragments.append((text, tex != nil))
                first = false
                priorFormula = tex == nil ? nil : run
                lastRun = run
                previous = line
            }
            if !first { previous = line }
        }
        flush()
        return result
    }
}
