// Font recognition and hanging glyph metrics adapted from Textglide (MIT, see LICENSE).
import Foundation

struct MathPrint {
    var char: String
    var text: String
    var alphabet: MathAlphabet
    var width: CGFloat
    var up: CGFloat
    var down: CGFloat
    var centered: Bool
    var space: Bool
}

struct MathFont {
    enum Encoding {
        case oml, oms, omx, msam, msbm, esint, matha, mathb, mathx, foreign, symbol, ot1
        case advSymbol, advPunctuation, advAccent
    }
    let name: String
    var math = false
    var snapped = false
    var alphabet: MathAlphabet = .roman
    var encoding: Encoding?
    var type3: Bool
    private var repeatedMathSymbols: Set<String> = []

    init(name: String, type3: Bool = false, unicode: [Int: String] = [:]) {
        var stripped = name.dropFirst(6).first == "+" ? String(name.dropFirst(7)) : name
        // Acrobat Distiller can prepend a second mixed-case subset prefix.
        let family = stripped.dropFirst(6)
        if stripped.first?.isUppercase == true, stripped.dropFirst().prefix(5).allSatisfy(\.isLowercase),
           ["CMR", "CMSY", "CMEX", "CMMI", "MSAM", "MSBM", "EUSB", "RMTMI", "MTEX", "MTSY", "AdvTT", "AdvP"]
               .contains(where: family.hasPrefix) {
            stripped = String(family)
        }
        self.name = stripped
        self.type3 = type3
        let lower = stripped.lowercased()
        func starts(_ prefixes: String...) -> Bool { prefixes.contains(where: lower.hasPrefix) }
        func contains(_ parts: String...) -> Bool { parts.contains(where: lower.contains) }
        math = true
        if lower == "advp4c4e74" {
            encoding = .advSymbol
            alphabet = .calligraphic
        } else if lower == "advp4c4e51" { encoding = .advPunctuation }
        else if lower == "advp4c4e59" { encoding = .advAccent }
        else if stripped == "MTEX" || stripped == "AdvP4C4E46" { encoding = .omx }
        else if starts("rmtmi") { alphabet = starts("rmtmib") ? .boldItalic : .italic }
        else if starts("mtsy") { alphabet = starts("mtsyb") ? .bold : .roman }
        else if starts("eusb") { alphabet = .calligraphic }
        else if starts("advtt") {
            math = lower.hasSuffix("+03") || lower.hasSuffix("+21") || lower.hasSuffix("+22")
            if contains(".i") { alphabet = .italic }
            else if contains(".b") { alphabet = .bold }
        } else if starts("katex_", "mathjax_") {
            snapped = true
            if contains("bolditalic") { alphabet = .boldItalic }
            else if contains("bold") { alphabet = .bold }
            else if contains("_math", "italic") { alphabet = .italic }
            else if contains("caligraphic") { alphabet = .calligraphic }
            else if contains("fraktur") { alphabet = .fraktur }
            else if contains("script") { alphabet = .script }
            else if contains("_ams") { alphabet = .doubleStruck }
            else if contains("sansserif") { alphabet = .sans }
            else if contains("typewriter") { alphabet = .mono }
        } else if starts("txmia", "pxmia", "libertinemathmi", "libertinemathbmi", "linlibertinei") {
            alphabet = contains("bmi") ? .boldItalic : .italic
        } else if starts("cmmi", "lmmathitalic", "txmi", "rtxmi", "pxmi", "rpxmi", "newtxmi", "newpxmi",
                         "txbmi", "pxbmi", "fourier-math-letters") {
            alphabet = starts("cmmib", "txbmi", "pxbmi") || contains("bold") ? .boldItalic : .italic
            if lower == "fourier-math-letters" { alphabet = .roman }
            // NewTX can place a *named* italic V at a symbol code. Its own CMap then has priority.
            let renumbered = unicode.contains { code, char in
                guard (1...127).contains(code) else { return false }
                if char == "ℓ" { return code != 0x60 }
                guard let (value, _) = MathAlphabet.unpack(char) else { return false }
                return value.isLatinLetter ? value.utf8.first.map(Int.init) != code : value.isMathLetter && code > 0x27
            }
            if !renumbered { encoding = .oml }
        } else if starts("cmsy", "cmbsy", "lmmathsymbols", "txsys", "pxsys", "fourier-math-symbols") {
            alphabet = .calligraphic
            encoding = .oms
        } else if starts("txexa", "pxexa") {
            encoding = .foreign
        } else if starts("cmex", "lmmathextension", "txex", "pxex", "fourier-math-extension") {
            encoding = .omx
        } else if starts("msam", "txsya") {
            encoding = .msam
        } else if starts("msbm", "txsyb") {
            encoding = .msbm
            alphabet = .doubleStruck
        } else if starts("esint") { encoding = .esint }
        else if starts("tex-matha") { encoding = .matha }
        else if starts("tex-mathb") { encoding = .mathb }
        else if starts("tex-mathx") { encoding = .mathx }
        else if starts("txsym", "fourier-math-blackboard", "bbm", "dsrom", "dsfont", "bbold", "boondoxdoublestruck") {
            alphabet = .doubleStruck
        }
        else if starts("fourier-math-cal") { alphabet = .calligraphic }
        else if starts("eufm", "eufb") { alphabet = .fraktur }
        else if starts("rsfs") { alphabet = .script }
        else if starts("standardsym", "symbolmt", "symbolps", "symbolstd", "symbol-") || lower == "symbol" {
            encoding = .symbol
            if contains("slant", "obli", "ital") { alphabet = .italic }
        } else if starts("tex-math", "mathabx", "stmary", "wasy", "mnsymbol", "mdsymbol", "fdsymbol", "fourier-") {
            encoding = .foreign
        } else if !starts("libertinemathrm") && !contains("math-", "mathregular") && !lower.hasSuffix("math") {
            math = false
            if starts("cmr", "cmb", "cmss", "cmsl", "cmti", "cmtt") { encoding = .ot1 }
            if starts("lmroman", "lmsans", "lmmono"), unicode[0] == "Γ", unicode[1] == "Δ" { encoding = .ot1 }
            if starts("linlibertinet"), unicode[0] == "Γ", unicode[2] == "Θ", unicode[60] == "¡" { encoding = .ot1 }
            if contains("cmss", "sans", "nimbussan", "helvetica", "arial") || starts("sfss") { alphabet = .sans }
            else if contains("cmtt", "mono", "courier", "typewriter") || starts("sftt") { alphabet = .mono }
            // XeLaTeX's Latin Modern uses the Demi family for \mathbf even
            // when the PostScript style suffix says Regular.
            else if starts("lmromandemi") { alphabet = contains("oblique", "italic") ? .boldItalic : .bold }
            else if contains("cmbxti", "bolditalic", "boldoblique", "-boldit", "-mediital") ||
                starts("linlibertinetzi", "linlibertinetbi") { alphabet = .boldItalic }
            else if starts("cmb", "sfbx", "linlibertinetz", "linlibertinetb") ||
                contains("bold") || lower.hasSuffix("-medi") { alphabet = .bold }
            else if starts("sfti", "sfsl") || contains("cmti", "cmsl", "italic", "oblique", "slanted", "linlibertineti") ||
                lower.hasSuffix("-it") || lower.hasSuffix("ital") {
                alphabet = .italic
            }
        }
        // Some PDF writers emit a whole surrogate pair for *each* UTF-16
        // unit of a single glyph. Require consistent evidence across the
        // font's math alphabet. One repeated string could be a ligature.
        if math && encoding == nil {
            var repeated = Set<String>()
            for value in unicode.values {
                guard let first = value.unicodeScalars.first, (0x1D400...0x1D7FF).contains(first.value) else { continue }
                guard value.unicodeScalars.count == 2, value.unicodeScalars.last == first else {
                    repeated.removeAll()
                    break
                }
                repeated.insert(value)
            }
            if repeated.count > 1 { repeatedMathSymbols = repeated }
        }
    }

