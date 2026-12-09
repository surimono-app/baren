import XCTest
@testable import BarenCore

final class ColorSpecialTests: XCTestCase {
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
