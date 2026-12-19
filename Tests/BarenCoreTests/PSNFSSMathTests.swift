import XCTest
@testable import BarenCore

final class PSNFSSMathTests: XCTestCase {
    private func files(_ body: String) -> [String: String] {
        let source = #"""
        \documentclass{probe}
        \DeclareSymbolFont{operators}{OT1}{ztmcm}{m}{n}
        \DeclareSymbolFont{letters}{OML}{ztmcm}{m}{it}
        \DeclareSymbolFont{symbols}{OMS}{ztmcm}{m}{n}
        \DeclareSymbolFont{largesymbols}{OMX}{ztmcm}{m}{n}
        \DeclareMathSizes{10}{10}{7.4}{6}
        \thinmuskip=2mu \medmuskip=2.5mu plus 1mu minus 1mu \thickmuskip=4mu plus 1.5mu minus 1mu
        \pagestyle{empty}\begin{document}
        \#(body)
        \end{document}
        """#
        return [
            "probe.cls": #"\def\normalsize{\fontsize{10pt}{12pt}\selectfont}\normalsize"#,
            "main.tex": source,
            "ot1ztmcm.fd": #"\DeclareFontFamily{OT1}{ztmcm}{}\DeclareFontShape{OT1}{ztmcm}{m}{n}{<->zptmcm7t}{}"#,
            "omlztmcm.fd": #"\DeclareFontFamily{OML}{ztmcm}{\skewchar\font=127}\DeclareFontShape{OML}{ztmcm}{m}{it}{<->zptmcm7m}{}"#,
            "omsztmcm.fd": #"\DeclareFontFamily{OMS}{ztmcm}{\skewchar\font=48}\DeclareFontShape{OMS}{ztmcm}{m}{n}{<->zptmcm7y}{}"#,
            "omxztmcm.fd": #"\DeclareFontFamily{OMX}{ztmcm}{}\DeclareFontShape{OMX}{ztmcm}{m}{n}{<->zptmcm7v}{}"#
        ]
    }

    func testFourFamiliesAtDeclaredScalesAndReferenceFormulaDimensions() throws {
        // Original LaTeX values from Tests/Fixtures/mathptmx-reference.
        let input = files(#"""
        \def\showfamily#1{\typeout{F#1=\fontname\textfont#1/\fontname\scriptfont#1/\fontname\scriptscriptfont#1}}
        \def\checkformula#1{\setbox0=\hbox{$#1$}\typeout{BOX=\number\wd0,\number\ht0,\number\dp0}\copy0\par}
        \checkformula{1+2=3}
        \showfamily0\showfamily1\showfamily2\showfamily3
        \typeout{SKEW=\the\skewchar\scriptfont1/\the\skewchar\textfont2}
        \checkformula{\Gamma+\alpha\leq\Omega}
        \checkformula{A_{x^2}+B}
        \checkformula{\displaystyle\sqrt{\frac{x+1}{y}}+\sum_{i=1}^{2} x_i}
        \checkformula{\hat u+\bar v}
        """#)
        for profile in [BarenEngineProfile.dvi, .pdfTeX] {
            let doc = try Baren.compile(entry: "main.tex", files: input, fontProfile: .computerModern, engineProfile: profile)
            for (family, name) in ["zptmcm7t", "zptmcm7m", "zptmcm7y", "zptmcm7v"].enumerated() {
                XCTAssertTrue(doc.messages.contains("F\(family)=\(name)/\(name) at 7.4pt/\(name) at 6.0pt"))
            }
            XCTAssertTrue(doc.messages.contains("SKEW=127/48"))
            XCTAssertEqual(doc.messages.filter { $0.hasPrefix("BOX=") }, [
                "BOX=2474760,438432,53408", "BOX=2858126,447603,86504", "BOX=1971011,440395,183099",
                "BOX=4101243,1218785,772183", "BOX=1309904,438432,53408"
            ])
            let page = try XCTUnwrap(doc.pages.first)
            XCTAssertEqual(Set(page.runs.compactMap(\.texFont)), Set(PSNFSSMath.allCases.map(\.rawValue)))
            XCTAssertEqual(page.runs.count, 33)
            XCTAssertFalse(try doc.classicDVI().isEmpty)
            XCTAssertThrowsError(try Baren.html(doc)) { error in
                XCTAssertTrue(String(describing: error).contains("PSNFSS math display"))
            }
        }
    }

    func testActualFontDefinitionRequiredEvenForUnusedStyles() throws {
        for replacement in [nil, "zptmcm7t", "cmmi10", "other"] as [String?] {
            var input = files("$1$")
            input["omlztmcm.fd"] = replacement.map { name in
                #"\DeclareFontFamily{OML}{ztmcm}{}\DeclareFontShape{OML}{ztmcm}{m}{it}{<->\#(name)}{}"#
            }
            XCTAssertThrowsError(try Baren.compile(entry: "main.tex", files: input, fontProfile: .computerModern, engineProfile: .dvi)) {
                XCTAssertTrue(String(describing: $0).contains(replacement == nil ? "omlztmcm.fd" : "PSNFSS math font mapping"), String(describing: $0))
            }
        }
    }

    func testRawMathCommandsReachMissingPacketChecksEvenWithDisplaySuccessor() throws {
        for (symbol, slot) in [(#"$\amalg$"#, 113), (#"$\jmath$"#, 124),
                               (#"$\coprod$"#, 96), (#"$\displaystyle\coprod$"#, 97)] {
            XCTAssertThrowsError(try Baren.compile(entry: "main.tex", files: files(symbol),
                                                   fontProfile: .computerModern, engineProfile: .dvi)) { error in
                XCTAssertTrue(String(describing: error).contains("Unavailable PSNFSS math glyph"), String(describing: error))
                let first = String(describing: error).split(separator: "\n").first
                XCTAssertTrue(first?.hasSuffix("slot \(slot)") == true, String(describing: error))
            }
        }
    }

    func testTimesAlphabetSubstitutionAndScriptScales() throws {
        var input = files(#"""
        \setbox0=\hbox{$1$}
        \typeout{ALPHA=\fontname\textfont4/\fontname\scriptfont5}
        $\mathchar"0441+\mathchar"0578$
        """#)
        input["main.tex"] = input["main.tex"]?.replacingOccurrences(of: #"\pagestyle"#, with: #"""
        \DeclareSymbolFont{bold}{OT1}{ptm}{bx}{n}
        \DeclareSymbolFont{italic}{OT1}{ptm}{m}{it}
        \pagestyle
        """#)
        input["ot1ptm.fd"] = #"""
        \DeclareFontFamily{OT1}{ptm}{}
        \DeclareFontShape{OT1}{ptm}{bx}{n}{<->ssub*ptm/b/n}{}
        \DeclareFontShape{OT1}{ptm}{b}{n}{<->ptmb7t}{}
        \DeclareFontShape{OT1}{ptm}{m}{it}{<->ptmri7t}{}
        """#
        let doc = try Baren.compile(entry: "main.tex", files: input, fontProfile: .computerModern, engineProfile: .dvi)
        XCTAssertTrue(doc.messages.contains("ALPHA=ptmb7t/ptmri7t at 7.4pt"))
        XCTAssertEqual(doc.pages.first?.runs.compactMap(\.texFont), ["ptmb7t", "zptmcm7t", "ptmri7t"])
        let declaration = try XCTUnwrap(input["main.tex"])
        for slot in [#"0400"#, #"0500"#] {
            input["main.tex"] = declaration.replacingOccurrences(
                of: #"\mathchar"0441+\mathchar"0578"#, with: #"\mathchar"\#(slot)"#)
            XCTAssertThrowsError(try Baren.compile(entry: "main.tex", files: input,
                                                   fontProfile: .computerModern, engineProfile: .dvi)) {
                XCTAssertTrue(String(describing: $0).contains("Unavailable PSNFSS Times math alphabet glyph"), String(describing: $0))
            }
        }
        input["main.tex"] = declaration.replacingOccurrences(of: #"\pagestyle"#, with: #"""
        \DeclareMathAlphabet{\mathbf}{OT1}{ptm}{bx}{n}
        \DeclareMathAlphabet{\mathit}{OT1}{ptm}{m}{it}
        \pagestyle
        """#).replacingOccurrences(of: #"\mathchar"0441+\mathchar"0578"#, with: #"\mathbf{A}+\mathit{x}"#)
        let actual = try Baren.compile(entry: "main.tex", files: input, fontProfile: .computerModern, engineProfile: .dvi)
        XCTAssertEqual(actual.pages.first?.runs.compactMap(\.texFont), ["ptmb7t", "zptmcm7t", "ptmri7t"])
        input["main.tex"] = declaration
        input["ot1ptm.fd"] = input["ot1ptm.fd"]?.replacingOccurrences(of: "ptmri7t", with: "ptmr7t")
        XCTAssertThrowsError(try Baren.compile(entry: "main.tex", files: input, fontProfile: .computerModern, engineProfile: .dvi)) {
            XCTAssertTrue(String(describing: $0).contains("Unavailable PSNFSS math alphabet"), String(describing: $0))
        }
    }

    func testOrdinarySymbolAndLetterSlotsCannotBorrowTextAlphabetMetrics() throws {
        for shape in [#"{OML}{cmm}{m}{it}{<->ptmb7t}"#, #"{OMS}{cmsy}{m}{n}{<->ptmri7t}"#] {
            let main = #"""
            \documentclass{probe}\pagestyle{empty}
            \DeclareFontShape\#(shape){}
            \begin{document}$x+1$\end{document}
            """#
            let input = ["main.tex": main, "probe.cls": try XCTUnwrap(files("")["probe.cls"])]
            XCTAssertThrowsError(try Baren.compile(entry: "main.tex", files: input,
                                                   fontProfile: .computerModern, engineProfile: .pdfTeX))
            XCTAssertThrowsError(try Baren.compile(entry: "main.tex", files: input,
                                                   fontProfile: .computerModern, engineProfile: .dvi)) {
                XCTAssertTrue(String(describing: $0).contains("Unavailable PSNFSS math alphabet"), String(describing: $0))
            }
        }
    }

    func testIncompleteFamilySetCannotFallBackEvenIfDefinitionIsPresent() throws {
        var input = files("$1$")
        input["main.tex"] = input["main.tex"]?.replacingOccurrences(of: #"\DeclareSymbolFont{letters}{OML}{ztmcm}{m}{it}"#, with: "")
        XCTAssertThrowsError(try Baren.compile(entry: "main.tex", files: input, fontProfile: .computerModern, engineProfile: .dvi)) {
            XCTAssertTrue(String(describing: $0).contains("Unavailable math font for family 0"), String(describing: $0))
        }
    }

    func testLateImagesCountPhysicalMathFacesAndShareThemAcrossSizes() throws {
        let pixel = try XCTUnwrap(Data(base64Encoded:
            "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAIAAACQd1PeAAAAD0lEQVR4AQEEAPv/AAECAwAOAActojPsAAAAAElFTkSuQmCC"))
        // x and y use ptmri8r, + and = use cmr10, and 1 uses ptmr8r.
        for (formula, id) in [("xyz", 7), ("x^{y}", 7), ("x+y=z", 8), ("x^{y}+z=1", 9)] {
            let input = files(#"""
            \noindent $\#(formula)$\par\newpage
            \pdfximage{tile.png}\typeout{ID=\the\pdflastximage}
            \noindent\pdfrefximage\pdflastximage
            """#)
            let doc = try Baren.compileProject(entry: "main.tex", files: input, byteFiles: ["tile.png": pixel],
                fontProfile: .computerModern, engineProfile: .pdfTeX).document
            XCTAssertEqual(doc.messages.filter { $0.hasPrefix("ID=") }, ["ID=\(id)"], formula)
            XCTAssertEqual(doc.pages.last?.images?.count, 1)
        }
    }

    func testPhysicalPDFNamesMatchTheBoundVirtualPackets() throws {
        // Independent VF inspection using build_psnfss_math_display.recipes.
        // Digits index the physical names. A dash marks a warning packet.
        let names = ["psyr", "ptmr8r", "cmr10", "psyro", "cmmi10", "ptmri8r", "cmsy10", "rsfs10", "cmex10"]
        let packets: [(PSNFSSMath, String)] = [
            (.operators, "00000000000111111-11111111111111-1111111221211111111111111111211"
                + "1111111111111111111111111112121111111111111111111111111111111111"),
            (.letters, "3333333333333333333333333333333333333333444444444444444444444444"
                + "355555555555555555555555555444444555555555555555555555555555-344"),
            (.symbols, "6666666666666666666666666666666666666666666666606066666666610066"
                + "0777777777777777777777777776666666666666666666666-06666611116666"),
            (.largeSymbols, "8888888888888888888888888888888888888888888888888888888888888888"
                + "88888888888888880088888800888888--888888888888888888888888888888")
        ]
        for (face, row) in packets {
            XCTAssertEqual(row.count, 128)
            for (slot, digit) in row.enumerated() {
                if let index = digit.wholeNumberValue {
                    XCTAssertEqual(try face.physicalPDFName(UInt8(slot)), names[index], "\(face):\(slot)")
                } else {
                    XCTAssertThrowsError(try face.physicalPDFName(UInt8(slot)))
                }
            }
            XCTAssertThrowsError(try face.physicalPDFName(128))
        }
    }

    func testWarningPacketsNeverBecomeInventedMathGlyphs() throws {
        for (role, slots) in [(PSNFSSMath.operators, [17, 32]), (.letters, [124]), (.symbols, [113]), (.largeSymbols, [96, 97])] {
            let font = MathFont(name: role.rawValue, metrics: try role.metrics(), size: 655360)
            for slot in slots {
                XCTAssertThrowsError(try role.physicalPDFName(UInt8(slot)))
                XCTAssertThrowsError(try font.glyph(UInt8(slot), text: "X")) {
                    XCTAssertTrue(String(describing: $0).contains("Unavailable PSNFSS math glyph"))
                }
            }
        }
    }
}

#if !os(WASI)
extension PSNFSSMathTests {
    func testLocalCatalogRejectsUnknownSizeAndContents() {
        for input in [Data("{}".utf8), Data(count: PSNFSSMathDisplayCatalog.byteCount)] {
            XCTAssertThrowsError(try PSNFSSMathDisplayCatalog(data: input)) { error in
                XCTAssertTrue(String(describing: error).contains("Unexpected PSNFSS math display catalog"))
            }
        }
    }

    func testLocalCatalogChecksFaceCoverageAndSelectedInkWithoutExternalFonts() throws {
        var paths = [String?](repeating: nil, count: 256)
        paths[49] = "M0 0L1 1"
        func load(_ paths: [String?], names: Set<String> = ["zptmcm7t"]) throws -> LocalDisplayCatalog {
            let face: [String: Any] = ["id": "test", "fonts": ["test"], "paths": paths,
                                      "slots": [[String: Int]](repeating: [:], count: 256)]
            let data = try JSONSerialization.data(withJSONObject: [
                "format": "test", "notice": "test", "faces": ["zptmcm7t": face]
            ])
            return try LocalDisplayCatalog(data: data, digest: DisplayCatalogDigest.sha256(data),
                                           family: "test", format: "test", names: names, invalid: "unrecognized")
        }
        XCTAssertThrowsError(try load(Array(paths.dropLast())))
        XCTAssertThrowsError(try load(paths, names: ["zptmcm7m", "zptmcm7t"]))
        let display = try load(paths)
        let doc = try Baren.compile(entry: "main.tex", files: files("$1$"), fontProfile: .computerModern, engineProfile: .dvi)
        XCTAssertEqual(try display.displayFaces(["zptmcm7t"], in: doc).count, 1)
        XCTAssertThrowsError(try display.displayFaces(["zptmcm7m"], in: doc))
        paths[49] = ""
        XCTAssertThrowsError(try load(paths).displayFaces(["zptmcm7t"], in: doc))
    }

    func testMixedNewTXAndMathCatalogs() throws {
        let env = ProcessInfo.processInfo.environment
        guard let math = env["BAREN_TEST_PSNFSS_MATH_CATALOG"], let text = env["BAREN_TEST_NEWTX_CATALOG"] else {
            throw XCTSkip("Supply the locally generated math and text catalogs")
        }
        let mathCatalog = try PSNFSSMathDisplayCatalog(data: Data(contentsOf: URL(fileURLWithPath: math)))
        let newTX = try NewTXDisplayCatalog(data: Data(contentsOf: URL(fileURLWithPath: text)))
        let doc = try Baren.compile(entry: "main.tex", files: files("$11$"), fontProfile: .computerModern, engineProfile: .dvi)
        var page = try XCTUnwrap(doc.pages.first)
        let i = try XCTUnwrap(page.runs.firstIndex { $0.texFont == "zptmcm7t" })
        page.runs[i].texFont = "ntx-Regular-tlf-t1"
        let mixed = PageDocument(version: 1, units: "sp", producer: "test", pages: [page], inputs: [], messages: [])
        let html = try Baren.html(mixed, psnfssMath: mathCatalog, newTX: newTX)
        XCTAssertTrue(html.contains("BarenLocalzptmcm7t"))
        XCTAssertTrue(html.contains("BarenLocalntxRegulartlft1"))
        XCTAssertThrowsError(try Baren.html(mixed, psnfssMath: mathCatalog))
        XCTAssertThrowsError(try Baren.html(mixed, newTX: newTX))
    }

    func testLocalMathUsesOnlyRequestedFacesAndRejectsMissingInk() throws {
        guard let file = ProcessInfo.processInfo.environment["BAREN_TEST_PSNFSS_MATH_CATALOG"] else {
            throw XCTSkip("Supply the locally generated PSNFSS math display catalog")
        }
        let catalog = try PSNFSSMathDisplayCatalog(data: Data(contentsOf: URL(fileURLWithPath: file)))
        func compile(_ body: String) throws -> PageDocument {
            try Baren.compile(entry: "main.tex", files: files(body), fontProfile: .computerModern, engineProfile: .dvi)
        }
        let mixed = try compile(#"Text $\displaystyle\sum_{i=1}^2\alpha_i+\Omega\in\emptyset$"#)
        let html = try Baren.html(mixed, psnfssMath: catalog)
        for role in PSNFSSMath.allCases {
            XCTAssertTrue(html.contains("BarenLocal" + role.rawValue))
        }
        XCTAssertTrue(html.contains("Local conversion of PSNFSS"))
        XCTAssertEqual(try Baren.html(compile("Text"), psnfssMath: catalog), try Baren.html(compile("Text")))

        let simple = try compile("$1$")
        let limited = try Baren.html(simple, psnfssMath: catalog)
        XCTAssertTrue(limited.contains("BarenLocalzptmcm7t"))
        XCTAssertFalse(limited.contains("BarenLocalzptmcm7m"))
        var page = try XCTUnwrap(simple.pages.first)
        let index = try XCTUnwrap(page.runs.firstIndex { $0.texFont == "zptmcm7t" })
        let unavailable: [(String, UInt8?)] = [("t", nil), ("t", 17), ("t", 32), ("t", 255),
                                               ("m", 124), ("y", 113), ("v", 96), ("v", 97)]
        for (suffix, slot) in unavailable {
            page.runs[index].texFont = "zptmcm7" + suffix
            page.runs[index].texSlot = slot
            let edited = PageDocument(version: 1, units: "sp", producer: "test", pages: [page], inputs: [], messages: [])
            XCTAssertThrowsError(try Baren.html(edited, psnfssMath: catalog)) { error in
                XCTAssertTrue(String(describing: error).contains("Unavailable PSNFSS math display slot"))
            }
        }
    }
}
#endif