    private static let capitalGreek = Array("ΓΔΘΛΞΠΣΥΦΨΩ")
    private static let roman: [Int: String] = [
        11: "ff", 12: "fi", 13: "fl", 14: "ffi", 15: "ffl", 16: "ı", 17: "ȷ", 18: "\u{60}", 19: "´",
        20: "ˇ", 21: "˘", 22: "¯", 23: "˚", 24: "¸", 25: "ß", 26: "æ", 27: "œ", 28: "ø", 29: "Æ",
        30: "Œ", 31: "Ø", 32: " ", 34: "”", 39: "’", 60: "¡", 62: "¿", 92: "“", 94: "ˆ", 95: "˙",
        96: "‘", 123: "–", 124: "—", 125: "˝", 126: "˜", 127: "¨"
    ]
    private static let substitutions = ["∶": ":", "⟂": "⊥", "∆": "Δ", "µ": "μ", "Ω": "Ω", "〈": "⟨", "〉": "⟩"]
    private static let esint = Array(" ∫∫∬∬∭∭    ∮∮∯∯".unicodeScalars)
    private static let symbolLetters = Array("ΑΒΧΔΕΦΓΗΙϑΚΛΜΝΟΠΘΡΣΤΥςΩΞΨΖαβχδεϕγηιφκλμνοπθρστυϖωξψζ")
    private static let symbolSigns = [0x22: "∀", 0x24: "∃", 0x27: "∋", 0x2A: "∗", 0x2D: "−", 0x40: "≅",
                                      0x5C: "∴", 0x5E: "⊥", 0xA3: "≤", 0xA5: "∞", 0xAE: "→", 0xB1: "±",
                                      0xB3: "≥", 0xB4: "×", 0xB9: "≠", 0xD5: "∏", 0xE5: "∑", 0xF2: "∫"]

