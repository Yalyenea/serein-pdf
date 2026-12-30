import CoreGraphics
import Foundation

/// All coordinates are in unrotated PDF page space, just like PDFSelection.bounds(for:).
struct MathGlyph: Sendable {
    var char: String
    var text: String
    var alphabet: MathAlphabet
    var bounds: CGRect
    var baseline: CGFloat
    var size: CGFloat
    var font: Int
    var math: Bool
    var centered: Bool
    var spaced: Bool
    var mark: Int?
}

struct MathShape: Sendable, Hashable {
    let bounds: CGRect
    let rule: Bool
    let outline: String?
    var firstGlyphAfterFill: Int?
}

struct MathDrawing: Sendable {
    var bounds: CGRect
    var glyphs: [MathGlyph] = []
    var fonts: [MathFont] = []
    var shapes: [MathShape] = []
    var actualText: [(Range<Int>, String)] = []
    var tags: [PDFMathTag] = []
    var complete = true
}

/// Reads text and rules without rasterizing the page or decoding image pixels.
final class PDFMathScanner {
    private struct State {
        var transform = CGAffineTransform.identity
        var clip: CGRect
        var font: PDFMathFont?
        var size: CGFloat = 0
        var scale: CGFloat = 1
        var characterSpacing: CGFloat = 0
        var wordSpacing: CGFloat = 0
        var rise: CGFloat = 0
        var leading: CGFloat = 0
        var invisible = false
        var stroke: CGFloat = 1
    }

    private struct TextPosition {
        var line = CGAffineTransform.identity
        var advance: CGFloat = 0

        mutating func move(_ dx: CGFloat, _ dy: CGFloat) {
            line = line.translatedBy(x: dx, y: dy)
            advance = 0
        }
    }

    private struct Path {
        var bounds = CGRect.null
        var first: CGPoint?
        var points = 0
        var clips = false
        var rectangle = false
        var orthogonal = true
        var last = CGPoint.zero

        mutating func add(_ x: CGFloat, _ y: CGFloat, transform: CGAffineTransform) {
            let p = CGPoint(x: x, y: y)
            if first == nil { first = p }
            if points > 0 && p.x != last.x && p.y != last.y { orthogonal = false }
            last = p
            bounds = bounds.union(CGRect(origin: p.applying(transform), size: .zero))
            points += 1
        }
    }

    private struct Mark {
        let id: Int?
        let start: Int
        let text: String?
    }

    private var state: State
    private var stack: [State] = []
    private var position = TextPosition()
    private var path = Path()
    private var marks: [Mark] = []
    private var fonts: [UInt: PDFMathFont] = [:]
    private var forms = Set<UInt>()
    private var markers = [UInt: CGRect]()
    private var textShows = 0
    private var shapeRunStart = 0
    private var denseGraphic = false
    private var resources: CGPDFDictionaryRef?
    private var drawing: MathDrawing
    private var spaced = false
    private var failed = false
    private var formCount = 0

    private init(_ page: CGPDFPage) {
        let bounds = page.getBoxRect(.cropBox)
        state = State(clip: bounds)
        drawing = MathDrawing(bounds: bounds)
        var node = page.dictionary.map(MathPDFDictionary.init)
        for _ in 0..<32 {
            if let current = node?.dictionary("Resources") { resources = current.ref; break }
            node = node?.dictionary("Parent")
            if node == nil { break }
        }
    }

    static func read(_ page: CGPDFPage) -> MathDrawing? {
        let reader = PDFMathScanner(page)
        let stream = CGPDFContentStreamCreateWithPage(page)
        defer { CGPDFContentStreamRelease(stream) }
        guard reader.scan(stream), !reader.drawing.glyphs.isEmpty else { return nil }
        reader.adjustMetrics()
        reader.classifyRules()
        reader.drawing.tags = PDFMathTag.read(page, glyphs: reader.drawing.glyphs)
        return reader.drawing
    }

