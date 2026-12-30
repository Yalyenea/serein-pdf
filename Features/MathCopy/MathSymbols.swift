// Symbol names and TeX encoding tables adapted from Textglide, © 2026 Ondřej Pulc (MIT, see LICENSE).
import Foundation

enum MathAlphabet: String, Sendable {
    case italic = "mathit", roman = "mathrm", bold = "mathbf", boldItalic = "boldsymbol"
    case doubleStruck = "mathbb", calligraphic = "mathcal", script = "mathscr", fraktur = "mathfrak"
    case sans = "mathsf", mono = "mathtt"

    // Some Unicode alphabets have no equivalent among the standard LaTeX alphabets.
    // Keep an unknown glyph in that case, since dropping a style could change the variable.
    static func unpack(_ value: String) -> (String, MathAlphabet)? {
        guard value.unicodeScalars.count == 1, let scalar = value.unicodeScalars.first else { return nil }
        if let pair = letterlike[scalar] { return pair }
        let code = Int(scalar.value)
        guard (0x1D400...0x1D7FF).contains(code) else { return nil }
        if code < 0x1D6A4 {
            let offset = code - 0x1D400
            let index = offset % 52
            let styles: [MathAlphabet?] = [.bold, .italic, .boldItalic, .script, nil, .fraktur, .doubleStruck,
                                           nil, .sans, nil, nil, nil, .mono]
            guard let style = styles[offset / 52] else { return ("", .roman) }
            return (String(UnicodeScalar((index < 26 ? 65 : 71) + index)!), style)
        }
        if code < 0x1D6A6 { return (code == 0x1D6A4 ? "ı" : "ȷ", .italic) }
        if code < 0x1D6A8 { return ("", .roman) }
        if code < 0x1D7CA {
            let offset = code - 0x1D6A8
            let styles: [MathAlphabet] = [.bold, .italic, .boldItalic]
            guard offset / 58 < styles.count else { return ("", .roman) }
            return (String(greek[offset % 58]), styles[offset / 58])
        }
        guard code >= 0x1D7CE else { return ("", .roman) }
        let offset = code - 0x1D7CE
        let styles: [MathAlphabet?] = [.bold, .doubleStruck, .sans, nil, .mono]
        guard let style = styles[offset / 10] else { return ("", .roman) }
        return (String(offset % 10), style)
    }

    private static let greek = Array("ΑΒΓΔΕΖΗΘΙΚΛΜΝΞΟΠΡΘΣΤΥΦΧΨΩ∇αβγδεζηθικλμνξοπρςστυφχψω∂ϵϑϰϕϱϖ")
    private static let letterlike: [UnicodeScalar: (String, MathAlphabet)] = {
        var letters: [UnicodeScalar: (String, MathAlphabet)] = ["ℎ": ("h", .italic)]
        let alphabets: [(String, String, MathAlphabet)] = [
            ("ℂℍℕℙℚℝℤ", "CHNPQRZ", .doubleStruck), ("ℬℰℱℋℐℒℳℛℯℊℴ", "BEFHILMRego", .script),
            ("ℭℌℨ", "CHZ", .fraktur)
        ]
        for (special, plain, alphabet) in alphabets {
            for (scalar, base) in zip(special.unicodeScalars, plain) { letters[scalar] = (String(base), alphabet) }
        }
        return letters
    }()
}

enum MathKind: Sendable {
    case ordinary, op, binary, relation, open, close, punctuation, inner
    var isSign: Bool { self == .binary || self == .relation }
}

enum MathSymbols {
    static let unicodeScripts: [String: (base: String, raised: Bool)] = {
        var result = [String: (String, Bool)]()
        for (symbols, bases, raised) in [
            ("⁰¹²³⁴⁵⁶⁷⁸⁹⁺⁻⁼⁽⁾ⁱⁿ", "0123456789+−=()in", true),
            ("₀₁₂₃₄₅₆₇₈₉₊₋₌₍₎ₐₑₕᵢⱼₖₗₘₙₒₚᵣₛₜᵤᵥₓ", "0123456789+−=()aehijklmnoprstuvx", false),
        ] {
            for (symbol, base) in zip(symbols, bases) { result[String(symbol)] = (String(base), raised) }
        }
        return result
    }()