    func decode(code original: Int, unicode: String?, width: CGFloat, glyphName: String? = nil) -> MathPrint {
        var text = unicode ?? ((32...126).contains(original) ? String(UnicodeScalar(original)!) : "")
        if text.utf8.count > 1 {
            text = String(text.unicodeScalars.filter { !(0xFE00...0xFE0F).contains($0.value) })
            if text.unicodeScalars.contains(where: { (0xFB00...0xFB06).contains($0.value) }) {
                text = text.decomposedStringWithCompatibilityMapping
            }
        }
        var char = Self.substitutions[text] ?? text
        if !repeatedMathSymbols.isEmpty, repeatedMathSymbols.contains(text), let scalar = text.unicodeScalars.first {
            char = String(scalar)
        }
        let unnamed = unicode == nil || UnicodeScalar(original).map { text == String($0) } == true
        var code = original
        if original > 0x7f {
            switch code {
            case 0xA1...0xAA: code -= 0xA1
            case 0xAD...0xC3: code -= 0xA3
            case 0xC4: code = 127
            default: break
            }
            // TeX duplicates low slots above 0xA0. A named slot can still
            // carry the repeated delimiter, e.g. Fourier's 0xB5 parenthesis.
            if !unnamed && char != "ǫ" && !(encoding == .omx && MathSymbols.extensionGlyphs[code]?.0 == char) &&
                !(encoding == .esint && Self.esint.indices.contains(code) && String(Self.esint[code]) == char) {
                code = original
            }
        }
        func entry(_ table: [UnicodeScalar]) -> String? {
            guard table.indices.contains(code), table[code] != " " else { return nil }
            return String(table[code])
        }
        var depth: CGFloat?
        switch encoding {
        case .omx, .mathx:
            if name == "MTEX" { code = glyphName.flatMap { Self.extensionSlots[$0] } ?? -1 }
            if name == "AdvP4C4E46" { code = Self.publisherSlot(original, glyphName) ?? -1 }
            let item = encoding == .omx ? MathSymbols.extensionGlyphs[code] : Self.mathX[original]
            if let item { (char, depth) = item }
            else if MathSymbols.large.contains(char) {
                depth = MathSymbols.integrals.contains(char) ? (width > 1.1 ? 2.22 : 1.11) : (width > 1.1 ? 1.4 : 1)
            } else { char = ""; depth = 1 }
        case .oml, .oms, .msam, .msbm:
            let table: [UnicodeScalar]
            let isLetter: Bool
            switch encoding {
            case .oml: table = MathSymbols.oml; isLetter = char.isLatinLetter || char.isMathDigit
            case .oms: table = MathSymbols.oms; isLetter = char.isLatinLetter && char.first!.isUppercase
            case .msam: table = MathSymbols.msam; isLetter = false
            default: table = MathSymbols.msbm; isLetter = (char.isLatinLetter && char.first!.isUppercase) || char == "k"
            }
            if encoding == .oml && Self.capitalGreek.indices.contains(code) {
                char = String(Self.capitalGreek[code])
            } else if code < 128 {
                if !(char.isLatinLetter || char.isMathDigit) || (unnamed && !isLetter) {
                    char = entry(table) ?? (!unnamed && char.isMathLetter ? char : "")
                }
            } else if unnamed { char = "" }
        case .advSymbol:
            if let slot = Self.publisherSlot(original, glyphName) {
                if (65...90).contains(slot) { char = String(UnicodeScalar(slot)!) }
                else { char = Self.publisherSymbols[slot] ?? "" }
            } else { char = "" }
        case .advPunctuation:
            char = [58: ".", 59: ",", 61: "/", 62: ">"][original] ?? ""
        case .advAccent:
            guard let slot = Self.publisherSlot(original, glyphName) else { char = ""; break }
            char = [22: "¯", 59: ";", 94: "ˆ", 126: "˜"][slot] ?? ""
        case .ot1:
            if unicode == nil {
                char = Self.capitalGreek.indices.contains(code) ? String(Self.capitalGreek[code]) : Self.roman[code] ?? char
            }
        case .matha, .mathb:
            code = original
            char = entry(encoding == .matha ? MathSymbols.matha : MathSymbols.mathb) ?? ""
        case .esint:
            char = entry(Self.esint) ?? ""
            depth = code.isMultiple(of: 2) ? 2.22 : 1.11
        case .foreign:
            // NewTX tiles an underbrace with horizontal extenders from
            // txexa. Slot 32 in the ordinary OMX font is a large parenthesis.
            if original == 32 && name.hasPrefix("txexa") {
                char = "⎯"
                depth = 0.1
            } else if char.unicodeScalars.allSatisfy({ $0.value < 0x370 }) { char = "" }
        case .symbol:
            if unicode == nil {
                if (65...90).contains(original) { char = String(Self.symbolLetters[original - 65]) }
                else if (97...122).contains(original) { char = String(Self.symbolLetters[original - 97 + 26]) }
                else { char = Self.symbolSigns[original] ?? char }
            } else { char = ["φ": "ϕ", "ϕ": "φ", "ϒ": "Υ"][char] ?? char }
        case nil:
            if name.hasPrefix("AdvTT") && char == "ϒ" { char = "Υ" }
            if name.hasPrefix("MTSY") && char == "◦" { char = "∘" }
        }
        let blank = !char.isEmpty && char.allSatisfy(\.isWhitespace)
        var style = alphabet
        if let pair = MathAlphabet.unpack(char) { (char, style) = pair }
        if !char.isMathWord && !char.isMathDigit { style = .roman }
        if (style == .doubleStruck || style == .calligraphic) && !char.isLatinLetter && !char.isMathDigit { style = .roman }
        if char.isMathDigit && (style == .italic || style == .calligraphic) { style = .roman }
        // Without a CMap PDFKit can expose the ASCII slot, even when the
        // font actually paints a different symbol. Match either spelling.
        if text.isEmpty || (unicode == nil && char.isEmpty) { text = char }
        let extent = extent(of: char, width: width, depth: depth)
        return MathPrint(char: char, text: text, alphabet: style, width: width, up: extent.0,
                         down: extent.1, centered: extent.2, space: blank || char == "\u{200B}")
    }