    // A dashed frame can contribute more candidates than all the fraction
    // bars in a book. Short strokes with no nearby glyph still obstruct a
    // formula, but cannot themselves separate a numerator and denominator.
    private func classifyRules() {
        guard drawing.shapes.count >= 256 else { return }
        let rules = drawing.shapes.indices.filter {
            let shape = drawing.shapes[$0]
            return shape.rule && shape.bounds.width <= 28
        }
        guard !rules.isEmpty else { return }
        let ink = drawing.glyphs.map { g in
            CGRect(x: g.bounds.midX, y: g.bounds.minY, width: 0, height: g.bounds.height)
                .insetBy(dx: -0.12 * g.size, dy: -g.size)
        }.sorted { $0.minY < $1.minY }
        var active = [CGRect]()
        var next = 0
        for i in rules.sorted(by: { drawing.shapes[$0].bounds.minY < drawing.shapes[$1].bounds.minY }) {
            let rect = drawing.shapes[i].bounds
            active.removeAll { $0.maxY < rect.minY }
            while next < ink.count && ink[next].minY <= rect.maxY {
                if ink[next].maxY >= rect.minY { active.append(ink[next]) }
                next += 1
            }
            if !active.contains(where: rect.intersects) {
                drawing.shapes[i] = MathShape(bounds: rect, rule: false, outline: nil)
            }
        }
    }

    private func scan(_ stream: CGPDFContentStreamRef) -> Bool {
        let scanner = CGPDFScannerCreate(stream, Self.operators, Unmanaged.passUnretained(self).toOpaque())
        defer { CGPDFScannerRelease(scanner) }
        return CGPDFScannerScan(scanner) && !failed
    }

    private func selectFont(_ dictionary: CGPDFDictionaryRef, size: CGFloat) {
        let key = UInt(bitPattern: dictionary.rawValue)
        if fonts[key] == nil {
            guard fonts.count < 128 else { failed = true; return }
            let font = PDFMathFont(MathPDFDictionary(ref: dictionary), id: fonts.count)
            drawing.fonts.append(font.face)
            fonts[key] = font
        }
        state.font = fonts[key]
        state.size = size
    }

    private func beginShapeRun() {
        shapeRunStart = drawing.shapes.count
        denseGraphic = false
    }

    private func show(_ string: CGPDFStringRef) {
        textShows += 1
        beginShapeRun()
        guard !failed else { return }
        guard let font = state.font, font.supported else { drawing.complete = false; return }
        let length = CGPDFStringGetLength(string)
        guard let bytes = CGPDFStringGetBytePtr(string), length > 0 else { return }
        guard length < 100_000, length.isMultiple(of: font.codeLength) else { failed = true; return }
        let m = position.line.concatenating(state.transform)
        let upright = m.a > 0 && m.d * state.size > 0 && abs(m.b) < abs(m.a) * 0.001 && abs(m.c) < abs(m.d) * 0.5
        let size = m.d * state.size
        let baseline = m.ty + m.d * state.rise
        let mark = marks.last?.id
        let visible = upright && size >= 0.1 && size <= 1000 && !state.invisible
        if !visible { drawing.complete = false }
        for i in stride(from: 0, to: length, by: font.codeLength) {
            let code = font.codeLength == 1 ? Int(bytes[i]) : Int(bytes[i]) << 8 | Int(bytes[i + 1])
            let glyph = font.glyph(code)
            let advance = glyph.width * state.size
            var x = m.tx + m.a * position.advance + m.c * state.rise
            let spacing = state.characterSpacing + (font.codeLength == 1 && code == 32 ? state.wordSpacing : 0)
            position.advance += (advance + spacing) * state.scale
            guard visible else { continue }
            if glyph.space { spaced = true; continue }
            var width = m.a * advance * state.scale
            if width < size * 0.01 && MathSymbols.accents[glyph.char] != nil {
                width = size * 0.5
                x -= width
            }
            guard x.isFinite, baseline.isFinite, width.isFinite, abs(width) < 10_000, width >= 0 else {
                drawing.complete = false
                continue
            }
            let rect = CGRect(x: x, y: baseline + glyph.down * size, width: width,
                              height: (glyph.up - glyph.down) * size)
            guard state.clip.intersects(rect.insetBy(dx: -0.001, dy: 0)) else { continue }
            guard drawing.glyphs.count < 32_768 else { failed = true; return }
            let capitalGreek = font.face.encoding == .ot1 && MathParser.isGreek(glyph.char)
            var printed = MathGlyph(char: glyph.char, text: glyph.text, alphabet: glyph.alphabet, bounds: rect,
                baseline: baseline, size: size, font: font.id, math: font.face.math || capitalGreek, centered: glyph.centered,
                spaced: spaced, mark: mark)
            // Older TeX text fonts print the diaeresis of Ö before the O. Combining
            // the two here keeps a name out of the later math-accent detector.
            if !printed.math, !spaced, printed.char.isLatinLetter, let accent = drawing.glyphs.last,
               accent.font == font.id, accent.mark == mark, accent.size == size,
               let combining = Self.textAccents[accent.char],
               abs(accent.bounds.midX - rect.midX) < 0.075 * size,
               abs(accent.baseline - baseline) < 0.45 * size,
               marks.last?.start != drawing.glyphs.count, drawing.actualText.last?.0.upperBound != drawing.glyphs.count {
                let joined = (printed.char + combining).precomposedStringWithCanonicalMapping
                if joined.unicodeScalars.count == 1 {
                    printed.char = joined
                    printed.text = accent.text + printed.text
                    printed.spaced = accent.spaced
                    printed.bounds = rect.union(accent.bounds)
                    drawing.glyphs.removeLast()
                }
            }
            drawing.glyphs.append(printed)
            spaced = false
        }
    }

