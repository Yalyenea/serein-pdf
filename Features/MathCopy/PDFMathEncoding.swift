import CoreGraphics
import CoreText
import Foundation

/// Borrowed references are valid only during a page scan.
struct MathPDFDictionary {
    let ref: CGPDFDictionaryRef

    func name(_ key: String) -> String? {
        var p: UnsafePointer<CChar>?
        guard CGPDFDictionaryGetName(ref, key, &p), let p else { return nil }
        return String(validatingCString: p)
    }

    func object(_ key: String) -> CGPDFObjectRef? {
        var value: CGPDFObjectRef?
        CGPDFDictionaryGetObject(ref, key, &value)
        return value
    }

    func dictionary(_ key: String) -> Self? {
        var value: CGPDFDictionaryRef?
        CGPDFDictionaryGetDictionary(ref, key, &value)
        return value.map(Self.init)
    }

    func array(_ key: String) -> CGPDFArrayRef? {
        var value: CGPDFArrayRef?
        CGPDFDictionaryGetArray(ref, key, &value)
        return value
    }

    func int(_ key: String) -> Int? {
        var n: CGPDFInteger = 0
        return CGPDFDictionaryGetInteger(ref, key, &n) ? n : nil
    }

    func text(_ key: String) -> String? {
        var value: CGPDFStringRef?
        guard CGPDFDictionaryGetString(ref, key, &value), let value, CGPDFStringGetLength(value) <= 400_000 else {
            return nil
        }
        return CGPDFStringCopyTextString(value) as String?
    }

    func data(_ key: String, limit: Int) -> Data? {
        var stream: CGPDFStreamRef?
        var format = CGPDFDataFormat.raw
        guard CGPDFDictionaryGetStream(ref, key, &stream), let stream, let info = CGPDFStreamGetDictionary(stream),
              (MathPDFDictionary(ref: info).int("Length") ?? 0) <= limit,
              let data = CGPDFStreamCopyData(stream, &format) as Data?, data.count <= limit else { return nil }
        return data
    }
}

/// Reads the one- and two-byte encodings used by simple PDF fonts and horizontal Identity CIDs.
/// A destination is a sequence of UTF-16BE units (including surrogate pairs and ligatures).
struct MathUnicodeMap {
    private(set) var characters: [Int: String] = [:]

    init(_ data: Data) {
        var mode = 0
        var inputs = [Int]()
        var inArray = false
        var remaining = 65_536
        var nextCode = 0
        let bytes = Array(data)
        var i = 0
        while i < bytes.count && remaining > 0 {
            let byte = bytes[i]
            i += 1
            if byte == 37 {
                while i < bytes.count && bytes[i] != 10 && bytes[i] != 13 { i += 1 }
            } else if (97...122).contains(byte) {
                let start = i - 1
                while i < bytes.count && (97...122).contains(bytes[i]) { i += 1 }
                switch String(decoding: bytes[start..<i], as: UTF8.self) {
                case "beginbfchar": mode = 1
                case "beginbfrange": mode = 2
                case "endbfchar", "endbfrange": mode = 0
                default: continue
                }
                inputs.removeAll(keepingCapacity: true)
                inArray = false
            } else if mode != 0 && byte == 91 && inputs.count == 2 {
                inArray = true
                nextCode = inputs[0]
            } else if inArray && byte == 93 {
                inArray = false
                inputs.removeAll(keepingCapacity: true)
            } else if mode != 0 && byte == 60 {
                var units = [UInt16]()
                var value: UInt16 = 0
                var digits = 0
                while i < bytes.count && bytes[i] != 62 {
                    let b = bytes[i]
                    i += 1
                    if b <= 32 { continue }
                    switch b {
                    case 48...57: value = (value << 4) | UInt16(b - 48)
                    case 65...70: value = (value << 4) | UInt16(b - 55)
                    case 97...102: value = (value << 4) | UInt16(b - 87)
                    default: return
                    }
                    digits += 1
                    if digits % 4 == 0 { units.append(value); value = 0 }
                    guard digits <= 128 else { return }
                }
                i += 1
                if inputs.count < mode {
                    guard digits == 2 || digits == 4 else { return }
                    inputs.append(Int(units.first ?? value))
                    continue
                }
                guard !units.isEmpty, digits % 4 == 0 else { return }
                let start = inArray ? nextCode : inputs[0]
                let end = inArray ? nextCode : inputs.last!
                guard start <= end, end <= inputs.last!, end - start < remaining else { return }
                for code in start...end {
                    let text = String(decoding: units, as: UTF16.self)
                    if !text.contains("\u{fffd}") { characters[code] = text }
                    units[units.count - 1] &+= 1
                    remaining -= 1
                }
                if inArray { nextCode += 1 } else { inputs.removeAll(keepingCapacity: true) }
            }
        }
    }
}