    // In these symbol fonts /onequarter actually prints an equals sign.
    // Low slots are renumbered per subset; their /Cnn name carries the slot.
    private static func publisherSlot(_ code: Int, _ name: String?) -> Int? {
        if let name, name.first == "C", let slot = Int(name.dropFirst()) { return slot }
        return code >= 32 ? code : nil
    }
    private static let publisherSymbols = [
        1: "⋅", 2: "×", 15: "•", 102: "{", 103: "}", 106: "∣", 107: "∥",
        138: "]", 188: "=", 189: "[", 222: ")", 240: "(", 254: "+",
    ]

    private static let extensionSlots: [String: Int] = {
        var result = [
            "summationtext": 80, "summationdisplay": 88, "producttext": 81, "productdisplay": 89,
            "integraltext": 82, "integraldisplay": 90, "vextendsingle": 12, "vextenddouble": 13,
            "parenlefttp": 48, "parenrighttp": 49, "parenleftbt": 64, "parenrightbt": 65,
            "parenleftex": 66, "parenrightex": 67, "bracelefttp": 56, "bracerighttp": 57,
            "braceleftbt": 58, "bracerightbt": 59, "braceleftmid": 60, "bracerightmid": 61, "braceex": 62,
        ]
        for (i, suffix) in ["big", "Big", "bigg", "Bigg"].enumerated() {
            for (name, bases) in [("paren", [0, 16, 18, 32]), ("bracket", [2, 104, 20, 34]),
                                  ("brace", [8, 110, 26, 40]), ("angle", [10, 68, 28, 42])] {
                result[name + "left" + suffix] = bases[i]
                result[name + "right" + suffix] = bases[i] + 1
            }
            result["radical" + suffix] = 112 + i
        }
        return result
    }()

