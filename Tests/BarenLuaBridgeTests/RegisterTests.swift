import BarenCore
import BarenLua
import BarenLuaBridge
import XCTest

final class RegisterTests: XCTestCase {
    private func files(_ body: String) -> [String: String] {
        ["probe.cls": "", "main.tex": "\\documentclass{probe}\n\\begin{document}\n" + body + "\n\\end{document}\n"]
    }

    private func evaluate(_ body: String, work: Int = 8_000_000,
                          checkpoint: @escaping () throws -> Void = {}) throws -> EngineResult {
        try LuaTeXRegisters.evaluate(entry: "main.tex", files: files(body), generation: 19,
                                    work: work, checkpoint: checkpoint)
    }

    func testLocalWritesShareTheOutputGroupAndRestoreAtShipout() throws {
        let result = try evaluate(#"""
        \count500=20 \dimen500=20sp\relax A
        \write16{W:\directlua{tex.setcount(500,7) tex.setdimen(500,9)}\the\count500}
        \write16{X:\the\count500,\number\dimen500}
        \message{PRE:\the\count500}
        \newpage\message{POST:\the\count500,\number\dimen500}B
        """#)
        XCTAssertEqual(result.messages, ["PRE:20", "W:7", "X:7,9", "POST:20,20"])
    }

    func testShipoutCannotPublishAStalePageNumber() throws {
        for scope in ["", "\"global\","] {
            let change = #"\directlua{tex.setcount(\#(scope)0,5)}"#
            for source in [
                #"A\write16{W:\#(change)\the\count0}\newpage B"#,
                #"\vsize=40pt\output{\shipout\box255}\hbox{A\write16{W:\#(change)\the\count0}}\penalty-10000"#
            ] {
                XCTAssertThrowsError(try evaluate(source)) {
                    XCTAssertTrue(String(describing: $0).contains("cannot change the page counter during shipout"))
                }
            }
            let result = try evaluate(#"A\immediate\write16{W:\#(change)\the\count0}\newpage\message{P:\the\count0}B"#)
            XCTAssertEqual(result.messages, ["W:5", "P:6"])
        }
    }

    func testStandardShipoutDiagnosesLayoutDimensions() {
        XCTAssertThrowsError(try evaluate(#"A\write16{\directlua{tex.setdimen(117,12345)}}\newpage B"#)) {
            XCTAssertTrue(String(describing: $0).contains("cannot change the layout dimension \\textwidth"))
        }
    }

    func testShipoutRejectsColumnGeometryAtTheLuaChunk() {
        let dimensions = [(111, "oddsidemargin"), (112, "evensidemargin"),
                          (113, "headheight"), (114, "headsep"), (120, "columnseprule")]
        for (index, name) in dimensions {
            for prefix in ["", "\"global\","] {
                var project = files(#"A\write16{\directlua{tex.setdimen(\#(prefix)\#(index),6553600)}}\newpage B"#)
                project["probe.cls"] = #"\textwidth=300pt \textheight=400pt \oddsidemargin=10pt \evensidemargin=10pt \relax"#
                XCTAssertThrowsError(try LuaTeXRegisters.evaluate(
                    entry: "main.tex", files: project, generation: 19, checkpoint: {})) {
                    let diagnostic = String(describing: $0)
                    XCTAssertTrue(diagnostic.contains("main.tex:3:"), diagnostic)
                    XCTAssertTrue(diagnostic.contains("cannot change the layout dimension \\" + name), diagnostic)
                }
            }
        }
        XCTAssertThrowsError(try evaluate(#"A\write16{\directlua{tex.setdimen(120,12345)}}\newpage B"#)) {
            XCTAssertTrue(String(describing: $0).contains("cannot change the layout dimension \\columnseprule"))
        }
    }

    func testShipoutKeepsOrdinaryWritesWithAndWithoutColumnGeometry() throws {
        let result = try evaluate(#"A\write16{H:\directlua{tex.setdimen(113,12345)}\number\dimen113}\newpage B"#)
        XCTAssertEqual(result.messages, ["H:12345"])
        var project = files(#"""
        A\write16{D:\directlua{tex.setdimen("global",118,12345) tex.setcount("global",500,9)}\number\dimen118}
        \newpage\message{P:\number\dimen118,\number\count500}B
        """#)
        project["probe.cls"] = #"\textwidth=300pt \textheight=400pt \oddsidemargin=10pt \evensidemargin=10pt \relax"#
        let columns = try LuaTeXRegisters.evaluate(entry: "main.tex", files: project, generation: 19,
                                                  checkpoint: {})
        XCTAssertEqual(columns.messages, ["D:12345", "P:12345,9"])
    }

    func testDeferredFloatDefaultsCannotOutliveTheShippedColumn() throws {
        for (index, live, initial) in [(185, 179, 2), (186, 181, 1), (187, 182, 3)] {
            var project = files(#"A\write16{\directlua{tex.setcount("global",\#(index),0)}}\newpage B"#)
            project["probe.cls"] = #"\textwidth=300pt \textheight=400pt \oddsidemargin=10pt \evensidemargin=10pt \relax"#
            XCTAssertThrowsError(try LuaTeXRegisters.evaluate(
                entry: "main.tex", files: project, generation: 19, checkpoint: {})) {
                XCTAssertTrue(String(describing: $0).contains("cannot change float defaults globally"))
            }

            let local = try evaluate(#"""
            A\write16{W:\directlua{tex.setcount(\#(index),0)}\the\count\#(index)}
            \newpage\message{N:\the\count\#(index),\the\count\#(live)}B
            """#)
            XCTAssertEqual(local.messages, ["W:0", "N:\(initial),\(initial)"])
            let body = try evaluate(#"""
            A\directlua{tex.setcount("global",\#(index),0)}
            \newpage\message{N:\the\count\#(index),\the\count\#(live)}B
            """#)
            XCTAssertEqual(body.messages, ["N:0,0"])
        }
    }

    func testGlobalFloatDefaultsAreRejectedThroughoutCustomOutput() throws {
        let change = #"\directlua{tex.setcount("global",187,0)}"#
        for body in [
            #"\output{\shipout\box255}\hbox{A\write16{\#(change)}}"#,
            #"\output{\#(change)\shipout\box255}\hbox{A}"#
        ] {
            let source = #"\begingroup\vsize=40pt \#(body)\penalty-10000 \endgroup B"#
            XCTAssertThrowsError(try evaluate(source)) {
                let message = String(describing: $0)
                XCTAssertTrue(message.contains("cannot change float defaults globally during output"), message)
            }
        }
        let body = try evaluate(#"A\immediate\write16{\#(change)}\newpage\message{N:\the\count187,\the\count182}B"#)
        XCTAssertEqual(body.messages, ["", "N:0,0"])
    }

    func testFloatDefaultsInPageWrappersCannotChangeTheFollowingColumn() {
        for command in ["@opcol", "@outputpage"] {
            for prefix in ["", "\"global\","] {
                let change = #"\directlua{tex.setcount(\#(prefix)187,0)}"#
                for action in [change + #"\SavedOut"#, #"\SavedOut"# + change] {
                    let source = #"""
                    \makeatletter\let\SavedOut\\#(command)
                    \def\\#(command){\#(action)}A\newpage
                    \let\\#(command)\SavedOut\message{N:\the\count187,\the\count182}B
                    """#
                    XCTAssertThrowsError(try evaluate(source)) {
                        let message = String(describing: $0)
                        XCTAssertTrue(message.contains("cannot change float defaults"), message)
                    }
                }
            }
        }
    }

    func testAftergroupCannotEscapeTheShipoutScopeWithAFloatDefault() throws {
        for index in 185...187 {
            for timing in ["before", "after"] {
                let body = #"""
                \def\Late{\directlua{tex.setcount(\#(index),0)}}
                \AddToHook{shipout/\#(timing)}{\aftergroup\Late}
                A\newpage B
                """#
                XCTAssertThrowsError(try evaluate(body)) {
                    let message = String(describing: $0)
                    XCTAssertTrue(message.contains("cannot change float defaults"), message)
                }
            }
        }
        let nested = try evaluate(#"""
        \def\Late{\directlua{tex.setcount(187,0)}}
        \AddToHook{shipout/before}{{\aftergroup\Late}}
        A\newpage\message{N:\the\count187,\the\count182}B
        """#)
        XCTAssertEqual(nested.messages, ["N:3,3"])
    }

    func testPageWrapperCannotReplaceColumnCountsOrDimensions() {
        func check(_ change: String, _ detail: String, file: StaticString = #filePath, line: UInt = #line) {
            let source = #"""
            \makeatletter\let\SavedOut\@opcol
            \def\@opcol{\SavedOut\directlua{\#(change)}}A\newpage
            \let\@opcol\SavedOut B
            """#
            XCTAssertThrowsError(try evaluate(source), file: file, line: line) {
                let message = String(describing: $0)
                XCTAssertTrue(message.contains("cannot change " + detail), message, file: file, line: line)
            }
        }
        for i in 179...182 {
            check(#"tex.setcount("global",\#(i),9)"#, "live float counts")
            check("tex.setcount(\(i),9)", "live float counts")
        }
        check("tex.setcount(188,0)", "float defaults")
        for i in [124, 129, 130, 131, 132, 133, 134, 135] {
            check(#"tex.setdimen("global",\#(i),1234567)"#, "the column dimension")
        }
    }

    func testTwoColumnWrapperCannotSetSpanningQuotas() {
        for index in [180, 188] {
            let body = #"""
            \makeatletter\twocolumn\let\SavedOut\@outputpage
            \def\@outputpage{\directlua{tex.setcount(\#(index),0)}\SavedOut}
            A\newpage B\newpage\let\@outputpage\SavedOut C
            """#
            XCTAssertThrowsError(try evaluate(body)) {
                let message = String(describing: $0)
                XCTAssertTrue(message.contains("Lua cannot change"), message)
            }
        }
    }

    func testWrapperGroupsOutliveTheActualShipoutGroup() {
        for index in 185...187 {
            for wrapper in [#"\begingroup\SavedOut\endgroup"#, #"{\SavedOut}"#] {
                for extra in ["", #"\let\SavedPage\@outputpage\def\@outputpage{\begingroup\SavedPage\endgroup}"#] {
                    let source = #"""
                    \makeatletter\let\SavedOut\@opcol
                    \def\@opcol{\#(wrapper)}\#(extra)
                    \def\Late{\directlua{tex.setcount(\#(index),0)}}
                    \AddToHook{shipout/after}{\aftergroup\Late}
                    A\newpage B
                    """#
                    XCTAssertThrowsError(try evaluate(source)) {
                        let message = String(describing: $0)
                        XCTAssertTrue(message.contains("cannot change float defaults"), message)
                    }
                }
            }
        }
    }

    func testDirectDeferredLocalCountUsesItsCallersOutputGroup() throws {
        for (index, original) in [(185, 2), (186, 1), (187, 3)] {
            let result = try evaluate(#"""
            \count500=55\relax
            \begingroup\vsize=40pt
            \output{\shipout\box255 \global\count500=\count\#(index)}
            \hbox{A\write16{\directlua{tex.setcount(\#(index),0)}}}
            \penalty-10000 \endgroup
            \message{N:\the\count500,\the\count\#(index)}B
            """#)
            XCTAssertEqual(result.messages, ["", "N:0,\(original)"])
        }
    }

    func testListMarginUnderColumnGeometryOnlyChangesTheRegister() throws {
        var project = files(#"""
        \leftmargin=76543sp\relax
        A\write16{L:\directlua{tex.setdimen(54,12345)}\number\leftmargin}
        \newpage\message{P:\number\leftmargin}
        B\write16{G:\directlua{tex.setdimen("global",54,23456)}\number\leftmargin}
        \newpage\message{Q:\number\leftmargin}C
        """#)
        project["probe.cls"] = #"\textwidth=300pt \textheight=400pt \oddsidemargin=10pt \evensidemargin=10pt \relax"#
        let job = try LuaTeXRegisters.evaluate(entry: "main.tex", files: project, generation: 19, checkpoint: {})
        XCTAssertEqual(job.messages, ["L:12345", "P:76543", "G:23456", "Q:23456"])
        XCTAssertThrowsError(try evaluate(#"A\write16{\directlua{tex.setdimen(54,12345)}}\newpage B"#)) {
            XCTAssertTrue(String(describing: $0).contains("cannot change the layout dimension \\leftmargin"))
        }
    }

    func testScanOpeningBraceSkipsRelaxAndTheExpansionOfAnAlias() throws {
        let job = try evaluate(#"""
        \let\skipme=\relax \def\more{\skipme\relax}
        \directlua \relax \more \skipme {tex.setcount(500,19)}
        \directlua\noexpand\relax{tex.setcount(501,20)}
        \message{R:\the\count500,\the\count501}
        \dimendef\mylength=500 \mylength=1sp\relax
        \addtolength{\mylength}{\directlua{tex.setdimen(500,10)}5sp}
        \message{D:\number\mylength}
        """#)
        XCTAssertEqual(job.messages, ["R:19,20", "D:15"])
        XCTAssertThrowsError(try evaluate(#"\directlua\relax 0{bad()}"#))
    }

    func testDeferredChunkSeesTheShippedPage() throws {
        let result = try evaluate(#"""
        \newcounter{sample}[page]\edef\which{\the\allocationnumber}\setcounter{sample}{17}
        \count500=20\relax A
        \write16{W:\directlua{tex.setcount("global",500,tex.getcount(0))}\the\count0}
        \directlua{tex.setcount(501,tex.getcount(\which))}
        \message{PRE:\the\count500,\the\count501}
        \newpage
        \directlua{tex.setcount(501,tex.getcount(\which))}
        \message{POST:\the\count500,\the\count501,\the\count0}B
        """#)
        XCTAssertEqual(result.messages, ["PRE:20,17", "W:1", "POST:1,0,2"])
    }

    func testArithmeticReadsTheDestinationAfterExpandingTheOperand() throws {
        let result = try evaluate(#"""
        \count500=1\relax
        \advance\count500 by\directlua{tex.setcount(500,10)}5\relax
        \message{A\the\count500}
        \multiply\count500 by\directlua{tex.setcount(500,10)}5\relax
        \message{M\the\count500}
        \divide\count500 by\directlua{tex.setcount(500,10)}5\relax
        \message{D\the\count500}
        \dimen500=1sp\relax
        \advance\dimen500 by\directlua{tex.setdimen(500,10)}5sp\relax
        \message{A\number\dimen500}
        \multiply\dimen500 by\directlua{tex.setdimen(500,10)}5\relax
        \message{M\number\dimen500}
        \divide\dimen500 by\directlua{tex.setdimen(500,10)}5\relax
        \message{D\number\dimen500}
        """#)
        XCTAssertEqual(result.messages, ["A15", "M50", "D2", "A15", "M50", "D2"])
    }

    func testArithmeticRegisterAliasesKeepThePrefixAndGroup() throws {
        let result = try evaluate(#"""
        \countdef\run=500\relax \run=2\relax
        \begingroup
          \advance\run by\directlua{tex.setcount(500,10)}5\relax
          \message{local \the\run}
        \endgroup
        \message{restored \the\run}
        \begingroup
          \global\multiply\run by\directlua{tex.setcount(500,10)}5\relax
        \endgroup
        \message{global \the\run}
        """#)
        XCTAssertEqual(result.messages, ["local 15", "restored 2", "global 50"])
    }

    func testExpansionAndBidirectionalVisibility() throws {
        let result = try evaluate(#"""
        \count500=10\relax \dimen500=15sp\relax
        \def\idx{500}
        \ifdefined\directlua\else\errmessage{missing directlua}\fi
        \iffalse\directlua{bad()}\fi
        \directlua{
          if not (tex.getcount(\idx) == 10 and tex.getdimen(\idx) == 15) then bad() end
          get = tex.getcount
          tex.setcount(\idx, 20)
          tex.setdimen(\idx, 25)
        }
        \ifnum\count500=20\relax\else\errmessage{bad count}\fi
        \ifdim\dimen500=25sp\relax\else\errmessage{bad dimen}\fi
        \count500=30\relax
        \directlua{if not (get(500) == 30.0) then bad() end}
        \message{registers verified}
        """#)
        XCTAssertTrue(result.messages.contains("registers verified"))
    }

    func testExpansionExecutesBeforeDefinitionAndHonorsLocalScope() throws {
        let result = try evaluate(#"""
        \count500=1\relax
        \edef\Probe{\directlua{tex.setcount(500,2)}}
        \ifnum\count500=2\relax\else\errmessage{deferred}\fi
        \directlua{if not (token.get_macro("Probe")=="") then bad() end}
        \let\alias=\directlua
        \begingroup
          \xdef\Pair{A\alias{tex.setcount(500,3)}B}
          \ifnum\count500=3\relax\else\errmessage{alias}\fi
        \endgroup
        \directlua{if not (tex.getcount(500)==2 and token.get_macro("Pair")=="AB") then bad() end}
        \message{expansion done}
        """#)
        XCTAssertTrue(result.messages.contains("expansion done"))
    }

    func testExpandafterAndNoexpandPreserveTimingOfAliases() throws {
        let result = try evaluate(#"""
        \count500=1\relax
        \let\alias=\directlua
        \def\check{\ifnum\count500=2\relax\else\errmessage{early}\fi}
        \expandafter\check\alias{tex.setcount(500,2)}
        \edef\Later{\noexpand\directlua{tex.setcount(500,4)}}
        \edef\Last{\noexpand\alias{tex.setcount(500,5)}}
        \check
        \Later
        \ifnum\count500=4\relax\else\errmessage{first}\fi
        \Last
        \ifnum\count500=5\relax\else\errmessage{second}\fi
        \message{timing done}
        """#)
        XCTAssertTrue(result.messages.contains("timing done"))
    }

    func testParagraphTokensAreOmittedOnlyAfterExpansion() throws {
        let doc = try evaluate(#"""
        \def\FromMacro{\par}
        \directlua{
          local a = 6

          tex.setcount(500, a + 1\par\FromMacro 2)
        }
        \message{first:\the\count500}
        \begingroup
          \def\par{3}
          \directlua{tex.setcount(500, 1\par2)}
          \message{expanded:\the\count500}
          \directlua{tex.setcount(500, 1\noexpand\par2)}
          \message{retained:\the\count500}
        \endgroup
        \message{restored:\the\count500}
        """#)
        XCTAssertEqual(doc.messages, ["first:18", "expanded:132", "retained:12", "restored:18"])
    }

    func testParagraphSpellingDoesNotHideAliasesOrOtherControls() throws {
        for command in [#"\let\Other\par\directlua{a=1\Other2}"#, #"\directlua{a=1\relax2}"#] {
            XCTAssertThrowsError(try evaluate(command)) {
                XCTAssertTrue(String(describing: $0).contains("Unsupported token in directlua source"))
            }
        }
        var sources: [[UInt8]] = []
        _ = try TeXEngine.evaluateWithLuaChunks(
            entry: "main.tex", files: files(#"""
            \directlua{A\string\par B}
            \directlua{A\detokenize{\par}B}
            \let\par\relax
            \directlua{A\par B}
            """#)
        ) { code, _ in sources.append(code) }
        XCTAssertEqual(sources.map { String(decoding: $0, as: UTF8.self) }, [#"A\parB"#, #"A\par B"#, "AB"])
    }

    func testExpandedArgumentsAndConstructedNamesRunOnce() throws {
        _ = try evaluate(#"""
        \count500=2\relax
        \directlua{tex.setcount(501,\directlua{tex.setcount(500,tex.getcount(500)+1)}\number\count500)}
        \expandafter\def\csname New\directlua{tex.setcount(500,tex.getcount(500)+1)}Probe\endcsname{ok}
        \iftrue\else\directlua{bad()}\fi
        \directlua{
          if not (tex.getcount(500)==4 and tex.getcount(501)==3
            and token.get_macro("NewProbe")=="ok") then bad() end
        }
        """#)
    }

    func testPrefixAppliesToFollowingTeXAssignmentAndMathRestoresRegisters() throws {
        _ = try evaluate(#"""
        \count500=1\relax \count501=0\relax
        \begingroup
          \global\directlua{tex.setcount(500,2)}\count501=7\relax
          \directlua{if not (tex.getcount(500)==2 and tex.getcount(501)==7) then bad() end}
        \endgroup
        \directlua{if not (tex.getcount(500)==1 and tex.getcount(501)==7) then bad() end}
        \setbox0=\hbox{$\directlua{tex.setcount(500,3); seen=tex.getcount(500)}$}
        \directlua{if not (seen==3 and tex.getcount(500)==1) then bad() end}
        """#)
    }

    func testUnsupportedContextsNeverDispatchAChunk() {
        for source in [#"\begin{tabular}{c}A\directlua{bad()}B\end{tabular}"#,
                       #"$\begin{array}{c}A\directlua{bad()}B\end{array}$"#, #"\directlua 0{bad()}"#] {
            XCTAssertThrowsError(try TeXEngine.evaluateWithLuaChunks(entry: "main.tex", files: files(source)) { _, _ in
                XCTFail("Unexpected chunk for \(source)")
            }) { XCTAssertTrue($0 is EngineDiagnostic, String(describing: $0)) }
        }
    }

    func testNestedGroupRestorationAndGlobalDefinitions() throws {
        _ = try evaluate(#"""
        \count500=10\relax \dimen500=10sp\relax
        \begingroup
          \directlua{tex.setcount(500,20); tex.setdimen(500,20)}
          \begingroup
            \directlua{tex.setcount(500,30); tex.setdimen(500,30)}
          \endgroup
          \directlua{
            if not (tex.getcount(500) == 20 and tex.getdimen(500) == 20) then bad() end
          }
          \begingroup
            \directlua{
              tex.setcount("global",500,40); tex.setdimen("global",500,40)
              tex.setcount(500,41); tex.setdimen(500,41)
            }
          \endgroup
          \directlua{
            if not (tex.getcount(500) == 40 and tex.getdimen(500) == 40) then bad() end
          }
        \endgroup
        \ifnum\count500=40\relax\else\errmessage{bad count}\fi
        \ifdim\dimen500=40sp\relax\else\errmessage{bad dimen}\fi
        \begingroup
          \globaldefs=1\relax
          \directlua{tex.setcount(500,50); tex.setdimen(500,50)}
        \endgroup
        \ifnum\count500=50\relax\else\errmessage{bad count}\fi
        \ifdim\dimen500=50sp\relax\else\errmessage{bad dimen}\fi
        \begingroup
          \globaldefs=-1\relax
          \directlua{tex.setcount("global",500,60); tex.setdimen("global",500,60)}
        \endgroup
        \ifnum\count500=60\relax\else\errmessage{bad count}\fi
        \ifdim\dimen500=60sp\relax\else\errmessage{bad dimen}\fi
        """#)
    }

    func testNumericBoundaries() throws {
        _ = try evaluate(#"""
        \count32767=7\relax
        \directlua{
          if not (tex.getcount(32767.0) == 7) then bad() end
          tex.setcount(500,-2147483647)
          tex.setdimen(0,17)
          tex.setcount(65535,2147483647)
          tex.setdimen(65535,-1073741823)
          if not (tex.getcount(500) == -2147483647 and tex.getcount(65535) == 2147483647
            and tex.getdimen(65535) == -1073741823 and tex.getdimen(0) == 17) then bad() end
        }
        """#)

        for expression in ["tex.getcount(-1)", "tex.setdimen(65536,0)", "tex.setcount(0,2147483648)",
                           "tex.setdimen(0,1073741824)", "tex.setdimen(0,-9223372036854775807-1)"] {
            XCTAssertThrowsError(try evaluate("\\directlua{" + expression + "}")) {
                XCTAssertTrue($0 is EngineDiagnostic, String(describing: $0))
            }
        }
        for expression in [#"tex.getcount("500")"#, "tex.getcount(0.5)", "tex.getcount(500,101)",
                           "tex.setcount(0,12.6)", #"tex.setdimen(0,"1pt")"#, #"tex.setcount("local",0,1)"#] {
            XCTAssertThrowsError(try evaluate("\\directlua{" + expression + "}")) {
                guard case .arguments? = $0 as? LuaTeXRegisters.Failure else {
                    return XCTFail("Expected argument error, got \($0)")
                }
            }
        }
    }

    func testFailedChunkDiscardsJobAndStopsTheRemainingTeX() throws {
        XCTAssertThrowsError(try evaluate(#"""
        \directlua{tex.setcount(500,8); tex.setcount(101,false)}
        \errmessage{this must not execute}
        """#)) {
            XCTAssertEqual($0 as? LuaTeXRegisters.Failure, .arguments("setcount"))
        }
        _ = try evaluate(#"""
        \directlua{
          if not (tex.getcount(500) == 0) then bad() end
          if io or os or package or require or load or tex.run then bad() end
        }
        """#)
    }

    func testCancellationAndDispatchLimit() {
        enum Cancelled: Error { case now }
        XCTAssertThrowsError(try evaluate(#"\directlua{tex.setcount(500,1)}"#, checkpoint: {
            throw Cancelled.now
        })) { XCTAssertTrue($0 is Cancelled) }
        XCTAssertThrowsError(try evaluate(#"""
        \directlua{for i=1,4097 do tex.getcount(500) end}
        """#)) {
            XCTAssertEqual($0 as? LuaTeXRegisters.Failure, .dispatchLimit)
        }
    }

    func testRegisterAccessExpiresAfterBothSuccessfulAndFailedCallbacks() throws {
        enum Stop: Error { case now }
        var previous: ExperimentalTeXRegisters?
        _ = try TeXEngine.evaluateWithLuaChunks(entry: "main.tex", files: files(#"""
        \directlua{first}
        \directlua{second}
        """#)) { source, registers in
            if String(decoding: source, as: UTF8.self) == "second" {
                let old = try XCTUnwrap(previous)
                XCTAssertThrowsError(try old.read(.count, at: 500))
                XCTAssertEqual(try registers.read(.count, at: 500), 5)
            } else {
                try registers.write(.count, at: 500, value: 5, explicitlyGlobal: false)
            }
            previous = registers
        }
        let old = try XCTUnwrap(previous)
        XCTAssertThrowsError(try old.read(.count, at: 500))

        XCTAssertThrowsError(try TeXEngine.evaluateWithLuaChunks(
            entry: "main.tex", files: files(#"\directlua{stop}"#)
        ) { _, registers in
            previous = registers
            throw Stop.now
        }) { XCTAssertTrue($0 is Stop) }
        let failed = try XCTUnwrap(previous)
        XCTAssertThrowsError(try failed.write(.count, at: 500, value: 5, explicitlyGlobal: false))
    }

    func testDefaultTeXJobDoesNotEnableDirectLua() throws {
        _ = try TeXEngine.evaluate(entry: "main.tex", files: files(#"""
        \ifdefined\directlua\errmessage{unexpected directlua}\fi
        """#))
        XCTAssertThrowsError(try TeXEngine.evaluate(
            entry: "main.tex", files: files(#"\directlua{tex.setcount(500,8)}"#)
        ))
    }
}
