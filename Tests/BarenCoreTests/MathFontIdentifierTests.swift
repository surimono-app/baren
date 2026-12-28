import XCTest
@testable import BarenCore

final class MathFontIdentifierTests: XCTestCase {
    private func compile(_ body: String) throws -> CompilationOutput {
        let source = #"\documentclass{probe}\pagestyle{empty}\begin{document}"#
            + body + #"\end{document}"#
        return try Baren.compileProject(entry: "main.tex", files: [
            "main.tex": source,
            "probe.cls": #"\def\normalsize{\fontsize{10pt}{12pt}\selectfont}\normalsize"#
        ], fontProfile: .computerModern)
    }

    func testFrozenScriptFontHasTheSameCharactersAsItsRegister() throws {
        let result = try compile(#"""
        \noindent $A_g$\par
        \expandafter\let\expandafter\saved\the\scriptfont1
        \def\check#1{\immediate\write16{F:\fontname#1/\number\fontcharwd#1 103 /%
            \iffontchar#1 103 Y\else N\fi/\iffontchar#1 255 Y\else N\fi}}
        \check{\scriptfont1 }
        \check{\the\scriptfont1 }
        \check{\saved}
        """#)
        XCTAssertEqual(result.document.messages.filter { $0.hasPrefix("F:") },
                       Array(repeating: "F:cmmi7/255675/Y/N", count: 3))
    }

    func testFrozenMathSymbolWithZeroAdvanceIsPresent() throws {
        let result = try compile(#"""
        \setbox0=\hbox{$x$}
        \expandafter\let\expandafter\saved\the\textfont2
        \immediate\write16{Z:\fontname\saved/\number\fontcharwd\saved54/%
          \iffontchar\saved54Y\else N\fi/\iffontchar\saved255Y\else N\fi}
        \noindent X
        """#)
        XCTAssertEqual(result.document.messages.filter { $0.hasPrefix("Z:") }, ["Z:cmsy10/0/Y/N"])
    }

    private func latexSymbolProject(_ body: String, declarations: String = "",
                                    package: String = "latexsym") throws -> PortableProject {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let source = #"""
        \documentclass{article}\usepackage{\#(package)}\pagestyle{empty}
        \#(declarations)
        \begin{document}
        \#(body)
        \end{document}
        """#
        try Data(source.utf8).write(to: root.appendingPathComponent("main.tex"))
        return try Baren.portableProject(entry: "main.tex", root: root, texmf: ReferenceTeX.current.distribution(),
                                         fontProfile: .computerModern)
    }

    func testUnusedSymbolFamilyInstallsActualMetricsInAllThreeRegisters() throws {
        // Values from the unmodified latexsym package and its ulasy.fd.
        for (declaration, name, widths, quad) in [
            ("", "lasy10", "489701,368277,299465", "655361"),
            (#"\SetSymbolFont{lasy}{normal}{U}{lasy}{b}{n}"#, "lasyb10", "511545,368277,299465", "753660")
        ] {
            let project = try latexSymbolProject(#"""
            \noindent $A_{2}$
            \typeout{LS:\fontname\textfont\symlasy/\fontname\scriptfont\symlasy/\fontname\scriptscriptfont\symlasy}
            \typeout{LS:\number\fontcharwd\textfont\symlasy50,\number\fontcharwd\scriptfont\symlasy50,%
            \number\fontcharwd\scriptscriptfont\symlasy50}
            \typeout{LS:\number\fontdimen6\textfont\symlasy/\the\skewchar\textfont\symlasy}
            \typeout{LS:\iffontchar\textfont\symlasy50Y\else N\fi/\iffontchar\scriptfont\symlasy65Y\else N\fi}
            """#, declarations: declaration)
            let inputs = try XCTUnwrap(project.distributionFiles)
            XCTAssertTrue(inputs.contains("ulasy.fd"))
            XCTAssertEqual(Set(inputs.filter { $0.hasSuffix(".tfm") }), [name + ".tfm", "lasy7.tfm", "lasy5.tfm"])
            let replay = try Baren.compileProject(entry: project.entry, files: project.files,
                byteFiles: project.byteFiles ?? [:], origins: project.origins, distributionFiles: inputs, fontProfile: .computerModern)
            XCTAssertEqual(replay.document.messages.filter { $0.hasPrefix("LS:") }, [
                "LS:\(name)/lasy7/lasy5", "LS:\(widths)", "LS:\(quad)/-1", "LS:Y/N"
            ])
            XCTAssertEqual(replay.document.pages.flatMap(\.runs).map(\.text).joined(), "A2")
        }
    }

    private let additionalSymbols = #"""
    \DeclareSymbolFont{matha}{OML}{txmi}{m}{it}
    \DeclareMathSymbol{\altv}{\mathord}{matha}{118}
    """#

    func testRegisterOnlyRSFSAndTXMIPreserveThreeSizesInPortableProjects() throws {
        // Real LaTeX and pdfLaTeX with ursfs.fd and omltxmi.fd.
        for (size, script, values) in [
            ("10", "rsfs7.tfm", [
                "F:rsfs10/rsfs7/rsfs5", "F:525943,420954,363101", "F:655361/127",
                "F:txmi/txmi at 7.0pt/txmi at 5.0pt", "F:290980,203686,145490", "F:655360/127"
            ]),
            ("12", "rsfs10.tfm", [
                "F:rsfs10 at 12.0pt/rsfs10 at 8.0pt/rsfs5 at 6.0pt", "F:631132,420755,435722", "F:786434/127",
                "F:txmi at 12.0pt/txmi at 8.0pt/txmi at 6.0pt", "F:349176,232784,174588", "F:786432/127"
            ]),
            ("9", "rsfs5.tfm", [
                "F:rsfs10 at 9.0pt/rsfs5 at 6.0pt/rsfs5", "F:473349,435722,363101", "F:589825/127",
                "F:txmi at 9.0pt/txmi at 6.0pt/txmi at 5.0pt", "F:261882,174588,145490", "F:589824/127"
            ])
        ] {
            let project = try latexSymbolProject(#"""
            \fontsize{\#(size)}{22}\selectfont\noindent $A_2$\par
            \def\showface#1#2{%
              \typeout{F:\fontname\textfont#1/\fontname\scriptfont#1/\fontname\scriptscriptfont#1}%
              \typeout{F:\number\fontcharwd\textfont#1#2,\number\fontcharwd\scriptfont#1#2,\number\fontcharwd\scriptscriptfont#1#2}%
              \typeout{F:\number\fontdimen6\textfont#1/\the\skewchar\textfont#1}}
            \showface\symrsfs{65}\showface\symmatha{118}
            """#, declarations: additionalSymbols, package: "mathrsfs")
            let inputs = try XCTUnwrap(project.distributionFiles)
            XCTAssertTrue(inputs.contains("ursfs.fd") && inputs.contains("omltxmi.fd"))
            XCTAssertEqual(Set(inputs.filter { $0.hasSuffix(".tfm") }), [script, "rsfs10.tfm", "rsfs5.tfm", "txmi.tfm"])
            let replay = try Baren.compileProject(entry: project.entry, files: project.files,
                byteFiles: project.byteFiles ?? [:], origins: project.origins, distributionFiles: inputs,
                fontProfile: .computerModern)
            XCTAssertEqual(replay.document.messages.filter { $0.hasPrefix("F:") }, values)
            XCTAssertEqual(replay.document.pages.flatMap(\.runs).map(\.text).joined(), "A2")
        }
    }

    func testMathFontPickupUsesTheInstalledOrderForAdditionalSymbolFamilies() throws {
        for (packages, extras) in [
            ("amsfonts,upgreek,mathrsfs", ["msa", "msb", "eur", "rsfs"]),
            ("mathrsfs,upgreek,amsfonts", ["rsfs", "eur", "msa", "msb"])
        ] {
            let project = try latexSymbolProject(#"""
            \noindent\let\original\pickup@font
            \g@addto@macro\pickup@font{\begingroup
              \global\advance\serial by1\relax
              \typeout{PU:\expandafter\string\font@name/\expandafter\fontname\font@name}%
            \endgroup}
            $A_2$ $B$\let\pickup@font\original
            \typeout{LAST:\the\serial/\expandafter\string\font@name}
            """#, declarations: additionalSymbols + #"\makeatletter\newcount\serial"#, package: packages)
            let out = try Baren.compileProject(entry: project.entry, files: project.files,
                byteFiles: project.byteFiles ?? [:], origins: project.origins,
                distributionFiles: project.distributionFiles ?? [], fontProfile: .computerModern)
            let trace = out.document.messages.filter { $0.hasPrefix("PU:") }
            XCTAssertEqual(trace.count, 27)
            XCTAssertEqual(Array(trace.prefix(12)), [
                "PU:OT1/cmr/m/n/10/cmr10", "PU:OT1/cmr/m/n/7/cmr7", "PU:OT1/cmr/m/n/5/cmr5",
                "PU:OML/cmm/m/it/10/cmmi10", "PU:OML/cmm/m/it/7/cmmi7", "PU:OML/cmm/m/it/5/cmmi5",
                "PU:OMS/cmsy/m/n/10/cmsy10", "PU:OMS/cmsy/m/n/7/cmsy7", "PU:OMS/cmsy/m/n/5/cmsy5",
                "PU:OMX/cmex/m/n/10/cmex10", "PU:OMX/cmex/m/n/7/cmex7", "PU:OMX/cmex/m/n/5/cmex7 at 5.0pt"
            ])
            let names = ["msa": "msam", "msb": "msbm", "eur": "eurm", "rsfs": "rsfs"]
            var expected = extras.flatMap { family in
                [10, 7, 5].map { "PU:U/\(family)/m/n/\($0)/\(names[family]!)\($0)" }
            }
            expected += ["PU:OML/txmi/m/it/10/txmi", "PU:OML/txmi/m/it/7/txmi at 7.0pt",
                         "PU:OML/txmi/m/it/5/txmi at 5.0pt"]
            XCTAssertEqual(Array(trace.dropFirst(12)), expected)
            XCTAssertTrue(out.document.messages.contains(#"LAST:27/\OML/txmi/m/it/5"#))
            XCTAssertEqual(out.document.pages.flatMap(\.runs).map(\.text).joined(), "A2B")
        }
    }

    func testAdditionalMathPickupKeepsTheRequestedSizeOrStops() throws {
        let source = #"""
        \noindent\fontsize{12}{15}\selectfont\let\orig\pickup@font
        \g@addto@macro\pickup@font{\begingroup
          \typeout{PU:\expandafter\string\font@name/\expandafter\fontname\font@name}%
        \endgroup}
        $A$\let\pickup@font\orig
        """#
        let project = try latexSymbolProject(source, declarations: #"\makeatletter"#, package: "upgreek,mathrsfs")
        let doc = try Baren.compileProject(entry: project.entry, files: project.files,
            byteFiles: project.byteFiles ?? [:], origins: project.origins,
            distributionFiles: project.distributionFiles ?? [], fontProfile: .computerModern).document
        XCTAssertEqual(Array(doc.messages.filter { $0.hasPrefix("PU:") }.suffix(6)), [
            "PU:U/eur/m/n/12/eurm10 at 12.0pt", "PU:U/eur/m/n/8/eurm10 at 8.0pt",
            "PU:U/eur/m/n/6/eurm7 at 6.0pt", "PU:U/rsfs/m/n/12/rsfs10 at 12.0pt",
            "PU:U/rsfs/m/n/8/rsfs10 at 8.0pt", "PU:U/rsfs/m/n/6/rsfs5 at 6.0pt"
        ])
        XCTAssertThrowsError(try latexSymbolProject(source, declarations: #"\makeatletter"#)) {
            XCTAssertTrue(String(describing: $0).contains("Unsupported NFSS math pickup context"), "\($0)")
        }
    }

    func testMathPickupCannotRewriteAnInspectedShapeAdjustment() {
        let body = #"""
        \noindent\g@addto@macro\pickup@font{\begingroup
          \expandafter\gdef\csname <->txmi\endcsname{X}\endgroup}
        $A$
        """#
        XCTAssertThrowsError(try latexSymbolProject(body, declarations: additionalSymbols + #"\makeatletter"#,
                                                    package: "mathrsfs")) {
            XCTAssertTrue(String(describing: $0).contains("family input changed during math pickup"), "\($0)")
        }
    }

    func testArrayInAnUnselectedChoiceCanUseARegisterOnlyFace() throws {
        let cell = #"\begin{array}{c}\mathscr{A}\end{array}"#
        let project = try latexSymbolProject(#"$\mathchoice{\#(cell)}{x}{y}{z}$"#, package: "mathrsfs")
        let inputs = try XCTUnwrap(project.distributionFiles)
        XCTAssertTrue(inputs.contains("ursfs.fd"))
        let replay = try Baren.compileProject(entry: project.entry, files: project.files,
            byteFiles: project.byteFiles ?? [:], origins: project.origins, distributionFiles: inputs,
            fontProfile: .computerModern)
        XCTAssertEqual(replay.document.pages.flatMap(\.runs).map(\.text).joined(), "x")
        XCTAssertThrowsError(try latexSymbolProject(#"$\mathchoice{x}{\#(cell)}{y}{z}$"#, package: "mathrsfs")) {
            XCTAssertTrue(String(describing: $0).contains("Unavailable math font for family"), "\($0)")
        }
    }

    func testRegisterMetricsDoNotAuthorizeGlyphsOrAlteredRSFSAndTXMIPrograms() {
        for body in [#"$\mathscr{A}$"#, #"$\altv$"#] {
            XCTAssertThrowsError(try latexSymbolProject(body, declarations: additionalSymbols, package: "mathrsfs")) {
                XCTAssertTrue(String(describing: $0).contains("Unavailable math font for family"), "\($0)")
            }
        }
        for (body, name) in [
            (#"$A$\expandafter\let\expandafter\L\the\textfont\symrsfs{\L A}"#, "rsfs10"),
            (#"$A$\expandafter\let\expandafter\L\the\textfont\symmatha{\L v}"#, "txmi"),
            (#"\font\x=txmi \x A"#, "txmi")
        ] {
            XCTAssertThrowsError(try latexSymbolProject(body, declarations: additionalSymbols, package: "mathrsfs")) {
                XCTAssertTrue(String(describing: $0).contains("Unavailable physical text font: " + name), "\($0)")
            }
        }
        for change in [
            #"\DeclareFontFamily{U}{rsfs}{}\DeclareFontShape{U}{rsfs}{m}{n}{<->rsfs10}{}"#,
            #"\DeclareFontFamily{OML}{txmi}{\skewchar\font127}\DeclareFontShape{OML}{txmi}{m}{it}{<->txmi1}{}"#
        ] {
            XCTAssertThrowsError(try latexSymbolProject("$A$", declarations: additionalSymbols + change, package: "mathrsfs")) {
                XCTAssertTrue(String(describing: $0).contains("Unsupported math register font declaration"), "\($0)")
            }
        }
    }

    func testLasyMetricsDoNotSubstituteForMissingGlyphsOrChangedShapes() throws {
        XCTAssertThrowsError(try latexSymbolProject(#"$\Box$"#)) {
            XCTAssertTrue(String(describing: $0).contains("Unavailable math font for family"), String(describing: $0))
        }
        for (escape, diagnostic) in [
            (#"\expandafter\let\expandafter\L\the\textfont\symlasy {\L 2}"#, "Unavailable physical text font: lasy10"),
            (#"\textfont0=\textfont\symlasy $A$"#, #"Unsupported control sequence \textfont"#)
        ] {
            XCTAssertThrowsError(try latexSymbolProject("$A$" + escape)) {
                XCTAssertTrue(String(describing: $0).contains(diagnostic), String(describing: $0))
            }
        }
        let replacement = #"\DeclareFontFamily{U}{lasy}{}\DeclareFontShape{U}{lasy}{m}{n}{<->cmr10}{}"#
        XCTAssertThrowsError(try latexSymbolProject("$A$", declarations: replacement)) {
            XCTAssertTrue(String(describing: $0).contains("Unsupported LASY font declaration"), String(describing: $0))
        }
    }

    func testLocalTextFamilyChangesMathGlyphsButNotScriptFontsOrLaterFormulas() throws {
        let result = try compile(#"""
        \def\done{\typeout{DONE}}{\ttfamily$\fam0\afterassignment\done\textfont0=\font
        \typeout{LOCAL:\fontname\textfont0/\fontname\scriptfont0}A_1\mathchar46B$}%
        \typeout{AFTER:\fontname\textfont0}$12$
        """#)
        XCTAssertEqual(result.document.messages, ["DONE", "LOCAL:cmtt10/cmr7", "AFTER:cmr10"])
        let runs = result.document.pages.flatMap(\.runs)
        XCTAssertEqual(runs.map(\.text).joined(), "A1.B12")
        XCTAssertEqual(runs.compactMap(\.texFont), ["cmtt10", "cmr7", "cmtt10", "cmtt10", "cmr10", "cmr10"])
    }

    func testLocalECTypewriterUsesPhysicalTextSizeAndRestoresMathFonts() throws {
        // The T1 family changes text style only. Check the script and
        // the following formula against latex, including scaled cmr10.
        let sizes = [
            ("9", "ectt0900", "cmr6", "cmr9", "cmr9"),
            ("10.95", "ectt1095", "cmr8", "cmr10", "cmr10 at 10.95pt"),
            ("12", "ectt1200", "cmr8", "cmr12", "cmr12")
        ]
        for (pt, face, script, roman, after) in sizes {
            let project = try latexSymbolProject(#"""
            \fontsize{\#(pt)}{16}\selectfont
            {\ttfamily\def\done{\typeout{PFX:DONE}}$\fam0\afterassignment\done\textfont0\font
            \typeout{PFX:\fontname\textfont0/\fontname\scriptfont0}A_1\mathchar64B\mathchar233$}%
            \typeout{PFX:after=\fontname\textfont0}$12$
            """#, declarations: #"\usepackage[T1]{fontenc}"#, package: "url")
            let result = try Baren.compileProject(entry: project.entry, files: project.files,
                byteFiles: project.byteFiles ?? [:], origins: project.origins,
                distributionFiles: XCTUnwrap(project.distributionFiles), fontProfile: .computerModern)
            XCTAssertEqual(result.document.messages.filter { $0.hasPrefix("PFX:") },
                           ["PFX:DONE", "PFX:\(face)/\(script)", "PFX:after=\(after)"])
            let runs = result.document.pages.flatMap(\.runs)
            XCTAssertEqual(runs.map(\.text).joined(), "A1@Bé12")
            XCTAssertEqual(runs.compactMap(\.texFont), [face, script, face, face, face, roman, roman])
        }
    }

    func testNestedSizeChangeInstallsFamilyZeroGlobally() throws {
        let result = try compile(#"""
        {\ttfamily$\fam0\textfont0\font\typeout{OUTER:\fontname\textfont0}A%
        \hbox{\fontsize{9pt}{11pt}\selectfont$\typeout{INNER:\fontname\textfont0}1$}%
        \typeout{AFTER:\fontname\textfont0}AB$}
        """#)
        XCTAssertEqual(result.document.messages, ["OUTER:cmtt10", "INNER:cmr9", "AFTER:cmr10"])
        XCTAssertEqual(result.document.pages.flatMap(\.runs).compactMap(\.texFont),
                       ["cmr10", "cmr9", "cmr10", "cmr10"])
    }

    func testDisplayTypewriterUsesItsPhysicalFontThroughANestedFormulaOfTheSameSize() throws {
        let result = try compile(#"""
        {\ttfamily$$\fam0\textfont0\font A\hbox{$12$}B\mathchar126\mathchar60$$}
        """#)
        let runs = result.document.pages.flatMap(\.runs)
        XCTAssertEqual(runs.map(\.text).joined(), "A12B~<")
        XCTAssertEqual(runs.compactMap(\.texFont), Array(repeating: "cmtt10", count: 6))
    }

    func testUnsupportedTextFontChangesStopAtTheAssignment() throws {
        let cases = [
            (#"{\ttfamily$\textfont1\font A$}"#, "Only textfont family zero"),
            (#"{\ttfamily$X\textfont0\font A$}"#, "Only a local textfont assignment"),
            (#"{\ttfamily$ {\textfont0\font A}$}"#, "Only a local textfont assignment"),
            (#"{\ttfamily$\global\textfont0\font A$}"#, "Invalid assignment after global prefix"),
            (#"$\textfont0\font X$"#, "requires a stock upright typewriter font"),
            (#"{\ttfamily$\textfont0\nullfont A$}"#, "Expected the current Computer Modern text font")
        ]
        for (input, diagnostic) in cases {
            XCTAssertThrowsError(try compile(input), input) { error in
                XCTAssertTrue(String(describing: error).contains(diagnostic), "\(error)")
            }
        }
    }

    func testSelectedSizesAreExecutableAndCanBeSaved() throws {
        let result = try compile(#"""
        \typeout{BEFORE:\expandafter\string\the\textfont0}
        $x$
        \let\reg\scriptfont
        \edef\op{\the\textfont0}\edef\script{\the\reg0}
        \edef\opcopy{\expandafter\the\op}
        \expandafter\let\expandafter\saved\the\textfont0
        \expandafter\ifx\op\saved\typeout{SAME}\fi
        \typeout{OP:\expandafter\meaning\op}
        \typeout{SCRIPT:\expandafter\string\script}
        {\expandafter\def\csname OT1/cmr/m/n/10\endcsname{ZZ}
        \opcopy A\script B\the\scriptscriptfont0 C}
        """#)
        XCTAssertEqual(result.document.messages,
                       [#"BEFORE:\nullfont"#, "SAME", "OP:select font cmr10", #"SCRIPT:\OT1/cmr/m/n/7"#])
        let runs = result.document.pages.flatMap(\.runs)
        XCTAssertEqual(runs.map(\.text).joined(), "xABC")
        XCTAssertEqual(runs.compactMap(\.texFont), ["cmmi10", "cmr10", "cmr7", "cmr5"])
    }

    func testFrozenIdentifiersAreDefinedIncludingTheNullFamily() throws {
        let result = try compile(#"""
        $a$
        \edef\op{\the\textfont0}\edef\smallop{\the\scriptfont0}\edef\unused{\the\textfont15}
        \def\same#1#2{\ifx#1#2\typeout{SAME}\else\typeout{DIFF}\fi}
        \def\pair#1{\expandafter\same\smallop#1}
        \expandafter\pair\op
        \expandafter\same\op\unknown
        \expandafter\ifdefined\op\typeout{DEFINED}\fi
        \expandafter\same\unused\nullfont
        \def\nullfont{Z}
        \typeout{NULL:\expandafter\meaning\unused}
        \typeout{FONT:\expandafter\fontname\unused}
        """#)
        XCTAssertEqual(result.document.messages,
                       ["DIFF", "DIFF", "DEFINED", "SAME", "NULL:select font nullfont", "FONT:nullfont"])
    }

    func testFontIdentifiersAreNeverWritableControlSequences() throws {
        for command in [#"\def#1{X}"#, #"\let#1\relax"#, #"\chardef#1=66"#,
                        #"\futurelet#1\relax X"#, #"\read0 to#1"#, #"\font#1=cmr10"#] {
            for number in ["0", "15"] {
                let input = #"$x$\def\attempt#1{"# + command + #"}\expandafter\attempt\the\textfont"# + number + " X"
                XCTAssertThrowsError(try compile(input), input) { error in
                    XCTAssertTrue(String(describing: error).contains("Expected a control sequence"), "\(input) \(error)")
                }
            }
        }
    }

    func testCsnameAndOutOfRangeFamiliesDoNotCoerceFontTokens() throws {
        XCTAssertThrowsError(try compile(#"$x$\csname\the\textfont0\endcsname"#)) { error in
            XCTAssertTrue(String(describing: error).contains("Invalid csname token"), "\(error)")
        }
        for bad in ["-1", "16"] {
            XCTAssertThrowsError(try compile(#"$x$\the\scriptfont"# + bad + " X")) { error in
                XCTAssertTrue(String(describing: error).contains("Invalid math family register"), "\(error)")
            }
        }
    }
}
