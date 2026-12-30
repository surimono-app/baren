import Foundation
import XCTest
@testable import BarenCore

final class XeTeXCharacterTokenTests: XCTestCase {
    private func run(_ body: String, xe: Bool = true, text: String = "X") throws -> [String] {
        let source = #"""
        \documentclass{baren}
        \endlinechar=-1\relax\newlinechar=-1\relax
        \#(body)
        \begin{document}\#(text)\end{document}
        """#
        let job = EngineJob(project: try ProjectInputs(files: ["main.tex": source]),
                            fontProfile: .computerModern, outputProduct: .events,
                            xeInput: xe ? XeTeXInputSession() : nil)
        return try job.run("main.tex").messages
    }

    func testOrdinaryJobsDoNotAcquireEitherConversion() throws {
        let names = #"\ifdefined\Uchar\message{a}\fi\ifdefined\Ucharcat\message{b}\fi"#
        XCTAssertEqual(try run(names), ["a", "b"])
        XCTAssertEqual(try run(names, xe: false), [])
        for command in [#"\Uchar 65 "#, #"\Ucharcat 97 11 "#] {
            XCTAssertThrowsError(try run(command, xe: false)) { error in
                XCTAssertTrue(String(describing: error).contains("Unsupported control sequence"))
            }
        }
    }

    func testWideConstantsSurviveAliasesGroupingAndAssignmentHooks() throws {
        let input = #"""
        \def\done{\message{\meaning\F:\the\F}}
        \afterassignment\done\chardef\F="10FFFF
        \let\G\F {\chardef\F=256 \done}\done
        \ifx\G\F\else\bad\fi
        {\global\chardef\F=\numexpr65536+1\relax}
        \message{\number\F:\number\G}
        """#
        XCTAssertEqual(try run(input), [#"\char"10FFFF:1114111"#, #"\char"100:256"#,
                                        #"\char"10FFFF:1114111"#, "65537:1114111"])
    }

    func testWideCaseCodeAssignmentsAndTheirScope() throws {
        let input = #"""
        \chardef\C="10400 \lccode\C="10428 \uccode"10428=\C
        \def\check{\message{\the\lccode\C:\the\uccode"10428 }}
        \check{\lccode\C=0 \global\uccode"10428=65 \check}\check
        \edef\X{\noexpand\message{\Ucharcat\C 11 }}
        \expandafter\lowercase\expandafter{\X}
        \uccode65="10FFFF \uppercase{\message{A}}
        \lccode65=0 \lowercase{\message{A}}
        """#
        XCTAssertEqual(try run(input), ["66600:66560", "0:65", "66600:65", "\u{10428}", "\u{10FFFF}", "A"])
    }

    func testWideCaseMapsKeepCategoryAndActiveMeaning() throws {
        let input = #"""
        \lccode65="10428 \lowercase{\def\X{A}}\edef\Y{\Ucharcat"10428 11 }
        \ifx\X\Y\else\bad\fi
        \lccode126="1F302 \lowercase{\def~{hit}}
        \message{\Ucharcat"1F302 13 }
        """#
        XCTAssertEqual(try run(input), ["hit"])
    }

    func testWideConstantsDoNotSelectTruncatedFontSlots() throws {
        for text in [#"\char"10041 "#, #"\C"#] {
            let pre = #"\chardef\C="10041 "#
            XCTAssertThrowsError(try run(pre, text: text)) { error in
                XCTAssertTrue(String(describing: error).contains("outside the eight-bit font"))
            }
            let notices = try run(pre, text: #"X{\nullfont\tracinglostchars=1 "# + text + "}")
            XCTAssertTrue(notices.contains("Missing character U+10041 in font nullfont"))
            XCTAssertThrowsError(try run(pre, text: #"X{\nullfont\tracinglostchars=3 "# + text + "}")) { error in
                XCTAssertTrue(String(describing: error).contains("Missing character U+10041 in font nullfont"))
            }
        }
    }

    func testWideCharacterNumbersAreNotPackedMathCodes() {
        for number in ["7141", "8000", "10041"] {
            let pre = #"\chardef\C=""# + number + " "
            XCTAssertThrowsError(try run(pre, text: #"$\C$"#)) { error in
                XCTAssertTrue(String(describing: error).contains("Unicode math character"))
            }
            XCTAssertThrowsError(try run(pre, text: #"$\char""# + number + " $")) { error in
                XCTAssertTrue(String(describing: error).contains("Expected an eight-bit character code"))
            }
            XCTAssertThrowsError(try run("", text: #"\lccode65=""# + number + #" \lowercase{A}"#)) { error in
                XCTAssertTrue(String(describing: error).contains("Glyph U+" + number))
            }
        }
    }

    func testWideNullFontStartsParagraphBeforeLoggingLostCharacter() throws {
        for character in [#"\C"#, #"\char"10041 "#] {
            let text = #"{\nullfont\everypar{\message{P}}"# + character + #" \par}"#
            XCTAssertEqual(try run(#"\chardef\C="10041 "#, text: text),
                           ["P", "Missing character U+10041 in font nullfont"])
        }
    }

    func testWideLowercaseDoesNotBorrowAnEightBitHyphenationException() throws {
        func glyphs(_ codes: String, word: String = "abexdefghijk") throws -> String {
            let source = #"""
            \documentclass{baren}\parindent=0pt \hsize=34pt \textwidth=34pt
            \pretolerance=-1 \rightskip=0pt plus 1fil
            \lccode233=233 \hyphenation{ab\Uchar233 d-efghijk}
            \#(codes)
            \begin{document}\noindent X \#(word) Z\end{document}
            """#
            let job = EngineJob(project: try ProjectInputs(files: ["main.tex": source]),
                                fontProfile: .computerModern, outputProduct: .events, xeInput: XeTeXInputSession())
            let result = try job.run("main.tex")
            var layout = try ParagraphLayout.start(profile: job.fontProfile)
            return try layout.build(result).pages.flatMap(\.runs).map(\.text).joined()
        }
        // The entry uses one U+00E9. An e followed by U+0301 is a different
        // sequence of character numbers with a different break position.
        XCTAssertTrue(try glyphs(#"\lccode120=233 "#, word: "abxdefghijk").contains("abxd-"))
        XCTAssertFalse(try glyphs(#"\lccode120="10428 "#).contains("-"))
        XCTAssertFalse(try glyphs(#"\lccode120="301 "#).contains("-"))
    }

    func testWideOverridesShareSpaceAcrossCaseTablesAndReleaseItAtGroupEnd() throws {
        let fill = #"""
        \count0=256 \loop\lccode\count0=\count0 \advance\count0 by 1\relax
        \ifnum\count0<4352 \repeat
        """#
        let body = "{" + fill + #"\uccode4351=0 \lccode4351=256 \message{\the\lccode4351 }}"#
        XCTAssertEqual(try run(body + #"\uccode4352=98 \message{\the\uccode4352 }"#), ["256", "98"])
        XCTAssertThrowsError(try run(fill + #"\uccode4352=0 "#)) { error in
            XCTAssertTrue(String(describing: error).contains("Too many distinct wide character case overrides"))
        }
        let global = fill.replacingOccurrences(of: #"\lccode"#, with: #"\global\lccode"#)
        XCTAssertEqual(try run("{" + global + #"}\message{\the\lccode4351 }"#), ["4351"])
    }

    func testInheritedCaseOverridesChargeTheFirstWritePerScope() {
        var original = XeTeXCaseOverrides()
        for index in 256...511 { original.assign(index, at: index, upper: false) }
        var copy = original
        copy.beginScope()
        XCTAssertEqual(copy.cost(ofWriting: 256), 257)
        copy.assign(0, at: 256, upper: false)
        XCTAssertEqual(copy.cost(ofWriting: 257), 1)
        XCTAssertEqual(original.value(at: 256, upper: false), 256)
        XCTAssertEqual(copy.value(at: 256, upper: false), 0)
        XCTAssertThrowsError(try run(#"\lccode120="10428 \hyphenation{ab-x}"#)) { error in
            XCTAssertTrue(String(describing: error).contains("eight-bit lowercase codes"))
        }
    }

    func testCaseAndCharacterCodeDomainsAreIndependentOfMathSlots() {
        for number in [-1, 0xD800, 0xDFFF, 0x110000] {
            for command in [#"\chardef\F="#, #"\lccode65="#, #"\uccode"#, #"\count0=\lccode"#] {
                XCTAssertThrowsError(try run(command + String(number) + #" \relax"#)) { error in
                    XCTAssertTrue(String(describing: error).contains("Invalid character code"))
                }
            }
        }
        for command in [#"\chardef\F=256 "#, #"\lccode256=1 "#, #"\uccode65=256 "#, #"\message{\the\lccode256 }"#] {
            XCTAssertThrowsError(try run(command, xe: false))
        }
        for command in [#"\mathchardef\F=32768 "#, #"\mathcode256=65 "#, #"\delcode256=1 "#] {
            XCTAssertThrowsError(try run(command))
        }
    }

    func testUcharIgnoresCurrentCatcodesAndCombinesNoScalars() throws {
        let input = #"""
        \def\letterA{A}\edef\otherA{\Uchar65 }
        \ifx\letterA\otherA\bad\fi
        \def\spaceA{ }\edef\spaceB{\Uchar32 }
        \ifx\spaceA\spaceB\else\bad\fi
        \edef\out{\Uchar"65 \Uchar"301 \Uchar"1F680 \Uchar"10FFFF }
        \message{\out}
        """#
        let value = try XCTUnwrap(run(input).first)
        XCTAssertEqual(value.unicodeScalars.map(\.value), [0x65, 0x301, 0x1F680, 0x10FFFF])
    }

    func testUcharcatCreatesOneCharacterWithTheRequestedCategory() throws {
        // Supply an explicit space after the equals sign, so \let will
        // retain even a space token with a nonstandard character code.
        let letOne = #"\def\grab{\let\Q= }\expandafter\grab\Ucharcat 65 "#
        let labels = [1: "begin-group character", 2: "end-group character",
                      3: "math shift character", 4: "alignment tab character",
                      6: "macro parameter character", 7: "superscript character",
                      8: "subscript character", 10: "blank space", 11: "the letter", 12: "the character"]
        for (category, label) in labels {
            let input = letOne + String(category) + #" \message{\meaning\Q}"#
            XCTAssertEqual(try run(input), [label + " A"], "\(category)")
        }
        XCTAssertEqual(try run(#"\def~{active}\edef\x{\Ucharcat126 13 }\message{\x}"#), ["active"])
        XCTAssertEqual(try run(#"\catcode"1F600=13\relax\def😀{active}\message{\Ucharcat"1F600 13 }"#), ["active"])
    }

    func testOnlyAnOrdinarySpaceIsSkippedAtTheStartOfAMacroArgument() throws {
        let input = #"""
        \def\scan#1#2\stop{\message{[#1]}}
        \expandafter\scan\Ucharcat 65 10 B\stop
        \expandafter\scan\Ucharcat 32 10 B\stop
        \expandafter\scan\Ucharcat 32 12 B\stop
        \expandafter\scan\Ucharcat "1F680 10 B\stop
        """#
        XCTAssertEqual(try run(input), ["[A]", "[B]", "[ ]", "[🚀]"])
    }

    func testExpansionScansBothIntegersAndPreservesBranchDelimiters() throws {
        let input = #"""
        \let\saved\Ucharcat\def\Ucharcat{changed}
        \count9=11 \def\code{"6F22}
        \edef\m{\iftrue\saved\code \count9\else bad\fi}
        \message{\m/\Ucharcat}
        \edef\m{\iftrue\Uchar"41\else bad\fi}\message{\m}
        \expandafter\def\csname m\Uchar"1F600 \endcsname{OK}
        \message{\csname m😀\endcsname}
        """#
        XCTAssertEqual(try run(input), ["漢/changed", "A", "OK"])
    }

    func testAliasesRetainTheirExpandableMeaning() throws {
        let input = #"""
        \let\convert\Uchar
        \edef\m{\noexpand\convert 65 }\message{\meaning\m}
        \ifcat\noexpand\convert\relax\message{relax}\else\bad\fi
        \ifx\convert\Uchar\else\bad\fi
        \let\Uchar\relax\message{\convert 66 }
        """#
        XCTAssertEqual(try run(input), ["macro:->\\convert 65 ", "relax", "B"])
    }

    func testInvalidOperandsReportTheGeneratingCommand() throws {
        for code in [-1, 0xD800, 0xDFFF, 0x110000, 2_147_483_647] {
            for name in ["Uchar", "Ucharcat"] {
                try reject(#"\edef\m{\\#(name) \#(code) 11}"#, "Invalid XeTeX Unicode scalar: \(code)")
            }
        }
        for category in [-1, 0, 5, 9, 14, 15, 16, 255, 2_147_483_647] {
            try reject(#"\edef\m{\Ucharcat 65 \#(category) }"#, "Invalid XeTeX Ucharcat category: \(category)")
        }
    }

    private func reject(_ body: String, _ reason: String) throws {
        XCTAssertThrowsError(try run(body)) { error in
            guard let diagnostic = error as? EngineDiagnostic else { return XCTFail("\(error)") }
            XCTAssertEqual(diagnostic.reason, reason)
            XCTAssertEqual(diagnostic.point.file, "main.tex")
            XCTAssertEqual(diagnostic.point.line, 3)
        }
    }
}