    private static let textAccents = [
        "¨": "\u{0308}", "´": "\u{0301}", "ˇ": "\u{030C}", "˘": "\u{0306}",
        "˚": "\u{030A}", "¸": "\u{0327}", "˝": "\u{030B}",
    ]

    private func showArray(_ scanner: CGPDFScannerRef) {
        var array: CGPDFArrayRef?
        guard CGPDFScannerPopArray(scanner, &array), let array else { return }
        let count = CGPDFArrayGetCount(array)
        guard count < 100_000 else { failed = true; return }
        for i in 0..<count {
            var string: CGPDFStringRef?
            var delta: CGPDFReal = 0
            if CGPDFArrayGetString(array, i, &string), let string { show(string) }
            else if CGPDFArrayGetNumber(array, i, &delta) {
                position.advance -= delta * state.size * state.scale / 1000
            }
        }
    }

    private func endPath(paint: Bool, fill: Bool = false) {
        defer { path = Path() }
        if path.clips { state.clip = state.clip.intersection(path.bounds) }
        guard paint, let p = path.first, !path.bounds.isNull, !path.bounds.isInfinite else { return }
        var rect = path.bounds
        if rect.height == 0 || rect.width == 0 {
            let m = state.transform
            let half = max(0.01, abs(state.stroke) / 2)
            rect = rect.insetBy(dx: rect.width == 0 ? -half * abs(m.a) : 0, dy: rect.height == 0 ? -half * abs(m.d) : 0)
        }
        rect = rect.intersection(state.clip)
        guard !rect.isEmpty, !rect.isInfinite else { return }
        let rule = path.points <= 5 && rect.height < 2.5 && rect.width > 2 * rect.height
        var outline: String?
        if path.points > 5, abs(p.x) < 1_000_000, abs(p.y) < 1_000_000 {
            outline = Self.outlines["\(Int(p.x.rounded())),\(Int(p.y.rounded()))"]
        }
        let rectangle = path.rectangle && path.points == 2 ||
            path.points == 4 && path.orthogonal && (path.last.x == p.x || path.last.y == p.y)
        // A filled panel inside an embedded figure can be the plotting
        // area itself. Only treat the page's own rectangles as backgrounds.
        let backdrop = fill && forms.isEmpty && !rule && rectangle && state.transform.b == 0 && state.transform.c == 0
        record(MathShape(bounds: rect, rule: rule, outline: outline,
                         firstGlyphAfterFill: backdrop ? drawing.glyphs.count : nil))
    }

