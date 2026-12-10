import XCTest
@testable import BarenCore

final class OutputRoutineTests: XCTestCase {
    func testCopyAndRestoreAcrossAliasRebinding() throws {
        let source = #"""
        \documentclass{baren}\makeatletter
        \let\primitive@output\output
        \newtoks\original \original=\output
        \edef\saved{\the\output}
        \def\X{initial}\output{\X}
        \edef\showme{\the\output}\message{A=[\meaning\showme]}
        \let\output\toks@ \toks@={\X}
        \primitive@output=\toks@ \edef\showme{\the\primitive@output}\message{B=[\meaning\showme]}
        \primitive@output{}\edef\showme{\the\primitive@output}\message{C=[\meaning\showme]}
        \primitive@output=\original \let\output\primitive@output
        \edef\restored{\the\output}
        \ifx\saved\restored\message{RESTORED}\fi
        \ifpdfprimitive\output\message{PRIMITIVE}\fi
        \begin{document}A\newpage B\end{document}
        """#
        let doc = try Baren.compile(entry: "main.tex", files: ["main.tex": source])
        XCTAssertEqual(doc.messages, [#"A=[macro:->{\X }]"#, #"B=[macro:->\X ]"#, "C=[macro:->]", "RESTORED", "PRIMITIVE"])
        XCTAssertEqual(doc.pages.count, 2)
    }

    func testLocalAndGlobalAssignmentsAndFirstCustomPage() throws {
        let source = #"""
        \documentclass{baren}\newtoks\saveout\saveout=\output
        \begingroup\output{oops}\endgroup
        \begingroup\global\output{\wrong}\endgroup
        \edef\program{\the\output}\message{G=[\meaning\program]}
        \let\oldout\output\oldout=\saveout
        \begin{document}A\newpage B\end{document}
        """#
        let doc = try Baren.compile(entry: "main.tex", files: ["main.tex": source])
        XCTAssertEqual(doc.messages, [#"G=[macro:->{\wrong }]"#])
        XCTAssertEqual(doc.pages.count, 2)
        let custom = source.replacingOccurrences(of: #"\oldout=\saveout"#, with: "")
        XCTAssertThrowsError(try Baren.compile(entry: "main.tex", files: ["main.tex": custom])) {
            XCTAssertTrue(String(describing: $0).contains("Unsupported material in a packed vbox: \\wrong"), String(describing: $0))
        }
    }
}

extension OutputRoutineTests {
    func testHoldingInsertsIsARealScopedInteger() throws {
        let source = #"""
        \documentclass{baren}\let\hold\holdinginserts
        \message{I=\the\hold}
        {\hold=5\advance\hold-2 \message{L=\number\holdinginserts}}
        \message{R=\the\hold}
        {\global\hold=-2}\message{G=\the\holdinginserts}
        \begin{document}A\end{document}
        """#
        let doc = try Baren.compile(entry: "main.tex", files: ["main.tex": source])
        XCTAssertEqual(doc.messages, ["I=0", "L=3", "R=0", "G=-2"])
    }
}
