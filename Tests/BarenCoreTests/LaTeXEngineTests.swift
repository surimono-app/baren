import XCTest
import BarenCore

final class LaTeXEngineTests: XCTestCase {
    func testDirectPDFDriverIsExplicitAndRestrictedToPDFLaTeX() throws {
        XCTAssertEqual(try BarenEngineProfile.resolve(latexEngine: nil, engineProfile: .pdfTeX), .pdfTeX)
        XCTAssertEqual(try BarenEngineProfile.resolve(latexEngine: .pdfLaTeX), .standard)
        XCTAssertEqual(try BarenEngineProfile.resolve(latexEngine: .pdfLaTeX, engineProfile: .pdfTeX), .pdfTeX)
        for engine in LaTeXEngine.allCases where engine != .pdfLaTeX {
            XCTAssertThrowsError(try BarenEngineProfile.resolve(latexEngine: engine, engineProfile: .pdfTeX))
        }
    }

    func testDirectDriverNamesAliasesAndOriginals() throws {
        let names = [
            "pdfsave", "pdfrestore", "pdfsetmatrix", "pdfliteral", "pdfcolorstack",
            "pdfdest", "pdfcatalog", "pdfpageresources", "pdfobj", "pdflastobj",
            "pdfximage", "pdfrefximage", "pdflastximage", "pdflastximagepages",
            "pdfxform", "pdfrefxform", "pdflastxform"
        ]
        for profile: BarenEngineProfile in [.standard, .dvi, .pTeX, .upTeX, .pdfTeX] {
            var source = #"\documentclass{baren}\pagestyle{empty}\begin{document}\ExplSyntaxOn"#
            for name in names + ["pdfoutput"] {
                source += #"""
                \typeout{DEF:\#(name):\ifdefined\\#(name) Y\else N\fi/\ifdefined\tex_\#(name):D Y\else N\fi}
                """# + "\n"
                if profile == .pdfTeX {
                    source += #"""
                    \typeout{PRIM:\#(name):\ifpdfprimitive\\#(name) Y\else N\fi/%
                      \ifpdfprimitive\tex_\#(name):D Y\else N\fi/%
                      \ifx\\#(name)\tex_\#(name):D Y\else N\fi}
                    """# + "\n"
                }
            }
            source += #"\ExplSyntaxOff\noindent A\par\end{document}"#
            let doc = try Baren.compile(entry: "main.tex", files: ["main.tex": source],
                                        fontProfile: .computerModern, engineProfile: profile)
            let flags = profile == .pdfTeX ? "Y/Y" : "N/N"
            // The output parameter and its expl3 alias are available in both
            // pdfTeX modes, including DVI, where their value is zero.
            let output = profile == .standard || profile == .dvi ? "Y/Y" : flags
            XCTAssertEqual(doc.messages.filter { $0.hasPrefix("DEF:") },
                           names.map { "DEF:\($0):\(flags)" } + ["DEF:pdfoutput:\(output)"], "\(profile)")
            let identities = profile == .pdfTeX ? (names + ["pdfoutput"]).map { "PRIM:\($0):Y/N/Y" } : []
            XCTAssertEqual(doc.messages.filter { $0.hasPrefix("PRIM:") }, identities, "\(profile)")
        }
    }

    func testDirectGraphicsPrimitivesOnlyExistInTheirOwnProfile() throws {
        let source = #"""
        \documentclass{baren}\pagestyle{empty}\begin{document}
        \ifdefined\pdfsave S\else N\fi\ifdefined\pdfsetmatrix M\else N\fi\ifdefined\pdfrestore R\else N\fi
        \end{document}
        """#
        for profile: BarenEngineProfile in [.standard, .dvi, .pTeX, .upTeX, .pdfTeX] {
            let doc = try Baren.compile(entry: "main.tex", files: ["main.tex": source],
                                        fontProfile: .computerModern, engineProfile: profile)
            XCTAssertEqual(doc.pages.flatMap(\.runs).map(\.text).joined(), profile == .pdfTeX ? "SMR" : "NNN")
        }
    }

    func testMissingOrAvailableDeclarationsResolveTheirProfiles() throws {
        XCTAssertEqual(try BarenEngineProfile.resolve(latexEngine: nil), .standard)
        XCTAssertEqual(try BarenEngineProfile.resolve(latexEngine: nil, engineProfile: .upTeX), .upTeX)
        XCTAssertEqual(try BarenEngineProfile.resolve(latexEngine: .pdfLaTeX), .standard)
        XCTAssertEqual(try BarenEngineProfile.resolve(latexEngine: .pLaTeX), .pTeX)
        XCTAssertThrowsError(try BarenEngineProfile.resolve(latexEngine: .pLaTeX, engineProfile: .upTeX))
        XCTAssertEqual(try BarenEngineProfile.resolve(latexEngine: .upLaTeX, engineProfile: .upTeX), .upTeX)
    }

    func testUnavailableDeclarationsAreRejectedEvenWithAnExplicitProfile() {
        for engine in [LaTeXEngine.xeLaTeX, .luaLaTeX] {
            XCTAssertNil(engine.engineProfile)
            for explicit in [nil, BarenEngineProfile.standard, .upTeX] {
                XCTAssertThrowsError(try BarenEngineProfile.resolve(latexEngine: engine, engineProfile: explicit)) {
                    XCTAssertEqual(String(describing: $0), "No Baren engine profile is available for " + engine.rawValue)
                }
            }
        }
        XCTAssertThrowsError(try BarenEngineProfile.resolve(latexEngine: .upLaTeX, engineProfile: .standard))
        XCTAssertThrowsError(try BarenEngineProfile.resolve(latexEngine: .pdfLaTeX, engineProfile: .upTeX))
    }

    func testPortableProjectPreservesTheDeclarationAcrossJSONAndOldProjectsDecode() throws {
        let legacy = Data(#"{"entry":"main.tex","files":{},"origins":{},"engineProfile":"uptex"}"#.utf8)
        var project = try JSONDecoder().decode(PortableProject.self, from: legacy)
        XCTAssertNil(project.latexEngine)
        project.latexEngine = .upLaTeX
        let again = try JSONDecoder().decode(PortableProject.self, from: JSONEncoder().encode(project))
        XCTAssertEqual(again.latexEngine, .upLaTeX)
        XCTAssertEqual(again.engineProfile, .upTeX)
    }
}
