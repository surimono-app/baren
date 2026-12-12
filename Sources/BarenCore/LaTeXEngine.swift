/// The LaTeX engine selected by an upstream document or a project manifest.
/// A resolved profile is an entry point to Baren's tested subset of that engine.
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
