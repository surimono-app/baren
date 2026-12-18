import BarenParagraph
import Foundation
import XCTest
@testable import BarenCore

final class GlueRegisterTests: XCTestCase {
    private func evaluate(_ source: String) throws -> [String] {
        try TeXEngine.evaluate(entry: "main.tex", files: ["main.tex": source]).messages
    }

    func testNegatingGluePreservesEachOrderAndTheRegister() {
        for width: Int64 in [-1_073_741_823, 0, 1_073_741_823] {
            for order in 0...3 {
                let stretch: Int64 = width == 0 ? 0 : (width > 0 ? 7 : -7)
                let glue = TeXGlue(widthSP: width, stretch: .init(amountSP: stretch, order: order),
                                   shrink: .init(amountSP: -11, order: 3 - order))
                let opposite = TeXGlue(widthSP: -width, stretch: .init(amountSP: -stretch, order: order),
                                       shrink: .init(amountSP: 11, order: 3 - order))
                XCTAssertEqual(glue.negated, opposite)
                XCTAssertEqual(glue.negated.negated, glue)
                XCTAssertEqual(NamedMathSpace.negativeThin.read(glue), opposite)
                for kind in [NamedMathSpace.thin, .medium, .thick] { XCTAssertEqual(kind.read(glue), glue) }
            }
        }
    }

    func testFixtureMatchesPdfTeXTrace() throws {
        let dir = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Fixtures/glue-registers")
        for (entry, markers) in [("main.tex", "expected.txt"), ("tokens.tex", "token-expected.txt")] {
            let files = try Dictionary(uniqueKeysWithValues: [entry, "glueprobe.cls"].map {
                ($0, try String(contentsOf: dir.appendingPathComponent($0), encoding: .utf8))
            })
            let expected = try String(contentsOf: dir.appendingPathComponent(markers), encoding: .utf8)
                .split(separator: "\n").map(String.init)
            XCTAssertEqual(try TeXEngine.evaluate(entry: entry, files: files).messages, expected, entry)
        }
    }

    func testEmptyRegistersKeywordBoundariesAndLocalAliases() throws {
        XCTAssertEqual(try evaluate(#"""
        \typeout{\the\skip32767/\the\belowdisplayskip}
        \skip32767=1ptplus0filminus2fil\relax
        {\skipdef\temporaryglueprobe=32767 \edef\saved{\the\temporaryglueprobe}\temporaryglueprobe=3pt plus -2fil\relax
         \typeout{\saved/\the\temporaryglueprobe}}
        \ifdefined\temporaryglueprobe\errmessage{Leaked alias}\fi
        \typeout{\the\skip32767}
        """#), ["0.0pt/0.0pt", "1.0pt minus 2.0fil/3.0pt plus -2.0fil", "1.0pt minus 2.0fil"])
    }

    func testGlobalIndexAllocationAndNamedGlueWidthCoercion() throws {
        XCTAssertEqual(try evaluate(#"""
        {\newlength{\len}\len=1pt plus 2fil}
        \typeout{\the\len}
        \setlength{\len}{.5pt plus .25fill}
        \setlength{\skip600}{2\len}
        \typeout{\the\skip600/\number\len}
        {\global\abovedisplayskip=\len}\len=0pt\relax
        \typeout{\the\abovedisplayskip}
        """#), ["0.0pt", "1.0pt/32768", "0.5pt plus 0.25fill"])
    }

    func testUnsupportedValuesFailAtInputSource() throws {
        let values = [#"\skip32768=1pt"#, #"\skip-1=2pt"#, #"\skip0=1pt plus 1fillll"#,
                      #"\skip0=1pt minus 16384pt"#, 
                      #"\skip0=0pt plus 9000fil \multiply\skip0 2"#, #"\divide\skip0 0"#,
                      #"\newlength{\length}\setlength{\length}{2pt plus}"#,
                      #"\newlength{\length}\setlength{\length}{2xyz}"#,
                      #"\newdimen\measure\measure=9223372036854775808\measure"#]
        for source in values {
            XCTAssertThrowsError(try evaluate(source), source) { error in
                XCTAssertEqual((error as? EngineDiagnostic)?.point.file, "main.tex", source)
            }
        }
    }
}