    /// A mesh or scatter plot may contain hundreds of thousands of paths
    /// between two text operators. Retain its occupied area as an obstacle
    /// without losing the text and fraction bars elsewhere on this page.
    private func record(_ shape: MathShape) {
        if denseGraphic {
            let bounds = drawing.shapes[shapeRunStart].bounds.union(shape.bounds)
            drawing.shapes[shapeRunStart] = MathShape(bounds: bounds, rule: false, outline: nil)
        } else if drawing.shapes.count - shapeRunStart >= 512 {
            let bounds = drawing.shapes[shapeRunStart...].reduce(shape.bounds) { $0.union($1.bounds) }
            drawing.shapes.removeSubrange(shapeRunStart...)
            drawing.shapes.append(MathShape(bounds: bounds, rule: false, outline: nil))
            denseGraphic = true
        } else if drawing.shapes.count < 8192 {
            drawing.shapes.append(shape)
        } else { failed = true }
    }

    // KaTeX emits some delimiters and accents as SVG outlines. Their first point is in the
    // unscaled path coordinate system. Only these exact outlines are eligible as symbols.
    private static let outlines = [
        "863,9": "(", "76,0": ")", "403,1759": "[", "347,1759": "]", "145,15": "|", "384,0": "⎪",
        "95,702": "√", "263,681": "√", "983,90": "√", "424,2478": "√", "473,2793": "√", "702,80": "√",
        "983,10": "√", "1001,80": "√", "377,20": "\u{20D7}", "529,0": "ˆ", "1181,0": "ˆ",
        "200,55": "˜", "200,56": "˜", "344,55": "˜", "786,59": "˜", "786,58": "˜",
        "529,159": "ˇ", "1181,220": "ˇ", "1181,280": "ˇ", "1181,340": "ˇ",
        "6,548": "⏞", "200428,334": "⏞", "400000,542": "⏞", "0,6": "⏟", "199572,214": "⏟",
        "399994,0": "⏟", "0,241": "⟶", "400000,241": "⟵"
    ]

    private func drawForm(_ scanner: CGPDFScannerRef) {
        guard !failed, let resource = Self.resource(scanner, "XObject") else { return }
        var stream: CGPDFStreamRef?
        guard CGPDFObjectGetValue(resource, .stream, &stream), let stream, let d = CGPDFStreamGetDictionary(stream) else { return }
        let dict = MathPDFDictionary(ref: d)
        if dict.name("Subtype") == "Image" {
            if dict.int("Width") == 1 && dict.int("Height") == 1 { imageRule() }
            return
        }
        guard dict.name("Subtype") == "Form" else { return }
        let id = UInt(bitPattern: stream.rawValue)
        guard forms.count < 12, forms.insert(id).inserted else { failed = true; return }
        let saved = (state, position, path, stack, marks, resources)
        defer {
            (state, position, path, stack, marks, resources) = saved
            forms.remove(id)
        }
        stack = []
        path = Path()
        position = TextPosition()
        if let array = dict.array("Matrix"), let matrix = Self.arrayValues(array, count: 6) {
            state.transform = Self.transform(matrix).concatenating(state.transform)
        }
        if let array = dict.array("BBox"), let v = Self.arrayValues(array, count: 4) {
            let bounds = CGRect(x: v[0], y: v[1], width: v[2] - v[0], height: v[3] - v[1])
            state.clip = state.clip.intersection(bounds.applying(state.transform))
        }
        // Scatter plots can draw the same small Form thousands of times. Replay
        // only its obstacle box after verifying it is a single text-free shape.
        let transform = state.transform
        let axisAligned = transform.b == 0 && transform.c == 0 && transform.a != 0 && transform.d != 0
        if axisAligned, let bounds = markers[id] {
            let rect = bounds.applying(transform).intersection(state.clip)
            if !rect.isEmpty { record(MathShape(bounds: rect, rule: false, outline: nil)) }
            return
        }
        guard formCount < 1024 else { failed = true; return }
        // Isolate an unseen form from a preceding dense plot. Its own
        // shape count determines whether subsequent uses can be cached.
        beginShapeRun()
        defer { beginShapeRun() }
        formCount += 1
        let before = drawing.shapes.count, commands = textShows, formsRead = formCount
        if let own = dict.dictionary("Resources") { resources = own.ref }
        guard let resources else { drawing.complete = false; return }
        let child = CGPDFContentStreamCreateWithStream(stream, resources, CGPDFScannerGetContentStream(scanner))
        defer { CGPDFContentStreamRelease(child) }
        if !scan(child) { failed = true }
        if axisAligned, !denseGraphic, commands == textShows, formsRead == formCount, drawing.shapes.count == before + 1,
           let shape = drawing.shapes.last, !shape.rule, shape.outline == nil,
           shape.bounds.width < 16, shape.bounds.height < 16,
           state.clip.contains(shape.bounds.insetBy(dx: -0.01, dy: -0.01)) {
            markers[id] = shape.bounds.applying(transform.inverted())
        }
    }

