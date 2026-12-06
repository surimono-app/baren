import XCTest
@testable import BarenCore

final class ExpansionDepthTests: XCTestCase {
    func testLongTailCallsAndConditionalsReleaseConsumedFrames() throws {
        let definitions = (0..<1800).map { index in
            #"\expandafter\def\csname chain\#(index)\endcsname{\csname chain\#(index+1)\endcsname}"#
        }
        var file = definitions.joined(separator: "\n")
        file += "\n" + #"""
        \expandafter\def\csname chain1800\endcsname{OK}
        \message{chain=[\csname chain0\endcsname]}
        \newcount\iteration
        \def\again{\advance\iteration by 1 \ifnum\iteration<3000 \expandafter\again\fi}
        \again\message{count=[\the\iteration]}
        """#
        let result = try TeXEngine.evaluate(entry:"long.tex",files:["long.tex":file])
        XCTAssertEqual(result.messages, ["chain=[OK]","count=[3000]"])
    }

    func testRealReturnWorkStillCountsAgainstTheDepthLimit() throws {
        let source = #"\def\rec{\rec X}\rec"#
        XCTAssertThrowsError(try TeXEngine.evaluate(entry:"nested.tex",files:["nested.tex":source])) {
            XCTAssertTrue(String(describing:$0).contains("expansion limit"))
        }
    }

    func testErrorIdentifiesBothDefinitionAndInvokingFile() {
        let files = ["main.tex":"\\input{definitions.tex}\n\n\\useit\n",
                     "definitions.tex":"\\def\\useit{\\unknownCommand}\n"]
        XCTAssertThrowsError(try TeXEngine.evaluate(entry:"main.tex", files:files)) {
            let d = $0 as? EngineDiagnostic
            XCTAssertEqual(d?.point.file, "definitions.tex")
            XCTAssertEqual(d?.point.line, 1)
            XCTAssertEqual(d?.inputPoint?.file, "main.tex")
            XCTAssertEqual(d?.inputPoint?.line, 3)
        }
    }
}