    private static let mathX: [Int: (String, CGFloat)] = {
        var table = [Int: (String, CGFloat)]()
        func add(_ code: Int, _ symbols: String, _ depth: CGFloat) {
            for (i, ch) in symbols.unicodeScalars.enumerated() { table[code + i] = (String(ch), depth) }
        }
        for (base, char) in [0: "(", 8: ")", 16: "[", 24: "]", 32: "{", 40: "}", 64: "⟨", 68: "⟩",
                             72: "\\", 76: "/", 80: "⌈", 84: "⌉", 88: "⌊", 92: "⌋", 97: "√"] {
            for (i, depth) in [1.2, 1.8, 2.4, 3].enumerated() { add(base + i, char, depth) }
        }
        for (i, pair) in ["⎛⎝", "⎞⎠", "⎡⎣", "⎤⎦", "⎧⎩", "⎫⎭"].enumerated() { add(8 * i + 4, pair, i < 4 ? 1.8 : 0.9) }
        for (i, stem) in ["⎜|", "⎟‖", "⎢", "⎥"].enumerated() { add(8 * i + 6, stem, 0.6) }
        add(38, "⎨", 1.8)
        add(46, "⎬", 1.8)
        add(39, "⎪", 0.3)
        add(47, "⎪", 0.3)
        add(0x70, "\u{302}\u{30c}\u{303}\u{304}", -0.55)
        for (code, signs) in [0x93: "⋂⋃⨄", 0x97: "⨆", 0x99: "⋀⋁", 0xB0: "∑∏∐", 0xB3: "∫∬∭∮∯"] {
            add(code, signs, code == 0xB3 ? 1.11 : 1)
            add(code + (code >= 0xB0 ? 8 : 16), signs, code == 0xB3 ? 2.22 : 1.4)
        }
        add(0xC0, "⨁", 1)
        add(0xC2, "⨂", 1)
        add(0xC4, "⨀", 1)
        return table
    }()

