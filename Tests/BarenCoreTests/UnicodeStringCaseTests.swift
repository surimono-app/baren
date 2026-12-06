import Foundation
import XCTest
@testable import BarenCore

final class UnicodeStringCaseTests: XCTestCase {
    private var fixtures: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/unicode-string-case")
    }

    private func check(_ name: String) throws {
        let source = try String(contentsOf: fixtures.appendingPathComponent(name + ".tex"), encoding: .utf8)
        let expected = try JSONDecoder().decode([String].self,
            from: Data(contentsOf: fixtures.appendingPathComponent(name + ".expected.json")))
        let document = try Baren.compile(entry: "main.tex", files: ["main.tex": source])
        XCTAssertEqual(document.messages.filter { $0.hasPrefix("BAREN:") }, expected)
    }

    func testUnicode16StringsMatchPinnedExpl3ByteTraces() throws {
        try check("basic")
    }

    func testEveryMappedBMPCodepointMatchesPinnedExpl3() throws {
        try check("all-bmp")
    }

    func testRawUTF8BytesAndSpaceTokensSurviveStringification() throws {
        let result = try Baren.compile(entry: "main.tex", files: ["main.tex": #"""
        \ExplSyntaxOn
        \typeout{LOWER=\str_lowercase:n{^^c3^^84^^ce^^a3}}
        \typeout{UPPER=\str_uppercase:n{~a~b~}}
        \def\Example{EXPANDED}
        \typeout{LITERAL=\str_lowercase:n{\Example}}
        \ExplSyntaxOff
        """#])
        XCTAssertEqual(result.messages, ["LOWER=äσ", "UPPER= A B ", "LITERAL=\\example "])
    }

    func testUnsupportedInputsFailWithoutReturningUnconvertedText() throws {
        for (body, diagnostic) in [
            (#"\str_uppercase:n{𐐨}"#, "Non-BMP"),
            (#"\str_lowercase:n{^^c3X}"#, "Invalid UTF-8")
        ] {
            XCTAssertThrowsError(try Baren.compile(entry: "main.tex", files: ["main.tex":
                #"\ExplSyntaxOn\typeout{"# + body + #"}\ExplSyntaxOff"#])) {
                XCTAssertTrue(String(describing: $0).contains(diagnostic))
            }
        }
        XCTAssertThrowsError(try Baren.compile(entry: "main.tex", files: ["main.tex":
            #"\ExplSyntaxOn\typeout{\str_lowercase:n{Ä}}\ExplSyntaxOff"#], engineProfile: .upTeX)) {
            XCTAssertTrue(String(describing: $0).contains("Non-ASCII"))
        }
    }
}
