import XCTest
@testable import BarenCore

final class MathCharacterCommandTests: XCTestCase {
    private func compile(_ body: String) throws -> CompilationOutput {
        try Baren.compileProject(entry: "main.tex", files: [
            "main.tex": #"\documentclass{baren}\pagestyle{empty}\begin{document}"# + body + #"\end{document}"#
        ], fontProfile: .computerModern)
    }

    private func formula(_ math: String, in profile: BarenEngineProfile, display: Bool = false) throws -> CompilationOutput {
        let body = display ? "A$$" + math + "$$B" : "$" + math + "$"
        let source = #"\documentclass{baren}\pagestyle{empty}\begin{document}"# + body + #"\end{document}"#
        return try Baren.compileProject(entry: "main.tex", files: ["main.tex": source],
                                        fontProfile: .computerModern, engineProfile: profile)
    }

    func testJapaneseVariableCharactersKeepTheCurrentFamilyUntilLayout() throws {
        for profile in [BarenEngineProfile.pTeX, .upTeX] {
            for character in ["A", "9", #"\char65"#, #"\chardef\q=65\relax\q"#,
                              #"\mathchar"7041"#, #"\let\q\mathchar\q"7141"#,
                              #"\mathchardef\q="7141\relax\q"#, #"\mathcode65="7041\relax A"#,
                              #"\mathchar"41^A"#, #"{\fam0 A}A"#] {
                XCTAssertThrowsError(try formula(#"\fam16 "# + character, in: profile), character) { error in
                    XCTAssertTrue(String(describing: error).contains("Unavailable math font for family 16:"), "\(error)")
                }
            }
            let fixed = #"\mathchar"0041 "#
            let actual = try formula(#"\fam16 \mathchoice{A}{\mathchar"0041}{}{}\mathcode65="41 A"#, in: profile)
            let reference = try formula(fixed + fixed, in: profile)
            XCTAssertEqual(try actual.document.classicDVI(), try reference.document.classicDVI())
            XCTAssertThrowsError(try formula(#"\fam255 \mathchoice{}{A}{}{}"#, in: profile)) { error in
                XCTAssertTrue(String(describing: error).contains("Unavailable math font for family 255:"), "\(error)")
            }
        }
    }

    func testCurrentFamilyRangeAndAccentSelection() throws {
        for profile in [BarenEngineProfile.standard, .pdfTeX, .dvi, .pTeX, .upTeX] {
            let base = #"\mathchar"0041 "#
            let accent = #"\mathaccent"705E "# + base
            let fixed = #"\mathaccent"005E "# + base
            let reference = try formula(fixed, in: profile).document.classicDVI()
            let limit = profile.isJapanese ? 256 : 16
            for family in [-1, limit] {
                let body = "\\fam\(family) " + accent
                XCTAssertEqual(try formula(body, in: profile).document.classicDVI(), reference)
            }
            let prefix = "\\fam\(limit - 1) "
            for body in [accent, #"\mathchar"7041"#] {
                XCTAssertThrowsError(try formula(prefix + body, in: profile)) { error in
                    XCTAssertTrue(String(describing: error).contains("Unavailable math font for family \(limit - 1):"), "\(error)")
                }
            }
            XCTAssertEqual(try formula(prefix + fixed, in: profile).document.classicDVI(), reference)
        }
    }


    func testExtendedFamiliesDoNotLengthenUnselectedMaterialOrFollowRemovedGlue() throws {
        let fixed = #"\mathchar"0041 "#
        let discard = String(repeating: "A", count: 3800)
        for profile in [BarenEngineProfile.pTeX, .upTeX] {
            let body = #"\fam16 \mathchoice{"# + discard + "}{" + fixed + "}{}{}"
            let reference = try formula(fixed, in: profile).document.classicDVI()
            XCTAssertEqual(try formula(body, in: profile).document.classicDVI(), reference)
            let glue = #"\fam16 \mskip1mu\ignorespaces\unskip"#
            let reset = try formula(glue + #"\fam-1 A"#, in: profile)
            XCTAssertEqual(try reset.document.classicDVI(), try formula("A", in: profile).document.classicDVI())
            XCTAssertThrowsError(try formula(glue + #"\fam255 A"#, in: profile)) { error in
                XCTAssertTrue(String(describing: error).contains("Unavailable math font for family 255:"), "\(error)")
            }
        }
    }

    func testEquationNumbersHaveIndependentCurrentFamilies() throws {
        for profile in [BarenEngineProfile.pTeX, .upTeX] {
            for tag in [#"\eqno "#, #"\leqno "#] {
                let selected = #"\fam16 \mathchar"0041 "# + tag + "A"
                let control = #"\mathchar"0041 "# + tag + "A"
                let reference = try formula(control, in: profile, display: true).document.classicDVI()
                XCTAssertEqual(try formula(selected, in: profile, display: true).document.classicDVI(), reference)
                for (body, family) in [(#"\fam16 A"# + tag + "A", 16), ("A" + tag + #"\fam255 A"#, 255)] {
                    XCTAssertThrowsError(try formula(body, in: profile, display: true)) { error in
                        XCTAssertTrue(String(describing: error).contains("Unavailable math font for family \(family):"), "\(error)")
                    }
                }
            }
        }
    }

    func testArrayCellsStartNewMathFamiliesAndRestoreTheSurroundingOne() throws {
        let grid = #"""
        \begin{array}{cc}
          \typeout{A=\the\fam}\fam1 A & \typeout{B=\the\fam}B \\
          \typeout{C=\the\fam}C & \typeout{D=\the\fam}D
        \end{array}
        """#
        for profile in [BarenEngineProfile.dvi, .pTeX, .upTeX] {
            let actual = try formula(#"\fam16 "# + grid + #"\typeout{E=\the\fam}"#, in: profile)
            XCTAssertEqual(actual.document.messages, ["A=-1", "B=-1", "C=-1", "D=-1", "E=16"])
            let reference = try formula(grid, in: profile)
            XCTAssertEqual(try actual.document.classicDVI(), try reference.document.classicDVI())
            let array = #"\begin{array}{c}\hat{x}\end{array}"#
            let bold = try formula(#"\mathbf{"# + array + "}", in: profile)
            XCTAssertEqual(try bold.document.classicDVI(), try formula(array, in: profile).document.classicDVI())
        }
    }

    func testExtendedFamilyAppliesInsideAnArrayOnlyAfterALocalAssignment() throws {
        let nested = #"\begin{array}{c}A\end{array}"#
        for profile in [BarenEngineProfile.pTeX, .upTeX] {
            let prefix = #"\begin{array}{c}\fam255 "#
            let suffix = #"\end{array}"#
            let good = try formula(prefix + nested + suffix, in: profile)
            let control = try formula(#"\begin{array}{c}"# + nested + suffix, in: profile)
            XCTAssertEqual(try good.document.classicDVI(), try control.document.classicDVI())
            for item in ["A", nested + "A", #"\frac{A}{1}"#, #"\left(A\right)"#, #"\hat{\bar{x}}"#] {
                XCTAssertThrowsError(try formula(prefix + item + suffix, in: profile), item) { error in
                    XCTAssertTrue(String(describing: error).contains("Unavailable math font for family 255:"), "\(error)")
                }
            }
        }
    }

    func testVariableAccentKeepsItsTextWhenTheMathAlphabetChanges() throws {
        for (command, face) in [("mathbf", "cmbx10"), ("mathsf", "cmss10"), ("mathit", "cmti10")] {
            let output = try formula("\\\(command){\\hat{x}}", in: .dvi)
            let runs = output.document.pages.flatMap(\.runs)
            XCTAssertEqual(runs.map(\.texFont), [face, face])
            XCTAssertEqual(runs.map(\.texSlot), [94, 120])
            XCTAssertEqual(runs.map(\.text).joined(), "x\u{0302}")
        }
        let fixed = try formula(#"\mathbf{\mathaccent"005E x}"#, in: .dvi)
        XCTAssertEqual(fixed.document.pages.flatMap(\.runs).map(\.texFont), ["cmr10", "cmbx10"])
        let nested = try formula(#"\mathbf{\hat{\bar{x}}}"#, in: .dvi)
        XCTAssertEqual(nested.document.pages.flatMap(\.runs).map(\.text).joined(), "x\u{0304}\u{0302}")
    }

    func testTypewriterAccentsPreserveCombiningTextExceptForTheUnderscore() throws {
        let doc = try formula(#"\mathtt{\hat{x}\dot{x}\tilde{x}\bar{x}}"#, in: .dvi).document
        let runs = doc.pages.flatMap(\.runs)
        XCTAssertEqual(runs.map(\.texFont), Array(repeating: "cmtt10", count: 8))
        XCTAssertEqual(runs.map(\.texSlot), [94, 120, 95, 120, 126, 120, 22, 120])
        XCTAssertEqual(runs.map(\.text).joined(), "x\u{0302}xx\u{0303}x\u{0304}")
    }

    private func accentedFraktur(_ body: String, profile: BarenEngineProfile = .dvi) throws -> PageDocument {
        let source = #"\documentclass{baren}\DeclareMathAlphabet{\markfont}{U}{euf}{m}{n}"#
            + #"\pagestyle{empty}\begin{document}"# + body + #"\end{document}"#
        return try Baren.compileProject(entry: "main.tex", files: ["main.tex": source],
                                        fontProfile: .computerModern, engineProfile: profile).document
    }

    func testMissingAccentKeepsTheOriginalNucleusAndScripts() throws {
        for profile in [BarenEngineProfile.dvi, .pTeX, .upTeX] {
            for pair in [(#"$\markfont{\bar{g}}_2^3$"#, #"$\markfont{g}_2^3$"#),
                         (#"$\frac{\markfont{\bar{g}}}{x}$"#, #"$\frac{\markfont{g}}{x}$"#)] {
                let actual = try accentedFraktur(pair.0, profile: profile)
                let expected = try accentedFraktur(pair.1, profile: profile)
                XCTAssertEqual(try actual.classicDVI(), try expected.classicDVI())
                XCTAssertEqual(actual.messages.count, 1)
                XCTAssertTrue(actual.messages.first?.contains("Missing math accent in eufm") == true)
                XCTAssertEqual(actual.pages.flatMap(\.runs).map(\.text), expected.pages.flatMap(\.runs).map(\.text))
            }
        }
    }

    func testMissingAccentReportsOnlySelectedOccurrences() throws {
        let lost = #"\markfont{\bar{g}}"#
        let twice = try accentedFraktur("$" + lost + "+" + lost + "$")
        XCTAssertEqual(twice.messages.count, 2)
        let unused = try accentedFraktur(#"$\mathchoice{\#(lost)}{x}{x}{x}$"#)
        XCTAssertTrue(unused.messages.isEmpty)
        XCTAssertEqual(unused.pages.flatMap(\.runs).map(\.text), ["x"])
    }

    func testMissingAccentUsesTheTracingValueAtConversion() throws {
        let inline = #"$\markfont{\bar{g}}$"#
        XCTAssertTrue(try accentedFraktur(#"\tracinglostchars=0 "# + inline).messages.isEmpty)
        XCTAssertEqual(try accentedFraktur(#"$ {\tracinglostchars=0 \markfont{\bar{g}}}$"#).messages.count, 1)
        XCTAssertEqual(try accentedFraktur(#"$$y\eqno\tracinglostchars=1 \markfont{\bar{g}}$$"#).messages.count, 1)
        for body in [#"\tracinglostchars=3 "# + inline, #"$$y\eqno\tracinglostchars=3 \markfont{\bar{g}}$$"#] {
            XCTAssertThrowsError(try accentedFraktur(body)) { error in
                XCTAssertTrue(String(describing: error).contains("Missing math accent in eufm10"))
            }
        }
    }

    func testMissingAccentIsReportedWhenANestedListIsBuilt() throws {
        let math = #"$\markfont{\bar{g}}$"#
        let box = #"\vbox{\hsize=90pt\noindent \#(math)\par}"#
        for source in [
            #"\setbox4=\#(box)\noindent\copy4\box4"#,
            #"\setbox4=\#(box)\noindent Text."#,
            #"\vtop{\hsize=90pt\noindent \#(math)\par}"#,
            #"\vbox{\hsize=90pt\noindent \#(box)\par}"#,
            #"\vbox{\hsize=90pt\noindent $$\markfont{\bar{g}}$$\par}"#,
            #"\vbox{\hsize=90pt\noindent $$y\eqno \markfont{\bar{g}}$$\par}"#,
            #"\twocolumn[\noindent \#(math)\par]\noindent Text."#,
            #"\twocolumn[\noindent \#(box)\par]\noindent Text."#
        ] {
            let doc = try accentedFraktur(source)
            XCTAssertEqual(doc.messages.filter { $0.hasPrefix("Missing math accent in eufm") }.count, 1, source)
        }
        let silent = try accentedFraktur(#"\tracinglostchars=0 \#(box)"#)
        XCTAssertFalse(silent.messages.contains { $0.hasPrefix("Missing math accent") })
    }

    func testMissingAccentsInAFloatAreRecordedOnceEach() throws {
        let markup = #"""
        \documentclass{baren}
        \DeclareMathAlphabet{\markfont}{U}{euf}{m}{n}
        \def\normalsize{\fontsize{10pt}{12pt}\selectfont}\normalsize\MakeRobust\normalsize
        \paperwidth=8.5in\paperheight=11in
        \textwidth=345pt\textheight=550pt\oddsidemargin=62pt\evensidemargin=62pt
        \topmargin=16pt\headheight=12pt\headsep=25pt\footskip=30pt\columnsep=10pt
        \parskip=0pt plus1pt\parindent=15pt\maxdepth=5pt
        \onecolumn\raggedbottom
        \makeatletter\newcounter{figure}\def\ftype@figure{1}\def\fps@figure{tbp}
        \newenvironment{figure}{\@float{figure}}{\end@float}\makeatother
        \pagestyle{empty}\begin{document}
        \begin{figure}[ht]\noindent $\markfont{\bar{g}}$
        \vbox{\hsize=90pt\noindent $\markfont{\bar{g}}$\par}\par\end{figure}
        \noindent Text.\end{document}
        """#
        let product = try Baren.compileProject(entry: "main.tex", files: ["main.tex": markup],
                                               fontProfile: .computerModern, engineProfile: .dvi)
        let warnings = product.document.messages.filter { $0.hasPrefix("Missing math accent in eufm") }
        XCTAssertEqual(warnings.count, 2)
    }

    func testMissingAccentWarningsHaveAnIndependentBound() throws {
        let lost = #"\markfont{\bar{g}}"#
        let atom = "$" + lost + "$ "
        let limit = String(repeating: atom, count: 100)
        for (body, overflow) in [
            (limit, false), (limit + atom + atom, true),
            (limit + #"\vbox{\hsize=90pt\noindent \#(atom)\par}"#, true),
            ("$" + String(repeating: lost, count: 101) + "$", true)
        ] {
            let messages = try accentedFraktur(body).messages
            XCTAssertEqual(messages.filter { $0.hasPrefix("Missing math accent in eufm") }.count, 100)
            XCTAssertEqual(messages.filter { $0 == "Further missing math accent warnings suppressed" }.count,
                           overflow ? 1 : 0)
        }
    }

    func testRecoveredCharacterKeepsItsInlineEdgesAndWidowClassification() throws {
        var parameters = MathParameters(usesComputerModern: true)
        parameters.familyFaces[4] = "U/euf/m/n"
        let metrics = try XCTUnwrap(MathFont.catalog.get()["cmr10"])
        for (body, exposed) in [
            (#"\mathaccent"0416 g"#, true), (#"{\mathaccent"0416 g}"#, true),
            (#"\mathaccent"0016 g"#, false)
        ] {
            let breaks = InlineMathBreaks(parameters: parameters)
            _ = try DisplayMath.convert(body, sizeSP: 655360, metrics: metrics, presentation: .inline,
                                        parameters: parameters, collectInlineGlue: false, breaks: breaks,
                                        notices: MathAccentNotices())
            XCTAssertEqual(breaks.singleCharacter, exposed, body)
            XCTAssertEqual(breaks.marginEdges?.left, exposed, body)
            XCTAssertEqual(breaks.marginEdges?.right, exposed, body)
        }
    }

    func testVariableAccentUsesTheSelectedOT1SlotMap() throws {
        for (family, file, dot) in [("lmtt", "rm-lmtt10", false), ("lmvtt", "rm-lmvtt10", true),
                                    ("lmr", "rm-lmr10", true), ("lmr", "rm-lmcsc10", true)] {
            let setup = #"\documentclass{baren}\DeclareFontFamily{OT1}{\#(family)}{}"#
                + #"\DeclareFontShape{OT1}{\#(family)}{m}{n}{<->\#(file)}{}"#
                + #"\DeclareMathAlphabet{\accentfont}{OT1}{\#(family)}{m}{n}"#
                + #"\pagestyle{empty}\begin{document}"#
            for (slot, text) in [(94, "a\u{0302}"), (95, dot ? "a\u{0307}" : "a"), (127, "a\u{0308}")] {
                let code = String(0x7000 + slot, radix: 16, uppercase: true)
                let source = setup + #"$\accentfont{\mathaccent"\#(code) a}$\end{document}"#
                let doc = try Baren.compileProject(entry: "main.tex", files: ["main.tex": source],
                                                   fontProfile: .computerModern, engineProfile: .dvi).document
                let glyphs = doc.pages.flatMap(\.runs)
                XCTAssertEqual(glyphs.map(\.text).joined(), text, file)
                XCTAssertTrue(glyphs.contains { $0.texFont == file && $0.texSlot == UInt8(slot) }, file)
            }
        }
    }

    func testOutputBoxPreservesAccentWarningsEvenWhenTheBoxIsDiscarded() throws {
        for ship in [#"\shipout\box255"#, #"\shipout\vbox{\box255\copy4\box4}"#] {
            let source = #"""
            \documentclass{baren}\DeclareMathAlphabet{\markfont}{U}{euf}{m}{n}
            \pagestyle{empty}\newtoks\SavedOutput\SavedOutput=\output
            \output{\setbox4=\vbox{\hsize=90pt\noindent $\markfont{\bar{g}}$\par}\#(ship)}
            \begin{document}\noindent A\newpage\output\SavedOutput\end{document}
            """#
            let result = try Baren.compileProject(entry: "main.tex", files: ["main.tex": source],
                                                  fontProfile: .computerModern, engineProfile: .dvi)
            let warnings = result.document.messages.filter { $0.hasPrefix("Missing math accent in eufm") }
            XCTAssertEqual(warnings.count, 1, ship)
        }
    }

    func testArrayCapturesTracingAtEachCellBoundary() throws {
        let miss = #"\markfont{\bar{g}}"#
        let cells = #"\begin{array}{cc}\#(miss)\tracinglostchars=0 &\#(miss)\\\#(miss)&\tracinglostchars=0 \#(miss)\end{array}"#
        let doc = try accentedFraktur("$" + cells + "$")
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("Missing math accent in eufm") }.count, 2)
        let nested = #"\begin{array}{c}\tracinglostchars=0 \begin{array}{c}\#(miss)\end{array}\end{array}"#
        let tagged = try accentedFraktur(#"$$y\eqno\#(nested)$$"#)
        XCTAssertTrue(tagged.messages.isEmpty)
        XCTAssertThrowsError(try accentedFraktur(#"$\begin{array}{c}\#(miss)\tracinglostchars=3 \end{array}$"#)) {
            XCTAssertTrue(String(describing: $0).contains("Missing math accent in eufm"))
        }
    }

    func testArrayCellIsBuiltBeforeTheOuterChoiceIsSelected() throws {
        let tag = #"\begin{array}{c}\markfont{\bar{g}}\end{array}"#
        let doc = try accentedFraktur(#"$\mathchoice{\#(tag)}{x}{x}{x}$"#)
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("Missing math accent in eufm") }.count, 1)
        XCTAssertFalse(doc.pages.flatMap(\.runs).contains { $0.texFont?.hasPrefix("eufm") == true })
    }

    func testMissingAccentInGroupRetainsTheExposedCharacter() throws {
        var parameters = MathParameters(usesComputerModern: true)
        parameters.familyFaces[4] = "U/euf/m/n"
        let metrics = try XCTUnwrap(MathFont.catalog.get()["cmr10"])
        for stem in [#"{A\mathaccent"0416 g}"#, #"{\mathaccent"0416 gA}"#, #"{}^{\mathaccent"0416 g}"#] {
            let breaks = InlineMathBreaks(parameters: parameters)
            let result = try DisplayMath.convert(stem, sizeSP: 655360, metrics: metrics, presentation: .inline,
                                                 parameters: parameters, collectInlineGlue: false, breaks: breaks,
                                                 notices: MathAccentNotices())
            if stem.hasPrefix("{}") {
                XCTAssertTrue(result.loneScript)
            } else {
                XCTAssertEqual(breaks.marginEdges?.left, true)
                XCTAssertEqual(breaks.marginEdges?.right, true)
                XCTAssertFalse(breaks.singleCharacter)
            }
        }
    }

    func testMissingAccentWithoutADiagnosticSinkStillFails() throws {
        var parameters = MathParameters(usesComputerModern: true)
        parameters.familyFaces[4] = "U/euf/m/n"
        let metrics = try XCTUnwrap(MathFont.catalog.get()["cmr10"])
        XCTAssertThrowsError(try DisplayMath.typeset(#"\mathaccent"0416 g"#, sizeSP: 655360,
                                                      metrics: metrics, parameters: parameters)) {
            XCTAssertTrue(String(describing: $0).contains("Missing math accent in eufm"))
        }
    }


    func testMissingAccentRetainsTheEdgesOfItsEntireNucleus() throws {
        var parameters = MathParameters(usesComputerModern: true)
        parameters.familyFaces[4] = "U/euf/m/n"
        let metrics = try XCTUnwrap(MathFont.catalog.get()["cmr10"])
        let missing = #"\mathaccent"0416 "#
        for stem in [missing + "{gA}", missing + "{" + missing + "g}",
                     #"\mathrel{"# + missing + "g}", #"\mathop{"# + missing + #"g}\nolimits"#] {
            let breaks = InlineMathBreaks(parameters: parameters)
            _ = try DisplayMath.convert(stem, sizeSP: 655360, metrics: metrics, presentation: .inline,
                                        parameters: parameters, collectInlineGlue: false, breaks: breaks,
                                        notices: MathAccentNotices())
            XCTAssertEqual(breaks.marginEdges?.left, true, stem)
            XCTAssertEqual(breaks.marginEdges?.right, true, stem)
        }
    }

    func testUnselectedMathArraysDoNotRequireTheRenderer() throws {
        for body in [#"\leaders\hbox{.}\hskip10pt"#, #"\markfont{\mathchar"7016}"#] {
            let cell = #"\begin{array}{c}"# + body + #"\end{array}"#
            for unused in [cell, #"\begin{array}{c}"# + cell + #"\end{array}"#] {
                let doc = try accentedFraktur(#"$\mathchoice{"# + unused + "}{x}{y}{z}$")
                XCTAssertEqual(doc.pages.flatMap(\.runs).map(\.text).joined(), "x")
                XCTAssertThrowsError(try accentedFraktur(#"$\mathchoice{x}{"# + unused + "}{y}{z}$"))
            }
        }
    }

    func testDeferredRenderingErrorDoesNotHideARequiredArrayDiagnostic() throws {
        let prefix = #"$\mathchoice{\begin{array}{cc}\leaders\hbox{.}\hskip10pt &"#
        let suffix = #"\end{array}}{x}{y}{z}$"#
        let missing = #"\markfont{\bar{g}}"#
        let doc = try accentedFraktur(prefix + missing + suffix)
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("Missing math accent in eufm") }.count, 1)
        for (problem, message) in [(#"\tracinglostchars=3 "# + missing, "Missing math accent in eufm"),
                                   (#"\mathaccent"0F16 g"#, "Unavailable math font")] {
            XCTAssertThrowsError(try accentedFraktur(prefix + problem + suffix)) {
                XCTAssertTrue(String(describing: $0).contains(message), String(describing: $0))
            }
        }
    }

    func testEulerFrakturCircumflexRetainsItsAccentText() throws {
        let doc = try accentedFraktur(#"$\markfont{\hat{g}\ddot{g}}$"#)
        let runs = doc.pages.flatMap(\.runs)
        XCTAssertEqual(runs.map(\.text).joined(), "g\u{0302}g")
        XCTAssertEqual(runs.compactMap(\.texSlot), [94, 103, 127, 103])
        XCTAssertTrue(runs.allSatisfy { $0.texFont == "eufm10" })
    }

    func testRadicalsAndDelimitersDoNotDuplicateLostAccentDiagnostics() throws {
        for formula in [#"\sqrt{X}"#, #"\left(X\right)"#, #"\left(\sqrt{X}\right)"#] {
            let body = formula.replacingOccurrences(of: "X", with: #"\markfont{\bar{g}}"#)
            let doc = try accentedFraktur("$" + body + "$")
            XCTAssertEqual(doc.messages.filter { $0.hasPrefix("Missing math accent in eufm") }.count, 1)
        }
    }

    func testArrayDefersAnUnsupportedFaceButNotAnUndefinedFamily() throws {
        var parameters = MathParameters(usesComputerModern: true)
        parameters.arrayFormats = [MathArrayFormat(columns: ["c"], boundaries: [.init(), .init()])]
        let metrics = try XCTUnwrap(MathFont.catalog.get()["cmr10"])
        func inline(_ body: String) throws -> String {
            let result = try DisplayMath.convert(body, sizeSP: 655360, metrics: metrics, presentation: .inline,
                                                 parameters: parameters, collectInlineGlue: false, breaks: nil)
            return result.box.runs.map(\.text).joined()
        }
        let cell = #"\barenarray 0 \mathchar 1089 \barenend "#
        let unused = #"\mathchoice{\#(cell)}{x}{y}{z}"#
        XCTAssertThrowsError(try inline(unused)) {
            XCTAssertTrue(String(describing: $0).contains("family 4: undefined"))
        }
        for (face, reason) in [("U/rsfs/m/n", "family 4: U/rsfs/m/n"), ("U/bbm/m/n", "Unavailable BBM math size")] {
            parameters.familyFaces[4] = face
            parameters.requestedFontSizeSP = 11 * 65536
            XCTAssertEqual(try inline(unused), "x")
            XCTAssertThrowsError(try inline(#"\mathchoice{x}{\#(cell)}{y}{z}"#)) {
                XCTAssertTrue(String(describing: $0).contains(reason), "\($0)")
            }
        }
    }

    func testArrayChecksLaterNoadsOfTheSameUnrenderableCell() throws {
        let leader = #"\leaders\hbox{.}\hskip10pt "#
        let glyph = #"\markfont{\mathchar"7016}"#
        let nested = #"\begin{array}{c}\#(leader)\end{array}"#
        let missing = #"\markfont{\bar{g}}"#
        for first in [leader, glyph, nested, "z_{" + nested + "}"] {
            let prefix = #"$\mathchoice{\begin{array}{c}"# + first
            let suffix = #"\end{array}}{x}{y}{z}$"#
            let doc = try accentedFraktur(prefix + missing + suffix)
            XCTAssertEqual(doc.pages.flatMap(\.runs).map(\.text).joined(), "x", first)
            XCTAssertEqual(doc.messages.filter { $0.hasPrefix("Missing math accent in eufm") }.count, 1, first)
            for (problem, message) in [(#"\tracinglostchars=3 "# + missing, "Missing math accent in eufm"),
                                       (#"\mathaccent"0F16 g"#, "family 15: undefined")] {
                XCTAssertThrowsError(try accentedFraktur(prefix + problem + suffix)) {
                    XCTAssertTrue(String(describing: $0).contains(message), "\(first): \($0)")
                }
            }
        }
    }

    func testRecoveredGlyphNeedsASingleCharacterFieldForJapaneseWidowHandling() throws {
        var parameters = MathParameters(usesComputerModern: true)
        parameters.familyFaces[4] = "U/euf/m/n"
        let metrics = try XCTUnwrap(MathFont.catalog.get()["cmr10"])
        let missing = #"\mathaccent"0416 g"#
        for (body, exposed) in [
            (#"\mathchoice{}{\#(missing)}{}{}"#, true),
            (#"\mathchoice{}{\#(missing)A}{}{}"#, false),
            (#"\mathchoice{}{A\#(missing)}{}{}"#, false),
            (#"\mathaccent"0416 {\#(missing)}"#, false)
        ] {
            let breaks = InlineMathBreaks(parameters: parameters)
            _ = try DisplayMath.convert(body, sizeSP: 655360, metrics: metrics, presentation: .inline,
                                        parameters: parameters, collectInlineGlue: false, breaks: breaks,
                                        notices: MathAccentNotices())
            XCTAssertEqual(breaks.singleCharacter, exposed, body)
            XCTAssertEqual(breaks.marginEdges?.left, true, body)
            XCTAssertEqual(breaks.marginEdges?.right, true, body)
        }
    }

    func testAnUnavailableDeclaredMetricOnlyBlocksTheSelectedArray() throws {
        let header = #"""
        \documentclass{baren}
        \DeclareFontFamily{OT1}{phv}{}
        \DeclareFontShape{OT1}{phv}{m}{n}{<->phvr7t}{}
        \DeclareMathAlphabet{\sample}{OT1}{phv}{m}{n}
        \pagestyle{empty}\begin{document}
        """#
        func typeset(_ content: String, selected: Bool) throws -> String {
            let cell = #"\begin{array}{c}\#(content)\end{array}"#
            let math = selected ? #"\mathchoice{x}{\#(cell)}{y}{z}"# : #"\mathchoice{\#(cell)}{x}{y}{z}"#
            let source = header + "$" + math + #"$\end{document}"#
            let doc = try Baren.compileProject(entry: "main.tex", files: ["main.tex": source],
                                               fontProfile: .computerModern, engineProfile: .dvi).document
            return doc.pages.flatMap(\.runs).map(\.text).joined()
        }
        // An accent over a fixed-family symbol uses the declared
        // VF. An ordinary letter still needs a supported math alphabet.
        let supported = #"\sample{\hat{\alpha}}"#
        XCTAssertEqual(try typeset(supported, selected: false), "x")
        XCTAssertEqual(try typeset(supported, selected: true), "α\u{0302}")
        for expression in [#"\sample{AB}"#, #"\sample{\hat{A}}"#, #"\sample{A}_0"#] {
            XCTAssertEqual(try typeset(expression, selected: false), "x")
            XCTAssertThrowsError(try typeset(expression, selected: true)) {
                XCTAssertTrue(String(describing: $0).contains("phvr7t"), "\($0)")
            }
        }
        for more in [#"\sample{A}\mathaccent"0F16 g"#, #"\sample{\hat{\mathaccent"0F16 g}}"#] {
            XCTAssertThrowsError(try typeset(more, selected: false)) {
                XCTAssertTrue(String(describing: $0).contains("family 15: undefined"), "\($0)")
            }
        }
    }

    func testArrayChecksExtensionFontUsesWithoutDiscardingLimits() throws {
        var parameters = MathParameters(usesComputerModern: true)
        parameters.arrayFormats = [MathArrayFormat(columns: ["c"], boundaries: [.init(), .init()])]
        parameters.familyFaces[3] = "OMX/probe/m/n"
        let metrics = try XCTUnwrap(MathFont.catalog.get()["cmr10"])
        func inline(_ expression: String, selected: Bool = false) throws -> String {
            let cell = #"\barenarray 0 \#(expression) \barenend "#
            let body = selected ? #"\mathchoice{x}{\#(cell)}{y}{z}"# : #"\mathchoice{\#(cell)}{x}{y}{z}"#
            let result = try DisplayMath.convert(body, sizeSP: 655360, metrics: metrics, presentation: .inline,
                                                 parameters: parameters, collectInlineGlue: false, breaks: nil)
            return result.box.runs.map(\.text).joined()
        }
        for name in [nil, "foo10", "cmunknown"] as [String?] {
            if let name {
                let face = NFSSPhysicalFont(name: name, sizeSP: 655360, hyphen: 45, skew: nil)
                parameters.declaredFonts["OMX/probe/m/n"] = NFSSMathFonts(text: face, script: face, scriptscript: face)
            }
            for item in [#"\sum"#, #"\mathchar 4944"#, #"\mathop{A}\limits_i^j"#,
                         #"\frac{a}{b}"#, #"\sqrt{x}"#, #"\overline{x}"#, "x_1^2"] {
                XCTAssertEqual(try inline(item), "x", item)
                XCTAssertThrowsError(try inline(item, selected: true)) {
                    XCTAssertTrue(String(describing: $0).contains(name ?? "OMX/probe/m/n"), "\($0)")
                }
            }
            for bad in [#"\sum\limits_{\mathaccent"0F16 g}"#, #"\sqrt{x}\mathaccent"0F16 g"#] {
                XCTAssertThrowsError(try inline(bad)) {
                    XCTAssertTrue(String(describing: $0).contains("family 15: undefined"), "\($0)")
                }
            }
        }
        // A readable TFM without the required extension parameters is
        // different from an unavailable renderer.
        let roman = NFSSPhysicalFont(name: "cmr10", sizeSP: 655360, hyphen: 45, skew: nil)
        parameters.declaredFonts["OMX/probe/m/n"] = NFSSMathFonts(text: roman, script: roman, scriptscript: roman)
        XCTAssertThrowsError(try inline(#"\frac{a}{b}"#)) {
            XCTAssertTrue(String(describing: $0).contains("no default rule thickness"), "\($0)")
        }
    }

    func testAdditionalOT1AccentDesignsKeepTheirOwnDotSlot() throws {
        for (family, shape, file, dot) in [
            ("cmr", "sl", "cmsl8", true), ("cmr", "sl", "cmsl9", true),
            ("cmr", "sl", "cmsl10", true), ("cmr", "sl", "cmsl12", true),
            ("cmr", "sc", "cmcsc10", true), ("cmtt", "it", "cmitt10", false),
            ("cmtt", "sl", "cmsltt10", false)
        ] {
            let desc = #"{OT1}{\#(family)}{m}{\#(shape)}"#
            let header = #"\documentclass{baren}\DeclareFontFamily{OT1}{\#(family)}{}"#
                + #"\DeclareFontShape\#(desc){<->\#(file)}{}\DeclareMathAlphabet{\sample}\#(desc)"#
            let source = header + #"\pagestyle{empty}\begin{document}$\sample{\hat{\alpha}\dot{\alpha}}$\end{document}"#
            let doc = try Baren.compileProject(entry: "main.tex", files: ["main.tex": source],
                                               fontProfile: .computerModern, engineProfile: .dvi).document
            let runs = doc.pages.flatMap(\.runs)
            XCTAssertEqual(runs.map(\.text).joined(), "α\u{302}α" + (dot ? "\u{307}" : ""), file)
            XCTAssertEqual(runs.filter { $0.texFont == file }.compactMap(\.texSlot), [94, 95], file)
        }
    }

    func testVariableAccentsUseTheDeclaredOT1DesignUnderAnotherFamilyName() throws {
        for engine in [BarenEngineProfile.pTeX, .upTeX, .dvi] {
            for (file, last) in [("cmsl10", "\u{307}"), ("cmitt10", ""), ("cmr5", "\u{307}")] {
                let source = #"""
                \documentclass{baren}
                \DeclareFontFamily{OT1}{samplefamily}{}
                \DeclareFontShape{OT1}{samplefamily}{m}{n}{<->\#(file)}{}
                \DeclareMathAlphabet{\sample}{OT1}{samplefamily}{m}{n}
                \pagestyle{empty}\begin{document}
                $\sample{\hat{\alpha}\scriptstyle\hat{\alpha}\scriptscriptstyle\dot{\alpha}}$
                \end{document}
                """#
                let doc = try Baren.compileProject(entry: "main.tex", files: ["main.tex": source],
                                                   fontProfile: .computerModern, engineProfile: engine).document
                let runs = doc.pages.flatMap(\.runs)
                XCTAssertEqual(runs.map(\.text).joined(), "α\u{302}α\u{302}α" + last, file)
                XCTAssertEqual(runs.filter { $0.texFont == file }.compactMap(\.texSlot), [94, 94, 95], file)
            }
        }
    }

    func testVariableAccentsDoNotGuessTheFontBehindAnUnknownOrModifiedDeclaration() throws {
        for (setup, rule, adjustment, extra) in [
            ("", "<->cmunknown", "", ""),
            (#"\relax"#, "<->cmr10", "", ""),
            ("", "<->cmr10", #"\relax"#, ""),
            ("", "<->cmr10", "", #"\expandafter\def\csname <->cmr10\endcsname{\relax}"#)
        ] {
            let source = #"""
            \documentclass{baren}
            \DeclareFontFamily{OT1}{samplefamily}{\#(setup)}
            \DeclareFontShape{OT1}{samplefamily}{m}{n}{\#(rule)}{\#(adjustment)}
            \DeclareMathAlphabet{\sample}{OT1}{samplefamily}{m}{n}
            \#(extra)\pagestyle{empty}\begin{document}
            $\sample{\hat{\alpha}}$
            \end{document}
            """#
            XCTAssertThrowsError(try Baren.compileProject(entry: "main.tex", files: ["main.tex": source],
                                                         fontProfile: .computerModern, engineProfile: .upTeX)) { error in
                XCTAssertTrue(String(describing: error).contains("Unavailable math font for family 4"), "\(error)")
            }
        }
    }

    func testOperatorFamilyUsesTheSelectedDesignInAllThreeMathSizes() throws {
        func runs(_ rule: String, _ body: String) throws -> [GlyphRun] {
            let source = #"""
            \documentclass{baren}
            \DeclareFontFamily{OT1}{cmr}{}
            \DeclareFontShape{OT1}{cmr}{m}{sl}{\#(rule)}{}
            \SetSymbolFont{operators}{normal}{OT1}{cmr}{m}{sl}
            \pagestyle{empty}\begin{document}$\#(body)$\end{document}
            """#
            let doc = try Baren.compileProject(entry: "main.tex", files: ["main.tex": source],
                                               fontProfile: .computerModern, engineProfile: .dvi).document
            return doc.pages.flatMap(\.runs)
        }
        let quotes = try runs("<->cmr10", "``")
        XCTAssertEqual(quotes.compactMap(\.texFont), ["cmr10"])
        XCTAssertEqual(quotes.compactMap(\.texSlot), [92])
        for (rule, fonts) in [
            ("<-8>cmsl8<8->cmr10", ["cmr10", "cmsl8", "cmsl8"]),
            ("<-6>cmsl8<6->cmr10", ["cmr10", "cmr10", "cmsl8"])
        ] {
            let digits = try runs(rule, "1^{2^{3}}")
            XCTAssertEqual(digits.compactMap(\.texFont), fonts, rule)
            XCTAssertEqual(digits.compactMap(\.texSlot), [49, 50, 51], rule)
            XCTAssertEqual(digits.map(\.sizeSP), [655360, 458752, 327680], rule)
        }
    }

    func testIgnoredArrayDelimiterIsNotARequiredCharacter() throws {
        let left = #"\left\delimiter"0F28F28 x\right."#
        for body in [left, #"\left.x\right\delimiter"0F28F28 "#, #"\radical"F28F28 x"#,
                     #"x\overwithdelims\delimiter"0F28F28 . y"#, #"x\abovewithdelims.\delimiter"0F28F28 1pt y"#] {
            let output = try compile(#"$\mathchoice{\begin{array}{c}\#(body)\end{array}}{x}{y}{z}$"#)
            XCTAssertEqual(output.document.pages.flatMap(\.runs).map(\.text).joined(), "x", body)
        }
        // Outside a delimiter search this is a character noad. A later
        // required family in the same cell must still diagnose the error.
        for body in [#"\delimiter"0F28F28 "#, left + #"\mathaccent"0F16 g"#] {
            XCTAssertThrowsError(try compile(#"$\mathchoice{\begin{array}{c}\#(body)\end{array}}{x}{y}{z}$"#)) {
                XCTAssertTrue(String(describing: $0).contains("family 15: undefined"), "\($0)")
            }
        }
    }

    func testDeferredArrayRulesDoNotSuppressCellDiagnostics() throws {
        // 33 rows of 1024 rules exceed the paint limit. Building the
        // cells has a diagnostic effect even if we never paint the array.
        let rows = String(repeating: #"x\\"#, count: 32)
        let last = #"\markfont{\bar{g}}"#
        func expression(_ tail: String) -> String {
            #"\begin{array}{*{8}{*{128}{|}}c}\#(rows)\#(tail)\end{array}"#
        }
        let array = expression(last)
        let doc = try accentedFraktur(#"$\mathchoice{\#(array)}{x}{y}{z}$"#)
        XCTAssertEqual(doc.pages.flatMap(\.runs).map(\.text).joined(), "x")
        XCTAssertEqual(doc.messages.filter { $0.contains("Missing math accent") }.count, 1)
        XCTAssertThrowsError(try accentedFraktur(#"$\mathchoice{x}{\#(array)}{y}{z}$"#)) {
            XCTAssertTrue(String(describing: $0).contains("Array exceeds 32768 painted rules"), "\($0)")
        }
        let fatal = expression(#"\tracinglostchars=3 "# + last)
        XCTAssertThrowsError(try accentedFraktur(#"$\mathchoice{\#(fatal)}{x}{y}{z}$"#)) {
            XCTAssertTrue(String(describing: $0).contains("Missing math accent"), "\($0)")
        }
    }

    func testAccentRecoveryTracksStyleSplicedByNestedChoices() throws {
        var parameters = MathParameters(usesComputerModern: true)
        parameters.familyFaces[4] = "T1/probe/m/n"
        let text = NFSSPhysicalFont(name: "ecrm1000", sizeSP: 655360, hyphen: 45, skew: nil)
        let script = NFSSPhysicalFont(name: "cmr7", sizeSP: 458752, hyphen: 45, skew: nil)
        parameters.declaredFonts["T1/probe/m/n"] = NFSSMathFonts(text: text, script: script, scriptscript: script)
        let metrics = try XCTUnwrap(MathFont.catalog.get()["cmr10"])
        let layout = MathLayout(baseSize: 655360, metrics: metrics, parameters: parameters)
        let accent = MathItem.accent(MathAccent(4, 193, ""), .glyph(103))
        XCTAssertTrue(try layout.font(family: 4, style: .text).hasAccent(193))
        XCTAssertFalse(try layout.font(family: 4, style: .script).hasAccent(193))
        let change = MathItem.choice([[], [.style(.script)], [.style(.text)], []])
        let nested = MathItem.choice([[], [change], [change], []])
        let group = MathItem.group([nested, accent])
        XCTAssertNotNil(try layout.recoveredAccentCharacter(group, style: .text))
        XCTAssertNil(try layout.recoveredAccentCharacter(group, style: .script))
        let local = MathItem.group([.group([change]), accent])
        XCTAssertNil(try layout.recoveredAccentCharacter(local, style: .text))
    }

    private let fieldClass = #"""
    \def\normalsize{\fontsize{10pt}{12pt}\selectfont}\normalsize\MakeRobust\normalsize
    \paperwidth=8.5in\paperheight=11in
    \textwidth=345pt\textheight=550pt\oddsidemargin=62pt\evensidemargin=62pt
    \topmargin=16pt\headheight=12pt\headsep=25pt\footskip=30pt\columnsep=10pt
    \parskip=0pt plus1pt\parindent=15pt\maxdepth=5pt
    \onecolumn\raggedbottom\pagestyle{plain}
    """#

    func testMissingAccentsInLiveFieldsAreReportedOncePerOccurrence() throws {
        func fields(_ level: Int) throws -> PageDocument {
            let source = #"""
            \documentclass{probe}\makeatletter
            \DeclareMathAlphabet{\markfont}{U}{euf}{m}{n}
            \begin{document}
            \def\markletter{$\tracinglostchars=\#(level) \markfont{\bar{g}}$}
            \def\@oddhead{A\hbox{\markletter}\hfil}
            \def\@oddfoot{B\markletter\hfil}
            X\markletter\newpage Y\markletter
            \end{document}
            """#
            return try Baren.compileProject(entry: "main.tex", files: ["main.tex": source, "probe.cls": fieldClass],
                                            maxPasses: 1, fontProfile: .computerModern).document
        }
        let doc = try fields(1)
        XCTAssertEqual(doc.pages.map { $0.runs.map(\.text).joined() }, ["AgXgBg", "AgYgBg"])
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("Missing math accent in eufm10") }.count, 6)
        XCTAssertFalse(try fields(0).messages.contains { $0.contains("Missing math accent") })
    }

    func testPendingArrayStopsAddingPaintButStillInspectsLaterItems() throws {
        let metrics = try XCTUnwrap(MathFont.catalog.get()["cmr10"])
        let layout = MathLayout(baseSize: 655360, metrics: metrics, parameters: .init(usesComputerModern: true))
        var full = MathBox()
        full.paintOrder = Array(repeating: DVIColorSpecial.set(0).paintStep, count: 32768)
        let box = MathItem.packed(full, centeredOnAxis: false)
        let color = MathItem.whatsit(.color(.set(0)))
        let required = MathItem.accent(MathAccent(15, 22, ""), .glyph(103))
        for extra in [color, .glyph(65)] {
            XCTAssertThrowsError(try layout.row([box, extra], style: .text)) {
                XCTAssertTrue(String(describing: $0).contains("32768 paint"), "\($0)")
            }
            var pending = layout
            let array = MathRendering.PendingArray()
            pending.rendering.array = array
            XCTAssertEqual(try pending.row([box, extra], style: .text).paintOrder.count, 32768)
            XCTAssertTrue(String(describing: try XCTUnwrap(array.failure)).contains("32768 paint"))
            XCTAssertThrowsError(try pending.row([box, extra, required], style: .text)) {
                XCTAssertTrue(String(describing: $0).contains("family 15: undefined"), "\($0)")
            }
        }
    }

    func testPendingArrayDoesNotAllocateExcessiveDelimiterPieces() throws {
        let metrics = try XCTUnwrap(MathFont.catalog.get()["cmr10"])
        var layout = MathLayout(baseSize: 655360, metrics: metrics, parameters: .init(usesComputerModern: true))
        let opening = MathDelimiterCode(0x028300)
        let target: Int64 = 10_000_000_000
        XCTAssertThrowsError(try layout.variableDelimiter(opening, target: target, style: .text)) {
            XCTAssertTrue(String(describing: $0).contains("4096 repeated pieces"), "\($0)")
        }
        let array = MathRendering.PendingArray()
        layout.rendering.array = array
        let result = try layout.variableDelimiter(opening, target: target, style: .text)
        XCTAssertTrue(result.paintOrder.isEmpty)
        XCTAssertTrue(String(describing: try XCTUnwrap(array.failure)).contains("4096 repeated pieces"))
    }

    func testT1VariableAccentUsesTheCorkCircumflexWithoutOT1Punctuation() throws {
        for (family, face) in [("cmr", "ecrm1000"), ("cmtt", "ectt1000"), ("ntxtlf", "ntx-Regular-tlf-t1")] {
            let source = #"""
            \documentclass{baren}\pagestyle{empty}
            \DeclareFontFamily{T1}{\#(family)}{}
            \DeclareFontShape{T1}{\#(family)}{m}{n}{<->\#(face)}{}
            \DeclareMathAlphabet{\sample}{T1}{\#(family)}{m}{n}
            \begin{document}
            $\sample{\hat{x}\mathaccent"705E y\mathaccent"7012 a\mathaccent"7016 b\mathaccent"705F c\mathaccent"707F d}$
            \end{document}
            """#
            let doc = try Baren.compileProject(entry: "main.tex", files: ["main.tex": source],
                                               fontProfile: .computerModern, engineProfile: .dvi).document
            let runs = doc.pages.flatMap(\.runs)
            XCTAssertEqual(runs.map(\.text).joined(), "x\u{0302}y\u{0302}abcd", face)
            XCTAssertEqual(runs.filter { $0.texFont == face && $0.texSlot == 94 }.count, 2, face)
        }
    }

    func testReplayedColumnsRetainWarningsFromDiscardedOutputBoxes() throws {
        let source = #"""
        \documentclass{probe}\makeatletter
        \DeclareMathAlphabet{\markfont}{U}{euf}{m}{n}
        \newbox\held\let\kernelmake\@makecol
        \def\letterbox{$\markfont{\bar{g}}$}
        \def\@makecol{\setbox\held=\hbox{\letterbox}\setbox\held=\box\voidb@x\kernelmake}
        \begin{document}
        \def\@oddhead{\letterbox\hfil}\def\@oddfoot{\letterbox\hfil}
        X\letterbox\newpage Y\letterbox
        \end{document}
        """#
        let files = ["main.tex": source, "probe.cls": fieldClass]
        let doc = try Baren.compileProject(entry: "main.tex", files: files, maxPasses: 1,
                                           fontProfile: .computerModern, engineProfile: .dvi).document
        let job = try EngineJob(project: ProjectInputs(files: files), fontProfile: .computerModern,
                                engineProfile: .dvi, outputProduct: .events)
        let events = try job.run("main.tex")
        // Each page has a body, a header, a footer and one discarded box.
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("Missing math accent in eufm10") }.count, 8)
        XCTAssertEqual(doc.pages.map { $0.runs.map(\.text).joined() }, ["gXgg", "gYgg"])
        for _ in 0..<2 {
            var layout = try ParagraphLayout.start(profile: .computerModern)
            let replay = try layout.build(events)
            XCTAssertEqual(replay.messages, doc.messages)
            XCTAssertEqual(replay.pages.map { $0.runs.map(\.text) }, doc.pages.map { $0.runs.map(\.text) })
        }
    }

    func testVariableAccentUsesBoldFaceButAFixedAccentKeepsTheLocalOperatorFace() throws {
        let doc = try compile(#"""
        {\ttfamily$\textfont0=\font \mathbf{\dot{x}\mathaccent"005F y}\dot{z}$}
        """#).document
        let runs = doc.pages.flatMap(\.runs)
        XCTAssertEqual(runs.filter { $0.texSlot == 95 }.compactMap(\.texFont), ["cmbx10", "cmtt10", "cmtt10"])
        XCTAssertEqual(runs.map(\.text).joined(), "x\u{0307}yz")
    }

    func testVariableT1AccentKeepsTheTildeAfterChangingFamilies() throws {
        let source = #"""
        \documentclass{baren}\pagestyle{empty}
        \DeclareFontFamily{T1}{cmtt}{}
        \DeclareFontShape{T1}{cmtt}{m}{n}{<->ectt1000}{}
        \DeclareMathAlphabet{\sample}{T1}{cmtt}{m}{n}
        \begin{document}
        $\sample{\tilde{x}\mathaccent"707E y\dot{z}}$
        \end{document}
        """#
        let doc = try Baren.compile(entry: "main.tex", files: ["main.tex": source], fontProfile: .computerModern)
        let runs = doc.pages.flatMap(\.runs)
        XCTAssertEqual(runs.filter { $0.texFont == "ectt1000" }.compactMap(\.texSlot), [126, 120, 126, 121, 95, 122])
        XCTAssertEqual(runs.map(\.text).joined(), "x\u{0303}y\u{0303}z")
    }

    func testLatinModernDefaultOperatorDotDistinguishesTheTwoTypewriterDesigns() throws {
        for (family, face, mark) in [("lmtt", "rm-lmtt10", ""), ("lmvtt", "rm-lmvtt10", "\u{0307}")] {
            let source = #"""
            \documentclass{baren}\pagestyle{empty}
            \DeclareFontFamily{OT1}{\#(family)}{}
            \DeclareFontShape{OT1}{\#(family)}{m}{n}{<->\#(face)}{}
            \SetSymbolFont{operators}{normal}{OT1}{\#(family)}{m}{n}
            \begin{document}
            $\dot{x}_{\dot{y}^{\dot{z}}}$
            \end{document}
            """#
            let doc = try Baren.compile(entry: "main.tex", files: ["main.tex": source], fontProfile: .computerModern)
            let runs = doc.pages.flatMap(\.runs)
            XCTAssertEqual(runs.filter { $0.texSlot == 95 }.compactMap(\.texFont), [face, face, face])
            XCTAssertEqual(runs.map(\.text).joined(), "x\(mark)y\(mark)z\(mark)")
        }
    }

    func testBundledArrayDefersOpticalSizeErrorsUntilSelected() throws {
        func document(_ pt: String, _ math: String) throws -> PageDocument {
            let source = #"\documentclass{baren}\pagestyle{empty}\begin{document}"#
                + #"\fontsize{\#(pt)pt}{16pt}\selectfont $\#(math)$\end{document}"#
            return try Baren.compileProject(entry: "main.tex", files: ["main.tex": source],
                                            fontProfile: .bundled).document
        }
        for (pt, size) in [("12", 550502), ("10.95", 502333)] {
            for command in [#"\mathbf"#, #"\mathit"#, #"\mathsf"#] {
                let cell = #"\begin{array}{c}x_{\#(command){a}}\end{array}"#
                let unused = #"\mathchoice{\#(cell)}{x}{y}{z}"#
                let runs = try document(pt, unused).pages.flatMap(\.runs)
                let control = try document(pt, "x").pages.flatMap(\.runs)
                XCTAssertEqual(runs.map(\.text), ["x"])
                XCTAssertEqual(runs.map(\.sizeSP), control.map(\.sizeSP))
                XCTAssertThrowsError(try document(pt, #"\mathchoice{x}{\#(cell)}{y}{z}"#)) {
                    XCTAssertTrue(String(describing: $0).contains("Unsupported stock OT1 text size: \(size) sp"), "\($0)")
                }
            }
        }
    }

    func testPackedArrayBoundsPaintAcrossCellsBeforeChoosingABranch() throws {
        let metrics = try XCTUnwrap(MathFont.catalog.get()["cmr10"])
        let layout = MathLayout(baseSize: 655360, metrics: metrics, parameters: .init(usesComputerModern: true))
        var full = MathBox()
        full.paintOrder = Array(repeating: DVIColorSpecial.set(0).paintStep, count: 1024)
        let part = MathItem.packed(full, centeredOnAxis: false)
        let rows = Array(repeating: [[part]], count: 32)
        var format = MathArrayFormat(columns: ["c"], boundaries: [.init(rules: [0]), .init()], strutHeight: 65536)
        // Zero-width rules do not consume paint. The 32 copied boxes fit exactly.
        XCTAssertEqual(try layout.arrayCells(format, rows: rows).get().count, 32)
        let overflow = rows + [[[.glyph(65)]]]
        XCTAssertThrowsError(try layout.arrayCells(format, rows: overflow).get()) {
            XCTAssertTrue(String(describing: $0).contains("32768 painted glyphs and rules"), "\($0)")
        }
        let required = MathItem.accent(MathAccent(15, 22, ""), .glyph(103))
        XCTAssertThrowsError(try layout.arrayCells(format, rows: overflow + [[[required]]])) {
            XCTAssertTrue(String(describing: $0).contains("family 15: undefined"), "\($0)")
        }
        format.ruleWidth = 1
        XCTAssertThrowsError(try layout.arrayCells(format, rows: rows).get()) {
            XCTAssertTrue(String(describing: $0).contains("32768 painted glyphs and rules"), "\($0)")
        }
    }

    func testEquationTagUsesExtendedFamilyOnlyForVariableAccents() throws {
        for profile in [BarenEngineProfile.pTeX, .upTeX] {
            for tag in [#"\eqno "#, #"\leqno "#] {
                let fixed = #"\mathaccent"005E \mathchar"0041 "#
                let reference = try formula("x" + tag + fixed, in: profile, display: true).document.classicDVI()
                let prefix = "x" + tag + #"\fam255 "#
                XCTAssertEqual(try formula(prefix + fixed, in: profile, display: true).document.classicDVI(), reference)
                XCTAssertThrowsError(try formula(prefix + #"\mathaccent"705E \mathchar"0041 "#, in: profile, display: true)) {
                    XCTAssertTrue(String(describing: $0).contains("family 255: undefined"), "\($0)")
                }
            }
        }
    }

    func testNestedMathHBoxReportsMissingAccentOnceAtPacking() throws {
        let inner = #"\hbox{$\markfont{\bar{g}}$}"#
        for body in [#"$z+\#(inner)$"#, #"$\mathchoice{\#(inner)}{x}{y}{z}$"#, #"\setbox0=\#(inner)$\copy0+\copy0$"#] {
            let doc = try accentedFraktur(body)
            XCTAssertEqual(doc.messages.filter { $0.hasPrefix("Missing math accent in eufm10") }.count, 1, body)
            let silent = try accentedFraktur(#"\tracinglostchars=0 "# + body)
            XCTAssertFalse(silent.messages.contains { $0.hasPrefix("Missing math accent") })
            XCTAssertThrowsError(try accentedFraktur(#"\tracinglostchars=3 "# + body)) {
                XCTAssertTrue(String(describing: $0).contains("Missing math accent in eufm10"), "\($0)")
            }
        }
    }

    func testStandardShipoutLayersExplicitlyRejectGeneralMath() throws {
        for layer in ["background", "foreground"] {
            let source = #"\documentclass{baren}\DeclareMathAlphabet{\markfont}{U}{euf}{m}{n}"#
                + #"\AddToHook{shipout/\#(layer)}{\put(2,-6){$\markfont{\bar{g}}$}}"#
                + #"\pagestyle{empty}\begin{document}A\end{document}"#
            XCTAssertThrowsError(try Baren.compileProject(entry: "main.tex", files: ["main.tex": source],
                                                          fontProfile: .computerModern, engineProfile: .dvi)) {
                XCTAssertTrue(String(describing: $0).contains("Unsupported math in a shipout layer"), "\($0)")
            }
        }
    }

    private func declaredAccent(_ encoding: String, _ family: String, _ weight: String,
                                _ name: String, _ math: String) throws -> PageDocument {
        let face = "{\(encoding)}{\(family)}{\(weight)}{n}"
        let source = #"""
        \documentclass{baren}
        \DeclareFontFamily{\#(encoding)}{\#(family)}{}
        \DeclareFontShape\#(face){<->\#(name)}{}
        \DeclareMathAlphabet{\sample}\#(face)
        \pagestyle{empty}\begin{document}$\sample{\#(math)}$\end{document}
        """#
        return try Baren.compileProject(entry: "main.tex", files: ["main.tex": source],
                                        fontProfile: .computerModern, engineProfile: .dvi).document
    }

    func testEulerGhostIsAnEmptyAccentWithItsOwnMetrics() throws {
        for (weight, name) in [("m", "eurm10"), ("b", "eurb10")] {
            let doc = try declaredAccent("U", "eur", weight, name, #"\mathaccent"707F \mathchar"0041 "#)
            let runs = doc.pages.flatMap(\.runs)
            XCTAssertEqual(runs.map(\.texFont), [name, "cmr10"])
            XCTAssertEqual(runs.map(\.texSlot), [127, 65])
            XCTAssertEqual(runs.first?.advanceSP, 0)
            XCTAssertEqual(runs.map(\.text), ["", "A"])
            XCTAssertTrue(doc.messages.isEmpty)
            XCTAssertNotNil(try doc.classicDVI().range(of: Data(name.utf8)))
        }
    }

    func testDeclaredVirtualAccentPreservesTheOriginalRuleAndWarns() throws {
        for (encoding, family, name, slot, glyph) in [
            ("OT1", "pcr", "pcrr7t", 0, "Gamma"), ("T1", "pcr", "pcrr8t", 24, "perthousandzero"),
            ("OT1", "phv", "phvr7t", 0, "Gamma"), ("T1", "phv", "phvr8t", 26, "dotlessj"),
            ("T1", "ppl", "pplr8t", 24, "perthousandzero"), ("T1", "ppl", "pplr8t", 173, "eng")
        ] {
            let hex = String(format: "%02X", slot)
            let doc = try declaredAccent(encoding, family, "m", name, #"\mathaccent"70\#(hex) \mathchar"0041 "#)
            let runs = doc.pages.flatMap(\.runs)
            XCTAssertEqual(runs.map(\.texFont), [name, "cmr10"])
            XCTAssertEqual(runs.map(\.texSlot), [UInt8(slot), 65])
            XCTAssertEqual(runs.map(\.text), ["", "A"])
            XCTAssertEqual(doc.messages.count, 1)
            XCTAssertTrue(doc.messages.first?.hasPrefix("Missing glyph \(glyph) in \(name) at main.tex:") == true)
            XCTAssertTrue(doc.messages.first?.hasSuffix("(upstream VF draws a rule)") == true)
            XCTAssertNotNil(try doc.classicDVI().range(of: Data(name.utf8)))
            let hat = try declaredAccent(encoding, family, "m", name, #"\mathaccent"705E \mathchar"0041 "#)
            XCTAssertEqual(hat.pages.flatMap(\.runs).map(\.texFont), [name, "cmr10"])
            XCTAssertEqual(hat.pages.flatMap(\.runs).map(\.text).joined(), "A\u{0302}")
            XCTAssertTrue(hat.messages.isEmpty)
        }
    }

    func testEquationNumberIsConvertedAfterCellsButBeforeDisplayBody() throws {
        let before = #"\markfont{\bar g}"#, number = #"\markfont{\breve h}"#, after = #"\markfont{\check j}"#
        for command in [#"\eqno"#, #"\leqno"#] {
            for (body, slots) in [
                (before, [21, 22]),
                (#"\begin{array}{c}\#(before)\end{array}"# + after, [22, 21, 20]),
                (#"\hbox{$\#(before)$}"# + after, [22, 21, 20])
            ] {
                let source = #"A$$\#(body)\#(command) \#(number)$$B"#
                let messages = try accentedFraktur(source).messages
                XCTAssertEqual(messages.count, slots.count)
                for (message, slot) in zip(messages, slots) {
                    XCTAssertTrue(message.contains("at slot \(slot) at"), message)
                }
                XCTAssertThrowsError(try accentedFraktur(#"\tracinglostchars=3 "# + source)) {
                    XCTAssertTrue(String(describing: $0).contains("at slot \(slots[0])"), "\($0)")
                }
            }
        }
    }

    func testUnusedArrayCannotSpendTheSelectedCellsPaintBudget() throws {
        let metrics = try XCTUnwrap(MathFont.catalog.get()["cmr10"])
        var parameters = MathParameters(usesComputerModern: true)
        var full = MathBox()
        full.paintOrder = Array(repeating: DVIColorSpecial.set(0).paintStep, count: 32768)
        parameters.capturedBoxes = [full]
        parameters.familyFaces[4] = "U/euf/m/n"
        parameters.arrayFormats = [MathArrayFormat(columns: ["c"], boundaries: [.init(), .init()])]
        let source = #"\mathchoice{\barenarray 0 \barenbox 0 \barenend }{\barenarray 0 \mathaccent"0416 g\barenend }{y}{z}"#
        let notices = MathAccentNotices()
        let result = try DisplayMath.convert(source, sizeSP: 655360, metrics: metrics, presentation: .inline,
                                             parameters: parameters, collectInlineGlue: false, breaks: nil,
                                             notices: notices)
        XCTAssertEqual(result.box.runs.map(\.text), ["g"])
        var warnings = MathAccentWarnings()
        notices.append(to: &warnings, at: SourcePoint(file: "test.tex", line: 1, column: 1))
        XCTAssertEqual(warnings.messages, ["Missing math accent in eufm10 at slot 22 at test.tex:1"])
    }

    func testOnlyShippedVirtualMathAccentsProduceDriverWarnings() throws {
        let command = #"\sample{\mathaccent"7000 \mathchar"0041 }"#
        let array = #"\begin{array}{c}\#(command)\end{array}"#
        let saved = #"\setbox0=\hbox{$\#(command)$}"#
        for (body, shipped) in [
            (#"$\mathchoice{\#(array)}{x}{y}{z}$"#, false),
            (#"$\mathchoice{x}{\#(array)}{y}{z}$"#, true),
            (saved + "Z", false),
            (saved + #"\copy0\box0"#, true)
        ] {
            let source = #"""
            \documentclass{baren}
            \DeclareFontFamily{OT1}{pcr}{}
            \DeclareFontShape{OT1}{pcr}{m}{n}{<->pcrr7t}{}
            \DeclareMathAlphabet{\sample}{OT1}{pcr}{m}{n}
            \pagestyle{empty}\begin{document}\#(body)\end{document}
            """#
            let doc = try Baren.compileProject(entry: "main.tex", files: ["main.tex": source],
                                               fontProfile: .computerModern, engineProfile: .dvi).document
            XCTAssertEqual(doc.messages.count, shipped ? 1 : 0)
            XCTAssertEqual(doc.pages.flatMap(\.runs).contains { $0.texFont == "pcrr7t" }, shipped)
        }
    }

    func testArrayCacheEvictsOldPaintAndKeepsFailures() throws {
        var cache = MathArrayContents.Cache()
        var box = MathBox()
        box.paintOrder = Array(repeating: DVIColorSpecial.set(0).paintStep, count: 16384)
        let first = cache.store(.success([[box]]), rows: [[[]]], since: cache.completed)
        let failure = cache.store(.failure(BarenError("cell error")), rows: [[[]]], since: cache.completed)
        let second = cache.store(.success([[box]]), rows: [[[]]], since: cache.completed)
        XCTAssertNotNil(first.cells)
        let third = cache.store(.success([[box]]), rows: [[[]]], since: cache.completed)
        XCTAssertNil(first.cells)
        XCTAssertEqual(first.rows.count, 1)
        XCTAssertNotNil(second.cells)
        XCTAssertNotNil(third.cells)
        XCTAssertThrowsError(try failure.cells?.get()) {
            XCTAssertEqual(String(describing: $0), "cell error")
        }
    }

    func testEvictedNestedArrayReplaysPaintButNotWarnings() throws {
        let metrics = try XCTUnwrap(MathFont.catalog.get()["cmr10"])
        var parameters = MathParameters(usesComputerModern: true)
        var full = MathBox()
        full.paintOrder = Array(repeating: DVIColorSpecial.set(0).paintStep, count: 32768)
        parameters.capturedBoxes = [full]
        parameters.familyFaces[4] = "U/euf/m/n"
        parameters.arrayFormats = [MathArrayFormat(columns: ["c"], boundaries: [.init(), .init()])]
        let nested = #"\barenarray 0 \barenarray 0 \mathaccent"0416 g\barenend \barenend "#
        let later = #"\barenarray 0 \barenarray 0 \barenarray 0 \barenbox 0 \barenend \barenend \barenend "#
        for last in ["z", later] {
            let source = #"\mathchoice{x}{\#(nested)\#(nested)}{y}{\#(last)}"#
            let notices = MathAccentNotices()
            let result = try DisplayMath.convert(source, sizeSP: 655360, metrics: metrics, presentation: .inline,
                                                 parameters: parameters, collectInlineGlue: false, breaks: nil,
                                                 notices: notices)
            XCTAssertEqual(result.box.runs.map(\.text), ["g", "g"])
            var warnings = MathAccentWarnings()
            notices.append(to: &warnings, at: SourcePoint(file: "test.tex", line: 1, column: 1))
            XCTAssertEqual(warnings.messages, Array(repeating: "Missing math accent in eufm10 at slot 22 at test.tex:1", count: 2))
        }
    }

    func testArrayInEquationNumberIsConvertedBeforeRemainingMath() throws {
        let tag = #"\markfont{\breve h}\begin{array}{c}\markfont{\bar g}\end{array}"#
        for command in [#"\eqno"#, #"\leqno"#] {
            let source = #"A$$\markfont{\check j}\#(command) \#(tag)$$B"#
            let messages = try accentedFraktur(source).messages
            XCTAssertEqual(messages.count, 3)
            for (message, slot) in zip(messages, [22, 21, 20]) {
                XCTAssertTrue(message.contains("at slot \(slot) at"), message)
            }
            XCTAssertThrowsError(try accentedFraktur(#"\tracinglostchars=3 "# + source)) {
                XCTAssertTrue(String(describing: $0).contains("at slot 22"), "\($0)")
            }
        }
    }

    func testMissingVirtualGlyphInMathTextBoxWarnsOnlyWhenShipped() throws {
        let box = #"\hbox{\usefont{OT1}{pcr}{m}{n}\j}"#
        for (math, shipped) in [
            (box, true),
            (#"\mathchoice{\#(box)}{x}{y}{z}"#, false),
            (#"\begin{array}{c}\#(box)\end{array}"#, true)
        ] {
            let source = #"""
            \documentclass{baren}
            \DeclareFontFamily{OT1}{pcr}{}
            \DeclareFontShape{OT1}{pcr}{m}{n}{<->pcrr7t}{}
            \pagestyle{empty}\begin{document}$\#(math)$\end{document}
            """#
            let doc = try Baren.compileProject(entry: "main.tex", files: ["main.tex": source],
                                               fontProfile: .computerModern, engineProfile: .dvi).document
            XCTAssertEqual(doc.messages.count, shipped ? 1 : 0)
            if shipped {
                XCTAssertTrue(doc.messages.first?.hasPrefix("Missing glyph dotlessj in pcrr7t at ") == true)
            }
            XCTAssertEqual(doc.pages.flatMap(\.runs).contains { $0.texFont == "pcrr7t" && $0.texSlot == 17 }, shipped)
        }
    }

    func testLaterPaintDoesNotEraseSelectedArrayFailure() throws {
        let metrics = try XCTUnwrap(MathFont.catalog.get()["cmr10"])
        var parameters = MathParameters(usesComputerModern: true)
        var full = MathBox()
        full.paintOrder = Array(repeating: DVIColorSpecial.set(0).paintStep, count: 32768)
        parameters.capturedBoxes = [full]
        parameters.familyFaces[4] = "U/rsfs/m/n"
        parameters.arrayFormats = [MathArrayFormat(columns: ["c"], boundaries: [.init(), .init()])]
        let unsupported = #"\barenarray 0 \mathchar 1089 \barenend "#
        let later = #"\barenarray 0 \barenbox 0 \barenend "#
        func inline(_ source: String) throws -> String {
            let result = try DisplayMath.convert(source, sizeSP: 655360, metrics: metrics, presentation: .inline,
                                                 parameters: parameters, collectInlineGlue: false, breaks: nil)
            return result.box.runs.map(\.text).joined()
        }
        XCTAssertEqual(try inline(#"\mathchoice{\#(unsupported)}{x}{y}{\#(later)}"#), "x")
        XCTAssertThrowsError(try inline(#"\mathchoice{x}{\#(unsupported)}{y}{\#(later)}"#)) {
            XCTAssertTrue(String(describing: $0).contains("family 4: U/rsfs/m/n"), "\($0)")
        }
    }

    func testLaterLeafCannotDisplaceEveryLevelOfANest() throws {
        var cache = MathArrayContents.Cache()
        var full = MathBox()
        full.paintOrder = Array(repeating: DVIColorSpecial.set(0).paintStep, count: 32768)
        let start = cache.completed
        _ = cache.store(.success([[full]]), rows: [[[]]], since: start)
        let nested = cache.store(.success([[full]]), rows: [[[]]], since: start)
        let leaf = cache.store(.success([[full]]), rows: [[[]]], since: cache.completed)
        XCTAssertNotNil(nested.cells)
        XCTAssertNil(leaf.cells)
        XCTAssertEqual(leaf.rows.count, 1)
        let parent = cache.store(.success([[full]]), rows: [[[]]], since: start)
        XCTAssertNil(nested.cells)
        XCTAssertNotNil(parent.cells)
    }

    func testEquationNumberRebuildsAnEvictedCellWithoutAnotherWarning() throws {
        let letters = String(repeating: "x", count: 1024)
        let copies = String(repeating: #"\copy0 "#, count: 32)
        let setup = #"\setbox0=\hbox{$\#(letters)$}\setbox1=\hbox{\#(copies)}"#
        let tag = #"\begin{array}{c}\markfont{\bar g}\end{array}"#
        let later = #"\mathchoice{}{}{}{\begin{array}{c}\copy1 \end{array}}"#
        for command in [#"\eqno"#, #"\leqno"#] {
            let doc = try accentedFraktur(setup + #"A$$x\#(command) \#(tag)\#(later)$$B"#)
            XCTAssertEqual(doc.messages.count, 1)
            XCTAssertTrue(doc.messages.first?.contains("at slot 22 at") == true)
            XCTAssertEqual(doc.pages.flatMap(\.runs).map(\.text).sorted(), ["A", "B", "g", "x"])
        }
    }


    func testEarlierNestCannotKeepASecondNestOutOfTheCache() throws {
        var cache = MathArrayContents.Cache()
        var full = MathBox()
        full.paintOrder = Array(repeating: DVIColorSpecial.set(0).paintStep, count: 32768)
        let first = cache.completed
        for _ in 0..<30 {
            _ = cache.store(.success([[full]]), rows: [[[]]], since: first)
        }
        let saved = cache.store(.success([[full]]), rows: [[[]]], since: first)
        XCTAssertNotNil(saved.cells)

        // A second nest is shallower at every level. Keeping the first
        // one throughout would mean rebuilding 1 + 2 + ... + 30 arrays.
        let second = cache.completed
        var missed = 0
        for depth in 1...30 {
            let next = cache.store(.success([[full]]), rows: [[[]]], since: second)
            if next.cells == nil { missed += depth }
        }
        XCTAssertLessThanOrEqual(missed, second - first)
        XCTAssertTrue(saved.cells == nil)
        XCTAssertEqual(saved.rows.count, 1)
    }

    func testPackedParentDoesNotRetainEverySmallerCopy() throws {
        var cache = MathArrayContents.Cache()
        var small = MathBox(), full = MathBox()
        small.paintOrder = [DVIColorSpecial.set(0).paintStep]
        full.paintOrder = Array(repeating: small.paintOrder[0], count: 32768)
        let first = cache.completed
        let child = cache.store(.success([[small]]), rows: [[[]]], since: first)
        for _ in 0..<29 {
            _ = cache.store(.success([[small]]), rows: [[[]]], since: first)
        }
        XCTAssertTrue(child.cells == nil)
        let second = cache.completed
        var missed = 0
        for depth in 1...31 {
            let next = cache.store(.success([[full]]), rows: [[[]]], since: second)
            if next.cells == nil { missed += depth }
        }
        XCTAssertLessThanOrEqual(missed, second - first)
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