final class PDFMathFont {
    let face: MathFont
    let codeLength: Int
    let supported: Bool
    let id: Int
    private let defaultWidth: CGFloat?
    private let widths: [Int: CGFloat]
    private let unicode: [Int: String]
    private let glyphNames: [Int: String]
    private var prints: [Int: MathPrint] = [:]

    init(_ font: MathPDFDictionary, id: Int) {
        self.id = id
        let type = font.name("Subtype")
        let encoding = font.name("Encoding") ?? font.dictionary("Encoding")?.name("BaseEncoding")
        let composite = type == "Type0"
        codeLength = composite ? 2 : 1
        let name = font.name("BaseFont") ?? font.dictionary("FontDescriptor")?.name("FontName") ?? ""
        var chars = font.data("ToUnicode", limit: 2_000_000).map { MathUnicodeMap($0).characters } ?? [:]
        var names = [Int: String]()
        let namedSlots = name.contains("AdvP4C4E") || name.hasSuffix("MTEX")
        var sizes = [Int: CGFloat]()
        var defaultSize: CGFloat?
        if composite {
            var ref: CGPDFDictionaryRef?
            if let children = font.array("DescendantFonts"), CGPDFArrayGetDictionary(children, 0, &ref), let ref {
                let descendant = MathPDFDictionary(ref: ref)
                defaultSize = CGFloat(descendant.int("DW") ?? 1000) / 1000
                if let array = descendant.array("W") { sizes = Self.cidWidths(array) }
            }
        } else {
            if let differences = font.dictionary("Encoding")?.array("Differences") {
                var code = 0
                for i in 0..<min(1024, CGPDFArrayGetCount(differences)) {
                    var index: CGPDFInteger = 0
                    var glyphName: UnsafePointer<CChar>?
                    if CGPDFArrayGetInteger(differences, i, &index) {
                        code = index
                    } else if (0...255).contains(code), CGPDFArrayGetName(differences, i, &glyphName), let glyphName {
                        if namedSlots { names[code] = String(cString: glyphName) }
                        if chars[code] == nil {
                            let name = String(cString: glyphName)
                            // pdfTeX names glyphs in a bitmap subset by their decimal slot.
                            // Recognize a one-character subset only. Other Type 3 fonts
                            // need a real Unicode map to disambiguate their numbering.
                            if type == "Type3", font.int("FirstChar") == code, font.int("LastChar") == code,
                               name == "a\(code)", code == 49 || code == 136 {
                                chars[code] = code == 49 ? "1" : "•"
                            } else { chars[code] = Self.glyph(named: name) ?? "" }
                        }
                        code += 1
                    }
                }
            }
            if let array = font.array("Widths"), let first = font.int("FirstChar"), (0...255).contains(first) {
                var unit: CGFloat = 0.001
                if type == "Type3", let matrix = font.array("FontMatrix") {
                    var scale: CGPDFReal = 0
                    if CGPDFArrayGetNumber(matrix, 0, &scale), scale.isFinite { unit = scale }
                }
                for i in 0..<min(256 - first, CGPDFArrayGetCount(array)) {
                    var number: CGPDFReal = 0
                    if CGPDFArrayGetNumber(array, i, &number), number.isFinite { sizes[first + i] = number * unit }
                }
                if let missing = font.dictionary("FontDescriptor")?.int("MissingWidth") {
                    defaultSize = CGFloat(missing) / 1000
                }
            }
            if encoding == "WinAnsiEncoding" || encoding == "MacRomanEncoding" {
                let decoding: String.Encoding = encoding == "WinAnsiEncoding" ? .windowsCP1252 : .macOSRoman
                for code in 128...255 where chars[code] == nil {
                    chars[code] = String(bytes: [UInt8(code)], encoding: decoding)
                }
            }
        }
        let face = MathFont(name: name, type3: type == "Type3", unicode: chars)
        if !composite && sizes.isEmpty { sizes = Self.standardWidths(face.name) }
        self.face = face
        unicode = chars
        glyphNames = names
        widths = sizes
        defaultWidth = defaultSize
        supported = composite ? (encoding == "Identity-H" && defaultSize != nil && !chars.isEmpty) : !sizes.isEmpty
    }

    func glyph(_ code: Int) -> MathPrint {
        if let cached = prints[code] { return cached }
        let print = face.decode(code: code, unicode: unicode[code], width: widths[code] ?? defaultWidth ?? 0,
                                glyphName: glyphNames[code])
        prints[code] = print
        return print
    }

