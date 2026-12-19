import XCTest
@testable import BarenCore

final class PrimitiveAlignmentPrefixTests: XCTestCase {
    private func compile(_ body: String) throws -> CompilationOutput {
        try Baren.compileProject(entry: "main.tex", files: ["main.tex":
            #"\documentclass{baren}\pagestyle{empty}\begin{document}"# + body +
            #"\typeout{DIM=\number\wd0/\number\ht0/\number\dp0}\box0\end{document}"#],
            fontProfile: .computerModern)
    }

    // The pinned LaTeX format gives the same cell widths when the
    // condition or delimiter is scanned again in a nested expansion.
    func testNestedExpansionsResumeAtTheRightColumnAndRow() throws {
        for definition in [
            #"\def\A#1{\iffalse{hi}ABC\else#1\fi}"#,
            #"\def\A#1{\iftrue#1\else\iftrue#1\else{ABC}\fi\fi}"#,
            #"\def\AA#1#2{#2}\def\A#1{\AA{a{b}c}{#1}}"#,
            #"\def\AA#1,#2\STOP{#2}\def\A#1{\AA aaaa{bcd},#1\STOP}"#,
            #"\def\ABCDEFGHIJK#1{#1}\def\A#1{\csname ABCDEFGHIJK\endcsname{#1}}"#,
        ] {
            let result = try compile(definition + #"""
            \def\Pre{\edef\B{\A{C}}\B}\def\Post{\edef\B{\A{D}}\B}
            \baselineskip=12pt\setbox0=\vbox{\halign{\Pre#\Post&#\cr
              \edef\B{\A{A}}\B&B\cr\edef\B{\A{A}}\B&C\cr}}
            """#)
            XCTAssertEqual(result.document.messages, ["DIM=1938776/1234260/0"], definition)
            XCTAssertEqual(result.document.pages.flatMap(\.runs).map(\.text).joined(), "CADBCADC", definition)
        }
    }

    func testInnerAlignmentReadsCannotHideTheOuterTerminator() throws {
        let result = try compile(#"""
        \def\A#1{\iffalse{hi}ABC\else#1\fi}
        \baselineskip=12pt\setbox0=\vbox{\halign{#&#\cr
          \vbox{\halign{#&#\cr\A{A}&D\cr}}&B\cr
          \vbox{\halign{#&#\cr\A{A}&D\cr}}&C\cr}}
        """#)
        XCTAssertEqual(result.document.messages, ["DIM=1465460/1234260/0"])
        XCTAssertEqual(result.document.pages.flatMap(\.runs).map(\.text).joined(), "ADBADC")
    }

    func testExpansionInMessageDoesNotModifyTheOuterCell() throws {
        let result = try compile(#"""
        \def\A#1{\iftrue#1\else\iftrue#1\else{ABC}\fi\fi}
        \setbox0=\vbox{\halign{#&#\cr \typeout{TRACE=\A{X}\A{Y}}\A{A}&B\cr}}
        """#)
        XCTAssertEqual(result.document.messages, ["TRACE=XY", "DIM=955736/447828/0"])
        XCTAssertEqual(result.document.pages.flatMap(\.runs).map(\.text).joined(), "AB")
    }

    func testSuffixArgumentCannotReadThePrivateTemplateEnd() {
        XCTAssertThrowsError(try compile(#"""
        \def\G#1\stop{X}\setbox0=\vbox{\halign{#\G abcdefgh\cr A\cr}}
        """#)) { error in
            XCTAssertTrue(String(describing: error).contains("Forbidden alignment template end"))
        }
    }

    func testLookaheadPrefixMayOpenAnImplicitHorizontalBox() throws {
        let result = try compile(#"\def\Start{\hbox\bgroup}\def\Peek{\futurelet\Next\Start}\setbox0=\vbox{\halign{\Peek#\egroup\cr A\cr}}"#)
        XCTAssertEqual(result.document.messages, ["DIM=491521/447828/0"])
        XCTAssertEqual(result.document.pages.flatMap(\.runs).map(\.text).joined(), "A")
    }

    func testLookaheadPrefixMayOpenAnImplicitSimpleGroup() throws {
        let result = try compile(#"\def\Start{\bgroup}\def\Peek{\futurelet\Next\Start}\setbox0=\vbox{\halign{\Peek#\egroup\cr A\cr}}"#)
        XCTAssertEqual(result.document.messages, ["DIM=491521/447828/0"])
    }

    func testLookaheadPrefixLeavesColumnAndRowTerminatorsVisible() throws {
        let result = try compile(#"\def\Start{\hbox\bgroup}\def\Peek{\futurelet\Next\Start}\setbox0=\vbox{\halign{\Peek#\egroup&\Peek#\egroup\cr A&B\cr}}"#)
        XCTAssertEqual(result.document.messages, ["DIM=955736/447828/0"])
        XCTAssertEqual(result.document.pages.flatMap(\.runs).map(\.text).joined(), "AB")
    }

    func testLookaheadOfEmptyFirstCellRunsItsSuffixBeforeTheNextCell() throws {
        let result = try compile(#"\def\Start{\hbox\bgroup}\def\Peek{\futurelet\Next\Start}\setbox0=\vbox{\halign{\Peek#\egroup&\Peek#\egroup\cr &B\cr}}"#)
        XCTAssertEqual(result.document.messages, ["DIM=464215/447828/0"])
        XCTAssertEqual(result.document.pages.flatMap(\.runs).map(\.text).joined(), "B")
    }

    func testImplicitPrefixGroupsStillRestoreLocalAssignments() throws {
        let result = try compile(#"\count255=7\def\Start{\bgroup\count255=9}\def\Peek{\futurelet\Next\Start}\setbox0=\vbox{\halign{\Peek#\egroup\cr A\cr}}\typeout{OUTER=\the\count255}"#)
        XCTAssertEqual(result.document.messages, ["OUTER=7", "DIM=491521/447828/0"])
    }

    func testNestedAlignmentHasItsOwnInputBraceState() throws {
        let result = try compile(#"\def\Start{\hbox\bgroup}\def\Peek{\futurelet\Next\Start}\setbox0=\vbox{\halign{\Peek#\egroup&\Peek#\egroup\cr \vbox{\halign{#&#\cr A&B\cr}}&C\cr}}"#)
        XCTAssertEqual(result.document.messages, ["DIM=1429052/447828/0"])
    }

    func testRepeatedTemplateStartsAnIndependentEntryState() throws {
        let result = try compile(#"\def\Start{\hbox\bgroup}\def\Peek{\futurelet\Next\Start}\setbox0=\vbox{\halign{\Peek#\egroup&&\Peek#\egroup\cr A&B&C\cr}}"#)
        XCTAssertEqual(result.document.messages, ["DIM=1429052/447828/0"])
    }

    func testPrefixCanConsumeItsFirstEntryTokenAsAnArgument() throws {
        let result = try compile(#"\def\Start#1{\hbox\bgroup#1}\setbox0=\vbox{\halign{\Start#\egroup&#\cr A&B\cr}}"#)
        XCTAssertEqual(result.document.messages, ["DIM=955736/447828/0"])
    }

    func testUnbalancedExplicitBracesCannotMasqueradeAsCompleteGroups() throws {
        for body in [#"\setbox0=\vbox{\halign{#&#\cr {A\egroup&B\cr}}"#,
                     #"\setbox0=\vbox{\halign{#&#\cr \bgroup A}&B\cr}}"#] {
            XCTAssertThrowsError(try compile(body))
        }
    }

    func testRowEndingLookaheadMayInspectTheClosingAlignmentBrace() throws {
        let result = try compile(#"\def\Finish{\cr}\def\EndRow{\futurelet\Next\Finish}\setbox0=\vbox{\halign{#\cr A\EndRow}}"#)
        XCTAssertEqual(result.document.messages, ["DIM=491521/447828/0"])
    }

    func testEndMarkerCannotCloseAnExtraImplicitBox() throws {
        XCTAssertThrowsError(try compile(#"\setbox0=\vbox{\halign{#&#\cr \hbox\bgroup A&B\egroup\cr}}"#)) {
            XCTAssertTrue(String(describing: $0).contains("Unclosed group at end of alignment entry"))
        }
    }

    func testReadBracesCanBeConsumedByLetAndReusedThroughAliases() throws {
        for body in [#"\setbox0=\vbox{\halign{#\cr \let\Open={\Open A}\cr}}"#,
                     #"\setbox0=\vbox{\halign{#\cr {A\let\Close=}\Close\cr}}"#] {
            XCTAssertEqual(try compile(body).document.messages, ["DIM=491521/447828/0"])
        }
    }

    func testLocalSharedAndRepeatedMacroArgumentsKeepBalancedBraceInput() throws {
        let result = try compile(#"\setbox0=\vbox{\halign{#&#\cr \def\Identity#1{#1}\def\Twice#1{#1#1}\Identity{{A}}\Twice{{B}}&C\cr}}"#)
        XCTAssertEqual(result.document.messages, ["DIM=1893267/447828/0"])
        XCTAssertEqual(result.document.pages.flatMap(\.runs).map(\.text).joined(), "ABBC")
    }

    func testTemplateEndCannotLeakAnAssignmentPrefixIntoTheNextCell() throws {
        XCTAssertThrowsError(try compile(#"\setbox0=\vbox{\halign{#&#\cr A\global&\count255=3 B\cr}}"#)) {
            XCTAssertTrue(String(describing: $0).contains("Invalid assignment prefix at end of alignment entry"))
        }
    }

    func testTemplateEndDoesNotUseARedefinedEgroupMeaning() throws {
        let result = try compile(#"\let\SavedEnd\egroup\outer\def\egroup{X}\setbox0=\vbox{\halign{\hbox\bgroup#\SavedEnd\cr A\cr}}\let\egroup\SavedEnd"#)
        XCTAssertEqual(result.document.messages, ["DIM=491521/447828/0"])
    }

    func testStoredTokenListsAndDocumentArgumentsAreFreshExpansionInput() throws {
        let result = try compile(#"\setbox0=\vbox{\halign{#&#\cr \toks0={{A}}\the\toks0\the\toks0\NewDocumentCommand\Twice{m}{#1#1}\Twice{{B}}&C\cr}}"#)
        XCTAssertEqual(result.document.messages, ["DIM=2384788/447828/0"])
        XCTAssertEqual(result.document.pages.flatMap(\.runs).map(\.text).joined(), "AABBC")
    }

    func testHashBraceDelimitersSeparateConsumedAndReinsertedBraces() throws {
        let definitions = #"\def\Start#{A}\def\Once#1#{#1}\def\Twice#1#{#1#1}"#
        let calls = #"\Start{B}\Once A{B}\Twice A{B}"#
        for inside in [false, true] {
            let result = try compile((inside ? "" : definitions) +
                #"\setbox0=\vbox{\halign{#\cr "# + (inside ? definitions : "") + calls + #"\cr}}"#)
            XCTAssertEqual(result.document.messages, ["DIM=3358729/447828/0"])
            XCTAssertEqual(result.document.pages.flatMap(\.runs).map(\.text).joined(), "ABABAAB")
        }
    }

    func testMacroScannersCannotConsumeOrReturnThePrivateTemplateEnd() throws {
        for body in [#"\setbox0=\vbox{\halign{#\cr \def\Gobble#1{}\Gobble\cr}}}"#,
                     #"\setbox0=\vbox{\halign{#\cr \def\Identity#1{#1}\Identity\cr}}"#] {
            XCTAssertThrowsError(try compile(body)) {
                XCTAssertTrue(String(describing: $0).contains("Forbidden alignment template end while scanning"))
            }
        }
        XCTAssertThrowsError(try compile(#"\setbox0=\vbox{\halign{#\cr \let\Hold=\cr\Hold}}"#)) {
            XCTAssertTrue(String(describing: $0).contains("Alignment template end was not executed"))
        }
    }

    func testInspectingThePrivateTemplateEndRemainsAnExplicitBoundary() throws {
        XCTAssertThrowsError(try compile(#"\setbox0=\vbox{\halign{#\cr \def\After{\ifx\Peek\egroup X\else Y\fi}\futurelet\Peek\After\cr}}"#)) {
            XCTAssertTrue(String(describing: $0).contains("Inspecting alignment template completion is unsupported"))
        }
    }

    func testNoexpandStillAllowsThePrivateTemplateEndToExecute() throws {
        let result = try compile(#"\setbox0=\vbox{\halign{#\cr \noexpand\cr}}"#)
        XCTAssertEqual(result.document.messages, ["DIM=0/0/0"])
    }

    func testProtectedEntryExpandsAfterRowColumnAndSpanTemplates() throws {
        for definition in [#"\protected\def\P{\X}"#, #"\protected\def\Q{\X}\let\P\Q"#,
                           #"\protected\def\Q{\X}\def\P{\Q}"#, #"\def\P{\X}"#] {
            for (row, text, width) in [
                (#"\P&\P&\P"#, "OOO", 1_529_178), (#"\P\span\P&\P"#, "OAO", 1_510_973),
                (#"\P&\P\span\P"#, "OOB", 1_483_667), (#"\P\span\P\span\P"#, "OAB", 1_465_462)
            ] {
                let result = try compile(#"""
                \def\X{O}\#(definition)
                \baselineskip=12pt\setbox0=\vbox{\halign{\def\X{A}#&\def\X{B}#&\def\X{C}#\cr
                \#(row)\cr \#(row)\cr}}
                """#)
                let early = definition == #"\def\P{\X}"#
                let message = "\(definition) \(row)"
                XCTAssertEqual(result.document.pages.flatMap(\.runs).map(\.text).joined(),
                               early ? text + text : "ABCABC", message)
                XCTAssertEqual(result.document.messages, ["DIM=\(early ? width : 1_429_052)/1234260/0"], message)
            }
        }
    }

    func testProtectedCommandsCannotBypassTheTemplate() throws {
        for misplaced in [#"\omit"#, #"\noalign{}"#] {
            let input = #"\protected\def\P{\#(misplaced)}\setbox0=\vbox{\halign{Q#R\cr\P A\cr}}"#
            XCTAssertThrowsError(try compile(input)) { error in
                XCTAssertTrue(String(describing: error).contains(misplaced.prefix(while: { $0 != "{" })))
            }
        }
        let result = try compile(#"""
        \protected\def\P{\crcr}\baselineskip=12pt\setbox0=\vbox{\halign{Q#R\cr\P A\cr}}
        """#)
        XCTAssertEqual(result.document.messages, ["DIM=1483665/1234260/127431"])
        XCTAssertEqual(result.document.pages.flatMap(\.runs).map(\.text).joined(), "QRQAR")
    }

    func testCharacterCodeBracesDoNotChangeTheAlignmentEntryDepth() throws {
        for (character, value) in [("{", 123), ("}", 125)] {
            let result = try compile(#"\setbox0=\vbox{\halign{#&#\cr \count255=`"# + character +
                #"\typeout{VALUE=\the\count255}A&B\cr}}"#)
            XCTAssertEqual(result.document.messages, ["VALUE=\(value)", "DIM=955736/447828/0"])
            XCTAssertEqual(result.document.pages.flatMap(\.runs).map(\.text).joined(), "AB")
        }
    }

    func testCharacterCodeControlSymbolsDoNotUndoLiteralBraceInput() throws {
        let result = try compile(#"\let\A={\let\B=}\setbox0=\vbox{\halign{#&#\cr \count255=`\{\typeout{OPEN=\the\count255}\count255=`\}\typeout{CLOSE=\the\count255}\count255=`\A\typeout{ALIASOPEN=\the\count255}\count255=`\B\typeout{ALIASCLOSE=\the\count255}A&B\cr}}"#)
        XCTAssertEqual(result.document.messages, ["OPEN=123", "CLOSE=125", "ALIASOPEN=65", "ALIASCLOSE=66", "DIM=955736/447828/0"])
    }

    func testCharacterCodeBraceHandlingUsesTheTokenCategory() throws {
        let braces = try compile(#"\catcode`\[=1 \catcode`\]=2 \setbox0=\vbox{\halign{#&#\cr \count255=`[\typeout{OPEN=\the\count255}\count255=`]\typeout{CLOSE=\the\count255}A&B\cr}}"#)
        XCTAssertEqual(braces.document.messages, ["OPEN=91", "CLOSE=93", "DIM=955736/447828/0"])
        let other = try compile(#"\catcode91=1 \catcode93=2 \catcode123=12 \catcode125=12 \setbox0=\vbox[\halign[#&#\cr \count255=`{\typeout[OPEN=\the\count255]\count255=`}\typeout[CLOSE=\the\count255]A&B\cr]]\catcode123=1 \catcode125=2 \catcode91=12 \catcode93=12 "#)
        XCTAssertEqual(other.document.messages, ["OPEN=123", "CLOSE=125", "DIM=955736/447828/0"])
    }

    func testCharacterCodeRestoresBraceDepthBeforeExpandedLookahead() throws {
        let result = try compile(#"\count255=7 \setbox0=\vbox{\halign{#&#\cr {\count255=`{}\typeout{RESTORED=\the\count255}A&B\cr}}"#)
        XCTAssertEqual(result.document.messages, ["RESTORED=7", "DIM=955736/447828/0"])
    }

    func testCharacterCodeBracesAreConsumedAgainInFreshMacroInput() throws {
        let result = try compile(#"\def\Codes{\count255=`{\typeout{OPEN=\the\count255}A\count255=`}\typeout{CLOSE=\the\count255}}\setbox0=\vbox{\halign{#&#\cr \Codes\Codes&B\cr}}"#)
        XCTAssertEqual(result.document.messages, ["OPEN=123", "CLOSE=125", "OPEN=123", "CLOSE=125", "DIM=1447257/447828/0"])
        XCTAssertEqual(result.document.pages.flatMap(\.runs).map(\.text).joined(), "AAB")
    }

    func testNestedAlignmentCharacterCodesOnlyUndoTheirOwnEntryRead() throws {
        let result = try compile(#"\setbox0=\vbox{\halign{#&#\cr \vbox{\halign{#&#\cr \count255=`{\typeout{INNER=\the\count255}A&B\cr}}&\count255=`}\typeout{OUTER=\the\count255}C\cr}}"#)
        XCTAssertEqual(result.document.messages, ["INNER=123", "OUTER=125", "DIM=1429052/447828/0"])
    }

    func testEqnarrayRowLookaheadCanReadAnEmptyFirstCell() throws {
        for (rows, text) in [(#"a&=&b\\&&+c"#, "a=b+c"),
                             (#"a&=&b\\*[2pt]&&+c"#, "a=b+c"),
                             (#"a&=&b\\c&=&d"#, "a=bc=d")] {
            let result = try Baren.compileProject(entry: "main.tex", files: ["main.tex":
                #"\documentclass{baren}\pagestyle{empty}\begin{document}\begin{eqnarray*}"# + rows +
                #"\end{eqnarray*}\typeout{COUNTER=\theequation}\end{document}"#],
                fontProfile: .computerModern)
            XCTAssertEqual(result.document.messages, ["COUNTER=0"])
            XCTAssertEqual(result.document.pages.count, 1)
            XCTAssertEqual(result.document.pages.flatMap(\.runs).map(\.text).joined(), text)
        }
    }
}
