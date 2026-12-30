import Foundation
import CoreGraphics

struct PDFMathTag: Sendable {
    let glyphs: [Int]
    let source: String

    /// The ParentTree is indexed by page's StructParents, then MCID. Reading that branch
    /// avoids walking the structure tree of an entire book for a selection on one page.
    static func read(_ page: CGPDFPage, glyphs: [MathGlyph]) -> [Self] {
        guard let pageDict = page.dictionary.map(MathPDFDictionary.init),
              let key = pageDict.int("StructParents"),
              let root = page.document?.catalog.map(MathPDFDictionary.init)?.dictionary("StructTreeRoot"),
              let tree = root.dictionary("ParentTree") else { return [] }
        var budget = 1024
        func parents(in node: MathPDFDictionary, depth: Int) -> CGPDFArrayRef? {
            guard budget > 0, depth < 24 else { return nil }
            budget -= 1
            if let limits = node.array("Limits") {
                var low = 0, high = 0
                if CGPDFArrayGetInteger(limits, 0, &low), CGPDFArrayGetInteger(limits, 1, &high),
                   key < low || key > high { return nil }
            }
            if let nums = node.array("Nums") {
                for i in stride(from: 0, to: min(CGPDFArrayGetCount(nums), 65_536) - 1, by: 2) {
                    var k = 0
                    var value: CGPDFArrayRef?
                    if CGPDFArrayGetInteger(nums, i, &k), k == key, CGPDFArrayGetArray(nums, i + 1, &value) { return value }
                }
            }
            if let kids = node.array("Kids") {
                for i in 0..<min(CGPDFArrayGetCount(kids), 1024) {
                    var child: CGPDFDictionaryRef?
                    if CGPDFArrayGetDictionary(kids, i, &child), let child,
                       let result = parents(in: MathPDFDictionary(ref: child), depth: depth + 1) { return result }
                }
            }
            return nil
        }
        guard let array = parents(in: tree, depth: 0) else { return [] }
        let count = CGPDFArrayGetCount(array)
        let marked = Dictionary(grouping: glyphs.indices.filter { glyphs[$0].mark != nil }) { glyphs[$0].mark! }
        var sources = [UInt: String]()
        var assigned = [UInt: [Int]]()
        var visited = Set<UInt>()
        for (mark, ids) in marked where mark >= 0 && mark < count {
            var node: CGPDFDictionaryRef?
            guard CGPDFArrayGetDictionary(array, mark, &node) else { continue }
            for _ in 0..<32 {
                guard let current = node.map(MathPDFDictionary.init) else { break }
                if current.name("S") == "Formula" {
                    let identity = UInt(bitPattern: current.ref.rawValue)
                    if visited.insert(identity).inserted, let xml = source(current) {
                        sources[identity] = xml
                    }
                    assigned[identity, default: []] += ids
                    break
                }
                node = current.dictionary("P")?.ref
            }
        }
        return sources.compactMap { key, xml in
            guard let ids = assigned[key] else { return nil }
            return Self(glyphs: ids.sorted(), source: xml)
        }
    }

    private static func source(_ node: MathPDFDictionary) -> String? {
        func children(_ key: String) -> [MathPDFDictionary] {
            if let child = node.dictionary(key) { return [child] }
            guard let array = node.array(key) else { return [] }
            return (0..<min(32, CGPDFArrayGetCount(array))).compactMap { i in
                var child: CGPDFDictionaryRef?
                CGPDFArrayGetDictionary(array, i, &child)
                return child.map(MathPDFDictionary.init)
            }
        }
        for attributes in children("A") {
            if let text = attributes.text("MSFT_MathML") { return text }
        }
        for file in children("AF") {
            guard let embedded = file.dictionary("EF") else { continue }
            if let data = embedded.data("F", limit: 200_000) ?? embedded.data("UF", limit: 200_000),
               let xml = String(data: data, encoding: .utf8), xml.contains("math") { return xml }
        }
        return node.text("ActualText") ?? node.text("Alt")
    }

    func formula() -> MathML.Formula? {
        let text = source.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasPrefix("<") { return MathML.read(text) }
        return EmbeddedTeX.read(text)
    }
}

/// Only a MathML annotation explicitly labelled as TeX may omit its delimiters.
/// ActualText is arbitrary document content. Never forward TeX primitives.
enum EmbeddedTeX {
    static func read(_ text: String, annotationDisplay: Bool? = nil) -> MathML.Formula? {
        for (left, right, display) in [("$$", "$$", true), ("\\[", "\\]", true), ("\\(", "\\)", false), ("$", "$", false)]
        where text.hasPrefix(left) && text.hasSuffix(right) {
            let body = String(text.dropFirst(left.count).dropLast(right.count)).trimmingCharacters(in: .whitespacesAndNewlines)
            return parse(body, display: display)
        }
        guard let annotationDisplay else { return nil }
        return parse(text, display: annotationDisplay)
    }

    private struct Scope {
        var arguments = 0
        var fences = 0
        var complete: Bool { arguments == 0 && fences == 0 }

