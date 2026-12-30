// LaTeX serialization adapted from Textglide (MIT, see LICENSE).
import Foundation

enum MathWriter {
    static func character(_ char: String, alphabet: MathAlphabet) throws -> String {
        var name: String
        if let entry = MathSymbols.commands[char] { name = entry.name }
        else if char.isLatinLetter || char.isMathDigit { name = char }
        else {
            let parts = char.decomposedStringWithCanonicalMapping.unicodeScalars
            guard parts.count == 2, parts.last?.value == 0x338,
                  let symbol = MathSymbols.commands[String(parts.first!)] else { throw MathIssue.unknownGlyph }
            name = (symbol.name.hasPrefix("\\") ? "\\not" : "\\not ") + symbol.name
        }
        guard char.isMathLetter || char.isMathDigit else { return name }
        switch alphabet {
        case .italic: return name
        case .roman where !char.isLatinLetter: return name
        case .bold where !char.isLatinLetter && !char.isMathDigit: return "\\boldsymbol{\(name)}"
        default: return "\\\(alphabet.rawValue){\(name)}"
        }
    }

    static func append(_ piece: String, to output: inout String) {
        if piece.first?.isASCII == true && piece.first?.isLetter == true {
            let suffix = output.utf8.reversed().prefix(40)
            let count = suffix.prefix { (65...90).contains($0) || (97...122).contains($0) }.count
            if count > 0 && suffix.dropFirst(count).first == 92 { output += " " }
        }
        output += piece
    }

    static func script(_ mark: String, _ body: String) -> String {
        if body.isEmpty { return "" }
        return mark + (body.count == 1 && !"\\{}'".contains(body) ? body : "{\(body)}")
    }

    static func option(_ body: String) -> String {
        if body.isEmpty { return "" }
        return body.contains("]") ? "[{\(body)}]" : "[\(body)]"
    }

    static func rows(_ lines: [String]) -> String {
        lines.enumerated().map { i, text in
            if i > 0 && text.hasPrefix("[") { return "{}" + text }
            if i > 0 && text.hasPrefix("*") { return "{*}" + text.dropFirst() }
            return text
        }.joined(separator: " \\\\ ")
    }

    static func array(_ cells: [[String]], vertical: Set<Int>, horizontal: Set<Int>) -> String {
        let spec = (0..<(cells.first?.count ?? 0)).map { vertical.contains($0) ? "c|" : "c" }.joined()
        let body = rows(cells.enumerated().map { i, row in
            (horizontal.contains(i) ? "\\hline " : "") + row.joined(separator: " & ")
        })
        return "\\begin{array}{\(spec)} \(body) \\end{array}"
    }

    private static func writeBase(_ box: MathBox) throws -> String {
        if let issue = box.issue { throw issue }
        if let tex = box.tex { return tex }
        let char = box.char
        if let first = char.first, first.isASCII, first.isNumber,
           char.allSatisfy({ ($0.isASCII && $0.isNumber) || $0 == "." || $0 == "," }) {
            let digits = char.replacingOccurrences(of: ",", with: "{,}")
            return box.alphabet == .roman ? digits : "\\\(box.alphabet.rawValue){\(digits)}"
        }
        if box.word {
            if box.alphabet == .roman, let command = MathSymbols.commands[char] { return command.name }
            if char.utf8.count != char.count {
                // An unresolved group of styled variables is not a prose word.
                guard !char.unicodeScalars.contains(where: { (0x1D400...0x1D7FF).contains($0.value) }) else {
                    throw MathIssue.unsupportedStyle
                }
                return "\\text{\(char)}"
            }
            return "\\\(box.alphabet.rawValue){\(char)}"
        }
        return try character(char, alphabet: box.alphabet)
    }

