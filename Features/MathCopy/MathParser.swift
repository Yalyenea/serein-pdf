// 2D reconstruction adapted from Textglide, © 2026 Ondřej Pulc (MIT, see LICENSE).
import Foundation

final class MathParser {
    let drawing: MathDrawing
    let slack: CGFloat
    var boxes: [MathBox] = []
    var shapes: [MathShape]

    init(_ drawing: MathDrawing, indices: [Int], shapes: [MathShape], given: [MathBox] = []) throws {
        self.drawing = drawing
        self.shapes = shapes
        slack = drawing.fonts.contains(where: \.snapped) ? 0.85 : 0.12
        boxes = atoms(indices) + given
        guard boxes.count <= 10_000 else { throw MathIssue.tooComplex }
        if slack > 0.5 { addOutlines() }
        stackPieces()
        combineOverprints()
        combineBraceTips()
        attachAccents()
        attachLimits()
        try Task.checkCancellation()
        readRules()
        try Task.checkCancellation()
        extendBars()
        attachBraces()
        attachLimits()
        boxes = try matrices(in: boxes, depth: 0)
        readRuledArray()
    }

    func replace(_ old: [MathBox], with box: MathBox) {
        let gone = Set(old)
        boxes.removeAll { gone.contains($0) }
        boxes.append(box)
    }

    /// Consume all participating glyphs even on failure. A half-read denominator must not
    /// subsequently be offered as an independent formula.
    func build(_ parts: [MathBox], rows: [[MathBox]], anchor: MathBox, bounds: CGRect? = nil,
               kind: MathKind = .ordinary, math: Bool = true,
               serialize: ([String]) throws -> String) {
        let box = MathBox(merging: parts)
        box.kind = kind
        box.y = anchor.y
        box.centered = anchor.centered
        box.size = anchor.size
        box.math = math
        if let bounds { box.bounds = bounds }
        do {
            if let issue = box.issue { throw issue }
            box.rows = try rows.map { try row($0) }
            box.tex = try serialize(box.rows.map { try MathWriter.write($0) })
        } catch {
            box.issue = (error as? MathIssue) ?? .incompleteStructure
            box.tex = ""
        }
        replace(parts, with: box)
    }

    private static let overlaid = [
        "=⇒": "⟹", "⇐=": "⟸", "−→": "⟶", "←−": "⟵", "←→": "⟷", "⇐⇒": "⟺", "↦→": "↦", "↦−": "↦−",
        "↦−→": "⟼", "↦⟶": "⟼", "↪→": "↪", "←↩": "↩", "∣=": "⊨", "|=": "⊨", "∈/": "∉", "/∈": "∉",
        "∫∫": "∬", "∬∫": "∭", "∼=": "≅", "≃−": "≅", "=\u{e020}": "≠", "\u{e020}=": "≠"
    ]