        mutating func atom(arity: Int = 0) {
            arguments = max(0, arguments - 1) + arity
        }
    }

    private static func parse(_ body: String, display: Bool) -> MathML.Formula? {
        guard !body.isEmpty, body.utf8.count <= 8192, !body.contains("^^"),
              !body.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains) else { return nil }
        var input = body[...]
        var scope = Scope()
        var parents = [(end: String, outer: Scope)]()
        while let char = input.popFirst() {
            // A combining mark must not conceal a TeX control character.
            guard char.isASCII || char.unicodeScalars.allSatisfy({ !$0.isASCII }) else { return nil }
            if char.isWhitespace { continue }
            if char == "{" {
                guard parents.count < 64 else { return nil }
                scope.atom()
                parents.append(("}", scope))
                scope = Scope()
            } else if char == "}" {
                guard scope.complete, let last = parents.popLast(), last.end == "}" else { return nil }
                scope = last.outer
            } else if char == "&" {
                guard scope.complete, let last = parents.last, last.end != "}" else { return nil }
            } else if char == "_" || char == "^" {
                guard scope.arguments == 0 else { return nil }
                scope.arguments = 1
            } else if char == "\\" {
                let name = String(input.prefix { $0.isASCII && $0.isLetter })
                input.removeFirst(name.count)
                if name.isEmpty {
                    guard let sign = input.popFirst() else { return nil }
                    if sign == "\\" {
                        guard scope.complete, let last = parents.last, last.end != "}" else { return nil }
                    } else {
                        guard ",;:! {}|%#&_$".contains(sign) else { return nil }
                        scope.atom()
                    }
                } else if name == "begin" || name == "end" {
                    guard input.popFirst() == "{" else { return nil }
                    let kind = String(input.prefix { $0.isASCII && $0.isLetter })
                    input.removeFirst(kind.count)
                    guard input.popFirst() == "}", mathEnvironments.contains(kind) else { return nil }
                    if name == "begin" {
                        guard parents.count < 16 else { return nil }
                        scope.atom()
                        parents.append((kind, scope))
                        scope = Scope()
                    } else {
                        guard scope.complete, let last = parents.popLast(), last.end == kind else { return nil }
                        scope = last.outer
                    }
                } else {
                    guard let arity = commands[name] else { return nil }
                    if name == "left" { scope.fences += 1 }
                    if name == "right" {
                        guard scope.fences > 0, scope.arguments == 0 else { return nil }
                        scope.fences -= 1
                    }
                    scope.atom(arity: arity)
                }
            } else {
                guard !"$%#~".contains(char) else { return nil }
                scope.atom()
            }
        }
        guard scope.complete, parents.isEmpty else { return nil }
        return MathML.Formula(tex: body, display: display)
    }

    private static let mathEnvironments: Set<String> = [
        "matrix", "pmatrix", "bmatrix", "Bmatrix", "vmatrix", "Vmatrix", "smallmatrix", "cases", "aligned", "gathered",
    ]

    private static let commands: [String: Int] = {
        var arity = [String: Int]()
        for (name, _) in MathSymbols.commands.values where name.first == "\\" { arity[String(name.dropFirst())] = 0 }
        for name in ["limits", "quad", "qquad", "leq", "geq", "neq", "cdots", "infty", "ldots"] { arity[name] = 0 }
        for name in MathSymbols.accents.values { arity[name] = 1 }
        for name in ["sqrt", "left", "right", "mathrm", "mathbb", "mathbf", "mathit", "mathsf", "mathtt", "mathcal",
                     "mathfrak", "mathscr", "boldsymbol", "operatorname", "overline", "underline", "widehat", "widetilde", "text"] {
            arity[name] = 1
        }
        for name in ["frac", "dfrac", "tfrac", "binom", "overset", "underset"] { arity[name] = 2 }
        return arity
    }()
}

extension MathDrawing {
    func givenFormulas() -> [MathBox] {
        var used = Set<Int>()
        var boxes = [MathBox]()
        let actual = actualText.compactMap { ids, text -> PDFMathTag? in
            if !text.contains("$") && !text.contains("\\") && !text.contains("math") { return nil }
            return PDFMathTag(glyphs: Array(ids), source: text)
        }
        for tagged in tags + actual {
            guard !tagged.glyphs.isEmpty, used.isDisjoint(with: tagged.glyphs), let exact = tagged.formula() else { continue }
            let ids = tagged.glyphs
            let frame = ids.reduce(CGRect.null) { $0.union(glyphs[$1].bounds) }
            let size = ids.reduce(CGFloat.zero) { max($0, glyphs[$1].size) }
            let baseline = ids.map { glyphs[$0] }.filter { !$0.centered && $0.size > size * 0.87 }.map(\.baseline).sorted()
            let y = baseline.isEmpty ? frame.midY - 0.25 * size : baseline[baseline.count / 2]
            let box = MathBox(char: "", bounds: frame, size: size, y: y, glyphs: ids)
            box.tex = exact.tex
            box.semanticDisplay = exact.display
            boxes.append(box)
            used.formUnion(ids)
        }
        return boxes
    }
}