    private static func cidWidths(_ array: CGPDFArrayRef) -> [Int: CGFloat] {
        var widths = [Int: CGFloat]()
        let count = CGPDFArrayGetCount(array)
        var i = 0
        var remaining = 65_536
        while i + 1 < count && remaining > 0 {
            var first = 0, last = 0
            guard CGPDFArrayGetInteger(array, i, &first), (0...65535).contains(first) else { break }
            var list: CGPDFArrayRef?
            var value: CGPDFReal = 0
            if CGPDFArrayGetArray(array, i + 1, &list), let list {
                for j in 0..<min(remaining, CGPDFArrayGetCount(list)) {
                    guard CGPDFArrayGetNumber(list, j, &value), value.isFinite else { break }
                    widths[first + j] = value / 1000
                    remaining -= 1
                }
                i += 2
            } else {
                guard i + 2 < count, CGPDFArrayGetInteger(array, i + 1, &last), last >= first,
                      last <= 65535, last - first < remaining,
                      CGPDFArrayGetNumber(array, i + 2, &value), value.isFinite else { break }
                for code in first...last { widths[code] = value / 1000 }
                remaining -= last - first + 1
                i += 3
            }
        }
        return widths
    }

    private static func standardWidths(_ name: String) -> [Int: CGFloat] {
        guard ["Times-", "Helvetica", "Courier"].contains(where: name.hasPrefix) else { return [:] }
        let font = CTFontCreateWithName(name as CFString, 1000, nil)
        var chars = Array(UInt16(32)...UInt16(126))
        var glyphs = Array(repeating: CGGlyph(), count: chars.count)
        var advances = Array(repeating: CGSize.zero, count: chars.count)
        CTFontGetGlyphsForCharacters(font, &chars, &glyphs, chars.count)
        CTFontGetAdvancesForGlyphs(font, .horizontal, &glyphs, &advances, glyphs.count)
        return Dictionary(uniqueKeysWithValues: advances.enumerated().map { ($0 + 32, $1.width.rounded() / 1000) })
    }

    private static let names: [String: String] = {
        var result = ["fi": "fi", "fl": "fl", "ff": "ff", "ffi": "ffi", "ffl": "ffl", "dotlessi": "ı",
                      "Sigma1": "Σ", "Lambda1": "Λ", "asteriskmath": "∗", "bardbl": "‖",
                      "negationslash": "\u{0338}", "openbullet": "∘", "element": "∈", "radical": "√",
                      "dotlessj": "ȷ", "quotedblleft": "“", "quotedblright": "”", "quoteleft": "‘",
                      "quoteright": "’", "emdash": "—", "endash": "–", "minus": "−", "bullet": "•",
                      "periodcentered": "·", "dagger": "†", "daggerdbl": "‡", "ellipsis": "…", "acute": "´",
                      "circumflex": "ˆ", "tilde": "˜", "macron": "¯", "dotaccent": "˙", "dieresis": "¨",
                      "caron": "ˇ", "ring": "˚", "breve": "˘", "lessequal": "≤", "greaterequal": "≥",
                      "notequal": "≠", "infinity": "∞", "summation": "∑", "integral": "∫", "partialdiff": "∂"]
        let ascii = "space exclam quotedbl numbersign dollar percent ampersand quotesingle parenleft parenright asterisk plus comma hyphen period slash zero one two three four five six seven eight nine colon semicolon less equal greater question at"
        let punctuation = "bracketleft backslash bracketright asciicircum underscore grave"
        for (start, words) in [(32, ascii), (91, punctuation), (123, "braceleft bar braceright asciitilde")] {
            for (i, key) in words.split(separator: " ").enumerated() {
                result[String(key)] = String(UnicodeScalar(start + i)!)
            }
        }
        for (char, command) in MathSymbols.commands where command.name.first == "\\" && char.isMathLetter {
            result[String(command.name.dropFirst())] = char
        }
        // Differences contains Adobe glyph names, not TeX macro names.
        // The Symbol decoder interprets these two code points in its own face.
        result["phi"] = "φ"
        result["phi1"] = "ϕ"
        result.merge(["germandbls": "ß", "ae": "æ", "AE": "Æ", "oe": "œ", "OE": "Œ",
                      "oslash": "ø", "Oslash": "Ø", "lslash": "ł", "Lslash": "Ł"]) { _, glyph in glyph }
        return result
    }()

    private static let combiningMarks = [
        "grave": "\u{300}", "acute": "\u{301}", "circumflex": "\u{302}", "tilde": "\u{303}",
        "macron": "\u{304}", "breve": "\u{306}", "dotaccent": "\u{307}", "dieresis": "\u{308}",
        "ring": "\u{30A}", "hungarumlaut": "\u{30B}", "caron": "\u{30C}", "cedilla": "\u{327}", "ogonek": "\u{328}",
    ]

    private static func glyph(named name: String) -> String? {
        let name = String(name.prefix { $0 != "." })
        if name.isLatinLetter { return name }
        if let char = names[name] { return char }
        if let initial = name.first, initial.isASCII && initial.isLetter,
           let mark = combiningMarks[String(name.dropFirst())] {
            return (String(initial) + mark).precomposedStringWithCanonicalMapping
        }
        let prefix = name.hasPrefix("uni") ? 3 : 1
        guard name.hasPrefix("u"), (4...6).contains(name.count - prefix),
              let code = UInt32(name.dropFirst(prefix), radix: 16), let scalar = UnicodeScalar(code) else { return nil }
        return String(scalar)
    }
}
