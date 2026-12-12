import BarenCore

struct EngineOptions {
    var latexEngine: LaTeXEngine?
    private var explicitProfile: BarenEngineProfile?

    mutating func set(_ flag: String, value: String) throws {
        if flag == "--latex-engine" {
            guard let engine = LaTeXEngine(rawValue: value) else {
                throw BarenError("Expected one of " + LaTeXEngine.allCases.map(\.rawValue).joined(separator: ", "))
            }
            if let latexEngine, latexEngine != engine {
                throw BarenError("Conflicting --latex-engine values")
            }
            latexEngine = engine
        } else {
            guard let profile = BarenEngineProfile(rawValue: value) else { throw BarenError("Expected standard, pdftex, dvi, ptex or uptex") }
            explicitProfile = profile
        }
    }

    func resolve() throws -> BarenEngineProfile {
        try .resolve(latexEngine: latexEngine, engineProfile: explicitProfile)
    }
}
