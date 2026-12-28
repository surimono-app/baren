import XCTest
@testable import BarenCore

final class MathCharacterCommandTests: XCTestCase {
    private func compile(_ body: String) throws -> CompilationOutput {
        try Baren.compileProject(entry: "main.tex", files: [
            "main.tex": #"\documentclass{baren}\pagestyle{empty}\begin{document}"# + body + #"\end{document}"#
        ], fontProfile: .computerModern)
    }

    func testEscapedCharactersHaveOriginalClassAndMetrics() throws {
        let output = try compile(##"""
        \chardef\rawpercent=37
        \setbox0=\hbox{$\%\#\&\$\mathdollar\char37\rawpercent$}
        \typeout{BASE=\number\wd0/\number\ht0/\number\dp0}\box0
        """##)
        XCTAssertEqual(output.document.messages, ["BASE=3349628/491520/127430"])
        XCTAssertEqual(output.document.pages.flatMap(\.runs).map(\.text).joined(), "%#&$$%%")
    }

    private let alternateOT1Faces = [
        ("cmr", "sl", "cmsl8"), ("cmr", "sl", "cmsl9"),
        ("cmr", "sl", "cmsl10"), ("cmr", "sl", "cmsl12"),
        ("cmr", "sc", "cmcsc10"), ("cmtt", "it", "cmitt10"),
        ("cmtt", "sl", "cmsltt10")
    ]

    func testOT1MathLettersSurviveExtractionWithAndWithoutAnAccent() throws {
        for (family, shape, font) in alternateOT1Faces {
            let source = #"""
            \documentclass{baren}
            \DeclareFontFamily{OT1}{\#(family)}{}
            \DeclareFontShape{OT1}{\#(family)}{m}{\#(shape)}{<->\#(font)}{}
            \DeclareMathAlphabet{\sample}{OT1}{\#(family)}{m}{\#(shape)}
            \pagestyle{empty}\begin{document}
            $\sample{A\hat{y}z}$
            \end{document}
            """#
            let doc = try Baren.compileProject(entry: "main.tex", files: ["main.tex": source],
                                               fontProfile: .computerModern, engineProfile: .dvi).document
            let runs = doc.pages.flatMap(\.runs)
            XCTAssertEqual(runs.map(\.text).joined(), "Ay\u{302}z", font)
            XCTAssertEqual(runs.compactMap(\.texSlot), [65, 94, 121, 122], font)
            XCTAssertEqual(runs.filter { $0.texSlot != 94 }.map(\.texFont), [font, font, font], font)
        }
    }

    func testOT1MathAlphabetSlotsFollowThePhysicalDesign() throws {
        func letters(_ name: String) throws -> [String] {
            let face = try MathFont(name: name, metrics: MathFont.declaredMetrics(named: name), size: 655360)
            return [0, 11, 12, 34, 36, 60, 92, 95, 121, 127].map(face.textForAlphabetSlot)
        }
        XCTAssertEqual(try letters("cmsl10"), ["Γ", "ff", "fi", "”", "$", "¡", "“", "˙", "y", "¨"])
        XCTAssertEqual(try letters("cmcsc10"), ["Γ", "↑", "↓", "”", "$", "<", "“", "˙", "y", "¨"])
        XCTAssertEqual(try letters("cmitt10"), ["Γ", "↑", "↓", "\"", "£", "<", "\\", "_", "y", "¨"])
        XCTAssertEqual(try letters("cmsltt10"), ["Γ", "↑", "↓", "\"", "$", "<", "\\", "_", "y", "¨"])
    }

    func testOT1MathLigatureAndSubscriptKeepTheirOwnText() throws {
        func runs(_ body: String) throws -> [GlyphRun] {
            let source = #"""
            \documentclass{baren}
            \DeclareFontFamily{OT1}{cmr}{}
            \DeclareFontShape{OT1}{cmr}{m}{sl}{<->cmsl10}{}
            \DeclareMathAlphabet{\sample}{OT1}{cmr}{m}{sl}
            \pagestyle{empty}\begin{document}
            $\sample{\#(body)}$
            \end{document}
            """#
            let doc = try Baren.compileProject(entry: "main.tex", files: ["main.tex": source],
                                               fontProfile: .computerModern, engineProfile: .dvi).document
            return doc.pages.flatMap(\.runs)
        }
        let ligature = try runs("fi")
        XCTAssertEqual(ligature.map(\.text), ["fi"])
        XCTAssertEqual(ligature.map(\.texSlot), [12])
        XCTAssertEqual(ligature.map(\.xSP), [1638400])
        XCTAssertEqual(ligature.map(\.ySP), [2949120])
        XCTAssertEqual(ligature.map(\.advanceSP), [364090])
        let accented = try runs(#"\hat{y}_i"#)
        XCTAssertEqual(accented.map(\.texSlot), [94, 121, 105])
        XCTAssertEqual(accented.map(\.text), ["", "y\u{302}", "i"])
    }

    func testExtractableOT1LettersDoNotEnableLiteralOperatorQuotes() throws {
        func check(_ family: String, _ shape: String, _ rule: String) {
            let source = #"""
            \documentclass{baren}
            \DeclareFontFamily{OT1}{\#(family)}{}
            \DeclareFontShape{OT1}{\#(family)}{m}{\#(shape)}{\#(rule)}{}
            \SetSymbolFont{operators}{normal}{OT1}{\#(family)}{m}{\#(shape)}
            \pagestyle{empty}\begin{document}$``$\end{document}
            """#
            XCTAssertThrowsError(try Baren.compileProject(entry: "main.tex", files: ["main.tex": source],
                                                         fontProfile: .computerModern, engineProfile: .dvi)) { error in
                XCTAssertTrue(String(describing: error).contains("Unsupported operator encoding for literal math quotes"), rule)
            }
        }
        for (family, shape, font) in alternateOT1Faces {
            check(family, shape, "<->" + font)
        }
        // A supported text size does not establish support in either script size.
        check("cmr", "sl", "<-8>cmsl8<8->cmr10")
        check("cmr", "sl", "<-6>cmsl8<6->cmr10")
    }

    func testLiteralMathQuotesUseTheOperatorFontAndItsLigatures() throws {
        let output = try compile(#"""
        \setbox0=\hbox{$``$$-$$"$}
        \typeout{BOX=\number\wd0/\number\ht0/\number\dp0}\box0
        \setbox0=\hbox{$`$}\typeout{SINGLE=\number\wd0}\box0
        """#)
        XCTAssertEqual(output.document.messages, ["BOX=1165088/455111/54613", "SINGLE=182045"])
        let runs = output.document.pages.flatMap(\.runs)
        XCTAssertEqual(runs.map(\.texSlot), [92, 0, 34, 96])
        XCTAssertEqual(runs.map(\.texFont), ["cmr10", "cmsy10", "cmr10", "cmr10"])
        XCTAssertEqual(runs.map(\.text), ["“", "-", "”", "‘"])
    }

    func testQuoteLigatureRespectsScriptsAndExplicitFamily() throws {
        let raw = try compile(#"$``^2$ $`^2`$ $"``$"#).document
        XCTAssertEqual(raw.pages.flatMap(\.runs).map(\.texSlot), [92, 50, 96, 50, 96, 34, 92])
        let fam = try compile(#"$\fam0 ``^2$ $\fam0 `^2`$ $\fam0 "``$"#).document
        XCTAssertEqual(try raw.classicDVI(), try fam.classicDVI())
    }

    func testBundledProfileDoesNotSilentlyDropQuoteLigatures() {
        for formula in [#"$``$"#, #"$\fam0 ``$"#] {
            XCTAssertThrowsError(try Baren.compile(entry: "main.tex", files: [
                "main.tex": #"\documentclass{baren}\begin{document}"# + formula + #"\end{document}"#
            ], fontProfile: .bundled)) {
                XCTAssertTrue(String(describing: $0).contains("Literal math quotes"), "\($0)")
            }
        }
    }

    func testCustomQuoteMathCodesStillTakePrecedence() throws {
        let result = try compile(#"""
        \mathcode34="7161 \mathcode96="7162
        $"`$
        """#)
        XCTAssertEqual(result.document.pages.flatMap(\.runs).map(\.text), ["a", "b"])
    }

    func testCharacterConstantsConsultMathCodeButMathDollarDoesNot() throws {
        let output = try compile(#"""
        \chardef\rawpercent=37 \mathcode37="7161 \mathcode36="7162
        \setbox0=\hbox{$\%\char37\rawpercent\$\mathdollar$}
        \typeout{CHANGED=\number\wd0/\number\ht0/\number\dp0}\box0
        """#)
        XCTAssertEqual(output.document.messages, ["CHANGED=1694610/491520/36408"])
        XCTAssertEqual(output.document.pages.flatMap(\.runs).map(\.text).joined(), "aaa$$")
    }

    func testCharacterCommandsExpandAnActiveMathCode() throws {
        let output = try compile(#"""
        \chardef\rawA=65
        {\catcode65=13 \gdef A{b+c}}
        \mathcode65="8000
        \setbox0=\hbox{$\char65\rawA$}
        \typeout{ACTIVE=\number\wd0/\number\ht0/\number\dp0}\box0
        """#)
        XCTAssertEqual(output.document.messages, ["ACTIVE=2731718/455111/54613"])
        XCTAssertEqual(output.document.pages.flatMap(\.runs).map(\.text).joined(), "b+cb+c")
    }

    func testSavedMeaningsAndUserRedefinitionRemainIndependent() throws {
        let output = try compile(#"\let\savedpercent\% \def\%{x} $\savedpercent\%$"#)
        XCTAssertEqual(output.document.pages.flatMap(\.runs).map(\.text).joined(), "%x")
    }

    func testInvalidCharacterCodesStopBeforeRendering() throws {
        for operand in ["-1", "256", "2147483647"] {
            XCTAssertThrowsError(try compile("$\\char" + operand + "$")) { error in
                XCTAssertTrue(String(describing: error).contains("eight-bit character code"))
            }
        }
    }

    func testCircledOperatorsUseBinarySpacingAndHaveIndependentMeanings() throws {
        let output = try compile(#"""
        \noindent $a\oplus b\ominus c\otimes d\oslash e\odot f$\par
        \let\saved\oplus \def\oplus{+}
        \noindent $a\saved b\oplus c$\par
        """#)
        let runs = output.document.pages.flatMap(\.runs)
        XCTAssertEqual(runs.map(\.text).joined(), "a⊕b⊖c⊗d⊘e⊙fa⊕b+c")
        XCTAssertEqual(runs.filter { $0.texFont == "cmsy10" }.map(\.texSlot), [8, 9, 10, 11, 12, 8])
        let start = try XCTUnwrap(runs.first?.xSP)
        XCTAssertEqual(runs.prefix(5).map { $0.xSP - start }, [0, 492048, 1147406, 1574296, 2229654])
    }

    func testProtectedArrowSurvivesExpansionAndLocalReplacement() throws {
        let output = try compile(#"""
        \edef\arrows{\downarrow\Uparrow}
        \typeout{SYM=\meaning\arrows}
        \let\saved\downarrow
        {\def\downarrow{=}$a\saved b\downarrow c$}%
        $\arrows$
        """#)
        XCTAssertEqual(output.document.messages, [#"SYM=macro:->\downarrow \Uparrow "#])
        XCTAssertEqual(output.document.pages.flatMap(\.runs).map(\.text).joined(), "a↓b=c↓⇑")
    }
}