    private func atoms(_ indices: [Int]) -> [MathBox] {
        var result: [MathBox] = []
        for (k, index) in indices.enumerated() {
            let g = drawing.glyphs[index]
            let b = MathBox(g, index: index)
            guard let a = result.last else { result.append(b); continue }
            if a.char == "∼" && b.char == "=" && abs(a.left - b.left) < 0.05 * b.size &&
                (0.2...0.45).contains((a.y - b.y) / b.size) {
                let sign = MathBox(merging: [a, b], char: "≅")
                sign.y = b.y + 0.05 * b.size
                result[result.count - 1] = sign
                continue
            }
            guard abs(a.y - b.y) < 0.02 * b.size + 0.02, abs(a.size - b.size) < 0.02 * b.size, !g.spaced else {
                result.append(b)
                continue
            }
            let gap = (b.left - a.right) / b.size
            if b.char == "⎯", a.char == "⏞" || a.char == "⏟", abs(gap) < 0.12 {
                a.bounds = a.bounds.union(b.bounds)
                a.glyphs.append(index)
                continue
            }
            // Some TeX documents overprint 1 and I to draw the indicator symbol.
            if a.char == "1", b.char == "I", a.alphabet == .roman, b.alphabet == .roman,
               (-0.32 ... -0.19).contains(gap) {
                let one = MathBox(merging: [a, b], char: "1")
                // AMS blackboard bold need not contain digits. Preserve the
                // measured overlap with the two ordinary glyphs instead.
                one.tex = "1\\kern\(String(format: "%.2f", locale: Locale(identifier: "en_US_POSIX"), gap))em\\mathrm{I}"
                one.math = true
                result[result.count - 1] = one
                continue
            }
            func merge() {
                a.bounds = a.bounds.union(b.bounds)
                a.char += b.char
                a.glyphs.append(index)
                if let issue = b.issue { a.issue = issue }
            }
            if gap > -0.2 && gap < 0.13, a.alphabet == b.alphabet, a.char.utf8.count < 128, a.char.isMathWord, b.char.isMathWord,
               !g.math || [.roman, .bold, .sans, .mono].contains(g.alphabet),
               let last = a.glyphs.last, drawing.glyphs[last].font == g.font,
               !Self.isGreek(b.char), !Self.isGreek(a.char) {
                merge()
                a.kind = a.alphabet == .roman ? MathSymbols.commands[a.char]?.kind ?? .ordinary : .ordinary
                continue
            }
            if gap > -0.1 && gap < 0.09, a.char.first?.isNumber == true {
                var number = b.char.isMathDigit && b.alphabet == a.alphabet
                if (b.char == "." || b.char == ","), k + 1 < indices.count, a.char.last?.isNumber == true {
                    let next = drawing.glyphs[indices[k + 1]]
                    number = next.char.isMathDigit && abs(next.baseline - b.y) < 0.02 && next.size == b.size &&
                        next.bounds.minX - b.right < 0.09 * b.size
                }
                if number { merge(); continue }
            }
            let integral = b.char == "∫" && b.left - a.left < (b.bounds.height > 1.5 * b.size ? 0.9 : 0.65) * b.size
            if gap < -0.02 || a.bounds.width == 0 || integral {
                let overlaid = a.char == "\u{338}" ? (b.char + "\u{338}").precomposedStringWithCanonicalMapping :
                    Self.overlaid[a.char + b.char]
                if let overlaid {
                    result[result.count - 1] = MathBox(merging: [a, b], char: overlaid)
                    continue
                }
            }
            result.append(b)
        }
        var i = 0
        while i + 2 < result.count {
            defer { i += 1 }
            let a = result[i], b = result[i + 1], c = result[i + 2]
            guard [".", "⋅", "·"].contains(a.char), a.char == b.char, b.char == c.char, a.size == c.size else { continue }
            let dx = b.left - a.left, dy = b.y - a.y
            guard abs(c.left - b.left - dx) < 0.1 * a.size, abs(c.y - b.y - dy) < 0.1 * a.size,
                  abs(dx) < 0.8 * a.size, abs(dy) < 0.6 * a.size else { continue }
            let flat = abs(dy) < 0.05 * a.size
            if flat && (dx <= 0 || (a.char == "." && !a.math && dx < 0.3 * a.size)) { continue }
            let char = flat ? (a.char == "." ? "…" : "⋯") : (abs(dx) < 0.05 * a.size ? "⋮" : "⋱")
            let box = MathBox(merging: [a, b, c], char: char)
            if char != "…" { box.math = true }
            if !flat { box.centered = true; box.y = (a.y + c.y) / 2 - 0.15 * a.size }
            result.replaceSubrange(i...i + 2, with: [box])
        }
        for box in result where (box.char == "⋮" || box.char == "⋱") && !box.centered {
            box.centered = true
            box.y += 0.25 * box.size
        }
        return result
    }

    static func isGreek(_ char: String) -> Bool {
        char.isMathLetter && char.unicodeScalars.first.map { (0x370...0x3ff).contains($0.value) } == true
    }

