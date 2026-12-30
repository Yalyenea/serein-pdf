// Formula boundary detection adapted from Textglide (MIT, see LICENSE).
import Foundation

final class MathLine {
    enum Role { case math, word, function, letter, number, sign, open, close, other }
    static let shortWords = Set("all an and any are as at be but by can for has if in is it its let no not of on one or set so the to two via was we".split(separator: " ").map(String.init))
    static let stray = Set("•∙∗*†‡§¶|∣‖{}<>=+−~∼©®✓■□▪▲△▽★◦∘⋅·◯°±×→←↑↓⇒⇐⇔↔⟶⟹/\\".map(String.init))
    let elements: [MathElement]
    let size: CGFloat
    let y: CGFloat
    let bounds: CGRect
    let item: Bool
    var roles: [Role]
    var math: [Bool]
    private(set) var words = 0
    var clashes = [CGRect]()
    private let wrap: Int?
    private(set) var wrapsNext = false

    init(_ elements: [MathElement], wrap: Int? = nil) {
        self.elements = elements
        self.wrap = wrap
        self.size = elements.lineSize
        let first = elements[0]
        self.y = elements.first(where: { !$0.base.centered })?.base.y ?? first.base.baseline(at: size)
        self.bounds = elements.extent
        item = elements.count > 1 && ["•", "∙", "■", "▪", "▹", "⊳"].contains(first.char) && !first.hasScripts &&
            elements[1].left - first.right > 0.25 * size && !elements[1].kind.isSign
        roles = elements.map(Self.role)
        if item { roles[0] = .word }
        math = roles.map { $0 == .math }
        identify()
        if item { math[0] = false }
        // Address lists and superscript affiliations often use a TeX math font
        // just for the braces or footnote markers.
        for i in elements.indices where elements[i].char == "@" {
            var start = i, end = i
            while start > 0 && gap(start) < 0.5 { start -= 1 }
            while end + 1 < elements.count && gap(end + 1) < 0.5 { end += 1 }
            for j in start...end { math[j] = false }
        }
        if first.base.char.isEmpty && first.hasScripts &&
            elements.allSatisfy({ $0.hasScripts && ["", ",", "and", "or"].contains($0.char) }) {
            math = [Bool](repeating: false, count: elements.count)
        }
        // Initials in italic bylines and abbreviations can use the same
        // typeface as variables. Kerning before a period varies by letter.
        func initial(_ i: Int) -> Bool {
            i + 1 < elements.count && elements[i].char.isLatinLetter &&
                elements[i].char.first?.isUppercase == true && !elements[i].hasScripts && elements[i + 1].char == "."
        }
        for i in elements.indices where math[i] && initial(i) && i + 2 < elements.count {
            guard elements[i].base.alphabet == elements[i + 2].base.alphabet else { continue }
            if initial(i + 2) && gap(i + 2) < 0.45 { math[i] = false; math[i + 2] = false }
            else if i == 0 && elements[i + 2].base.word { math[i] = false }
        }
        words = roles.indices.reduce(0) { $0 + (roles[$1] == .word && !math[$1] ? 1 : 0) }
    }

    private static func role(_ e: MathElement) -> Role {
        let b = e.base, s = b.char
        if b.math { return .math }
        if b.tex != nil { return .word }
        if s.isMathWord {
            if e.hasScripts && b.kind == .op { return .math }
            if s.isMathLetter && e.hasScripts && e.issue == nil { return .math }
            if s.isMathLetter && ([.italic, .boldItalic, .bold, .sans].contains(b.alphabet) || MathParser.isGreek(s)) { return .letter }
            return b.kind == .op && b.alphabet == .roman ? .function : .word
        }
        if s.first?.isNumber == true { return e.hasScripts && e.issue == nil ? .math : .number }
        if MathSymbols.opening.contains(s) { return .open }
        if MathSymbols.closing.contains(s) { return e.hasScripts && e.issue == nil ? .math : .close }
        if s.count == 1 && "=+<>:−±×÷≤≥≠≈∼→".contains(s) { return .sign }
        return .other
    }

    func gap(_ i: Int) -> CGFloat {
        if i == wrap { return 0.22 }
        return i <= 0 || i >= elements.count ? .infinity : (elements[i].left - elements[i - 1].right) / size
    }

