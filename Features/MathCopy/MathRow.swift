// Recursive row model and script attachment adapted from Textglide (MIT, see LICENSE).
import Foundation

enum MathIssue: Error {
    case unknownGlyph, ambiguousScript, offBaseline, unmatchedFence, missingRule, conflictingInk, ambiguousColumns
    case incompleteStructure, unsupportedStyle, tooComplex
}

/// The baseline is the math axis for centered boxes. Glyph indices refer to the original drawing
/// throughout reconstruction, including after a fraction or matrix has replaced its children.
final class MathBox: Hashable {
    static func == (lhs: MathBox, rhs: MathBox) -> Bool { lhs === rhs }
    func hash(into hasher: inout Hasher) { hasher.combine(ObjectIdentifier(self)) }

    var char: String
    var kind: MathKind
    var alphabet: MathAlphabet
    var bounds: CGRect
    var y: CGFloat
    var size: CGFloat
    var centered: Bool
    var math: Bool
    var glyphs: [Int]
    var tex: String?
    var semanticDisplay: Bool?
    var rows: [[MathElement]] = []
    private var nesting = 0
    var issue: MathIssue?

    var left: CGFloat { bounds.minX }
    var right: CGFloat { bounds.maxX }
    var top: CGFloat { bounds.maxY }
    var bottom: CGFloat { bounds.minY }
    var mid: CGFloat { bounds.midX }
    var word: Bool { tex == nil && char.count > 1 && char.isMathWord }
    var tall: Bool { centered || bounds.height > size * (math ? 1.05 : 1.1) }

    init(char: String, bounds: CGRect, size: CGFloat, y: CGFloat, centered: Bool = false,
         alphabet: MathAlphabet = .roman, math: Bool = true, glyphs: [Int] = []) {
        self.char = char
        self.bounds = bounds
        self.size = size
        self.y = y
        self.centered = centered
        self.alphabet = alphabet
        self.math = math
        self.glyphs = glyphs
        kind = MathSymbols.commands[char]?.kind ?? .ordinary
    }

    convenience init(_ glyph: MathGlyph, index: Int) {
        // A precomposed superscript has the same PDF baseline and size as
        // its base. Use its visual size only for layout, keeping its original
        // character/range for PDFKit and for unrecognized prose.
        if let script = MathSymbols.unicodeScripts[glyph.char] {
            let y = glyph.baseline + glyph.size * (script.raised ? 0.38 : -0.22)
            let box = CGRect(x: glyph.bounds.minX, y: y, width: glyph.bounds.width, height: glyph.size * 0.48)
            self.init(char: script.base, bounds: box, size: glyph.size * 0.7, y: y,
                      alphabet: script.base.isLatinLetter ? .italic : .roman, glyphs: [index])
            return
        }
        let symbol = !glyph.char.isEmpty && glyph.text.utf8.count > 1 &&
            (MathAlphabet.unpack(glyph.text) != nil || MathSymbols.large.contains(glyph.char) ||
                "∞∂∇∈∉∩∪⊆⊂≈≠≤≥≡∀∃".contains(glyph.char))
        self.init(char: glyph.char, bounds: glyph.bounds, size: glyph.size,
                  y: glyph.centered ? glyph.bounds.midY : glyph.baseline, centered: glyph.centered,
                  alphabet: glyph.alphabet, math: glyph.math || symbol, glyphs: [index])
        if char.isEmpty { issue = .unknownGlyph }
    }

    convenience init(merging boxes: [MathBox], char: String = "") {
        let main = boxes.max { $0.size < $1.size }!
        self.init(char: char, bounds: boxes.extent, size: main.size, y: main.y, centered: main.centered,
                  math: boxes.contains(where: \.math), glyphs: boxes.flatMap(\.glyphs))
        nesting = (boxes.map(\.nesting).max() ?? 0) + 1
        issue = nesting > 32 ? .tooComplex : boxes.lazy.compactMap(\.issue).first
    }

