/// The LaTeX engine selected by an upstream document or a project manifest.
/// A resolved profile is an entry point to Baren's tested subset of that engine.
#if hasAttribute(nonexhaustive)
@nonexhaustive
#endif
public enum LaTeXEngine: String, CaseIterable, Codable, Sendable {
    case latex = "latex"
    case pdfLaTeX = "pdflatex"
    case pLaTeX = "platex"
    case upLaTeX = "uplatex"
    case xeLaTeX = "xelatex"
    case luaLaTeX = "lualatex"

    public var engineProfile: BarenEngineProfile? {
        switch self {
        case .latex: return .dvi
        case .pdfLaTeX: return .standard
        case .upLaTeX: return .upTeX
        case .pLaTeX: return .pTeX
        case .xeLaTeX, .luaLaTeX: return nil
        }
    }
}

extension BarenEngineProfile {
    /// Both the native CLI and the WASI command require an explicit
    /// DVI-producing engine and physical TeX fonts for classic DVI.
    public func validateClassicDVIOutput(fontProfile: BarenFontProfile) throws {
        guard fontProfile == .computerModern, self == .dvi || isJapanese else {
            throw BarenError("DVI output requires --latex-engine latex, platex or uplatex and --font-profile computer-modern")
        }
    }

    /// Resolves both the declared engine and any saved low-level profile before
    /// opening the document. Projects without either field retain the original default.
    public static func resolve(latexEngine: LaTeXEngine?, engineProfile: Self? = nil) throws -> Self {
        guard let latexEngine else { return engineProfile ?? .standard }
        if latexEngine == .pdfLaTeX, engineProfile == .pdfTeX { return .pdfTeX }
        guard let selected = latexEngine.engineProfile else {
            throw BarenError("No Baren engine profile is available for " + latexEngine.rawValue)
        }
        if let engineProfile, engineProfile != selected {
            throw BarenError(latexEngine.rawValue + " requires the Baren profile " + selected.rawValue
                             + ", but the project specifies " + engineProfile.rawValue)
        }
        return selected
    }
}