    private static func pairs(_ elements: [MathElement], size: CGFloat) -> [Int: String] {
        var prefixes = [Int: String]()
        var open = [Int]()
        var middle = [Int: [Int]]()
        for (i, element) in elements.enumerated() {
            let box = element.base
            guard MathSymbols.fences.contains(box.char), box.bounds.height > 1.15 * size else { continue }
            let bar = MathSymbols.bars.contains(box.char)
            let match = open.last.flatMap { abs(elements[$0].base.top - box.top) < size * 0.2 ? $0 : nil }
            if MathSymbols.opening.contains(box.char) || (bar && match.map({ MathSymbols.bars.contains(elements[$0].char) }) != true) {
                if bar && !elements.dropFirst(i + 1).prefix(while: {
                    !MathSymbols.closing.contains($0.char) || !$0.base.tall
                }).contains(where: { $0.char == box.char && $0.base.tall }) {
                    if let match { middle[match, default: []].append(i) }
                } else { open.append(i) }
            } else if let match {
                open.removeLast()
                prefixes[match] = "\\left"
                prefixes[i] = "\\right"
                for bar in middle[match] ?? [] { prefixes[bar] = "\\middle" }
            }
        }
        return prefixes
    }

    static func normalized(_ raw: [MathKind], continuing: Bool = false) -> [MathKind] {
        var kinds = raw
        for i in kinds.indices {
            if kinds[i] == .binary && (i == 0 || i + 1 == kinds.count ||
                [.binary, .op, .relation, .open, .punctuation].contains(kinds[i - 1])) { kinds[i] = .ordinary }
            if i > 0 && kinds[i] == .relation && kinds[i - 1] == .binary { kinds[i - 1] = .ordinary }
        }
        if continuing && raw.last == .binary { kinds[kinds.count - 1] = .binary }
        return kinds
    }