    private func addOutlines() {
        var rest: [MathShape] = []
        for s in shapes {
            guard var char = s.outline, !s.rule, char != "√" else { rest.append(s); continue }
            let bounds = s.bounds
            let size = boxes.first {
                $0.math && $0.left < bounds.maxX + 30 && $0.right > bounds.minX - 30 &&
                $0.bottom < bounds.maxY && $0.top > bounds.minY - 10
            }?.size ?? 10
            if char == "⎪" {
                if let tip = boxes.first(where: {
                    ["⎧", "⎨", "⎩", "⎫", "⎬", "⎭"].contains($0.char) && $0.left < bounds.midX && $0.right > bounds.midX
                }), bounds.height > 0.1 * tip.size {
                    let stem = CGRect(x: tip.left, y: bounds.minY, width: tip.bounds.width, height: bounds.height)
                    boxes.append(MathBox(char: char, bounds: stem, size: tip.size, y: stem.midY, centered: true))
                }
                continue
            }
            if char == "|" && bounds.width > 0.15 * size { char = "‖" }
            let mark = MathSymbols.accents[char] != nil || char == "⏞" || char == "⏟"
            boxes.append(MathBox(char: char, bounds: bounds, size: size,
                                 y: mark ? bounds.minY : bounds.midY, centered: !mark))
        }
        shapes = rest
    }

    private func stackPieces() {
        let tips = boxes.filter { ["⎧", "⎨", "⎩", "⎫", "⎬", "⎭"].contains($0.char) }
        for b in boxes where (b.char == "{" || b.char == "}") && b.tex == nil {
            if tips.contains(where: { abs($0.left - b.left) < 0.02 * b.size }) {
                b.char = "⎪"
                b.centered = true
                b.bounds.origin.y = b.y
                b.bounds.size.height = b.size * 0.748
                b.y = b.bounds.midY
            }
        }
        let pieces = boxes.filter { $0.centered && !$0.char.isEmpty && "⎛⎜⎝⎞⎟⎠⎡⎢⎣⎤⎥⎦⎧⎨⎩⎫⎬⎭⎪|‖√∣".contains($0.char) }
            .sorted { $0.top > $1.top }
        var used = Set<MathBox>()
        for first in pieces where !used.contains(first) {
            var pile = [first]
            used.insert(first)
            for other in pieces where !used.contains(other) && abs(other.left - first.left) < 0.12 * first.size {
                let gap = (other.top - pile.last!.bottom) / first.size
                if (-0.35...0.5).contains(gap) { pile.append(other); used.insert(other) }
            }
            if pile.count == 1 && ["|", "‖", "√", "∣"].contains(first.char) { continue }
            let parts = Set(pile.map(\.char))
            let char: String
            if !parts.isDisjoint(with: ["⎛", "⎝"]) { char = "(" }
            else if !parts.isDisjoint(with: ["⎞", "⎠"]) { char = ")" }
            else if !parts.isDisjoint(with: ["⎧", "⎨", "⎩"]) { char = "{" }
            else if !parts.isDisjoint(with: ["⎫", "⎬", "⎭"]) { char = "}" }
            else if parts.contains("⎡") { char = parts.contains("⎣") ? "[" : "⌈" }
            else if parts.contains("⎤") { char = parts.contains("⎦") ? "]" : "⌉" }
            else if parts.contains("⎣") { char = "⌊" }
            else if parts.contains("⎦") { char = "⌋" }
            else { char = ["√", "‖", "|", "∣"].first(where: parts.contains) ?? "" }
            let box = MathBox(merging: pile, char: char)
            box.y = box.bounds.midY
            if char.isEmpty { box.issue = .unmatchedFence }
            replace(pile, with: box)
        }
    }

    private func combineOverprints() {
        for slash in boxes where slash.char == "\u{e020}" || (slash.char == "/" && slash.math) {
            guard let other = boxes.first(where: {
                $0 !== slash && $0.tex == nil && abs($0.y - slash.y) < 0.1 * $0.size &&
                (slash.char == "/" ? $0.kind == .relation && $0.left < slash.left && $0.right > slash.right :
                    abs($0.left - slash.left) < 0.1 * $0.size)
            }) else { continue }
            let char = (other.char + "\u{338}").precomposedStringWithCanonicalMapping
            let combined = MathBox(merging: [other, slash], char: char)
            combined.kind = .relation
            replace([other, slash], with: combined)
        }
    }
}