    static let integrals: Set<String> = Set("∫∬∭∮∯∰".map(String.init))
    static let large = integrals.union("∑∏∐⋃⋂⨄⋀⋁⨆⨀⨁⨂".map(String.init))
    static let opening = Set("([{⟨⌊⌈".map(String.init))
    static let closing = Set(")]}⟩⌋⌉".map(String.init))
    static let bars = Set("|‖∣∥".map(String.init))
    static let fences = opening.union(closing).union(bars)
    static let accents = [
        "ˆ": "hat", "^": "hat", "\u{302}": "hat", "˜": "tilde", "~": "tilde", "\u{303}": "tilde",
        "¯": "bar", "ˉ": "bar", "\u{304}": "bar", "\u{305}": "bar", "˙": "dot", "\u{307}": "dot",
        "¨": "ddot", "\u{308}": "ddot", "\u{20D7}": "vec", "ˇ": "check", "\u{30C}": "check",
        "˘": "breve", "\u{306}": "breve", "´": "acute", "ˊ": "acute", "\u{301}": "acute",
        "\u{60}": "grave", "ˋ": "grave", "\u{300}": "grave", "˚": "mathring", "\u{30A}": "mathring"
    ]
    static let environments = [
        "()": "pmatrix", "[]": "bmatrix", "||": "vmatrix", "‖‖": "Vmatrix", "{}": "Bmatrix", "{": "cases"
    ]
    static let commands: [String: (name: String, kind: MathKind)] = {
        var entries = [String: (String, MathKind)]()
        func register(_ kind: MathKind, _ list: String) {
            for pair in list.split(whereSeparator: \.isWhitespace) {
                entries[String(pair.first!)] = ("\\" + pair.dropFirst(), kind)
            }
        }
        register(.relation, """
            ≡equiv ≺prec ≻succ ∼sim ⊥perp ⪯preceq ⪰succeq ≃simeq ∣mid ≪ll ≫gg ≍asymp ∥parallel ⋈bowtie
            ⌣smile ⊑sqsubseteq ⊒sqsupseteq ≐doteq ⌢frown ∋ni ∝propto ⊢vdash ⊣dashv ⟵longleftarrow
            ⇐Leftarrow ⟸Longleftarrow ⟶longrightarrow ⇒Rightarrow ⟹Longrightarrow ↔leftrightarrow
            ⟷longleftrightarrow ⇔Leftrightarrow ⟺Longleftrightarrow ↦mapsto ⟼longmapsto ↗nearrow ↩hookleftarrow
            ↪hookrightarrow ↘searrow ↼leftharpoonup ⇀rightharpoonup ↙swarrow ↽leftharpoondown ⇁rightharpoondown
            ↖nwarrow ⇌rightleftharpoons ≮nless ⪇lneq ≨lneqq ⋦lnsim ⪉lnapprox ⊀nprec ⋠npreceq ⋨precnsim
            ⪹precnapprox ≁nsim ∤nmid ⊬nvdash ⊭nvDash ⋪ntriangleleft ⋬ntrianglelefteq ⊊subsetneq ⫋subsetneqq
            ≯ngtr ⪈gneq ≩gneqq ⋧gnsim ⪊gnapprox ⊁nsucc ⋡nsucceq ⋩succnsim ⪺succnapprox ≆ncong ∦nparallel
            ⊯nVDash ⋫ntriangleright ⋭ntrianglerighteq ⊋supsetneq ⫌supsetneqq ⊮nVdash ⪵precneqq ⪶succneqq
            ↚nleftarrow ↛nrightarrow ⇍nLeftarrow ⇏nRightarrow ↮nleftrightarrow ⇎nLeftrightarrow ≦leqq
            ⩽leqslant ⪕eqslantless ≲lesssim ⪅lessapprox ≊approxeq ⋘lll ≶lessgtr ⋚lesseqgtr ⪋lesseqqgtr
            ≑doteqdot ≓risingdotseq ≒fallingdotseq ∽backsim ⋍backsimeq ⫅subseteqq ⋐Subset ⊏sqsubset
            ≼preccurlyeq ⋞curlyeqprec ≾precsim ⪷precapprox ⊲vartriangleleft ⊨vDash ⊪Vvdash ≏bumpeq
            ≎Bumpeq ≧geqq ⩾geqslant ⪖eqslantgtr ≳gtrsim ⪆gtrapprox ⋙ggg ≷gtrless ⋛gtreqless ⪌gtreqqless
            ≖eqcirc ≗circeq ≜triangleq ≈approx ⫆supseteqq ⋑Supset ⊐sqsupset ≽succcurlyeq ⋟curlyeqsucc
            ≿succsim ⪸succapprox ⊳vartriangleright ⊩Vdash ≬between ⋔pitchfork ◀blacktriangleleft ∴therefore
            ∍backepsilon ▶blacktriangleright ∵because ≂eqsim ⇢dashrightarrow ⇠dashleftarrow ⇇leftleftarrows
            ⇆leftrightarrows ⇚Lleftarrow ↞twoheadleftarrow ↢leftarrowtail ↫looparrowleft ⇋leftrightharpoons
            ↶curvearrowleft ↺circlearrowleft ↰Lsh ⇈upuparrows ↿upharpoonleft ⇃downharpoonleft ⊶origof
            ⊷imageof ⊸multimap ↭leftrightsquigarrow ⇉rightrightarrows ⇄rightleftarrows ↠twoheadrightarrow
            ↣rightarrowtail ↬looparrowright ↷curvearrowright ↻circlearrowright ↱Rsh ⇊downdownarrows
            ↾upharpoonright ⇂downharpoonright ⇝rightsquigarrow ⇛Rrightarrow ≅cong ≥ge ←gets ∈in ⊂subset
            ⊃supset ⊆subseteq ⊇supseteq ⊈nsubseteq ⊉nsupseteq ≤le →to ≱ngeq ≰nleq ↑uparrow ⇑Uparrow
            ↓downarrow ⇓Downarrow ↕updownarrow ⇕Updownarrow ≠ne ∉notin
            """)
        register(.binary, """
            ⋅cdot †dagger ‡ddagger ∓mp ⊖ominus ⊎uplus ⊓sqcap ∗ast ⊔sqcup ◯bigcirc ∙bullet ≀wr ⨿amalg
            ⊴unlhd ⊵unrhd ⋖lessdot ⋗gtrdot ∔dotplus ∖setminus ⋒Cap ⋓Cup ⩞doublebarwedge ⊟boxminus
            ⊞boxplus ⋇divideontimes ⋉ltimes ⋊rtimes ⋋leftthreetimes ⋌rightthreetimes ⋏curlywedge ⋎curlyvee
            ⊝circleddash ⊛circledast ⊺intercal ⊠boxtimes ∘circ ÷div ±pm ×times ∩cap ∪cup ∧wedge ∨vee
            ⊼barwedge ⊻veebar ⊙odot ⊕oplus ⊗otimes ⊘oslash ⊚circledcirc ⊡boxdot ⋄diamond ⋆star ◃triangleleft
            ▹triangleright
            """)
        register(.ordinary, """
            ℵaleph ∀forall ℏhbar ∃exists ∇nabla ♭flat ℓell ♮natural ♣clubsuit ℘wp ♯sharp ♢diamondsuit
            ℜRe ♡heartsuit ℑIm ♠spadesuit △triangle ▽triangledown ◊lozenge ⓈcircledS ®circledR ∡measuredangle
            ∄nexists ℧mho ℲFinv ⅁Game ‵backprime ▲blacktriangle ▼blacktriangledown ■blacksquare ⧫blacklozenge
            ★bigstar ∢sphericalangle ∁complement ðeth ╱diagup ╲diagdown □square ¥yen ✓checkmark ℶbeth
            ℸdaleth ℷgimel ϝdigamma ϰvarkappa ∠angle ∞infty ′prime ΓGamma ΔDelta ΘTheta ΛLambda ΞXi
            ΠPi ΣSigma ΥUpsilon ΦPhi ΨPsi ΩOmega ¬neg ⊤top ∅emptyset αalpha βbeta γgamma δdelta ϵepsilon
            ζzeta ηeta θtheta ιiota κkappa λlambda μmu νnu ξxi οomicron πpi ρrho σsigma τtau υupsilon
            ϕphi χchi ψpsi ωomega εvarepsilon ϑvartheta ϖvarpi ϱvarrho ςvarsigma φvarphi √surd ∂partial
            ⋮varvdots °degree £pounds ✠maltese
            """)
        register(.close, """
            ⎱rmoustache ⟯rgroup ⟩rangle ⌋rfloor ⌉rceil
            """)
        register(.open, """
            ⎰lmoustache ⟮lgroup ⟨langle ⌊lfloor ⌈lceil
            """)
        register(.inner, """
            …ldots ⋱ddots
            """)
        register(.op, """
            ∐coprod ⋁bigvee ⋀bigwedge ⨄biguplus ⋂bigcap ⋃bigcup ∫int ∬iint ∭iiint ∏prod ∑sum ⨂bigotimes
            ⨁bigoplus ⨀bigodot ∮oint ∯oiint ∰oiiint ⨆bigsqcup
            """)
        func plain(_ kind: MathKind, _ chars: String, _ tex: [String] = []) {
            for (i, char) in chars.enumerated() {
                entries[String(char)] = (tex.isEmpty ? String(char) : tex[i], kind)
            }
        }
        plain(.binary, "+−-*∗·•", ["+", "-", "-", "*", "*", "\\cdot", "\\bullet"])
        plain(.relation, "=<>:")
        plain(.punctuation, ",;")
        plain(.open, "([{", ["(", "[", "\\{"])
        plain(.close, ")]}!?", [")", "]", "\\}", "!", "?"])
        plain(.ordinary, "/.|‖∥%&#$_@§¶'’\"\\", ["/", ".", "|", "\\|", "\\|", "\\%", "\\&", "\\#",
                                          "\\$", "\\_", "@", "\\S", "\\P", "'", "'", "\"", "\\backslash"])
        plain(.ordinary, "ıȷℏ⋮∣", ["\\imath", "\\jmath", "\\hbar", "\\vdots", "|"])
        plain(.ordinary, "″‴", ["\\prime\\prime", "\\prime\\prime\\prime"])
        plain(.inner, "⋯…⋱", ["\\cdots", "\\dots", "\\ddots"])
        for name in "arccos arcsin arctan arg cos cosh cot coth csc deg det dim exp gcd hom inf ker lg lim ln log max min Pr sec sin sinh sup tan tanh limsup liminf".split(separator: " ") {
            entries[String(name)] = ("\\" + name, .op)
        }
        entries["argmax"] = ("\\operatorname*{arg\\,max}", .op)
        entries["argmin"] = ("\\operatorname*{arg\\,min}", .op)
        for name in "arccosh arccot arccsc arcosh arcoth arcsec arcsinh arctanh arsinh artanh csch erf erfc sech sgn Im Re rank tr Tr diag dist sinc prox proj Var Cov".split(separator: " ") {
            entries[String(name)] = ("\\operatorname{\(name)}", .op)
        }
        return entries
    }()

