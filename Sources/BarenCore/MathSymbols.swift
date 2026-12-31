// LaTeX-derived parts of this file are adapted for Baren and remain under LPPL-1.3c-or-later.
// See Notices/LaTeX-kernel-math.md and Notices/LaTeX-command-format.md for original sources,
// changes, and maintenance.

/// Standard 10 pt fontmath.ltx symbols. Codes retain the math class, family,
/// and eight-bit TFM slot, independently of the Unicode extraction string.
struct MathSymbol {
    let code: Int
    let text: String
    let family: Int
    init(code: Int, text: String, family: Int? = nil) {
        self.code = code
        self.text = text
        self.family = family ?? (code >> 8 & 15)
    }
    var slot: UInt8 { UInt8(code & 255) }
    var kind: MathAtomClass { MathAtomClass(rawValue: code >> 12 == 7 ? 0 : code >> 12) ?? .ordinary }

    static let circledOperators: [String: Self] = [
        "oplus": Self(code: 0x2208, text: "⊕"), "ominus": Self(code: 0x2209, text: "⊖"),
        "otimes": Self(code: 0x220A, text: "⊗"), "oslash": Self(code: 0x220B, text: "⊘"),
        "odot": Self(code: 0x220C, text: "⊙")
    ]
    static let binaryAndRelationSymbols: [String: Self] = [
        "triangleleft": Self(code: 0x212F, text: "◁"), "triangleright": Self(code: 0x212E, text: "▷"),
        "bigtriangleup": Self(code: 0x2234, text: "△"), "bigtriangledown": Self(code: 0x2235, text: "▽"),
        "varbigtriangleup": Self(code: 0x2234, text: "△"), "varbigtriangledown": Self(code: 0x2235, text: "▽"),
        "land": Self(code: 0x225E, text: "∧"), "lor": Self(code: 0x225F, text: "∨"),
        "sqcap": Self(code: 0x2275, text: "⊓"), "sqcup": Self(code: 0x2274, text: "⊔"),
        "uplus": Self(code: 0x225D, text: "⊎"), "amalg": Self(code: 0x2271, text: "⨿"),
        "wr": Self(code: 0x226F, text: "≀"), "bigcirc": Self(code: 0x220D, text: "◯"),
        "setminus": Self(code: 0x226E, text: "∖"), "sqsubseteq": Self(code: 0x3276, text: "⊑"),
        "sqsupseteq": Self(code: 0x3277, text: "⊒"), "dashv": Self(code: 0x3261, text: "⊣"),
        "vdash": Self(code: 0x3260, text: "⊢"), "nearrow": Self(code: 0x3225, text: "↗"),
        "searrow": Self(code: 0x3226, text: "↘"), "nwarrow": Self(code: 0x322D, text: "↖"),
        "swarrow": Self(code: 0x322E, text: "↙"), "succ": Self(code: 0x321F, text: "≻"),
        "prec": Self(code: 0x321E, text: "≺"), "succeq": Self(code: 0x3217, text: "⪰"),
        "preceq": Self(code: 0x3216, text: "⪯"), "ni": Self(code: 0x3233, text: "∋"),
        "owns": Self(code: 0x3233, text: "∋"), "gg": Self(code: 0x321D, text: "≫"),
        "ll": Self(code: 0x321C, text: "≪"), "asymp": Self(code: 0x3210, text: "≍"),
        "smile": Self(code: 0x315E, text: "⌣"), "frown": Self(code: 0x315F, text: "⌢"),
        "leftharpoonup": Self(code: 0x3128, text: "↼"), "leftharpoondown": Self(code: 0x3129, text: "↽"),
        "rightharpoonup": Self(code: 0x312A, text: "⇀"), "rightharpoondown": Self(code: 0x312B, text: "⇁")
    ]
    static let named = baseSymbols.merging(circledOperators) { original, _ in original }
        .merging(binaryAndRelationSymbols) { original, _ in original }