    private func imageRule() {
        let rect = CGRect(x: 0, y: 0, width: 1, height: 1).applying(state.transform).intersection(state.clip)
        if rect.height > 0 && rect.height < 2.5 && rect.width > 2 * rect.height {
            record(MathShape(bounds: rect, rule: true, outline: nil))
        }
    }

    private func beginMark(_ scanner: CGPDFScannerRef?) {
        guard marks.count < 128 else { failed = true; return }
        var dictionary: CGPDFDictionaryRef?
        if let scanner, !CGPDFScannerPopDictionary(scanner, &dictionary),
           let resource = Self.resource(scanner, "Properties") {
            CGPDFObjectGetValue(resource, .dictionary, &dictionary)
        }
        let attributes = dictionary.map(MathPDFDictionary.init)
        marks.append(Mark(id: attributes?.int("MCID") ?? marks.last?.id, start: drawing.glyphs.count,
                          text: attributes?.text("ActualText")))
    }

    private func endMark() {
        guard let mark = marks.popLast(), let text = mark.text, mark.start < drawing.glyphs.count else { return }
        let ids = mark.start..<drawing.glyphs.count
        // Quartz encodes full-width punctuation and some ligatures in
        // ActualText, even when ToUnicode has no entry for the printed glyph.
        if ids.count == 1, !drawing.glyphs[mark.start].math, text.utf8.count <= 32,
           (text.count == 1 && text.first?.isWhitespace == false) || text.isMathWord {
            drawing.glyphs[mark.start].char = text
            drawing.glyphs[mark.start].text = text
        } else {
            drawing.actualText.append((ids, text))
        }
    }

    private func adjustMetrics() {
        for (index, face) in drawing.fonts.enumerated() where face.type3 || face.encoding == .symbol {
            let indices = drawing.glyphs.indices.filter { drawing.glyphs[$0].font == index }
            if face.type3 {
                let one = indices.allSatisfy { drawing.glyphs[$0].char == "1" }
                for i in indices {
                    if one {
                        drawing.glyphs[i].alphabet = .doubleStruck
                        drawing.glyphs[i].math = true
                    } else if drawing.glyphs[i].char != "•" { drawing.glyphs[i].char = "" }
                }
            } else {
                // mathptmx scales up the Symbol font for a display operator only.
                for i in indices where drawing.glyphs[i].centered {
                    let op = drawing.glyphs[i]
                    if let other = drawing.glyphs.first(where: {
                        !$0.centered && abs($0.size * 1.44 - op.size) < 0.02 * op.size &&
                        abs($0.baseline - op.baseline) < op.size && abs($0.bounds.midX - op.bounds.midX) < 3.5 * op.size
                    }) { drawing.glyphs[i].size = other.size }
                }
            }
        }
    }

    private static func resource(_ scanner: CGPDFScannerRef, _ kind: String) -> CGPDFObjectRef? {
        var name: UnsafePointer<CChar>?
        guard CGPDFScannerPopName(scanner, &name), let name else { return nil }
        return CGPDFContentStreamGetResource(CGPDFScannerGetContentStream(scanner), kind, name)
    }

    private static func transform(_ v: [CGFloat]) -> CGAffineTransform {
        CGAffineTransform(a: v[0], b: v[1], c: v[2], d: v[3], tx: v[4], ty: v[5])
    }

    private static func arrayValues(_ array: CGPDFArrayRef, count: Int) -> [CGFloat]? {
        guard CGPDFArrayGetCount(array) == count else { return nil }
        var result = [CGFloat](repeating: 0, count: count)
        for i in result.indices {
            guard CGPDFArrayGetNumber(array, i, &result[i]), result[i].isFinite else { return nil }
        }
        return result
    }