    /// TeX may wrap after a sign between two matched delimiters. Revisit
    /// those delimiters with the following line in scope, keeping all real
    /// coordinates and selection ranges on their original lines.
    func connect(to next: MathLine, column: CGRect) {
        let n = elements.count
        guard n > 1, elements[n - 1].kind.isSign || (elements[n - 1].kind == .punctuation && math[n - 1]),
              next.math.first == true,
              words + next.words > 1, abs(size - next.size) < 0.1 * size,
              (0.75...2.25).contains((y - next.y) / size),
              column.maxX - bounds.maxX < size, next.bounds.minX - column.minX < size else { return }
        defer { wrapsNext = math[n - 1] }
        if elements[n - 1].kind == .relation && math[n - 2] && gap(n - 1) < 1.2 {
            math[n - 1] = true
        }
        guard elements.contains(where: { $0.kind == .open }),
              next.elements.contains(where: { $0.kind == .close }) else { return }
        let bridge = MathLine(elements + next.elements, wrap: n)
        guard let span = bridge.inlineRanges().first(where: { $0.lowerBound < n && $0.upperBound > n }) else { return }
        for i in span {
            if i < n { math[i] = true } else { next.math[i - n] = true }
        }
    }

    func identify() {
        let n = elements.count
        func has(_ i: Int) -> Bool { i >= 0 && i < n && math[i] }
        func char(_ i: Int) -> String { i >= 0 && i < n ? elements[i].char : "" }
        func role(_ i: Int) -> Role? { i >= 0 && i < n ? roles[i] : nil }
        func kind(_ i: Int) -> MathKind? { i >= 0 && i < n ? elements[i].kind : nil }
        func bold(_ i: Int) -> Bool {
            i >= 0 && i < n && elements[i].base.alphabet == .bold && char(i).count < 4 && char(i).isMathWord
        }
        func binds(_ i: Int) -> Bool { has(i) && elements[i].kind.isSign && !elements[i].hasScripts }
        func dots(_ i: Int) -> Bool {
            guard char(i) == "…" else { return false }
            let near = [-1, 1].map { [",", ";"].contains(char(i + $0)) ? i + 2 * $0 : i + $0 }
            return near.allSatisfy { role($0) != .word && ![".", "…"].contains(char($0)) } &&
                near.contains { has($0) || role($0) == .letter }
        }
        var partners = [Int: Int]()
        var opens = [Int]()
        // Do not mistake the isolated "a" of an italic theorem for the
        // variable a used in a nearby interval on the same line.
        let italicProse = elements.contains { $0.base.word && $0.base.alphabet == .italic && !$0.base.math }
        let variableList = !italicProse && elements.indices.contains { i in
            char(i) == "," && role(i - 1) == .letter && role(i + 1) == .letter &&
                gap(i) < 0.12 && gap(i + 1) < 0.45
        }
        let variables = Set(elements.filter { $0.base.math || $0.hasScripts }.map(\.char))
        for (i, e) in elements.enumerated() {
            if MathSymbols.opening.contains(e.char) { opens.append(i) }
            else if MathSymbols.closing.contains(e.char), let from = opens.last,
                    (e.char == "⟩") == (char(from) == "⟨") {
                // A ket's closing angle bracket must not consume a surrounding
                // parenthesis in a superposition such as (|x⟩ + |y⟩).
                partners[from] = i
                opens.removeLast()
            }
            // The upright d in a differential and the variable after it almost touch.
            if roles[i] == .word && e.char.isLatinLetter && e.base.alphabet == .roman &&
                (role(i + 1) == .math || role(i + 1) == .letter) && gap(i + 1) < 0.06 &&
                (gap(i) > 0.06 || role(i - 1) == .open) { roles[i] = .letter }
            if roles[i] == .letter && e.char.isLatinLetter {
                let face = e.base.alphabet
                if face == .italic {
                    let function = role(i - 1) == .function && gap(i) < 0.22
                    let differential = char(i - 1) == "d" && role(i - 1) == .letter && abs(gap(i)) < 0.04
                    let argument = char(i - 1) == "(" && gap(i) < 0.1 && char(i + 1) == ")" &&
                        gap(i - 1) < 0.08 && [Role.word, .letter, .function].contains(role(i - 2))
                    let hyphen = char(i + 1) == "-" && gap(i + 1) < 0.08 && role(i + 2) == .word
                    let capital = i == 0 && e.char.first?.isUppercase == true && !["A", "I"].contains(e.char) &&
                        role(i + 1) == .word && elements[i + 1].base.alphabet == .roman
                    if !italicProse && (variableList || hyphen || capital || variables.contains(e.char)) { math[i] = true }
                    if function || differential || argument || (char(i + 1) == "!" && abs(gap(i + 1)) < 0.04) ||
                        (char(i + 1) == "(" && gap(i + 1) < 0.08 && has(i + 2)) { math[i] = true }
                }
                if (face == .bold || face == .sans), role(i - 1) == .word, role(i + 1) == .word,
                   elements[i - 1].base.alphabet == .roman && elements[i + 1].base.alphabet == .roman,
                   (0.16...0.55).contains(gap(i)), (0.16...0.55).contains(gap(i + 1)),
                   !["a", "A", "I"].contains(e.char) { math[i] = true }
            }
            if roles[i] == .letter && MathParser.isGreek(e.char) && gap(i) > 0.15 &&
                (gap(i + 1) > 0.15 || [",", ".", ";"].contains(char(i + 1))) { math[i] = true }
            if dots(i) { math[i] = true }
            if ["=", "<", ">", "≤", "≥", "≠", "≈"].contains(e.char), i > 0, i + 1 < n,
               gap(i) < 0.55 && gap(i + 1) < 0.55, abs(gap(i) - gap(i + 1)) < 0.15 {
                let a = elements[i - 1], b = elements[i + 1]
                if (a.char.isLatinLetter && (b.char.isLatinLetter || roles[i + 1] == .number)) ||
                    (b.char.isLatinLetter && roles[i - 1] == .number) {
                    for k in (i - 1)...(i + 1) {
                        math[k] = true
                        if elements[k].char.isLatinLetter { roles[k] = .math }
                    }
                }
            }
            if (roles[i] == .sign || e.kind == .relation) && e.char != ":" && bold(i - 1) && bold(i + 1) &&
                abs(gap(i) - gap(i + 1)) < 0.05 && gap(i) < 0.5 {
                for k in (i - 1)...(i + 1) { math[k] = true }
            }
        }
        guard math.contains(true) else { return }

        func inside(_ from: Int, _ to: Int) -> Bool {
            let own = (roles[from] == .math && roles[to] == .math) ||
                (has(from - 1) && gap(from) < 0.2 && to - from < 5)
            for k in (from + 1)..<to {
                let name = k + 1 < to && MathSymbols.opening.contains(char(k + 1)) && gap(k + 1) < 0.06
                let between = char(from) == "⟨" && gap(k) > 0.2 && gap(k + 1) > 0.2
                if (roles[k] == .word && (!own || between) && !name) || (gap(k) > 0.85 && k > from + 1) { return false }
            }
            return to > from + 1
        }

        // Grow from definite math. A word, even one in italics, needs evidence on the page.
        for _ in 0..<50 {
            var changed = false
            for i in elements.indices {
                let e = elements[i]
                if let to = partners[i] {
                    let mod = char(i) == "(" && char(i + 1) == "mod" && has(i - 1) && gap(i) < 1.6
                    let label = role(i - 1) == .word && char(i - 1).count >= 3 &&
                        char(i - 1).allSatisfy(\.isUppercase) && !has(i - 2) && !has(to + 1)
                    let named = !label && (role(i - 1) == .word || role(i - 1) == .function)
                    if has(i) && !has(i - 1) && named && gap(i) < (e.base.centered ? 0.19 : 0.06) &&
                        elements[i - 1].base.alphabet == .roman && math[i..<to].allSatisfy({ $0 }) {
                        math[i - 1] = true
                        changed = true
                    }
                    if !math[i...to].allSatisfy({ $0 }) && (mod || inside(i, to)) {
                        let some = math[i...to].contains(true)
                        let before = has(i - 1) && (gap(i) < 0.2 || binds(i - 1))
                        let after = has(to + 1) && (gap(to + 1) < 0.12 || binds(to + 1))
                        let name = named && some && gap(i) < (elements[i - 1].hasScripts ? 0.09 : 0.06)
                        let pair = has(i + 1) && has(to - 1) && ((i + 1)..<to).contains { has($0) && char($0) == "," }
                        if mod || has(i) || has(to) || before || after || name || pair {
                            for k in (name ? i - 1 : i)...to { math[k] = true }
                            changed = true
                        }
                    }
                }
                if math[i] { continue }
                let left = has(i - 1), right = has(i + 1)
                func near(_ limit: CGFloat) -> Bool {
                    (left && (gap(i) < limit || (binds(i - 1) && gap(i) < 0.6))) ||
                    (right && (gap(i + 1) < limit || (binds(i + 1) && gap(i + 1) < 0.6)))
                }
                func free(_ k: Int) -> Bool {
                    guard let r = role(k) else { return false }
                    return r != .word && r != .other && !(r == .close && k > i) && !(r == .open && k < i)
                }
                var include = false
                switch roles[i] {
                case .number:
                    include = near(0.2) || (has(i - 2) && left && kind(i - 1) == .relation &&
                        gap(i) < 0.8 && abs(gap(i) - gap(i - 1)) < 0.12)
                case .letter: include = near(["a", "A", "I"].contains(e.char) ? 0.12 : 0.27)
                case .function: include = right && gap(i + 1) < 0.27 || left && (gap(i) < 0.2 || binds(i - 1) && gap(i) < 0.6)
                case .sign:
                    include = left && right && e.kind == .relation && e.char != ":" && gap(i) < 1.2 &&
                        abs(gap(i) - gap(i + 1)) < (elements[i + 1].base.tex == nil ? 0.12 : 0.25)
                    include = include || (left && gap(i) < 0.6 && (i == n - 1 || (free(i + 1) && gap(i + 1) < 0.6))) ||
                        (right && gap(i + 1) < 0.6 && (i == 0 || (free(i - 1) && gap(i) < 0.6)))
                    if e.char == ":" {
                        let map = ((i + 1)..<min(i + 12, n)).contains { has($0) && ["→", "↦", "⟶", "⟼", "↪", "⇉"].contains(char($0)) }
                        if !map && gap(i) < 0.1 && gap(i + 1) > 0.15 { include = false }
                        if !(right && role(i + 1) == .math) && char(i + 1) != "=" { include = false }
                        if left && right, let close = partners[i + 1], char(close + 1) == "→" { include = true }
                        if left && right && gap(i) < 0.8 && gap(i + 1) < 0.8 &&
                            (map || (char(i + 1) == "[" && partners[i + 1] != nil)) { include = true }
                    }
                case .word:
                    include = (bold(i) && near(0.2) && (gap(i) < 0.12 || char(i - 1).last?.isNumber != true)) ||
                        left && char(i - 1) == "μ" && gap(i) < 0.06 && e.char.count < 3
                    // A subscript on an upright operator can be the only math
                    // font in the name, as in disc_v Q.
                    if right && e.base.alphabet == .roman && e.char.isMathWord && e.char.count <= 6,
                       e.sub.contains(where: { $0.base.math && $0.char.isMathLetter }),
                       gap(i + 1) < 0.3 { include = true }
                    if e.char == "m", right, char(i + 1) == "s", elements[i + 1].base.alphabet == .roman,
                       elements[i + 1].sup.first?.char == "−", gap(i + 1) < 0.2 { include = true }
                    if e.char == "mod", left && right, gap(i) < 0.8, gap(i + 1) < 0.8 { include = true }
                    if left && kind(i - 1) == .relation && gap(i) < 0.4 && e.char.first?.isLowercase == true &&
                       e.char.dropFirst().contains(where: \.isUppercase) { include = true }
                    if left && right && !Self.shortWords.contains(e.char) {
                        include = include || (char(i - 1).last?.isNumber == true && gap(i) < 0.5 && gap(i + 1) < 0.25 &&
                            elements[i + 1].base.alphabet == .roman && e.char.count < 4) ||
                            (elements[i + 1].base.centered && kind(i + 1) == .open && gap(i) < 0.22 && gap(i + 1) < 0.22)
                    }
                    if right && (i == 1 || has(i - 2)) && kind(i - 1) == .relation && gap(i) < 0.6 &&
                        gap(i - 1) < 0.6 && gap(i + 1) > 0.1 && gap(i + 1) < 0.22 {
                        include = true
                        math[i - 1] = true
                    }
                case .other:
                    include = dots(i) || (["!", "'", "%"].contains(e.char) && left && gap(i) < 0.05) ||
                        (e.char == "#" && right && gap(i + 1) < 0.1) ||
                        (e.char == "/" && left && gap(i) < 0.1 && gap(i + 1) < 0.1 && free(i + 1))
                    if e.char == ";" && left && right && char(i - 1) == "]" && gap(i) < 0.1 &&
                        gap(i + 1) < 0.25 && elements[i + 1].base.alphabet == .doubleStruck { include = true }
                default: break
                }
                if include { changed = true; math[i] = true }
            }
            if !changed { return }
        }
        math = [Bool](repeating: false, count: elements.count)
    }
}