    static let oml = Array("           αβγδϵζηθικλμνξπρστυϕχψωεϑϖϱςφ↼↽⇀⇁↪↩▹◃          .,</>⋆∂                          ♭♮♯⌣⌢ℓ                          ıȷ℘\u{20d7}".unicodeScalars)
    static let oms = Array("−⋅×*÷⋄±∓⊕⊖⊗⊘⊙◯∘∙≍≡⊆⊇≤≥⪯⪰∼≈⊂⊃≪≫≺≻←→↑↓↔↗↘≃⇐⇒  ⇔↖↙∝′∞∈∋△▽\u{0338}↦∀∃¬∅ℜℑ⊤⊥ℵ                          ∪∩⊎∧∨⊢⊣⌊⌋⌈⌉{}⟨⟩∣∥↕ ∖≀√⨿∇∫⊔⊓⊑⊒ †‡ ♣♢♡♠".unicodeScalars)
    static let msam = Array("⊡⊞⊠□■⋅◊⧫↻↺⇌⇋⊟⊩⊪⊨↠↞⇇⇉⇈⇊↾⇂↿⇃↣↢⇆⇄↰↱⇝↭↫↬≗≿≳⪆⊸∴∵≑≜≾≲⪅⪕⪖⋞⋟≼≦⩽≶‵ ≓≒≽≧⩾≷⊏⊐⊳⊲⊵⊴★≬▼▶◀  △▲▽≖⋚⋛⪋⪌ ⇛⇚ ⊻⊼⩞∠∡∢∝⌣⌢⋐⋑⋓⋒⋏⋎⋋⋌⫅⫆≏≎⋘⋙   Ⓢ⋔∔∽⋍   ∁⊺⊚⊛⊝".unicodeScalars)
    static let msbm = Array("  ≰≱≮≯⊀⊁≨≩  ⪇⪈⋠⋡⋨⋩⋦⋧  ⪵⪶⪹⪺⪉⪊≁≆╱╲    ⫋⫌  ⊊⊋⊈⊉∦∤  ⊬⊮⊭⊯⋭⋬⋪⋫↚↛⇍⇏⇎↮⋇∅∄                               Ⅎ⅁    ℧ð≂ℶℷℸ⋖⋗⋉⋊∣∥∖∼≈≊⪸⪷↶↷ϝϰ ℏℏ∍".unicodeScalars)
    static let matha = Array("+−×÷⋅∘* ±∓⋉⋊⋄∙⋆ =≡∼≈≃≅≍∣≠≢≁≉≄≇ ∤¬≪≫ ⊢⊣⊬ ⊨ ⊭ ⊩ ⊮  ′″‴ ♭♮♯∞∝†‡  ⨿√∀∁∂ ∃∄Ⅎ⅁∅ ⊤⊥  ⋏⋎∈∋∉∌    ∩∪⊎⊓⊔ ∧∨⊕⊖⊗ ⊙⊚⊛      ⊘  ()[]{}  ⟨⟩∖/|‖ \u{0338}⊂⊃⊄⊅⊆⊇⊈⊉⊊⊋  ⫅⫆  ⫋⫌  ⋐⋑  ⊲⊳⋪⋫⊴⊵⋬⋭<>≮≯≤≥≰≱    ⪇⪈≦≧  ≨≩  ⪕⪖  ≶≷⋚⋛⪋⪌≲≳  ⋦⋧⪅⪆  ⪉⪊⋖⋗⋘⋙←→↑↓↖↗↙↘↔↕↚↛↮−↦ ↼⇀↽⇁↿⇃↾⇂⇋⇌      ⇐⇒⇑⇓⇔⇕⇍⇏⇎=".unicodeScalars)
    static let mathb = Array("∔    □     ⋇   ★  ≑≓≒≔≕≏ ≎≗≖≜   ≬⌣⌢ ⋋⋌⋔⋈    ⊪         ∴∵˚˙¨  ∠∡∢                            ⋒⋓  ⊞⊟⊠ ⊡             ⌈⌉⌊⌋          ⊏⊐  ⊑⊒                          ≺≻⊀⊁≼≽    ⪯⪰                    ≾≿  ⋨⋩          ⇇⇉⇈⇊⇆⇄             ↪    ↰↱  ↫↬  ↶↷       ⇝↭".unicodeScalars)