    static func write(_ elements: [MathElement], inScript: Bool = false, continuing: Bool = false) throws -> String {
        guard !elements.isEmpty else { return "" }
        let size = elements.lineSize
        let kinds = normalized(elements.map(\.kind), continuing: continuing)
        let paired = pairs(elements, size: size)
        var result = ""
        var i = 0
        while i < elements.count {
            let e = elements[i], b = e.base
            if let issue = e.issue { throw issue }
            let prev: MathKind? = i > 0 ? kinds[i - 1] : nil
            let kind = kinds[i]
            let gap = i == 0 ? 0 : (e.left - elements[i - 1].right) / size
            let after = i + 1 < elements.count ? (elements[i + 1].left - e.right) / size : 0
            if e.char == "(", i + 1 < elements.count, elements[i + 1].char == "mod" {
                var depth = 1
                var j = i + 2
                while j < elements.count {
                    if elements[j].char == "(" { depth += 1 }
                    if elements[j].char == ")" { depth -= 1 }
                    if depth == 0 { break }
                    j += 1
                }
                if j < elements.count, !elements[j].hasScripts {
                    result += (result.isEmpty ? "" : " ") + "\\pmod{" + (try write(Array(elements[(i + 2)..<j]))) + "}"
                    i = j + 1
                    continue
                }
            }
            if b.word && !b.math && !e.hasScripts && kind == .ordinary && b.char != "mod" && [.roman, .italic].contains(b.alphabet) {
                var end = i + 1
                var words = b.char
                while end < elements.count && end - i < 16 {
                    let item = elements[end]
                    let distance = (item.left - elements[end - 1].right) / size
                    guard item.issue == nil, !item.hasScripts, !item.base.math, item.base.alphabet == b.alphabet,
                          item.base.word, item.kind == .ordinary, distance > 0.15, distance < 0.8 else { break }
                    words += " " + item.char
                    end += 1
                }
                if end > i + 1 || (gap > 0.2 && prev?.isSign != true) ||
                    (after > 0.2 && i + 1 < kinds.count && !kinds[i + 1].isSign) {
                    if gap > 0.75 { result += gap > 1.7 ? " \\qquad " : " \\quad " }
                    else if gap > 0.2 { words = " " + words }
                    if end < elements.count {
                        let space = (elements[end].left - elements[end - 1].right) / size
                        if space > 0.2 && space < 0.8 { words += " " }
                    }
                    result += "\\text{\(words)}"
                    i = end
                    continue
                }
            }
            var tex = try writeBase(b)
            if b.char == "mod", i > 0, i + 1 < elements.count, gap > 0.1, after > 0.1 {
                tex = "\\bmod"
            }
            if b.tex != nil && b.kind == .op && ((!e.sub.isEmpty && tex.contains("_{")) || (!e.sup.isEmpty && tex.contains("^{"))) {
                throw MathIssue.ambiguousScript
            }
            if e.hasScripts && (tex.hasPrefix("\\overbrace") || tex.hasPrefix("\\underbrace")) { tex = "{\(tex)}" }
            if let prefix = paired[i] {
                tex = prefix + tex
            } else if b.bounds.height > 1.15 * size && MathSymbols.fences.contains(b.char) {
                // An evaluation bar has no mate from which \left and \right
                // could infer a height. Keep its measured size explicitly.
                let height = b.bounds.height / size
                let scale = height < 1.5 ? "\\big" : height < 2.1 ? "\\Big" : height < 2.7 ? "\\bigg" : "\\Bigg"
                tex = scale + (kind == .open ? "l" : kind == .close ? "r" : "") + tex
            } else if MathSymbols.bars.contains(b.char) && !e.hasScripts && gap > 0.2 && after > 0.2 {
                tex = b.char == "|" || b.char == "∣" ? "\\mid" : "\\parallel"
            } else if b.char == ":" && gap < 0.1 && after > 0.12 { tex = "\\colon" }
            if e.hasScripts {
                let primes = e.sup.prefix { !$0.hasScripts && ["′", "″", "‴"].contains($0.char) }
                let count = primes.reduce(0) { $0 + ($1.char == "′" ? 1 : $1.char == "″" ? 2 : 3) }
                let high = try write(Array(e.sup.dropFirst(primes.count)), inScript: true)
                let low = script("_", try write(e.sub, inScript: true))
                if count > 0 && !high.isEmpty {
                    var exponent = String(repeating: "\\prime", count: count)
                    append(high, to: &exponent)
                    tex += low + script("^", exponent)
                } else { tex += String(repeating: "'", count: count) + low + script("^", high) }
            }
            if let prev, !inScript {
                let definition = prev == .relation && kind == .relation && (b.char == "=" || b.char == ":") && gap < 0.05
                if gap > 0.75 { result += gap > 1.7 ? " \\qquad " : " \\quad " }
                else if !definition && (kind.isSign || prev.isSign || prev == .punctuation) {
                    if !result.hasSuffix(" ") { result += " " }
                } else if !definition && prev == .ordinary && kind == .ordinary && gap > 0.13 {
                    let prior = elements[i - 1]
                    let extra = gap - (prior.hasScripts ? 0 : lean(prior.base))
                    if extra > 0.13 { result += extra >= 0.3 ? "\\;" : "\\," }
                }
            }
            append(tex, to: &result)
            i += 1
        }
        return result
    }

    private static let leanWidths: [String: CGFloat] = [
        "B": 0.05, "C": 0.07, "D": 0.03, "E": 0.06, "F": 0.14, "H": 0.08, "I": 0.08, "J": 0.1,
        "K": 0.07, "M": 0.11, "N": 0.11, "O": 0.03, "P": 0.14, "S": 0.06, "T": 0.14, "U": 0.11,
        "V": 0.22, "W": 0.14, "X": 0.08, "Y": 0.22, "Z": 0.07, "f": 0.11, "j": 0.06, "τ": 0.11
    ]
    static func lean(_ box: MathBox) -> CGFloat {
        box.alphabet == .italic || box.alphabet == .boldItalic ? leanWidths[box.char] ?? 0 : 0
    }
}