    static let baseSymbols: [String: Self] = {
        var result: [String: Self] = [:]
        let definitions: [(String, Int, String)] = [
            ("mathdollar", 0x0024, "$"),
            ("ldotp", 0x613A, "."), ("cdotp", 0x6201, "⋅"), ("colon", 0x603A, ":"),
            ("alpha", 0x010B, "α"), ("beta", 0x010C, "β"), ("gamma", 0x010D, "γ"),
            ("delta", 0x010E, "δ"), ("epsilon", 0x010F, "ϵ"), ("zeta", 0x0110, "ζ"),
            ("eta", 0x0111, "η"), ("theta", 0x0112, "θ"), ("iota", 0x0113, "ι"),
            ("kappa", 0x0114, "κ"), ("lambda", 0x0115, "λ"), ("mu", 0x0116, "μ"),
            ("nu", 0x0117, "ν"), ("xi", 0x0118, "ξ"), ("pi", 0x0119, "π"),
            ("rho", 0x011A, "ρ"), ("sigma", 0x011B, "σ"), ("tau", 0x011C, "τ"),
            ("upsilon", 0x011D, "υ"), ("phi", 0x011E, "ϕ"), ("chi", 0x011F, "χ"),
            ("psi", 0x0120, "ψ"), ("omega", 0x0121, "ω"), ("varepsilon", 0x0122, "ε"),
            ("vartheta", 0x0123, "ϑ"), ("varpi", 0x0124, "ϖ"), ("varrho", 0x0125, "ϱ"),
            ("varsigma", 0x0126, "ς"), ("varphi", 0x0127, "φ"), ("Gamma", 0x7000, "Γ"),
            ("Delta", 0x7001, "Δ"), ("Theta", 0x7002, "Θ"), ("Lambda", 0x7003, "Λ"),
            ("Xi", 0x7004, "Ξ"), ("Pi", 0x7005, "Π"), ("Sigma", 0x7006, "Σ"),
            ("Upsilon", 0x7007, "Υ"), ("Phi", 0x7008, "Φ"), ("Psi", 0x7009, "Ψ"),
            ("Omega", 0x700A, "Ω"), ("ell", 0x0160, "ℓ"), ("Re", 0x023C, "ℜ"),
            ("Im", 0x023D, "ℑ"), ("partial", 0x0140, "∂"), ("infty", 0x0231, "∞"),
            ("prime", 0x0230, "′"), ("emptyset", 0x023B, "∅"), ("nabla", 0x0272, "∇"),
            ("dagger", 0x2279, "†"), ("ddagger", 0x227A, "‡"),
            ("mathsection", 0x0278, "§"), ("mathparagraph", 0x027B, "¶"),
            ("forall", 0x0238, "∀"), ("exists", 0x0239, "∃"), ("div", 0x2204, "÷"),
            ("mp", 0x2207, "∓"), ("pm", 0x2206, "±"), ("cdot", 0x2201, "⋅"),
            ("times", 0x2202, "×"), ("ast", 0x2203, "∗"), ("star", 0x213F, "⋆"),
            ("diamond", 0x2205, "⋄"), ("circ", 0x220E, "∘"), ("bullet", 0x220F, "∙"),
            ("cap", 0x225C, "∩"), ("cup", 0x225B, "∪"), ("wedge", 0x225E, "∧"),
            ("vee", 0x225F, "∨"), ("propto", 0x322F, "∝"), ("leq", 0x3214, "≤"),
            ("geq", 0x3215, "≥"), ("le", 0x3214, "≤"), ("ge", 0x3215, "≥"),
            ("not", 0x3236, "̸"), ("top", 0x023E, "⊤"), ("bot", 0x023F, "⊥"),
            ("approx", 0x3219, "≈"), ("simeq", 0x3227, "≃"), ("subset", 0x321A, "⊂"), ("supset", 0x321B, "⊃"),
            ("subseteq", 0x3212, "⊆"), ("supseteq", 0x3213, "⊇"), ("in", 0x3232, "∈"),
            ("leftarrow", 0x3220, "←"), ("rightarrow", 0x3221, "→"), ("sim", 0x3218, "∼"),
            ("perp", 0x323F, "⊥"), ("equiv", 0x3211, "≡"), ("to", 0x3221, "→"),
            ("gets", 0x3220, "←"), ("leftrightarrow", 0x3224, "↔"), ("Rightarrow", 0x3229, "⇒"),
            ("Leftarrow", 0x3228, "⇐"), ("Leftrightarrow", 0x322C, "⇔"),
            ("lhook", 0x312C, "↪"), ("rhook", 0x312D, "↩"), ("mapstochar", 0x3237, "↦"),
            ("mid", 0x326A, "∣"), ("parallel", 0x326B, "∥"), ("imath", 0x017B, "ı"),
            ("jmath", 0x017C, "ȷ"), ("wp", 0x017D, "℘"), ("aleph", 0x0240, "ℵ"),
        ]
        for (name, code, text) in definitions { result[name] = Self(code: code, text: text) }
        return result
    }()

    static func decoded(_ code: Int) -> MathItem {
        let slot = UInt8(code & 255), family = code >> 8 & 15
        if code >> 12 == 1 && family == 3 {
            let op = LargeMathOperator.named.values.first { $0.slot == slot } ?? LargeMathOperator(slot, "")
            return .largeOperator(op, .automatic)
        }
        let match = named.values.first { $0.family == family && $0.slot == slot }
        let text: String
        if let match { text = match.text }
        else if family == 1 && slot <= 10 {
            text = ["Γ", "Δ", "Θ", "Λ", "Ξ", "Π", "Σ", "Υ", "Φ", "Ψ", "Ω"][Int(slot)]
        } else if (family == 0 || family == 1) && ((65...90).contains(slot) || (97...122).contains(slot)) {
            text = String(decoding: [slot], as: UTF8.self)
        } else if family == 0 && ((48...57).contains(slot) || [33, 35, 36, 37, 38, 40, 41, 43, 58, 59, 61, 63, 91, 93].contains(slot)) {
            text = String(decoding: [slot], as: UTF8.self)
        } else {
            let punctuation: [Int: String] = [0x13A: ".", 0x13B: ",", 0x13C: "<", 0x13D: "/", 0x13E: ">", 0x200: "−"]
            text = punctuation[family * 256 + Int(slot)] ?? ""
        }
        return .symbol(Self(code: code, text: text))
    }
}
