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