    private func extent(of char: String, width: CGFloat, depth: CGFloat?) -> (CGFloat, CGFloat, Bool) {
        if let depth { return depth < 0 ? (0.75, -depth, false) : (0.04, -depth, true) }
        let integral = MathSymbols.integrals.contains(char)
        let big = MathSymbols.large.contains(char)
        if big && encoding == .symbol { return integral ? (0.92, -0.11, true) : (0.82, -0.18, true) }
        if char == "√" {
            return encoding == .oms || encoding == .matha || width < 0.9 ? (0.04, -0.96, false) : (0.85, -0.35, false)
        }
        if !char.isEmpty && "⎛⎞⎝⎠⎡⎤⎣⎦⎨⎬⎜⎟⎢⎥⎪⎧⎩⎫⎭".contains(char) {
            if snapped {
                if "⎧⎫".contains(char) { return (0.9, 0, true) }
                if "⎨⎬".contains(char) { return (1.15, -0.65, true) }
                if "⎩⎭".contains(char) { return (0, -0.9, true) }
            }
            if "⎢⎥".contains(char) { return (1, 0, true) }
            if "⎜⎟".contains(char) { return (0.5, 0, true) }
            if "⎪⎧⎩⎫⎭".contains(char) { return (0.75, 0, true) }
            return (1.5, 0, true)
        }
        if big || MathSymbols.fences.contains(char) || char == "/" || char == "\\" {
            var height: CGFloat = 1
            if snapped, let range = name.range(of: "_Size"), let index = name[range.upperBound...].first?.wholeNumberValue,
               (1...4).contains(index) {
                height = [1.2, 1.8, 2.4, 3][index - 1]
            }
            if big {
                if integral { height = (snapped ? height > 1.5 : width > 0.8) ? 2.22 : 1.11 }
                else { height = (snapped ? height > 1.5 : width > 1.1) ? 1.4 : 1 }
            } else if math && !snapped && encoding == nil {
                // Latin Modern Math uses width variants on a common math axis.
                let choices: [CGFloat]
                switch char {
                case "(", ")": choices = [0.389, 0.422, 0.458, 0.523, 0.597, 0.663, 0.736, 0.875]
                case "[", "]": choices = [0.278, 0.34, 0.417, 0.444, 0.472, 0.498, 0.528, 0.667]
                case "{", "}": choices = [0.5, 0.54, 0.583, 0.623, 0.667, 0.707, 0.75, 0.902]
                case "⟨", "⟩": choices = [0.389, 0.428, 0.472, 0.537, 0.611, 0.677, 0.75, 0.908]
                case "⌊", "⌋", "⌈", "⌉": choices = [0.444, 0.458, 0.472, 0.498, 0.528, 0.555, 0.583, 0.623]
                default: choices = []
                }
                if let i = choices.indices.min(by: { abs(choices[$0] - width) < abs(choices[$1] - width) }) {
                    height = [1, 1.1, 1.2, 1.45, 1.8, 2.1, 2.4, 3][i]
                }
            }
            return (0.25 + height / 2, 0.25 - height / 2, false)
        }
        if char == "⏞" { return (0.85, 0.55, false) }
        if char == "⏟" { return (-0.1, -0.41, false) }
        if char.isMathLetter || char.isMathDigit || ["∂", "∇", "∀", "∃"].contains(char) {
            let tall = char.first!.isUppercase || char.isMathDigit || "bdfhkltijβδζθλξϕψϑ∂ℓ∇∀∃ℏ".contains(char)
            return (tall ? 0.69 : 0.44, "gjpqyβγηζμξρςφϕχψϱQ".contains(char) ? -0.2 : 0, false)
        }
        if !char.isEmpty && ".,:;…".contains(char) { return (0.12, -0.05, false) }
        return (0.55, -0.05, false)
    }
}
