import Foundation
import XCTest
@testable import BarenCore

final class OutputFormatRegisterTests: XCTestCase {
    func testPreambleColumnDimensionsAndTabRegistersMatchTheFormat() throws {
        let source = #"""
        \makeatletter
        \typeout{REG:\the\vsize/\the\@colht/\the\@colroom}
        \documentclass{baren}\makeatletter
        {\@colht=45pt\@colroom=36pt\typeout{REG:\the\dimen134/\the\dimen135}}
        \typeout{REG:\the\dimen134/\the\dimen135}
        \typeout{REG:\meaning\@nxttabmar/\meaning\@curtabmar/\meaning\@curtab/\meaning\@hightab/\meaning\@tabpush}
        \typeout{REG:\the\@nxttabmar/\the\@curtabmar/\the\@curtab/\the\@hightab/\the\@tabpush}
        \count157=4 {\advance\@curtab\@ne\typeout{REG:\the\count157}}
        \typeout{REG:\the\@curtab}
        \@nxttabmar=1\@curtabmar=2\@hightab=5\@tabpush=6
        \typeout{REG:\the\count155/\the\count156/\the\count157/\the\count158/\the\count159}
        \begin{document}A\end{document}
        """#
        let document = try Baren.compile(entry: "main.tex", files: ["main.tex": source])
        XCTAssertEqual(document.messages.filter { $0.hasPrefix("REG:") }, [
            "REG:1000.0pt/1000.0pt/1000.0pt", "REG:45.0pt/36.0pt", "REG:1000.0pt/1000.0pt",
            #"REG:\count155/\count156/\count157/\count158/\count159"#,
            "REG:0/0/0/0/0", "REG:5", "REG:4", "REG:1/2/4/5/6"
        ])
    }

    func testWrappedClearPageBeforeDocumentUsesFormatRoomThenClassHeight() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Fixtures/output-format-registers")
        let expected = try String(contentsOf: root.appendingPathComponent("wrapped-clear.txt"), encoding: .utf8)
            .split(separator: "\n").map(String.init)
        let out = try Baren.compileProject(entry: "wrapped-clear.tex", root: root,
            texmf: ReferenceTeX.current.distribution(), fontProfile: .computerModern, engineProfile: .dvi)
        XCTAssertEqual(out.document.messages.filter { $0.hasPrefix("BAROUT:") }, expected)
        XCTAssertEqual(out.document.pages.map { $0.runs.map(\.text).joined() }, ["ABC"])
    }

    func testOutputFormatAliasesAndScopedPlacementMatchPinnedLaTeX() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Fixtures/output-format-registers")
        let input = try String(contentsOf: root.appendingPathComponent("main.tex"), encoding: .utf8)
        let expected = try String(contentsOf: root.appendingPathComponent("expected.txt"), encoding: .utf8)
            .split(separator: "\n").map(String.init)
        let source = input.replacingOccurrences(of: #"\documentclass{article}"#, with: #"\documentclass{baren}"#)
        let document = try Baren.compile(entry: "main.tex", files: ["main.tex": source])
        XCTAssertEqual(document.messages.filter { $0.hasPrefix("BAREN:") }, expected)
        XCTAssertEqual(document.pages.count, 1)
    }

    func testOutputDimensionsDoNotConsumeUserRegisterAllocation() throws {
        let source = #"""
        \documentclass{baren}\makeatletter
        \newdimen\private \private=31pt
        \@fpmin=2pt \@textfloatsheight=3pt
        \message{A=\the\private/\the\@fpmin/\the\@textfloatsheight}
        {\dimen133=5pt\global\dimen140=7pt}
        \message{B=\the\private/\the\@fpmin/\the\@textfloatsheight}
        \begin{document}X\end{document}
        """#
        let document = try Baren.compile(entry: "main.tex", files: ["main.tex": source])
        XCTAssertEqual(document.messages, ["A=31.0pt/2.0pt/3.0pt", "B=31.0pt/2.0pt/7.0pt"])
    }
}

extension OutputFormatRegisterTests {
    func testLineSpacingInPackedBoxesMatchesPinnedLaTeX() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Fixtures/vertical-line-spacing")
        let input = try String(contentsOf: root.appendingPathComponent("main.tex"), encoding: .utf8)
        let expected = try String(contentsOf: root.appendingPathComponent("expected.txt"), encoding: .utf8)
            .split(separator: "\n").map(String.init)
        let source = input.replacingOccurrences(of: #"\documentclass{article}"#, with: #"\documentclass{baren}"#)
        let document = try Baren.compile(entry: "main.tex", files: ["main.tex": source], fontProfile: .computerModern)
        XCTAssertEqual(document.messages.filter { $0.hasPrefix("SPACING:") }, expected)
    }

    func testNullIsAnExpandableBoxCommandAndPreservesEveryHBox() throws {
        let source = #"""
        \documentclass{baren}\makeatletter
        \newcount\n\everyhbox{\global\advance\n1}
        \edef\saved{\null}\message{DEF=\meaning\saved}
        \setbox2\null\ifhbox2\message{HBOX}\fi
        \message{SIZE=\the\wd2/\the\ht2/\the\dp2/\the\n}
        \setbox3\vbox{\setbox0\null\ht0=-3pt\dp0=3pt\nointerlineskip\box0}
        \message{PACKED=\the\ht3/\the\dp3/\the\n}
        \everyhbox{}\begin{document}\noindent A\null B\end{document}
        """#
        let document = try Baren.compile(entry: "main.tex", files: ["main.tex": source])
        XCTAssertEqual(document.messages, [#"DEF=macro:->\hbox {}"#, "HBOX", "SIZE=0.0pt/0.0pt/0.0pt/1", "PACKED=-3.0pt/3.0pt/2"])
    }
}

extension OutputFormatRegisterTests {
    func testLastBoxDetachesOnlyTheInternalVerticalTail() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Fixtures/vertical-lastbox")
        let input = try String(contentsOf: root.appendingPathComponent("main.tex"), encoding: .utf8)
        let expected = try String(contentsOf: root.appendingPathComponent("expected.txt"), encoding: .utf8)
            .split(separator: "\n").map(String.init)
        let source = input.replacingOccurrences(of: #"\documentclass{article}"#, with: #"\documentclass{baren}"#)
        let document = try Baren.compile(entry: "main.tex", files: ["main.tex": source], fontProfile: .computerModern)
        XCTAssertEqual(document.messages.filter { $0.hasPrefix("TAIL:") }, expected)
    }

    func testTakingAnInternalBoxDoesNotCopyOrLoseDelayedWrites() throws {
        let source = #"""
        \documentclass{baren}\newwrite\out\immediate\openout\out=tail.txt
        \begin{document}
        \setbox0\vbox{\hbox{A\write\out{A on \thepage}}\hbox{B\write\out{B on \thepage}}%
          {\global\setbox1\lastbox}}
        \noindent\box0\newpage\noindent\copy1\newpage\noindent\box1\end{document}
        """#
        let result = try Baren.compileProject(entry: "main.tex", files: ["main.tex": source])
        XCTAssertEqual(result.auxiliary.files["tail.txt"], "A on 1\nB on 2\nB on 3\n")
        XCTAssertEqual(result.document.pages.map { $0.runs.map(\.text).joined() }, ["A", "B", "B"])
    }
}
