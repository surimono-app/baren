import XCTest
@testable import BarenCore

final class NewTXMathSymbolTests: XCTestCase {
    private func compile(_ body: String) throws -> PageDocument {
        try Baren.compile(entry: "main.tex", files: ["main.tex":
            #"\documentclass{baren}\pagestyle{empty}\begin{document}\noindent"# + body + #"\end{document}"#],
            fontProfile: .computerModern)
    }

    func testRawMathSlotsAreMeasuredAndEmittedWithoutAnOT1Conversion() throws {
        let doc = try compile(#"""
        \font\rawsy=ntxsy at 10pt\rawsy
        \setbox0=\hbox{\char185}\typeout{F-parens:\number\wd0,\number\ht0,\number\dp0}
        \box0\chardef\close=186\close\char187\char188\char207\char121\par
        \font\rawa=ntxmia at 10pt\rawa \char60\char61\char64\par
        """#)
        XCTAssertEqual(doc.messages, ["F-parens:251003,463666,128778"])
        let runs = doc.pages.flatMap(\.runs)
        XCTAssertEqual(runs.map(\.texSlot), [185, 186, 187, 188, 207, 121, 60, 61, 64])
        XCTAssertEqual(runs.map(\.text).joined(), "()[]+†≠=∂")
        XCTAssertNoThrow(try doc.classicDVI())
    }

    func testSlotsAreNotInterchangeableBetweenFonts() {
        for (name, slot) in [("ntxmia", "185"), ("ntxsy", "61"), ("ntxsy5", "256"), ("ntxmi1", "65")] {
            XCTAssertThrowsError(try compile(#"\font\demo="# + name + #"\demo\char"# + slot))
        }
    }

    func testUnrelatedCompanionsDoNotFallBackToComputerModern() {
        for (family, font) in [("qhv", "rm-qhvr"), ("minntx", "ntx-Regular-tlf-ot1")] {
            let source = #"\documentclass{baren}\DeclareFontFamily{OT1}{"# + family + "}{}" +
                #"\DeclareFontShape{OT1}{"# + family + "}{m}{n}{<->" + font + "}{}" +
                #"\begin{document}\usefont{OT1}{"# + family + #"}{m}{n}\textdagger\end{document}"#
            XCTAssertThrowsError(try Baren.compile(entry: "main.tex", files: ["main.tex": source], fontProfile: .computerModern))
        }
    }
}