    static let extensionGlyphs: [Int: (String, CGFloat)] = {
        var result = [Int: (String, CGFloat)]()
        func add(_ code: Int, _ symbols: String, _ depth: CGFloat) {
            for (i, s) in symbols.unicodeScalars.enumerated() { result[code + i] = (String(s), depth) }
        }
        add(0x00, "()[]⌊⌋⌈⌉{}⟨⟩|‖/\\", 1.2)
        add(0x0C, "|‖", 0.6)
        add(0x10, "()", 1.8)
        add(0x12, "()[]⌊⌋⌈⌉{}⟨⟩/\\", 2.4)
        add(0x20, "()[]⌊⌋⌈⌉{}⟨⟩/\\", 3)
        add(0x2E, "/\\", 1.8)
        add(0x30, "⎛⎞⎡⎤⎣⎦", 1.8)
        add(0x36, "⎢⎥", 0.6)
        add(0x38, "⎧⎫⎩⎭", 0.9)
        add(0x3C, "⎨⎬", 1.8)
        add(0x3E, "⎪", 0.3)
        add(0x3F, "|", 0.6)
        add(0x40, "⎝⎠", 1.8)
        add(0x42, "⎜⎟", 0.6)
        add(0x44, "⟨⟩", 1.8)
        for (code, symbol) in [0x46: "⨆", 0x4A: "⨀", 0x4C: "⨁", 0x4E: "⨂", 0x60: "∐"] {
            add(code, symbol, 1)
            add(code + 1, symbol, 1.4)
        }
        add(0x48, "∮", 1.11)
        add(0x49, "∮", 2.22)
        add(0x50, "∑∏∫⋃⋂⨄⋀⋁", 1)
        add(0x58, "∑∏∫⋃⋂⨄⋀⋁", 1.4)
        add(0x52, "∫", 1.11)
        add(0x5A, "∫", 2.22)
        add(0x62, "\u{302}\u{302}\u{302}\u{303}\u{303}\u{303}", -0.55)
        add(0x68, "[]⌊⌋⌈⌉{}", 1.8)
        for (i, depth) in [1.2, 1.8, 2.4, 3, 1.8, 0.6, 0.56].enumerated() { add(0x70 + i, "√", depth) }
        add(0x7A, "⏞⏞⏟⏟", 0.1)
        return result
    }()
}

extension String {
    var isMathLetter: Bool { count == 1 && first?.isLetter == true }
    var isMathWord: Bool { !isEmpty && allSatisfy(\.isLetter) }
    var isMathDigit: Bool { utf8.count == 1 && first?.isNumber == true }
    var isLatinLetter: Bool { utf8.count == 1 && first?.isLetter == true }
}
