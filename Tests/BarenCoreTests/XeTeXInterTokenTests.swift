import XCTest
@testable import BarenCore

final class XeTeXInterTokenTests: XCTestCase {
    private func run(_ body: String, format: XeCharacterFormat? = .latex) throws -> [String] {
        let source = #"""
        \documentclass{baren}
        \endlinechar=-1\relax\newlinechar=-1\relax
        \#(body)
        \begin{document}X\end{document}
        """#
        let job = EngineJob(project: try ProjectInputs(files: ["main.tex": source]), fontProfile: .computerModern,
                            outputProduct: .events, xeInput: format == nil ? nil : XeTeXInputSession(),
                            xeCharacterFormat: format ?? .latex)
        return try job.run("main.tex").messages
    }

    private let pairs = #"""
    \font\testfont=cmr10 at 10pt\relax\testfont
    \XeTeXcharclass65=7\relax\XeTeXcharclass66=9\relax
    \XeTeXcharclass67=4096\relax\XeTeXcharclass68=4095\relax
    \XeTeXinterchartoks 4095 7={\message{L}}\XeTeXinterchartoks 7 4095={\message{R}}
    \XeTeXinterchartoks 4095 9={\message{N}}\XeTeXinterchartoks 9 4095={\message{Q}}
    \XeTeXinterchartoks 7 9={\message{AB}}\XeTeXinterchartoks 9 7={\message{BA}}
    """#

    private func box(_ text: String, setup: String = "", level: Int = 1) throws -> [String] {
        try run(#"""
        \#(pairs)
        \#(setup)
        \XeTeXinterchartokenstate=\#(level)\relax
        \setbox0=\hbox{\#(text)}
        \XeTeXinterchartokenstate=0\relax\message{\number\wd0}
        """#)
    }

    func testPositiveValuesEnableInsertionAndFollowGroups() throws {
        for level in [-1, 0, 1, 2] {
            let hooks = level > 0 ? ["L", "AB", "BA", "R"] : []
            XCTAssertEqual(try box("ABBA", level: level), hooks + ["1911472"])
        }
        let body = #"""
        \let\mode\XeTeXinterchartokenstate
        \def\showmode{\message{\the\mode}}
        \showmode{\advance\mode by 2 \showmode}\showmode
        {\global\mode=1 \showmode}\showmode
        \mode=0\relax
        """#
        XCTAssertEqual(try run(body), ["0", "2", "0", "1", "1"])
        XCTAssertEqual(try run(#"\message{\meaning\XeTeXinterchartokenstate}"#, format: nil), ["undefined"])
    }

    func testExpandedCharactersAndAliasesContinueARun() throws {
        let setup = #"\def\M{AB}\let\Alias=A\chardef\CharA=65\relax"#
        for text in ["AB", #"\M"#, #"\Alias B"#, #"\CharA B"#, #"\char65 B"#,
                     #"A\char66 "#, #"A\iftrue B\fi"#, #"A\iffalse B\fi B"#] {
            XCTAssertEqual(try box(text, setup: setup), ["L", "AB", "Q", "955736"], text)
        }
    }

    func testEndOfRunPrecedesTheCommandThatTerminatesIt() throws {
        XCTAssertEqual(try box(#"A\message{mid}B"#), ["L", "R", "mid", "N", "Q", "955736"])
        for text in [#"A\relax B"#, #"A\kern0pt B"#, "A{}B"] {
            XCTAssertEqual(try box(text), ["L", "R", "N", "Q", "955736"], text)
        }
        for text in ["A{B}A", #"A\hbox{B}A"#] {
            XCTAssertEqual(try box(text), ["L", "R", "N", "Q", "L", "R", "1447257"], text)
        }
    }

    func testIgnoredAndBoundaryCharacters() throws {
        XCTAssertEqual(try box("ACB"), ["L", "AB", "Q", "1410847"])
        XCTAssertEqual(try box("AC"), ["L", "946632"])
        XCTAssertEqual(try box("CCC"), ["1419948"])
        XCTAssertEqual(try box("ADB"), ["L", "R", "N", "Q", "1456359"])
    }

    func testAnInsertionCanConsumeOrReclassifyTheBackedUpCharacter() throws {
        let take = #"\def\take#1{\message{take:[\string#1]}}\XeTeXinterchartoks 7 9={\take}"#
        XCTAssertEqual(try box(#"A\char66 "#, setup: take), ["L", "take:[B]", "491521"])
        let returnIt = #"\def\take#1{\message{take:[\string#1]}#1}\XeTeXinterchartoks 7 9={\take}"#
        XCTAssertEqual(try box("AB", setup: returnIt), ["L", "take:[B]", "N", "Q", "955736"])
        let change = #"\XeTeXinterchartoks 7 9={\XeTeXcharclass66=7\relax}"#
        XCTAssertEqual(try box("AB", setup: change), ["L", "R", "955736"])
        let disable = #"\XeTeXinterchartoks 7 9={\XeTeXinterchartokenstate=0\relax}"#
        XCTAssertEqual(try box("AB", setup: disable), ["L", "955736"])
    }

    func testMaterialStartsInHorizontalModeAndMathHasItsOwnList() throws {
        for start in ["A", #"\Alias"#, #"\CharA"#, #"\char65 "#] {
            for every in [false, true] {
                let body = #"""
                \#(pairs)
                \let\Alias=A\chardef\CharA=65\relax
                \XeTeXinterchartoks 4095 7={\ifhmode\message{H}\else\message{V}\fi}
                \begin{document}
                \everypar{\#(every ? #"\message{P}"# : "")}
                \XeTeXinterchartokenstate=1\relax
                \#(start)\par
                $AB$\par
                $\hbox{AB}$\par
                \XeTeXinterchartokenstate=0\relax\everypar{}\end{document}
                """#
                let prefix = every ? ["P"] : []
                let expected = prefix + ["H", "R"] + prefix + prefix + ["H", "AB", "Q"]
                XCTAssertEqual(try run(body), expected, start)
            }
        }
    }

    func testPackedParagraphEndsTheRunBeforeItsDelimiter() throws {
        for end in ["", #"\par"#] {
            let body = #"""
            \#(pairs)
            \XeTeXinterchartokenstate=1\relax
            \setbox0=\vbox{AB\#(end)}
            \setbox0=\hbox{A}
            \XeTeXinterchartokenstate=0\relax
            """#
            XCTAssertEqual(try run(body), ["L", "AB", "Q", "L", "R"])
        }
    }

    func testAnEmptyExpansionBreaksLigaturesAndKerningButAnEmptyRegisterDoesNot() throws {
        for (word, joined, split) in [("fi", "364090", "382295"), ("AV", "910223", "983042")] {
            let setup = #"""
            \XeTeXcharclass\#(word.utf8.first!)=7\relax
            \XeTeXcharclass\#(word.utf8.last!)=9\relax
            \def\empty{}
            """#
            XCTAssertEqual(try box(word, setup: setup + #"\XeTeXinterchartoks 7 9={}"#), ["L", "Q", joined])
            XCTAssertEqual(try box(word, setup: setup + #"\XeTeXinterchartoks 7 9={\empty}"#), ["L", "Q", split])
        }
        XCTAssertEqual(try box("AB", setup: #"\XeTeXinterchartoks 7 9={C\message{c}}"#),
                       ["L", "c", "Q", "1429052"])
    }

    func testInsertionObservesTheSpaceFactorBeforeReplay() throws {
        let setup = #"""
        \XeTeXcharclass46=9\relax\sfcode65=999 \sfcode46=3000 \sfcode66=1200\relax
        \XeTeXinterchartoks 4095 7={\message{L:\the\spacefactor}}
        \XeTeXinterchartoks 9 4095={}
        """#
        let hook = #"\XeTeXinterchartoks 7 9={\message{in:\the\spacefactor}}"#
        let text = #"A.\message{end:\the\spacefactor}"#
        XCTAssertEqual(try box(text, setup: setup + hook), ["L:999", "in:1000", "end:3000", "673566"])
        XCTAssertEqual(try box(text, setup: setup + #"\XeTeXinterchartoks 7 9={}"#),
                       ["L:999", "end:1000", "673566"])
        XCTAssertEqual(try box("A. B", setup: setup + hook), ["L:999", "in:1000", "N", "1429052"])
    }

    func testPostHookBacksUpANormalTokenOrAFrozenConditionalRelax() throws {
        let split = ["L", "R", "N", "Q", "955736"]
        XCTAssertEqual(try box(#"A\ifnum1=1\fi B"#), split)
        XCTAssertEqual(try box(#"A\ifdim1pt=1pt\fi B"#), split)
        XCTAssertEqual(try box(#"A\ifnum1=1 \fi B"#), ["L", "AB", "Q", "955736"])
        XCTAssertEqual(try box(#"A\noexpand\M B"#, setup: #"\def\M{AB}"#),
                       ["L", "R", "L", "AB", "Q", "1911472"])
        let noPost = #"\def\M{AB}\XeTeXinterchartoks 7 4095={}"#
        XCTAssertEqual(try box(#"A\noexpand\M B"#, setup: noPost), ["L", "N", "Q", "955736"])
    }

    func testLostGlyphStartsANewRunOnlyIfFollowedByACharacter() throws {
        let a = "Missing character U+41 in font nullfont"
        let b = "Missing character U+42 in font nullfont"
        XCTAssertEqual(try box(#"\nullfont AB"#), ["L", a, "N", b, "Q", "0"])
        XCTAssertEqual(try box(#"\nullfont A B"#), ["L", a, "R", "N", b, "Q", "0"])
    }

    func testLetCopiesTheSlotButKeepsAnOrdinaryCharacterMeaning() throws {
        for (hook, width) in [(#"\let\Z="#, "429578"), (#"\copychar"#, "710456"),
                              (#"\pair"#, "991334"), (#"\futurelet\Z\Z"#, "991334")] {
            let result = try run(#"""
            \font\slotfont=eurm10 at 10pt\relax\slotfont
            \XeTeXcharclass0=7\relax\XeTeXcharclass66=9\relax
            \def\copychar#1{\let\Z=#1\ifx\Z#1\else\message{changed}\fi\let\Y=\Z\Y}
            \def\pair#1{{\global\let\Z=#1}\Z{\let\Z=B}\Z}
            \XeTeXinterchartoks 9 7={\#(hook)}\XeTeXinterchartokenstate=1\relax
            \setbox0=\hbox{B\char0 }\XeTeXinterchartokenstate=0\relax
            \message{\number\wd0}
            """#)
            XCTAssertEqual(result, [width], hook)
        }
    }

    func testReplayedCharacterNumbersKeepTheirFontSlot() throws {
        let slots = [("eurm10", 32, "494361"), ("eurm10", 36, "574011"), ("ecrm1000", 255, "327600")]
        for (font, code, width) in slots {
            let setup = #"""
            \font\slotfont=\#(font) at 10pt\relax\slotfont
            \chardef\slot=\#(code)\relax\XeTeXcharclass\#(code)=7\relax
            """#
            for text in [#"\char\#(code) "#, #"\slot"#] {
                XCTAssertEqual(try box(text, setup: setup, level: 0), [width])
                XCTAssertEqual(try box(text, setup: setup), ["L", "R", width])
                let off = #"\XeTeXinterchartoks 4095 7={\XeTeXinterchartokenstate=0\relax}"#
                XCTAssertEqual(try box(text, setup: setup + off), [width])
            }
        }
        for code in [0, 32, 127, 255, 256, 0xE000, 0x10FFFF] {
            let setup = #"\nullfont\XeTeXcharclass\#(code)=7\relax"#
            let text = #"\char\#(code) "#
            let withoutHook = try box(text, setup: setup, level: 0)
            let diagnostic = "Missing character U+" + String(code, radix: 16, uppercase: true) + " in font nullfont"
            XCTAssertEqual(withoutHook.first, diagnostic)
            XCTAssertEqual(try box(text, setup: setup), ["L", diagnostic, "R"] + Array(withoutHook.dropFirst()))
        }
    }

    func testTakingAndReturningACharacterPreservesTheNumericSlotButNotTheReplayFlag() throws {
        let setup = #"""
        \font\slotfont=eurm10 at 10pt\relax\slotfont
        \chardef\slot=36\relax\XeTeXcharclass36=7\relax
        \def\take#1{#1}\def\restore#1{\XeTeXinterchartokenstate=0\relax#1}
        \def\store#1{\def\Z{#1}\Z}
        """#
        for command in [#"\char36 "#, #"\slot"#] {
            for hook in [#"\take"#, #"\store"#, #"\futurelet\next\relax"#, #"\kern0pt"#] {
                let body = setup + #"\XeTeXinterchartoks 9 7={\#(hook)}"#
                XCTAssertEqual(try box("B" + command, setup: body), ["N", "L", "R", "1003589"], hook)
            }
            let disable = setup + #"\XeTeXinterchartoks 9 7={\restore}"#
            XCTAssertEqual(try box("B" + command, setup: disable), ["N", "1003589"])
        }
    }

    func testRecursiveInsertionChecksTheInputStackLimit() throws {
        XCTAssertThrowsError(try box("A", setup: #"\XeTeXinterchartoks 4095 7={A}"#)) { error in
            XCTAssertTrue(String(describing: error).contains("TeX expansion limit exceeded"), "\(error)")
        }
    }

    func testInsertedTokensAndReplayCheckCancellation() async throws {
        for distance in 1...3 {
            let interrupted = Task.detached { () throws -> Bool in
                let job = EngineJob(project: .memory(["main.tex": .text("")]), xeInput: XeTeXInputSession())
                let point = SourcePoint(file: "main.tex", line: 1, column: 1)
                let pair = XeClassPair(left: 4095, right: 0)
                job.state.xeInterTokens[pair] = [TeXToken(symbol: .control("relax"), point: point)]
                guard try job.insertXeTokens(before: "A", category: 11, at: point, origin: .literal) else { return false }
                job.cancellationCheckAt = job.steps + distance
                withUnsafeCurrentTask { $0?.cancel() }
                do {
                    while try job.raw() != nil {}
                } catch is CancellationError { return true }
                return false
            }
            let stopped = try await interrupted.value
            XCTAssertTrue(stopped)
        }
    }

    func testExecutedXeAssignmentsBreakLigaturesAndKerning() throws {
        let setup = #"""
        \font\testfont=cmr10 at 10pt\relax\testfont
        \let\pair\XeTeXinterchartoks \let\kind\XeTeXcharclass
        """#
        for command in [#"\XeTeXinterchartoks 7 9={X}"#, #"\pair 7 9=\toks3 "#,
                        #"\XeTeXcharclass65=7 "#, #"\kind65=9 "#] {
            let body = #"""
            \#(setup)
            \setbox0=\hbox{f\#(command)i}\message{\number\wd0}
            \setbox0=\hbox{A\#(command)V}\message{\number\wd0}
            \setbox0=\hbox{f\Uchar105 }\message{\number\wd0}
            """#
            XCTAssertEqual(try run(body), ["382295", "983042", "364090"], command)
        }
    }

    func testClassAllocationPreservesFormatCountersAndAliases() throws {
        for (format, first, counter) in [(XeCharacterFormat.plain, 4, 27), (.latex, 1, 257)] {
            let source = #"""
            \catcode64=11\relax
            \message{\meaning\xe@alloc@intercharclass}
            \let\New\newXeTeXintercharclass\let\newXeTeXintercharclass\relax
            \def\observe{\message{before:\the\xe@alloc@intercharclass}}
            {\afterassignment\observe\New\Left}
            \New\Right
            \message{\the\Left:\the\Right:\the\allocationnumber:\the\xe@alloc@intercharclass}
            \XeTeXcharclass65=\Left\relax\XeTeXcharclass66=\Right\relax
            \XeTeXinterchartoks\Left\Right={\message{pair}}
            \XeTeXinterchartokenstate=1\relax\setbox0=\hbox{AB}
            \XeTeXinterchartokenstate=0\relax
            """#
            XCTAssertEqual(try run(source, format: format),
                           ["\\count\(counter)", "before:\(first)", "\(first):\(first+1):\(first+1):\(first+1)", "pair"])
        }
    }

    func testClassAllocationIsIndependentOfCountAllocation() throws {
        let counts = String(repeating: #"\newcount\temp\temp=403\relax"#, count: 300)
        let body = #"""
        \catcode64=11\relax
        \newXeTeXintercharclass\first
        \#(counts)
        \newXeTeXintercharclass\later
        \message{\the\first:\the\later:\the\xe@alloc@intercharclass:\the\temp}
        """#
        XCTAssertEqual(try run(body, format: .plain), ["4:5:5:403"])
        XCTAssertEqual(try run(body), ["1:2:2:403"])
    }

    func testClassAllocationDoesNotAliasExplScratchIntegers() throws {
        let source = #"""
        \newXeTeXintercharclass\First
        \ExplSyntaxOn
        \message{\meaning\l_tmpa_int|\meaning\l_tmpb_int|\meaning\g_tmpa_int|\meaning\g_tmpb_int}
        \message{\the\g_tmpa_int}
        \int_gzero:N\g_tmpa_int
        \ExplSyntaxOff
        \newXeTeXintercharclass\Second
        \ExplSyntaxOn
        \message{\the\First|\the\Second|\the\g_tmpa_int}
        \int_gset:Nn\g_tmpa_int{12}
        \tl_map_inline:nn{X}{\message{\the\g_tmpa_int|\the\g__kernel_prg_map_int}}
        \message{\the\g_tmpa_int|\the\g__kernel_prg_map_int}
        \ExplSyntaxOff
        """#
        XCTAssertEqual(try run(source, format: .plain), [
            #"\count29|\count30|\count31|\count32"#, "0", "4|5|0", "12|1", "12|0",
        ])
        XCTAssertEqual(try run(source), [
            #"\count25|\count26|\count27|\count28"#, "0", "1|2|0", "12|1", "12|0",
        ])
    }

    func testPlainScratchIntegersOwnDistinctRegisters() throws {
        let source = #"\documentclass{baren}\begin{document}X\end{document}"#
        let job = EngineJob(project: try ProjectInputs(files: ["main.tex": source]), fontProfile: .computerModern,
                            outputProduct: .events, xeInput: XeTeXInputSession())
        _ = try job.run("main.tex")
        let expected = [27: "xe@alloc@intercharclass", 29: "l_tmpa_int", 30: "l_tmpb_int",
                        31: "g_tmpa_int", 32: "g_tmpb_int", 35: "g__kernel_prg_map_int"]
        for (index, name) in expected {
            let aliases = job.state.definitions.entries.compactMap { symbol, definition -> TeXSymbol? in
                guard case .countRegister(let number) = definition, number == index else { return nil }
                return symbol
            }
            XCTAssertEqual(aliases, [.control(name)])
        }
    }

    func testClassAllocationReservesTheBoundary() throws {
        let source = #"""
        \catcode64=11\relax
        \xe@alloc@intercharclass=4093\relax
        \newXeTeXintercharclass\Last
        \message{\the\Last:\the\allocationnumber:\the\xe@alloc@intercharclass}
        """#
        for format in [XeCharacterFormat.plain, .latex] {
            XCTAssertEqual(try run(source, format: format), ["4094:4094:4094"])
            XCTAssertThrowsError(try run(source + #"\newXeTeXintercharclass\Excess"#, format: format)) {
                XCTAssertTrue(String(describing: $0).contains(#"No room for a new \XeTeXcharclass"#))
            }
        }
        XCTAssertThrowsError(try run(#"\newXeTeXintercharclass\Left"#, format: nil))
    }

    func testInitialTokenListsDifferByFormat() throws {
        let probe = (0...3).flatMap { left in
            (0...3).map { right in #"\message{[\the\XeTeXinterchartoks \#(left) \#(right) ]}"# }
        }.joined(separator: "\n") + #"\message{[\the\XeTeXinterchartoks 4095 3 ]}"#
        let space = #"[\xtxHanSpace ]"#, glue = #"[\xtxHanGlue ]"#
        let tiedSpace = #"[\nobreak \xtxHanSpace ]"#, tiedGlue = #"[\nobreak \xtxHanGlue ]"#
        XCTAssertEqual(try run(probe, format: .plain), [
            "[]", space, space, tiedSpace,
            space, glue, glue, tiedGlue,
            tiedSpace, tiedGlue, tiedGlue, glue,
            space, glue, glue, tiedGlue,
            "[]"
        ])
        XCTAssertEqual(try run(probe), Array(repeating: "[]", count: 17))
        XCTAssertEqual(try run(#"\message{\meaning\XeTeXinterchartoks}"#, format: nil), ["undefined"])
    }

    func testCopiesBetweenNumberedAndPairRegistersAreUnexpanded() throws {
        let body = #"""
        \let\pair\XeTeXinterchartoks
        \toksdef\saved=123 \saved={\test{a}}
        \pair 7 9=\saved\saved={changed}
        \toks0=\pair 7 9 \pair 7 9={new}
        \message{[\the\toks0]/[\the\pair 7 9 ]}
        \pair 9 7=\pair 7 9 \pair 7 9=\pair 7 10
        \message{[\the\pair 9 7 ]/[\the\pair 7 9 ]}
        """#
        XCTAssertEqual(try run(body), [#"[\test {a}]/[new]"#, "[new]/[]"])
    }

    func testClassOperandsAndAfterAssignment() throws {
        let body = #"""
        \let\pair\XeTeXinterchartoks
        \XeTeXcharclass65=7\relax
        \def\showpair{\message{[\the\pair 7 4095 ]}}
        \afterassignment\showpair\pair\XeTeXcharclass65 \numexpr4096-1\relax={first}
        \pair 7 4095=\expandafter{\the\pair 7 4095 second}
        \showpair
        \ExplSyntaxOn\message{\the\tex_XeTeXinterchartoks:D 7~4095~}\ExplSyntaxOff
        """#
        XCTAssertEqual(try run(body), ["[first]", "[firstsecond]", "firstsecond"])
    }

    func testLocalClearAndGlobalOverwrite() throws {
        let body = #"""
        \let\pair\XeTeXinterchartoks
        \def\showpair{\message{[\the\pair 1 2 ]}}
        \pair 1 2={first}{\pair 1 2={}\showpair}\showpair
        {\pair 1 2={local}{\global\pair 1 2={outer}}\showpair}\showpair
        {\globaldefs=-1\relax \global\pair 1 2={local}\showpair}\showpair
        """#
        XCTAssertEqual(try run(body), ["[]", "[first]", "[outer]", "[outer]", "[local]", "[outer]"])
    }

    func testBothClassOperandsRejectOutOfRangeAndIgnoredValues() throws {
        for pair in ["-1 0", "0 -1", "1 4096", "4096 1", "4097 2", "2 4097"] {
            for body in [#"\XeTeXinterchartoks \#(pair)={X}"#, #"\message{\the\XeTeXinterchartoks \#(pair) }"#] {
                XCTAssertThrowsError(try run(body)) { error in
                    XCTAssertTrue(String(describing: error).contains("0...4095"))
                }
            }
        }
    }

    func testClearingReleasesALiveListSlot() throws {
        let full = (0..<4096).map { "\\XeTeXinterchartoks 1 \($0)={X}" }.joined(separator: "\n")
        let another = #"\XeTeXinterchartoks 2 2={Z}\message{\the\XeTeXinterchartoks 2 2 }"#
        XCTAssertThrowsError(try run(full + "\n" + another)) { error in
            XCTAssertTrue(String(describing: error).contains("Too many XeTeX inter-character"))
        }
        XCTAssertEqual(try run(full + "\n\\XeTeXinterchartoks 1 0={}\n" + another), ["Z"])
        let localClear = #"{\XeTeXinterchartoks 1 0={}\global\XeTeXinterchartoks 2 2={Z}}"#
        XCTAssertThrowsError(try run(full + "\n" + localClear)) { error in
            XCTAssertTrue(String(describing: error).contains("Too many XeTeX inter-character"))
        }
    }
}
