import Foundation
import XCTest
@testable import BarenCore

final class MessageBreakTests: XCTestCase {
    func testSavedMeaningSurvivesRedefinitionAndLocalRestoration() throws {
        // The format copies relax. An edef retains the unexpandable control
        // token, while let preserves its current meaning.
        let source = #"""
        \let\held\MessageBreak
        \edef\later{L\MessageBreak R}
        \immediate\write16{boot=\meaning\MessageBreak/\ifx\held\relax Y\else N\fi/\ifpdfprimitive\MessageBreak Y\else N\fi}
        \begingroup
          \def\MessageBreak{USER}
          \immediate\write16{local=\later/\ifx\held\relax Y\else N\fi}
          \let\relax\held
          \immediate\write16{back=\ifpdfprimitive\relax Y\else N\fi}
        \endgroup
        \immediate\write16{outside=\ifx\MessageBreak\held Y\else N\fi/\ifx\MessageBreak\relax Y\else N\fi}
        """#
        let result = try TeXEngine.evaluate(entry: "main.tex", files: ["main.tex": source])
        XCTAssertEqual(result.messages, [#"boot=\relax/Y/N"#, "local=LUSERR/Y", "back=Y", "outside=Y/Y"])
    }

    func testWarningBreakIsScopedAndHonorsTheCallersDefinitionOnReturn() throws {
        let source = #"""
        \let\warn\PackageWarningNoLine
        \warn{QProbe}{first\MessageBreak second}
        \immediate\write16{stock=\ifx\MessageBreak\relax Y\else N\fi}
        \begingroup
          \def\MessageBreak{CUSTOM}
          \warn{QProbe}{first\MessageBreak second}
          \immediate\write16{user=\MessageBreak}
        \endgroup
        \immediate\write16{outside=\ifx\MessageBreak\relax Y\else N\fi}
        """#
        let result = try TeXEngine.evaluate(entry: "main.tex", files: ["main.tex": source])
        let warning = "\nPackage QProbe Warning: first\n(QProbe)                second.\n"
        XCTAssertEqual(result.messages, [warning, "stock=Y", warning, "user=CUSTOM", "outside=Y"])
    }

    func testStockFontWarningRebindsTheBreakAndRestoresLocalMeaning() throws {
        let source = #"""
        \makeatletter
        \let\held\MessageBreak
        \def\later{\MessageBreak}
        \def\MessageBreak{LOCAL}
        \@font@warning{A\MessageBreak B\later C\held D}
        \typeout{restored=\MessageBreak}
        """#
        let result = try TeXEngine.evaluate(entry: "main.tex", files: ["main.tex": source])
        XCTAssertEqual(result.messages, [
            "\nLaTeX Font Warning: A\n(Font)              B\n(Font)              C\\held D on input line 5.\n",
            "restored=LOCAL"
        ])
    }

    func testErrorsExpandBreaksWithTheirOwnIndentationAndRetainSavedTokens() throws {
        for (name, sender, origin, prefix) in [
            (#"\@latex@error"#, "", "LaTeX", "               "),
            (#"\PackageError"#, "{Foo}", "Package Foo", "(Foo)                "),
            (#"\ClassError"#, "{Foo}", "Class Foo", "(Foo)              ")
        ] {
            for command in [name, #"\report"#] {
                let source = #"""
                \makeatletter
                \let\report\#(name)
                \let\held\MessageBreak
                \def\later{\MessageBreak}
                \def\MessageBreak{LOCAL}
                \#(command)\#(sender){A\MessageBreak B\later C\held D}{Help}
                """#
                XCTAssertThrowsError(try TeXEngine.evaluate(entry: "main.tex", files: ["main.tex": source])) { error in
                    let diagnostic = error as? EngineDiagnostic
                    XCTAssertEqual(diagnostic?.reason, "\(origin) error: A\n\(prefix)B\n\(prefix)C\\held D")
                    XCTAssertEqual(diagnostic?.operation, .errorMessage)
                }
            }
        }
    }

    func testErrorSenderSpellsTheSavedTokenInThePrefixAndContinuation() throws {
        for kind in ["Package", "Class"] {
            let command = "\\" + kind + "Error"
            let source = #"""
            \let\held\MessageBreak
            \#(command){A\held B}{Start\MessageBreak End}{Help}
            """#
            XCTAssertThrowsError(try TeXEngine.evaluate(entry: "main.tex", files: ["main.tex": source])) { error in
                let diagnostic = error as? EngineDiagnostic
                let spaces = String(repeating: " ", count: kind == "Class" ? 14 : 16)
                XCTAssertEqual(diagnostic?.reason, kind + " A\\held B error: Start\n(A\\held B)" + spaces + "End")
                XCTAssertEqual(diagnostic?.operation, .errorMessage)
            }
        }
    }

    func testDefinitionChecksSeeRelaxButKeepExplicitRedefinitions() throws {
        let source = #"""
        \makeatletter
        \@ifundefined{MessageBreak}{\typeout{free}}{\typeout{taken}}
        \newcommand\MessageBreak{LOCAL}
        \@ifundefined{MessageBreak}{\typeout{free}}{\typeout{taken}}
        \typeout{value=\MessageBreak}
        """#
        let result = try TeXEngine.evaluate(entry: "main.tex", files: ["main.tex": source])
        XCTAssertEqual(result.messages, ["free", "taken", "value=LOCAL"])
        let renew = #"\renewcommand\MessageBreak{LOCAL}"#
        XCTAssertThrowsError(try TeXEngine.evaluate(entry: "main.tex", files: ["main.tex": renew])) { error in
            XCTAssertEqual((error as? EngineDiagnostic)?.reason, #"Undefined control sequence: \MessageBreak"#)
        }
    }

    func testBodyWidthHasNoInterwordGlueUnlessTheUserAddsIt() throws {
        // The fixed Computer Modern 10pt reference measures both the default
        // and an explicit single-space replacement in scaled points.
        let source = #"""
        \documentclass{baren}
        \begin{document}
        \def\measure#1{\setbox0=\hbox{X\MessageBreak Y}\setbox2=\hbox{XY}%
        \immediate\write16{width:#1=\number\wd0/\number\wd2}}
        \measure{stock}
        \begingroup\def\MessageBreak{ }\measure{space}\endgroup
        \measure{outside}
        X\end{document}
        """#
        let result = try Baren.compile(entry: "main.tex", files: ["main.tex": source], fontProfile: .computerModern)
        XCTAssertEqual(result.messages.filter { $0.hasPrefix("width:") }, [
            "width:stock=983042/983042", "width:space=1201495/983042", "width:outside=983042/983042"
        ])
    }

    func testBreakSeparatesLigaturesAndKerningPairsLikeRelax() throws {
        let source = #"""
        \documentclass{baren}
        \begin{document}
        \def\measure#1{\setbox0=\hbox{#1}\typeout{width=\number\wd0}}
        \measure{f\MessageBreak i}\measure{f\relax i}\measure{fi}
        \measure{A\MessageBreak V}\measure{A\relax V}\measure{AV}
        X\end{document}
        """#
        let doc = try Baren.compile(entry: "main.tex", files: ["main.tex": source], fontProfile: .computerModern)
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("width=") }, [
            "width=382295", "width=382295", "width=364090",
            "width=983042", "width=983042", "width=910223"
        ])
    }

    func testMathDelimitersPreserveThePositionsForRelaxAndItsAliases() throws {
        func positions(_ command: String) throws -> [[Int64]] {
            let source = #"""
            \documentclass{baren}
            \let\held\MessageBreak
            \begin{document}
            $a\#(command) b$ \(a\#(command) b\)
            \[a\#(command) b\]
            $$a\#(command) b$$
            \end{document}
            """#
            let doc = try Baren.compile(entry: "main.tex", files: ["main.tex": source], fontProfile: .computerModern)
            XCTAssertEqual(doc.pages.count, 1)
            let runs = try XCTUnwrap(doc.pages.first).runs
            XCTAssertEqual(runs.map(\.text).joined(), "abababab")
            return runs.map { [$0.xSP, $0.ySP, $0.advanceSP] }
        }
        let control = try positions(#"\relax"#)
        XCTAssertEqual(try positions(#"\held"#), control)
        XCTAssertEqual(try positions(#"\MessageBreak"#), control)
    }

    func testBuiltInHeadingUsesCurrentMeaningAndSavedAlias() throws {
        let source = #"""
        \documentclass{baren}
        \begin{document}
        \let\held\MessageBreak
        \section{A\MessageBreak B}
        \begingroup\def\MessageBreak{Q}
          \section{C\held D}
          \section{E\MessageBreak F}
        \endgroup
        \section{G\MessageBreak H}
        \section{\MessageBreak I\MessageBreak\MessageBreak J\MessageBreak}
        X\end{document}
        """#
        let doc = try Baren.compile(entry: "main.tex", files: ["main.tex": source], fontProfile: .computerModern)
        let runs = try XCTUnwrap(doc.pages.first).runs.filter { $0.role == "heading" }
        let rows = Dictionary(grouping: runs, by: \.ySP)
        XCTAssertEqual(rows.keys.sorted().map { rows[$0, default: []].map(\.text).joined() },
                       ["AB", "CD", "EQF", "GH", "IJ"])
        for pair in rows.values where pair.map(\.text).joined() != "EQF" {
            XCTAssertEqual(pair.count, 2)
            let first = try XCTUnwrap(pair.first)
            XCTAssertEqual(try XCTUnwrap(pair.last).xSP, first.xSP + first.advanceSP)
        }
    }

    func testDisplayBoundariesSurviveHeadingHeaderAndLinkLayout() throws {
        let source = #"""
        \documentclass{baren}
        \begin{document}
        \let\held\MessageBreak
        \barenheader{A\MessageBreak V}
        \section{f\MessageBreak i}
        \section{A\relax V}
        \hypertarget{here}{X}
        \href{https://example.org}{f\held i}
        \hyperlink{here}{A\MessageBreak V}
        \end{document}
        """#
        let doc = try Baren.compile(entry: "main.tex", files: ["main.tex": source], fontProfile: .computerModern)
        let runs = try XCTUnwrap(doc.pages.first).runs
        let headings = runs.filter { $0.role == "heading" }
        for (pair, expected) in [
            (runs.filter { $0.role == "header" }, ["A", "V"]),
            (Array(headings.prefix(2)), ["f", "i"]),
            (Array(headings.suffix(2)), ["A", "V"]),
            (runs.filter { $0.link == "https://example.org" }, ["f", "i"]),
            (runs.filter { $0.link == "#here" }, ["A", "V"])
        ] {
            XCTAssertEqual(pair.map(\.text), expected)
            let first = try XCTUnwrap(pair.first)
            let last = try XCTUnwrap(pair.last)
            XCTAssertEqual(first.ySP, last.ySP)
            XCTAssertEqual(first.xSP + first.advanceSP, last.xSP)
        }
    }

    func testBundledHeaderOffsetsAreRelativeToEachSegment() throws {
        let source = #"""
        \documentclass{baren}
        \begin{document}
        \barenheader{\MessageBreak AB\relax\relax CD\MessageBreak}
        X\newpage Y\end{document}
        """#
        let doc = try Baren.compile(entry: "main.tex", files: ["main.tex": source], fontProfile: .bundled)
        XCTAssertEqual(doc.pages.count, 2)
        for page in doc.pages {
            let pair = page.runs.filter { $0.role == "header" }
            XCTAssertEqual(pair.map(\.text), ["AB", "CD"])
            let first = try XCTUnwrap(pair.first)
            XCTAssertEqual(try XCTUnwrap(pair.last).xSP, first.xSP + first.advanceSP)
            for run in pair {
                let offsets = try XCTUnwrap(run.glyphOffsetsSP)
                XCTAssertEqual(offsets.count, 2)
                XCTAssertEqual(offsets.first, 0)
                let second = try XCTUnwrap(offsets.last)
                XCTAssertGreaterThan(second, 0)
                XCTAssertLessThan(second, run.advanceSP)
            }
        }
    }

    func testAdditionalHeaderRunsShareOneBudget() throws {
        var budget = HeaderRunBudget()
        try budget.charge(parts: 125_001)
        try budget.charge(parts: 125_001)
        try budget.charge(parts: 0)
        try budget.charge(parts: 1)
        XCTAssertThrowsError(try budget.charge(parts: 2))
    }

    func testStoredMarkTypesetsAtShipoutWithoutAnExtraSpace() throws {
        let source = #"""
        \documentclass{baren}
        \makeatletter
        \def\ps@headings{\ps@empty\def\@oddhead{{\slshape\rightmark}\hfil\thepage}}
        \makeatother\pagestyle{headings}
        \begin{document}
        \markright{A\MessageBreak B}\noindent Body.
        \end{document}
        """#
        let doc = try Baren.compile(entry: "main.tex", files: ["main.tex": source], fontProfile: .computerModern)
        func gap(in document: PageDocument) throws -> Int64 {
            let head = try XCTUnwrap(document.pages.first).runs.filter { $0.role == "header" }
            XCTAssertEqual(head.map(\.text), ["A", "B", "1"])
            let a = try XCTUnwrap(head.first)
            let b = try XCTUnwrap(head.dropFirst().first)
            return b.xSP - (a.xSP + a.advanceSP)
        }
        XCTAssertEqual(try gap(in: doc), 0)
        let spaced = source.replacingOccurrences(of: #"A\MessageBreak B"#, with: "A B")
        let control = try Baren.compile(entry: "main.tex", files: ["main.tex": spaced], fontProfile: .computerModern)
        XCTAssertGreaterThan(try gap(in: control), 0)
    }

    func testNamesAndFilePathsStillRequireText() throws {
        for body in [#"\hypertarget{A\MessageBreak B}{X}"#, #"\hyperlink{A\MessageBreak B}{X}"#,
                     #"\begin{A\MessageBreak B}X\end{A\MessageBreak B}"#, #"\input{A\MessageBreak B}"#] {
            let source = #"\documentclass{baren}\begin{document}"# + body + #"\end{document}"#
            XCTAssertThrowsError(try Baren.compile(entry: "main.tex", files: ["main.tex": source])) { error in
                XCTAssertTrue(String(describing: error).contains(#"Expected text, found \MessageBreak"#), "\(body): \(error)")
            }
        }
    }

    func testTypewriterLoaderAcceptsCallerDefinitionDuringSubstitution() throws {
        let initial = #"\def\normalsize{\fontsize{10pt}{12pt}\selectfont}\normalsize\MakeRobust\normalsize"#
        func compile(_ setup: String, helper: String = "") throws -> PageDocument {
            let source = #"""
            \documentclass{probe}
            \makeatletter
            \let\SavedLoader\try@load@fontshape
            \#(setup)
            \let\kept\MessageBreak
            \begin{document}
            \ttfamily\fontsize{9}{11}\selectfont
            \def\try@load@fontshape{\immediate\write16{LOADING}\SavedLoader}
            \#(helper)
            \bfseries\noindent A\mdseries B\bfseries C
            \let\try@load@fontshape\SavedLoader
            \immediate\write16{KEPT:\ifx\kept\MessageBreak Y\else N\fi}
            \end{document}
            """#
            return try Baren.compile(entry: "main.tex", files: ["main.tex": source, "probe.cls": initial],
                                     fontProfile: .computerModern)
        }
        for setup in [#"\newcommand\MessageBreak{ }"#, #"\def\MessageBreak{ }"#] {
            let doc = try compile(setup)
            XCTAssertTrue(doc.messages.contains("LOADING"))
            XCTAssertTrue(doc.messages.contains("KEPT:Y"))
            XCTAssertEqual(doc.pages.first?.runs.filter { $0.role == "body" }.map(\.text).joined(), "ABC")
        }
        let changed = #"\DeclareRobustCommand\GenericInfo[2]{\immediate\write16{CALLED}}"#
        let doc = try compile(#"\def\MessageBreak{ }"#, helper: changed)
        XCTAssertTrue(doc.messages.contains("CALLED"))
        XCTAssertTrue(doc.messages.contains("KEPT:Y"))
        for (name, replacement) in [("GenericInfo", #"\def\GenericInfo#1#2{}"#),
                                    ("GenericWarning", #"\def\GenericWarning#1#2{}"#),
                                    ("on@line", #"\def\on@line{USER}"#)] {
            XCTAssertThrowsError(try compile(#"\def\MessageBreak{ }"#, helper: replacement)) { error in
                XCTAssertTrue(String(describing: error).contains("unsupported: " + name), "\(error)")
            }
        }
    }

    func testNarrowParagraphBreaksOnlyAtAnExplicitSpace() throws {
        let source = #"""
        \documentclass{baren}
        \begin{document}
        \setbox0=\hbox{ABCD}
        \dimen0=\wd0\advance\dimen0 by .05pt
        \noindent\parbox{\dimen0}{\raggedright AB\MessageBreak CD}\par
        \noindent\parbox{\dimen0}{\raggedright ABCD}\par
        \noindent\parbox{\dimen0}{\raggedright AB CD}\par
        \setbox0=\hbox{ABC}\dimen0=\wd0
        \noindent\parbox{\dimen0}{\raggedright AB\MessageBreak CD}\par
        \noindent\parbox{\dimen0}{\raggedright AB CD}\par
        \end{document}
        """#
        let doc = try Baren.compile(entry: "main.tex", files: ["main.tex": source], fontProfile: .computerModern)
        XCTAssertEqual(doc.pages.count, 1)
        let runs = try XCTUnwrap(doc.pages.first).runs
        let rows = Dictionary(grouping: runs, by: \.ySP)
        XCTAssertEqual(rows.keys.sorted().map { rows[$0, default: []].map(\.text).joined() },
                       ["ABCD", "ABCD", "AB", "CD", "ABCD", "AB", "CD"])
    }

    func testHeadingAndContentsKeepTheUnexpandableNameAndItsAlias() throws {
        let source = #"""
        \documentclass{article}
        \let\MBSaved\MessageBreak
        \begin{document}
        \tableofcontents
        \section{Title A\MessageBreak B}
        \section{Title C\MBSaved D}
        \begingroup
          \def\MessageBreak{LOCAL}
          \section{Title E\MessageBreak F}
        \endgroup
        X\end{document}
        """#
        let root = try ReferenceTeX.current.distribution().appendingPathComponent("tex/latex/base")
        let names = ["article.cls", "size10.clo"]
        if ReferenceTeX.current.environment["BAREN_REFERENCE_TEXMF_DIST"] == nil,
           ReferenceTeX.current.environment["TEXMFDIST"] == nil,
           !names.allSatisfy({ FileManager.default.fileExists(atPath: root.appendingPathComponent($0).path) }) {
            throw XCTSkip("Set BAREN_REFERENCE_TEXMF_DIST to a tree with the LaTeX article class.")
        }
        var files = ["main.tex": source]
        var origins = ["main.tex": "main.tex"]
        for name in names {
            files[name] = try String(contentsOf: root.appendingPathComponent(name), encoding: .utf8)
            origins[name] = "texmf-dist/tex/latex/base/" + name
        }
        let result = try Baren.compileProject(entry: "main.tex", files: files, byteFiles: [:], origins: origins,
                                              distributionFiles: names, fontProfile: .computerModern, engineProfile: .pdfTeX)
        for name in ["main.aux", "main.toc"] {
            let text = try XCTUnwrap(result.auxiliary.files[name])
            for title in [#"Title A\MessageBreak B"#, #"Title C\MBSaved D"#, "Title ELOCALF"] {
                XCTAssertTrue(text.contains(title), name + " did not preserve " + title)
            }
        }
        let runs = try XCTUnwrap(result.document.pages.first).runs
        for (first, second) in [("A", "B"), ("C", "D")] {
            let pairs = zip(runs, runs.dropFirst()).filter { $0.0.text == first && $0.1.text == second }
            XCTAssertEqual(pairs.map { $0.0.role }, ["body", "heading"])
            for (left, right) in pairs {
                XCTAssertEqual(left.ySP, right.ySP)
                XCTAssertEqual(left.xSP + left.advanceSP, right.xSP)
            }
        }
    }
}
