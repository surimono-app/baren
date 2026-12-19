import XCTest
@testable import BarenCore

final class ColorSpecialTests: XCTestCase {
    private func pdf(_ body: String) throws -> PageDocument {
        try Baren.compile(entry: "main.tex", files: ["main.tex":
            #"\documentclass{baren}\pagestyle{empty}\begin{document}\noindent "# + body + #"\end{document}"#],
            fontProfile: .computerModern, engineProfile: .pdfTeX)
    }

    func testMathPaintsOnlyTheSelectedColorOperationsInShipoutOrder() throws {
        for profile in [BarenEngineProfile.dvi, .pdfTeX] {
            let red = profile == .pdfTeX ? #"\pdfcolorstack0 push{1 0 0 rg 1 0 0 RG}"# : #"\special{color push rgb 1 0 0}"#
            let blue = profile == .pdfTeX ? #"\pdfcolorstack0 push{0 0 1 rg 0 0 1 RG}"# : #"\special{color push rgb 0 0 1}"#
            let pop = profile == .pdfTeX ? #"\pdfcolorstack0 pop "# : #"\special{color pop}"#
            func compile(_ body: String) throws -> PageDocument {
                let main = #"""
                \documentclass{baren}\pagestyle{empty}
                \def\Red{\#(red)}\def\Blue{\#(blue)}\def\Pop{\#(pop)}
                \begin{document}\noindent \#(body)\par\end{document}
                """#
                return try Baren.compile(entry: "main.tex", files: ["main.tex": main],
                                         fontProfile: .computerModern, engineProfile: profile)
            }
            let nested = try compile(#"$\Red a{\Blue b\Pop}c\Pop$Z"#)
            let runs = nested.pages.flatMap(\.runs)
            XCTAssertEqual(runs.map(\.text).joined(), "abcZ")
            XCTAssertEqual(runs.map(\.fillRGB), [0xff0000, 0x0000ff, 0xff0000, nil])
            let copied = try compile(#"\setbox0=\hbox{$\Blue A$}\setbox1=\hbox{$\Red B\Pop$}\copy1\copy1 Z"#)
            XCTAssertEqual(copied.pages.flatMap(\.runs).map(\.fillRGB), [0xff0000, 0xff0000, nil])
            let choice = try compile(#"$\mathchoice{\Blue A}{\Red B\Pop}{\Pop C}{D}$Z"#)
            XCTAssertEqual(choice.pages.flatMap(\.runs).map(\.text).joined(), "BZ")
            XCTAssertEqual(choice.pages.flatMap(\.runs).map(\.fillRGB), [0xff0000, nil])
            let fraction = try compile(#"$\Red{\Blue 1\Pop\over2}\Pop$Z"#)
            XCTAssertEqual(fraction.pages.flatMap(\.runs).map(\.fillRGB), [0x0000ff, 0xff0000, nil])
            XCTAssertEqual(fraction.pages.flatMap(\.rules).map(\.fillRGB), [0xff0000])
            XCTAssertThrowsError(try compile(#"$\Pop A$"#))
            // The driver's stack follows the shipped list, even across
            // the formula boundary. It is not a TeX group assignment.
            let across = try compile(#"$\Red A$B\Pop C"#)
            XCTAssertEqual(across.pages.flatMap(\.runs).map(\.fillRGB), [0xff0000, 0xff0000, nil])
            let empty = try compile(#"$\Red$B$\Pop$C"#)
            XCTAssertEqual(empty.pages.flatMap(\.runs).map(\.fillRGB), [0xff0000, nil])
            let script = try compile(#"$x^{\Red 2}\Pop$Z"#)
            XCTAssertEqual(script.pages.flatMap(\.runs).map(\.fillRGB), [nil, 0xff0000, nil])
            let radical = try compile(#"$\sqrt{\Red x\Pop}$Z"#)
            XCTAssertEqual(radical.pages.flatMap(\.runs).map(\.fillRGB), [nil, 0xff0000, nil])
            XCTAssertEqual(radical.pages.flatMap(\.rules).map(\.fillRGB), [nil])
            let delimited = try compile(#"$\Red\left(x\right)\Pop$Z"#)
            XCTAssertEqual(delimited.pages.flatMap(\.runs).map(\.fillRGB), [0xff0000, 0xff0000, 0xff0000, nil])
            let invalid = profile == .pdfTeX ? #"\pdfcolorstack1 push{0 g 0 G}"# : #"\special{color push rgb 1 0 2}"#
            XCTAssertThrowsError(try compile("$" + invalid + "A" + pop + "$"))
        }
    }

    func testColorOperationsLeaveBothEdgesOfInlineMathVisible() throws {
        for profile in [BarenEngineProfile.dvi, .pdfTeX] {
            let red = profile == .pdfTeX ? #"\pdfcolorstack0 push{1 0 0 rg 1 0 0 RG}"# : #"\special{color push rgb 1 0 0}"#
            let pop = profile == .pdfTeX ? #"\pdfcolorstack0 pop "# : #"\special{color pop}"#
            let main = #"""
            \documentclass{baren}\pagestyle{empty}\begin{document}
            \def\R{\#(red)}\def\P{\#(pop)}
            \font\F=cmss10 \F\lpcode\font65=125 \rpcode\font46=200
            \font\Rfont=cmr10 \lpcode\Rfont49=125 \rpcode\Rfont49=250
            \pdffontexpand\font 20 20 1 autoexpand\relax
            \pdfprotrudechars=2 \pdfadjustspacing=2 \hsize=100pt \parindent=0pt
            \noindent ${\R1}\P$ A.\par
            \noindent ${\R1\P}$ A.\par
            \leftskip=0pt plus1fil \parfillskip=0pt
            \noindent A ${\R1}\P$\par
            \noindent A ${\R1\P}$\par
            \pdfprotrudechars=0 \pdfadjustspacing=0 \leftskip=0pt \parfillskip=0pt plus1fil \noindent X\par
            \end{document}
            """#
            let doc = try Baren.compile(entry: "main.tex", files: ["main.tex": main],
                                        fontProfile: .computerModern, engineProfile: profile)
            let runs = doc.pages.flatMap(\.runs)
            let origin = try XCTUnwrap(runs.last?.xSP)
            XCTAssertEqual(runs.map { $0.xSP - origin },
                           [-81920, 464214, 901122, -81920, 464214, 901122, 5734398, 6389759, 5734398, 6389759, 0])
            XCTAssertEqual(runs.map(\.fillRGB), [0xff0000, nil, nil, 0xff0000, nil, nil, nil, 0xff0000, nil, 0xff0000, nil])
            for (tail, left, right) in [(#"\quad"#, 1119575, 5570558), (#"\quad\quad"#, 1774936, 4915197),
                                         (#"\kern3pt"#, 660822, 6029311), (#"\hskip3pt"#, 660822, 6029311)] {
                // The same digit still protrudes on the left. A rigid
                // space on the right masks its code but keeps its width.
                let spaced = main.replacingOccurrences(of: #"\P$"#, with: #"\P"# + tail + "$")
                let result = try Baren.compile(entry: "main.tex", files: ["main.tex": spaced],
                                              fontProfile: .computerModern, engineProfile: profile)
                let ink = result.pages.flatMap(\.runs)
                let start = try XCTUnwrap(ink.last?.xSP)
                let x = ink.map { $0.xSP - start }
                XCTAssertEqual(x.count, 11)
                XCTAssertEqual(Array(x.prefix(2)), [-81920, Int64(left)], tail)
                XCTAssertEqual(x.dropFirst(7).first, Int64(right), tail)
                XCTAssertEqual(ink.map(\.fillRGB), runs.map(\.fillRGB))
                let beforePop = main.replacingOccurrences(of: #"\P$"#, with: tail + #"\P$"#)
                let inside = try Baren.compile(entry: "main.tex", files: ["main.tex": beforePop],
                                               fontProfile: .computerModern, engineProfile: profile)
                XCTAssertEqual(inside.pages.flatMap(\.runs).map(\.xSP), ink.map(\.xSP), tail)
                XCTAssertEqual(inside.pages.flatMap(\.runs).map(\.fillRGB), ink.map(\.fillRGB), tail)
            }
            // pdfTeX skips color changes. A bare leading change or
            // a color-only group still lacks an edge proof here.
            for other in [#"$\R1\P$"#, #"${\R\P}$"#, #"$\special{foo}1$"#,
                          #"$1\kern0pt$"#, #"$1\kern-1pt$"#, #"$1\hskip1pt plus1pt$"#,
                          #"$1\hskip3pt minus1pt$"#, #"$1\kern3pt\kern0pt$"#, #"$1\kern3pt\penalty0 2$"#] {
                for prefix in [#"\noindent "#, #"\noindent A "#] {
                    let negative = main.replacingOccurrences(of: prefix + #"${\R1}\P$"#, with: prefix + other)
                    XCTAssertNotEqual(negative, main)
                    XCTAssertThrowsError(try Baren.compile(entry: "main.tex", files: ["main.tex": negative],
                                                           fontProfile: .computerModern, engineProfile: profile), other)
                }
            }
        }
    }

    func testShipoutLayersRequireIndependentColorScopes() throws {
        for profile in [BarenEngineProfile.pdfTeX, .dvi] {
            let push = profile == .pdfTeX ? #"\pdfcolorstack0 push{.7 g .7 G}"# : #"\special{color push gray .7}"#
            let pop = profile == .pdfTeX ? #"\pdfcolorstack0 pop "# : #"\special{color pop}"#
            func compile(_ background: String, _ foreground: String = "") throws -> PageDocument {
                let source = #"""
                \documentclass{baren}\pagestyle{empty}
                \AddToHook{shipout/background}{\#(background)}
                \AddToHook{shipout/foreground}{\#(foreground)}
                \begin{document}\noindent A\newpage B\end{document}
                """#
                return try Baren.compile(entry: "main.tex", files: ["main.tex": source],
                                         fontProfile: .computerModern, engineProfile: profile)
            }
            let discarded = #"\setbox0=\hbox{"# + push + "}"
            let colorGroup = #"\def\resetink{"# + pop + #"}\hbox{"# + push + #"\aftergroup\resetink}"#
            let doc = try compile(discarded + push + push + pop + pop, colorGroup)
            let runs = doc.pages.flatMap(\.runs)
            XCTAssertEqual(runs.map(\.text), ["A", "B"])
            XCTAssertTrue(runs.allSatisfy { $0.fillRGB == nil })
            XCTAssertThrowsError(try compile(push, pop))
            XCTAssertThrowsError(try compile(pop + push))
            XCTAssertThrowsError(try compile("", push))
            let shaded = try compile(push + "X" + pop)
            XCTAssertEqual(shaded.pages.first?.runs.map(\.text), ["X", "A"])
            XCTAssertNotNil(shaded.pages.first?.runs.first?.fillRGB)
            XCTAssertNil(shaded.pages.first?.runs.last?.fillRGB)
            XCTAssertThrowsError(try compile(push + #"\mark{X}"# + pop))
            if profile == .dvi {
                XCTAssertThrowsError(try compile(#"\special{color gray .7}"#))
                XCTAssertThrowsError(try compile(#"\special{ps: 0 setgray}"#))
                XCTAssertNoThrow(try compile(#"\special{color push rgb .1 .2 .3}"# + pop))
            } else {
                XCTAssertThrowsError(try compile(#"\pdfcolorstack0 set{0 g}"#))
                XCTAssertThrowsError(try compile(#"\pdfcolorstack0 current"#))
            }
        }
    }

    func testPDFStackFollowsPaintedBoxesAndPages() throws {
        let doc = try pdf(#"""
        \def\p{pu}\let\S\pdfcolorstack
        \setbox0=\hbox{\S0 \p sh{1 0 0 rg 1 0 0 RG}A\S0 pop B}%
        \setbox1=\hbox{\S0 push{1 g 1 G}D}%
        \S0 PuSh{.5 g +0.50 G}\copy0\newpage\copy0\S0 PoP C
        """#)
        XCTAssertEqual(doc.pages.count, 2)
        let runs = doc.pages.flatMap(\.runs)
        XCTAssertEqual(runs.map(\.text), ["A", "B", "A", "B", "C"])
        XCTAssertEqual(runs.map(\.fillRGB), [0xff0000, 0x808080, 0xff0000, 0x808080, nil])
        XCTAssertEqual(runs[1].fillRGBComponents?.values, [0.5, 0.5, 0.5])
        XCTAssertTrue(doc.pages.flatMap { $0.paintOrder ?? [] }.allSatisfy { !$0.isColor })
    }

    func testPDFSaveRestoresInkWithoutRollingBackTheLogicalStack() throws {
        let doc = try pdf(#"""
        \let\S\pdfcolorstack
        \S0 push{1 0 0 rg 1 0 0 RG}\pdfsave\S0 pop\pdfrestore A%
        \newpage B\pdfsave\S0 push{0 0 1 rg 0 0 1 RG}\pdfrestore C%
        \newpage D\S0 pop E
        """#)
        XCTAssertEqual(doc.pages.count, 3)
        XCTAssertEqual(doc.pages.flatMap(\.runs).map(\.fillRGB), [0xff0000, nil, nil, 0x0000ff, nil])
    }

    func testPDFVerticalColorsCMYKAndUnquantizedRules() throws {
        let doc = try pdf(#"""
        \let\S\pdfcolorstack
        \vbox{\S0 push{0 0 1 .2 k 0 0 1 .2 K}\hbox{A}\S0 pop}%
        \def\gray{.9 g 0.9 G}\S0 push\relax{\gray}\vrule width2pt height8pt\S0 pop B
        """#)
        XCTAssertEqual(doc.pages.flatMap(\.runs).map(\.fillRGB), [0xcccc00, nil])
        let rule = try XCTUnwrap(doc.pages.flatMap(\.rules).first { $0.widthSP == 2 * 65536 })
        XCTAssertEqual(rule.fillRGB, 0xe6e6e6)
        XCTAssertEqual(rule.fillRGBComponents?.values, [0.9, 0.9, 0.9])
        XCTAssertEqual(EngineJob.pdfColorOperands("-0 g 0 G")?.packed, 0)
        XCTAssertEqual(EngineJob.pdfColorOperands("1. g 1.0 G")?.packed, 0xffffff)
        XCTAssertEqual(EngineJob.pdfColorOperands("0 0 .25 0 k 0 0 .25 0 K")?.values, [1, 1, 0.75])
    }

    func testPDFStackIdentityAndOtherEngines() throws {
        let doc = try pdf(#"""
        \ifpdfprimitive\pdfcolorstack\typeout{PRIMITIVE}\fi
        \ExplSyntaxOn
        \ifx\tex_pdfcolorstack:D\pdfcolorstack\typeout{ALIAS}\fi
        \tex_pdfcolorstack:D 0~push~{.5~g~.5~G}A\tex_pdfcolorstack:D 0~pop
        \ExplSyntaxOff
        """#)
        XCTAssertTrue(doc.messages.contains("PRIMITIVE"))
        XCTAssertTrue(doc.messages.contains("ALIAS"))
        XCTAssertEqual(doc.pages.flatMap(\.runs).map(\.fillRGB), [0x808080])
        for profile in [BarenEngineProfile.standard, .dvi, .pTeX, .upTeX] {
            let other = try TeXEngine.evaluate(entry: "main.tex", files: ["main.tex": #"""
            \ifdefined\pdfcolorstack\typeout{BAD}\fi
            \ifx\pdfcolorstack\undefined\typeout{UNDEFINED}\fi
            """#], engineProfile: profile)
            XCTAssertEqual(other.messages, ["UNDEFINED"], "\(profile)")
        }
    }

    func testPDFStackRejectsOtherStacksProgramsAndInvalidComponents() throws {
        for bad in ["1e0 g 1e0 G", ".5 g .6 G", "0 G 0 g", "-.1 g -.1 G",
                    "1.0000000000000001 g 1 G", "1 0 0 rg 1 0 0 RG q", "1 0 0 rg",
                    "0 0 0 .5 k 0 0 0 .4 K", "0x1 g 0x1 G", "0.5. g 0.5 G",
                    ". g . G", "+ g + G", ".9999999999999999 g 1 G",
                    String(repeating: "0", count: 507) + " g 0 G"] {
            XCTAssertNil(EngineJob.pdfColorOperands(bad), bad)
        }
        for (body, message) in [
            (#"\pdfcolorstack1 push{1 g 1 G}X"#, "stack 0"),
            (#"\pdfcolorstack0 current X"#, "push and pop"),
            (#"\pdfcolorstack0 set{1 g 1 G}X"#, "push and pop"),
            (#"\pdfcolorstack0 pushx{1 g 1 G}X"#, "opening brace"),
            (#"\pdfcolorstack0 push{1 g 0 G}X"#, "payload"),
            (#"\pdfcolorstack0 pop X"#, "empty"),
            (#"\let\P=p \pdfcolorstack0 \P op X"#, "push and pop"),
        ] {
            XCTAssertThrowsError(try pdf(body)) {
                XCTAssertTrue(String(describing: $0).contains(message), "\(body): \($0)")
            }
        }
    }

    func testTokenLoopConditionBreakAndOneLevelSanitization() throws {
        let doc = try TeXEngine.evaluate(entry: "main.tex", files: ["main.tex": #"""
        \makeatletter
        \def\collect#1{\def\out{}\@tfor\item:=#1\do{\edef\out{\out[\item]}}\typeout{OUT=\out}}
        \collect{A {BC} D}\collect{}
        \def\out{}\@tfor\item:=ABC\do{\edef\out{\out\item}\if B\item\@break@tfor\fi}
        \typeout{BREAK=\out}
        \def\pick{expanded}\def\before{A\pick Z}\@onelevel@sanitize\before
        \typeout{AFTER=\before}
        """#])
        XCTAssertEqual(doc.messages, ["OUT=[A][BC][D]", "OUT=", "BREAK=AB", #"AFTER=A\pick Z"#])
    }

    func testCheckCommandWarnsForChangedDefinitionAndKeepsOriginal() throws {
        let doc = try Baren.compile(entry: "main.tex", files: ["main.tex": #"""
        \documentclass{baren}
        \newcommand*\sample[1]{(#1)}
        \CheckCommand*\sample[1]{(#1)}
        \CheckCommand*\sample[1]{[#1]}
        \newcommand\withdefault[2][X]{#1/#2}
        \CheckCommand\withdefault[2][Y]{#1/#2}
        \CheckCommand\withdefault[2][X]{#2/#1}
        \typeout{CURRENT=\sample{A}}
        \begin{document}A\end{document}
        """#])
        XCTAssertEqual(doc.messages.filter { $0.contains("has changed") }.count, 2)
        XCTAssertTrue(doc.messages.contains("CURRENT=(A)"))
    }

    func testKnownKeysSkipUnknownHandlerAndRunNewlyDefinedKeysInOrder() throws {
        let doc = try Baren.compile(entry: "main.tex", files: ["main.tex": #"""
        \documentclass{baren}\ExplSyntaxOn
        \keys_define:nn{demo}{first.code:n={\keys_define:nn{demo}{second.code:n={\typeout{second=##1}}}},
                               unknown.code:n={\typeout{unknown=#1}}}
        \keys_set_known:nn{demo}{absent,first,second={A,B},missing=1}
        \keys_set:nn{demo}{absent=C}
        \ExplSyntaxOff\begin{document}A\end{document}
        """#])
        XCTAssertEqual(doc.messages, ["second=A,B", "unknown=C"])
    }

    func testColoredBoxIsPaintedAtUseAndRestoresOuterInk() throws {
        let doc = try Baren.compile(entry: "main.tex", files: ["main.tex": #"""
        \documentclass{baren}
        \begin{document}
        \setbox0=\hbox{\special{color push rgb 1 0 0}A\special{color pop}B}%
        \special{color push gray .5}\copy0\newpage\copy0\special{color pop}C
        \end{document}
        """#])
        XCTAssertEqual(doc.pages.count, 2)
        let inks = doc.pages.flatMap(\.runs).filter { ["A","B","C"].contains($0.text) }.map(\.fillRGB)
        XCTAssertEqual(inks, [0xff0000, 0x808080, 0xff0000, 0x808080, nil])
        XCTAssertTrue(doc.pages.flatMap { $0.paintOrder ?? [] }.allSatisfy { ["run","rule"].contains($0.kind) })
    }

    func testColorParsingsAndUnsupportedSpecials() throws {
        XCTAssertEqual(DVIColorSpecial.parse("color push cmyk 0 0 .25 0"), .push(0xffffbf))
        XCTAssertEqual(DVIColorSpecial.parse("color push hsb 0.5 1 1"), .push(0x00ffff))
        XCTAssertEqual(DVIColorSpecial.parse("color rgb 1 .5 0"),
                       .setRGB(try RGBComponents(red: 1, green: 0.5, blue: 0)))
        for invalid in ["color pop red", "color push rgb 1 0 2", "color push gray nan", "color push unknown", "ps: painted"] {
            XCTAssertNil(DVIColorSpecial.parse(invalid))
        }
        XCTAssertThrowsError(try Baren.compile(entry: "main.tex", files: ["main.tex":
            #"\documentclass{baren}\begin{document}A\special{color pop}\end{document}"#])) {
            XCTAssertTrue(String(describing: $0).contains("empty DVI color stack"))
        }
    }
}