    private static func number(_ scanner: CGPDFScannerRef) -> CGFloat? {
        var value: CGPDFReal = 0
        return CGPDFScannerPopNumber(scanner, &value) && value.isFinite ? value : nil
    }

    private static func numbers(_ scanner: CGPDFScannerRef, _ count: Int) -> [CGFloat]? {
        var v = [CGFloat](repeating: 0, count: count)
        for i in v.indices.reversed() {
            guard let n = number(scanner) else { return nil }
            v[i] = n
        }
        return v
    }

    private static func owner(_ info: UnsafeMutableRawPointer?) -> PDFMathScanner {
        Unmanaged<PDFMathScanner>.fromOpaque(info!).takeUnretainedValue()
    }

    nonisolated(unsafe) private static let operators: CGPDFOperatorTableRef = {
        let table = CGPDFOperatorTableCreate()!
        CGPDFOperatorTableSetCallback(table, "q") { _, info in
            let r = owner(info)
            if r.stack.count < 128 { r.stack.append(r.state) } else { r.failed = true }
        }
        CGPDFOperatorTableSetCallback(table, "Q") { _, info in
            let r = owner(info)
            if let saved = r.stack.popLast() { r.state = saved }
        }
        CGPDFOperatorTableSetCallback(table, "cm") { scanner, info in
            guard let v = numbers(scanner, 6) else { return }
            let r = owner(info)
            r.state.transform = transform(v).concatenating(r.state.transform)
        }
        CGPDFOperatorTableSetCallback(table, "Do") { scanner, info in owner(info).drawForm(scanner) }
        CGPDFOperatorTableSetCallback(table, "EI") { scanner, info in
            var stream: CGPDFStreamRef?
            if CGPDFScannerPopStream(scanner, &stream), let stream, let d = CGPDFStreamGetDictionary(stream) {
                let dict = MathPDFDictionary(ref: d)
                if (dict.int("W") ?? dict.int("Width")) == 1 && (dict.int("H") ?? dict.int("Height")) == 1 {
                    owner(info).imageRule()
                }
            }
        }
        CGPDFOperatorTableSetCallback(table, "BT") { _, info in owner(info).position = TextPosition() }
        CGPDFOperatorTableSetCallback(table, "Tf") { scanner, info in
            var font: CGPDFDictionaryRef?
            let r = owner(info)
            guard let size = number(scanner), let resource = resource(scanner, "Font"),
                  CGPDFObjectGetValue(resource, .dictionary, &font), let font else { r.state.font = nil; return }
            r.selectFont(font, size: size)
        }
        CGPDFOperatorTableSetCallback(table, "gs") { scanner, info in
            var dict: CGPDFDictionaryRef?, font: CGPDFDictionaryRef?
            var size: CGPDFReal = 0
            guard let item = resource(scanner, "ExtGState"), CGPDFObjectGetValue(item, .dictionary, &dict), let dict,
                  let values = MathPDFDictionary(ref: dict).array("Font"),
                  CGPDFArrayGetDictionary(values, 0, &font), let font,
                  CGPDFArrayGetNumber(values, 1, &size), size.isFinite else { return }
            owner(info).selectFont(font, size: size)
        }
        CGPDFOperatorTableSetCallback(table, "Tm") { scanner, info in
            if let v = numbers(scanner, 6) { owner(info).position = TextPosition(line: transform(v)) }
        }
        CGPDFOperatorTableSetCallback(table, "Td") { scanner, info in
            if let dy = number(scanner), let dx = number(scanner) { owner(info).position.move(dx, dy) }
        }
        CGPDFOperatorTableSetCallback(table, "TD") { scanner, info in
            if let dy = number(scanner), let dx = number(scanner) {
                owner(info).state.leading = -dy
                owner(info).position.move(dx, dy)
            }
        }
        CGPDFOperatorTableSetCallback(table, "T*") { _, info in
            let r = owner(info)
            r.position.move(0, -r.state.leading)
        }
        CGPDFOperatorTableSetCallback(table, "Tc") { s, i in if let n = number(s) { owner(i).state.characterSpacing = n } }
        CGPDFOperatorTableSetCallback(table, "Tw") { s, i in if let n = number(s) { owner(i).state.wordSpacing = n } }
        CGPDFOperatorTableSetCallback(table, "Ts") { s, i in if let n = number(s) { owner(i).state.rise = n } }
        CGPDFOperatorTableSetCallback(table, "Tz") { s, i in if let n = number(s) { owner(i).state.scale = n / 100 } }
        CGPDFOperatorTableSetCallback(table, "TL") { s, i in if let n = number(s) { owner(i).state.leading = n } }
        CGPDFOperatorTableSetCallback(table, "Tr") { s, i in if let n = number(s) { owner(i).state.invisible = n == 3 || n == 7 } }
        CGPDFOperatorTableSetCallback(table, "Tj") { scanner, info in
            var text: CGPDFStringRef?
            if CGPDFScannerPopString(scanner, &text), let text { owner(info).show(text) }
        }
        CGPDFOperatorTableSetCallback(table, "TJ") { scanner, info in owner(info).showArray(scanner) }
        CGPDFOperatorTableSetCallback(table, "'") { scanner, info in
            var text: CGPDFStringRef?
            guard CGPDFScannerPopString(scanner, &text), let text else { return }
            let r = owner(info)
            r.position.move(0, -r.state.leading)
            r.show(text)
        }
        CGPDFOperatorTableSetCallback(table, "\"") { scanner, info in
            var text: CGPDFStringRef?
            guard CGPDFScannerPopString(scanner, &text), let text,
                  let character = number(scanner), let word = number(scanner) else { return }
            let r = owner(info)
            r.state.characterSpacing = character
            r.state.wordSpacing = word
            r.position.move(0, -r.state.leading)
            r.show(text)
        }
        CGPDFOperatorTableSetCallback(table, "BMC") { _, info in owner(info).beginMark(nil) }
        CGPDFOperatorTableSetCallback(table, "BDC") { scanner, info in owner(info).beginMark(scanner) }
        CGPDFOperatorTableSetCallback(table, "EMC") { _, info in owner(info).endMark() }
        CGPDFOperatorTableSetCallback(table, "w") { s, i in if let n = number(s) { owner(i).state.stroke = n } }
        for op in ["m", "l"] {
            CGPDFOperatorTableSetCallback(table, op) { s, i in
                guard let y = number(s), let x = number(s) else { return }
                let r = owner(i)
                r.path.add(x, y, transform: r.state.transform)
            }
        }
        CGPDFOperatorTableSetCallback(table, "re") { s, i in
            guard let v = numbers(s, 4) else { return }
            let r = owner(i)
            r.path.rectangle = r.path.points == 0
            r.path.add(v[0], v[1], transform: r.state.transform)
            r.path.add(v[0] + v[2], v[1] + v[3], transform: r.state.transform)
        }
        CGPDFOperatorTableSetCallback(table, "c") { s, i in
            guard let v = numbers(s, 6) else { return }
            let r = owner(i)
            for k in [0, 2, 4] { r.path.add(v[k], v[k + 1], transform: r.state.transform) }
        }
        for op in ["v", "y"] {
            CGPDFOperatorTableSetCallback(table, op) { s, i in
                guard let v = numbers(s, 4) else { return }
                let r = owner(i)
                for k in [0, 2] { r.path.add(v[k], v[k + 1], transform: r.state.transform) }
            }
        }
        for op in ["W", "W*"] { CGPDFOperatorTableSetCallback(table, op) { _, i in owner(i).path.clips = true } }
        for op in ["f", "F", "f*"] {
            CGPDFOperatorTableSetCallback(table, op) { _, i in owner(i).endPath(paint: true, fill: true) }
        }
        for op in ["S", "s", "B", "B*", "b", "b*"] {
            CGPDFOperatorTableSetCallback(table, op) { _, i in owner(i).endPath(paint: true) }
        }
        CGPDFOperatorTableSetCallback(table, "n") { _, i in owner(i).endPath(paint: false) }
        return table
    }()
}
