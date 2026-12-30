// Tagged formula conversion adapted from Textglide (MIT, see LICENSE).
import Foundation

/// A conservative presentation MathML reader. An unsupported node invalidates the formula
/// rather than dropping the node and changing the meaning of its siblings.
final class MathML: NSObject, XMLParserDelegate {
    struct Formula: Sendable {
        let tex: String
        let display: Bool
    }

    private struct Piece {
        var tex: String
        var char = ""
        var kind = MathKind.ordinary
        var lower = false
        var upper = false
        var stretchy = true
    }

    private final class Node {
        let tag: String
        var attrs: [String: String]
        var children = [Node]()
        var text = ""
        var rendered: [Piece]?

        init(_ tag: String, _ attrs: [String: String]) {
            self.tag = tag
            self.attrs = attrs
        }

        var content: String { text + children.map(\.content).joined() }
    }

    private var stack = [Node]()
    private var root: Node?
    private var count = 0

    static func read(_ xml: String) -> Formula? {
        guard xml.utf8.count <= 200_000, !xml.contains("<!DOCTYPE"), !xml.contains("<!ENTITY") else { return nil }
        let reader = MathML()
        let normalized = xml.replacingOccurrences(of: "&nbsp;", with: "&#160;")
        let parser = XMLParser(data: Data(normalized.utf8))
        parser.shouldProcessNamespaces = true
        parser.shouldResolveExternalEntities = false
        parser.externalEntityResolvingPolicy = .never
        parser.delegate = reader
        guard parser.parse(), parser.parserError == nil, reader.stack.isEmpty, let math = reader.root,
              math.tag == "math" else { return nil }
        let display = math.attrs["display"] == "block"
        if let tex = try? reader.row([math]), !tex.isEmpty { return Formula(tex: tex, display: display) }
        // A content MathML tree (e.g. apply/divide) has no presentation nodes.
        // Only accept a single annotation covering the entire expression.
        guard math.children.count == 1, let semantics = math.children.first, semantics.tag == "semantics",
              math.text.allSatisfy(\.isWhitespace), semantics.text.allSatisfy(\.isWhitespace) else { return nil }
        let annotations = semantics.children.dropFirst().filter {
            $0.tag == "annotation" && $0.children.isEmpty &&
                ["application/x-tex", "application/x-latex"].contains($0.attrs["encoding"]?.lowercased())
        }
        guard annotations.count == 1, let annotation = annotations.first else { return nil }
        return EmbeddedTeX.read(annotation.text.trimmingCharacters(in: .whitespacesAndNewlines), annotationDisplay: display)
    }

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
                qualifiedName qName: String?, attributes attributeDict: [String: String]) {
        count += 1
        guard stack.count < 96, count < 10_000 else { parser.abortParsing(); return }
        let node = Node(elementName, attributeDict)
        if let parent = stack.last {
            if node.attrs["mathvariant"] == nil { node.attrs["mathvariant"] = parent.attrs["mathvariant"] }
            parent.children.append(node)
        } else { root = node }
        stack.append(node)
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
        _ = stack.popLast()
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) { stack.last?.text += string }
    func parser(_ parser: XMLParser, foundCDATA CDATABlock: Data) { parser.abortParsing() }

    private static let styles: [String: MathAlphabet] = [
        "normal": .roman, "italic": .italic, "bold": .bold, "bold-italic": .boldItalic, "double-struck": .doubleStruck,
        "script": .calligraphic, "fraktur": .fraktur, "sans-serif": .sans, "monospace": .mono
    ]

    private static func zero(_ value: String?) -> Bool {
        guard let value else { return false }
        let number = value.trimmingCharacters(in: .whitespacesAndNewlines).prefix { $0.isNumber || $0 == "." }
        return Double(number) == 0
    }

    private func token(_ node: Node) throws -> [Piece] {
        let text = node.text.replacingOccurrences(of: "\u{a0}", with: " ").replacingOccurrences(of: "\u{2009}", with: " ")
        if node.tag == "mtext" {
            guard !text.unicodeScalars.contains(where: { "\\^~".unicodeScalars.contains($0) }) else { throw MathIssue.unknownGlyph }
            if text.allSatisfy(\.isWhitespace) { return [] }
            var escaped = ""
            for scalar in text.unicodeScalars {
                if "{}$%#&_".unicodeScalars.contains(scalar) { escaped += "\\" }
                escaped.unicodeScalars.append(scalar)
            }
            return [Piece(tex: "\\text{\(escaped)}")]
        }
        let raw = String(text.unicodeScalars.filter { ![0x2061, 0x2062, 0x2063, 0x2064, 0x200B].contains($0.value) &&
            !(0xFE00...0xFE0F).contains($0.value) }).trimmingCharacters(in: .whitespacesAndNewlines)
        if raw.isEmpty { return [] }
        let char = ["∶": ":", "⟂": "⊥", "∆": "Δ", "µ": "μ"][raw] ?? raw
        var alphabet: MathAlphabet = node.tag == "mi" && char.count == 1 ? .italic : .roman
        if let style = node.attrs["mathvariant"] {
            guard let known = Self.styles[style] else { throw MathIssue.unsupportedStyle }
            alphabet = known
        }
        if alphabet == .roman && char.count > 1 && char.allSatisfy({ ($0.isLetter && $0.isASCII) || $0 == " " }) {
            if let op = MathSymbols.commands[char] { return [Piece(tex: op.name, char: char, kind: op.kind)] }
            let name = char.replacingOccurrences(of: " ", with: "\\,")
            return [Piece(tex: "\\mathrm{\(name)}", char: char)]
        }
        if node.tag == "mo" && MathSymbols.bars.contains(char) &&
            node.attrs["stretchy"] != "true" && node.attrs["fence"] != "true" &&
            (char == "∣" || (node.attrs["lspace"] != nil && !Self.zero(node.attrs["lspace"]))) {
            return [Piece(tex: char == "‖" || char == "∥" ? "\\parallel" : "\\mid", char: char, kind: .relation)]
        }
        var tex = ""
        for c in char {
            if c == " " { tex += "\\ "; continue }
            let (plain, style) = MathAlphabet.unpack(String(c)) ?? (String(c), alphabet)
            MathWriter.append(try MathWriter.character(plain, alphabet: style), to: &tex)
        }
        return [Piece(tex: tex, char: char, kind: MathSymbols.commands[char]?.kind ?? .ordinary, stretchy: node.attrs["stretchy"] != "false")]
    }

    private func pieces(_ node: Node) throws -> [Piece] {
        if let cached = node.rendered { return cached }
        let result = try render(node)
        guard result.reduce(0, { $0 + $1.tex.utf8.count }) <= 400_000 else { throw MathIssue.tooComplex }
        node.rendered = result
        return result
    }

    private func render(_ node: Node) throws -> [Piece] {
        let kids = node.children
        let tokenTag = ["mi", "mn", "mo", "mtext"].contains(node.tag)
        if node.attrs["linebreak"]?.hasSuffix("newline") == true { throw MathIssue.incompleteStructure }
        if tokenTag && kids.isEmpty { return try token(node) }
        guard node.text.allSatisfy(\.isWhitespace) else { throw MathIssue.incompleteStructure }
        if tokenTag { return try kids.flatMap(pieces) }
        func require(_ n: Int) throws {
            guard kids.count == n else { throw MathIssue.incompleteStructure }
        }
        switch node.tag {
        case "math", "mrow", "mstyle", "mpadded", "mtd": return try kids.flatMap(pieces)
        case "semantics":
            guard let child = kids.first else { throw MathIssue.incompleteStructure }
            return try pieces(child)
        case "mspace", "malignmark", "maligngroup": return []
        case "mfrac":
            try require(2)
            let atop = Self.zero(node.attrs["linethickness"])
            let prefix = atop ? "\\genfrac{}{}{0pt}{}" : "\\frac"
            return [Piece(tex: try prefix + "{\(row([kids[0]]))}{\(row([kids[1]]))}", char: atop ? "atop" : "", kind: .inner)]
        case "msqrt": return [Piece(tex: "\\sqrt{\(try row(kids))}")]
        case "mroot":
            try require(2)
            return [Piece(tex: "\\sqrt\(MathWriter.option(try row([kids[1]]))){\(try row([kids[0]]))}")]
        case "msub", "msup", "msubsup", "munder", "mover", "munderover":
            let count = node.tag == "msubsup" || node.tag == "munderover" ? 3 : 2
            // Some generators insert an ApplyFunction operator next to the base.
            let parts = kids.count > count ? kids.filter { $0.tag != "mo" || $0.text != "\u{2061}" } : kids
            guard parts.count == count else { throw MathIssue.incompleteStructure }
            return [try labelled(node, parts)]
        case "mfenced":
            func symbol(_ text: String) throws -> [Piece] {
                let element = Node("mo", [:])
                element.text = text
                return try token(element)
            }
            let separators = Array((node.attrs["separators"] ?? ",").filter { !$0.isWhitespace })
            var output = try symbol(node.attrs["open"] ?? "(")
            for (i, child) in kids.enumerated() {
                if i > 0 && !separators.isEmpty { output += try symbol(String(separators[min(i - 1, separators.count - 1)])) }
                output += try pieces(child)
            }
            return try output + symbol(node.attrs["close"] ?? ")")
        case "mtable":
            guard let width = kids.first?.children.count, width > 0, (node.attrs["frame"] ?? "none") == "none" else {
                throw MathIssue.ambiguousColumns
            }
            let cells = try kids.map { tr in
                guard tr.tag == "mtr", tr.text.allSatisfy(\.isWhitespace) else { throw MathIssue.ambiguousColumns }
                return try tr.children.map { td in
                    guard td.tag == "mtd", ["rowspan", "columnspan", "colspan"].allSatisfy({ (td.attrs[$0] ?? "1") == "1" }) else {
                        throw MathIssue.ambiguousColumns
                    }
                    return try row([td])
                }
            }
            func rules(_ name: String, count: Int) throws -> Set<Int> {
                let list = (node.attrs[name] ?? "none").split(whereSeparator: \.isWhitespace)
                guard !list.isEmpty, list.allSatisfy({ $0 == "none" || $0 == "solid" }) else {
                    throw MathIssue.ambiguousColumns
                }
                return Set((0..<count).filter { list[min($0, list.count - 1)] == "solid" })
            }
            let vertical = try rules("columnlines", count: width - 1)
            let horizontal = try rules("rowlines", count: cells.count - 1)
            if !vertical.isEmpty || !horizontal.isEmpty {
                guard cells.allSatisfy({ $0.count == width }) else { throw MathIssue.ambiguousColumns }
                let tex = MathWriter.array(cells, vertical: vertical, horizontal: Set(horizontal.map { $0 + 1 }))
                return [Piece(tex: tex, kind: .inner)]
            }
            let lines = cells.map { $0.joined(separator: " & ") }
            let aligned = node.attrs["columnalign"]?.contains("right left") == true || node.attrs["displaystyle"] == "true"
            return [Piece(tex: MathWriter.rows(lines), char: aligned ? "aligned" : "table", kind: .inner)]
        default: throw MathIssue.incompleteStructure
        }
    }

    private func labelled(_ node: Node, _ kids: [Node]) throws -> Piece {
        let base = try pieces(kids[0])
        let inner = try row([kids[0]])
        let name = node.tag
        let kind = base.count == 1 ? base[0].kind : .ordinary
        let script = ["msup", "msub", "msubsup"].contains(name)
        if name == "mover" || name == "munder" {
            let mark = kids[1].content.trimmingCharacters(in: .whitespacesAndNewlines)
            if mark == "⏞" || mark == "⏟" { return Piece(tex: "\\\(mark == "⏞" ? "over" : "under")brace{\(inner)}") }
            if name == "munder" && ["_", "‾", "¯", "ˍ", "\u{332}"].contains(mark) { return Piece(tex: "\\underline{\(inner)}") }
            let accent = mark == "→" ? "vec" : mark == "‾" ? "bar" : MathSymbols.accents[mark]
            if name == "mover", var accent, !(mark == "→" && node.attrs["accent"] == nil && base.count > 1) {
                if base.count > 1 || (base.first?.char.count ?? 0) > 1 {
                    accent = ["bar": "overline", "hat": "widehat", "tilde": "widetilde", "vec": "overrightarrow"][accent] ?? accent
                }
                return Piece(tex: "\\\(accent){\(inner)}")
            }
        }
        let lower = name == "msup" || name == "mover" ? "" : try row([kids[1]])
        let upper = name == "msub" || name == "munder" ? "" : try row([kids.last!])
        var result = Piece(tex: inner, kind: kind, lower: !lower.isEmpty || base.first?.lower == true,
                           upper: !upper.isEmpty || base.first?.upper == true)
        let low = MathWriter.script("_", lower)
        let high = MathWriter.script("^", upper)
        if script {
            let primes = upper.replacingOccurrences(of: "\\prime", with: "").isEmpty ? upper.count / 6 : 0
            if base.count != 1 || inner.contains("_") || inner.contains("^") ||
                (inner.hasSuffix("'") && !upper.isEmpty && primes == 0) { result.tex = "{\(inner)}" }
            result.tex += String(repeating: "'", count: primes) + low + (primes > 0 ? "" : high)
        } else if base.count == 1 && (kind == .op || inner.hasPrefix("\\overbrace{") || inner.hasPrefix("\\underbrace{")) &&
                    !(base[0].lower && !lower.isEmpty || base[0].upper && !upper.isEmpty) {
            result.tex += low + high
        } else if !base.isEmpty && base.allSatisfy({ p in
            p.tex.hasPrefix("\\mathrm{") && p.char.allSatisfy { $0.isLetter || $0 == " " }
        }) {
            let words = base.map(\.char).joined(separator: " ").replacingOccurrences(of: " ", with: "\\,")
            result.tex = "\\operatorname*{\(words)}" + low + high
            result.kind = .op
        } else {
            if !upper.isEmpty { result.tex = "\\overset{\(upper)}{\(result.tex)}" }
            if !lower.isEmpty { result.tex = "\\underset{\(lower)}{\(result.tex)}" }
            result.kind = .ordinary
        }
        return result
    }

    private func row(_ nodes: [Node]) throws -> String {
        let input = try nodes.flatMap(pieces)
        var list = [Piece]()
        var i = 0
        while i < input.count {
            let piece = input[i]
            let next = i + 1 < input.count ? input[i + 1] : nil
            let after = i + 2 < input.count ? input[i + 2] : nil
            if piece.char == "(", let next, next.char == "atop", after?.char == ")" {
                list.append(Piece(tex: next.tex.replacingOccurrences(of: "\\genfrac{}{}{0pt}{}", with: "\\binom"), kind: .inner))
                i += 3
            } else if piece.char == "table" || piece.char == "aligned" {
                var env = piece.char == "aligned" ? "aligned" : "matrix"
                if let before = list.last, before.stretchy && before.kind != .relation && !before.char.isEmpty {
                    if let next, !next.char.isEmpty, next.stretchy && next.kind != .relation,
                       let pair = MathSymbols.environments[before.char + next.char] {
                        env = pair
                        list.removeLast()
                        i += 1
                    } else if before.char == "{" {
                        env = "cases"
                        list.removeLast()
                    }
                }
                list.append(Piece(tex: "\\begin{\(env)} \(piece.tex) \\end{\(env)}", kind: .inner))
                i += 1
            } else {
                list.append(piece)
                i += 1
            }
        }
        var opens = [(Int, Int)]()
        var large = 0
        var prefixes: [Int: String] = [:]
        for (i, piece) in list.enumerated() {
            let bar = MathSymbols.bars.contains(piece.char) && piece.kind != .relation && piece.stretchy
            if MathSymbols.opening.contains(piece.char) || (bar && opens.last.map { list[$0.0].char != piece.char } != false) {
                opens.append((i, large))
            } else if (MathSymbols.closing.contains(piece.char) || bar), let (from, count) = opens.popLast(), count < large {
                prefixes[from] = "\\left"
                prefixes[i] = "\\right"
            }
            if ["\\frac", "\\genfrac", "\\sum", "\\prod", "\\int", "\\begin", "\\binom", "\\sqrt"].contains(where: piece.tex.contains) {
                large += 1
            }
        }
        var output = ""
        for (i, p) in list.enumerated() {
            let unary = p.kind == .binary && (i == 0 || i + 1 == list.count ||
                [.binary, .op, .relation, .open, .punctuation].contains(list[i - 1].kind))
            if p.kind.isSign && !unary && i > 0 {
                if !output.hasSuffix(" ") { output += " " }
                output += p.tex + " "
            } else {
                MathWriter.append((prefixes[i] ?? "") + p.tex, to: &output)
                if p.kind == .punctuation && i + 1 < list.count { output += " " }
            }
        }
        return output.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