    func baseline(at em: CGFloat) -> CGFloat { centered ? y - 0.25 * em : y }
}

extension Array where Element == MathBox {
    var extent: CGRect { reduce(CGRect.null) { $0.union($1.bounds) } }
    var largestSize: CGFloat { reduce(0) { Swift.max($0, $1.size) } }
    var lineSize: CGFloat {
        let flat = reduce(CGFloat.zero) { $1.centered ? $0 : Swift.max($0, $1.size) }
        return flat > 0 ? flat : largestSize
    }
    var mainBox: MathBox? {
        let em = lineSize
        return filter { !$0.centered && $0.size > 0.87 * em }.min { $0.left < $1.left } ?? first
    }
    func ordered() -> [MathBox] {
        sorted { $0.left == $1.left ? $0.right < $1.right : $0.left < $1.left }
    }
}

struct MathElement {
    let base: MathBox
    var sub: [MathElement] = []
    var sup: [MathElement] = []
    var issue: MathIssue?
    var lost: [Int] = []
    var bounds: CGRect
    var left: CGFloat { bounds.minX }
    var right: CGFloat { bounds.maxX }
    var char: String { base.char }
    var kind: MathKind { base.kind }
    var hasScripts: Bool { !sub.isEmpty || !sup.isEmpty }
    var glyphs: [Int] {
        if !hasScripts && lost.isEmpty { return base.glyphs }
        return base.glyphs + sub.flatMap(\.glyphs) + sup.flatMap(\.glyphs) + lost
    }

    init(_ base: MathBox) {
        self.base = base
        self.bounds = base.bounds
        self.issue = base.issue
    }
}

extension Array where Element == MathElement {
    var extent: CGRect { reduce(CGRect.null) { $0.union($1.bounds) } }
    var lineSize: CGFloat { map(\.base).lineSize }
}

extension MathParser {
    /// At the outermost level an unreadable part must not cost the rest of a paragraph.
    /// Inside a structure every child must fit.
    func row(_ boxes: [MathBox], strict: Bool = true, depth: Int = 0) throws -> [MathElement] {
        guard !boxes.isEmpty else { return [] }
        guard depth < 24, boxes.count <= 1200 else { throw MathIssue.tooComplex }
        let ordered = try matrices(in: boxes, depth: depth).ordered()
        var size = ordered.lineSize
        let flat = ordered.filter { !$0.centered }
        let tall = ordered.filter(\.centered)
        if ordered[0].centered && !flat.isEmpty && !flat.contains(where: { b in
            b.size > 0.87 * size && tall.contains { abs($0.baseline(at: size) - b.y) < 0.16 * size + slack }
        }) { size = max(size, tall.largestSize) }
        var levels: [(y: CGFloat, width: CGFloat)] = []
        for b in flat where b.size > 0.87 * size {
            if let i = levels.firstIndex(where: { abs($0.y - b.y) < 0.045 * size + slack }) {
                levels[i].width += b.bounds.width
            } else { levels.append((b.y, b.bounds.width)) }
        }
        let primary = strict ? levels.first : levels.max { $0.width < $1.width }
        var y = primary?.y ?? ordered[0].baseline(at: size)
        if let first = tall.first, first === ordered[0],
           !tall.contains(where: { abs($0.baseline(at: size) - y) < 0.14 * size + slack }),
           flat.allSatisfy({ abs($0.y - first.y) > 0.1 * $0.size }) {
            y = first.baseline(at: first.char.isEmpty ? size : max(first.size, size))
        }
        var elements: [MathElement] = []
        var pending: [MathBox] = []
        func attach(before next: MathBox? = nil) throws {
            guard !pending.isEmpty else { return }
            let extent = pending.extent
            var leading = elements.isEmpty
            if let next, let last = elements.last, last.kind.isSign || (last.base.word && !last.base.math),
               next.math || last.base.math || (next.char.isLatinLetter && next.alphabet == .italic) {
                let gap = extent.minX - last.right
                if gap > 0.15 * size && next.left - extent.maxX < 0.4 * gap { leading = true }
            }
            if leading {
                let empty = MathBox(char: "", bounds: CGRect(x: extent.minX, y: y, width: 0, height: 0), size: size, y: y)
                empty.tex = "{}"
                elements.append(MathElement(empty))
            }
            var owner = elements.removeLast()
            do {
                guard pending.count < ordered.count else { throw MathIssue.ambiguousScript }
                let scripts = try scripts(for: owner.base, boxes: pending, baseline: y, size: size)
                owner.sup = try row(scripts.above, depth: depth + 1)
                owner.sub = try row(scripts.below, depth: depth + 1)
            } catch let issue as MathIssue {
                if strict { throw issue }
                owner.issue = issue
                owner.lost = pending.flatMap(\.glyphs)
            }
            owner.bounds = owner.bounds.union(extent)
            elements.append(owner)
            pending.removeAll(keepingCapacity: true)
        }
        for b in ordered {
            let offset = abs(b.baseline(at: size) - y)
            let stands = offset < (b.centered ? 0.16 : 0.045) * size + slack
            let main = stands && (b.centered || b.size > 0.87 * size || elements.isEmpty)
            // At TeX's smallest size nested indices move up or down but do not get any smaller.
            let nested = strict && levels.count > 1 && offset > 0.12 * size && offset < 0.8 * size
            if main || (!b.centered && b.size > 0.87 * size && !nested) {
                try attach(before: b)
                if strict && !main { throw MathIssue.offBaseline }
                var element = MathElement(b)
                if !main { element.issue = .offBaseline }
                elements.append(element)
            } else if stands && !b.centered && b.size > 0.75 * size {
                try attach()
                elements.append(MathElement(b))
            } else { pending.append(b) }
        }
        try attach()
        return elements
    }

