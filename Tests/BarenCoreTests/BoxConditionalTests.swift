import XCTest
@testable import BarenCore

final class BoxConditionalTests: XCTestCase {
    func testVoidTestObservesBoxPresenceAcrossCopiesMovesAndGroups() throws {
        let source = #"""
        \def\probe#1{\immediate\write16{BOX#1=\ifvoid#1 void\else present\fi}}
        \probe8
        \setbox8=\hbox{}\probe8
        \setbox9=\copy8 \probe8\probe9
        \setbox10=\box8 \probe8\probe{10}
        {\setbox9=\box8 \probe9}\probe9
        \iffalse\ifvoid8 bad\else bad\fi\else\immediate\write16{NEST-ok}\fi
        \end
        """#
        let result = try TeXEngine.evaluate(entry: "main.tex", files: ["main.tex":source])
        XCTAssertEqual(result.messages, [
            "BOX8=void","BOX8=present","BOX8=present","BOX9=present",
            "BOX8=void","BOX10=present","BOX9=void","BOX9=present","NEST-ok"
        ])
    }
}