    private func scripts(for base: MathBox, boxes: [MathBox], baseline: CGFloat,
                         size: CGFloat) throws -> (above: [MathBox], below: [MathBox]) {
        let reach = boxes.lineSize
        var sides: [[MathBox]] = [[], []]
        var end: [CGFloat] = [-.infinity, -.infinity]
        for b in boxes {
            let off = (b.baseline(at: b.centered ? size : reach) - baseline) / size
            var side = off > 0 ? 0 : 1
            if b.centered || b.size > 0.87 * reach {
                if abs(off) < (slack > 0.5 ? 0.04 : 0.08) { throw MathIssue.ambiguousScript }
            } else {
                var scores = [CGFloat](repeating: .infinity, count: 2)
                for i in sides.indices {
                    guard let parent = sides[i].last(where: { $0.left < b.left && ($0.size > 1.1 * b.size || $0.centered) }) else { continue }
                    let dy = (b.y - parent.baseline(at: parent.size)) / parent.size
                    let tall = parent.centered || parent.tex != nil
                    let dx = (b.left - end[i]) / parent.size
                    guard dy < (tall ? 1.6 : 0.8), dy > (tall ? -1.2 : -0.5), dx < 0.4 else { continue }
                    scores[i] = min(abs(dy - 0.38), abs(dy + 0.2)) + max(0, dx)
                }
                if abs(scores[0] - scores[1]) < 0.08 { throw MathIssue.ambiguousScript }
                if scores[0].isFinite || scores[1].isFinite { side = scores[0] < scores[1] ? 0 : 1 }
                else { side = off > 0.08 ? 0 : 1 }
            }
            if sides[side].isEmpty && base.tex != "{}" {
                let integral = MathSymbols.integrals.contains(base.char)
                let gap = (b.left - base.right) / size
                if gap > (integral ? 0.75 : 0.42) || gap < (integral ? -0.9 : -0.6) { throw MathIssue.ambiguousScript }
            }
            sides[side].append(b)
            end[side] = max(end[side], b.right)
        }
        return (sides[0], sides[1])
    }
}
