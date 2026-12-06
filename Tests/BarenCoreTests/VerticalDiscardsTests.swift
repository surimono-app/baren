import Foundation
import XCTest
@testable import BarenCore

final class VerticalDiscardsTests: XCTestCase {
    private var fixtures: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Fixtures/vertical-discards")
    }

    func testReferenceSplitListsAndScopedParameter() throws {
        let data = try Data(contentsOf: fixtures.appendingPathComponent("expected.json"))
        let expected = try JSONSerialization.jsonObject(with: data) as! [String: [String: Any]]
        for name in expected.keys.sorted() {
            let source = try String(contentsOf: fixtures.appendingPathComponent(name + ".tex"), encoding: .utf8)
                .replacingOccurrences(of: #"\documentclass{article}"#, with: #"\documentclass{baren}"#)
                // article selects 10/12 at document start; the small test
                // class has a 13pt default baseline. Match the oracle setup.
                .replacingOccurrences(of: #"\begin{document}"#,
                    with: #"\begin{document}\fontsize{10}{12}\selectfont"#)
            let doc = try Baren.compile(entry: "main.tex", files: ["main.tex": source], fontProfile: .computerModern)
            XCTAssertEqual(doc.messages.filter { $0.hasPrefix("DISC-") }, expected[name]!["traces"] as? [String], name)
        }
    }

    func testSavedListIsJobLocal() throws {
        let saved = #"\documentclass{baren}\begin{document}\savingvdiscards=1\setbox0=\vbox{\hbox{A}\penalty-10000\vskip3pt\nointerlineskip\hbox{B}}\setbox1=\vsplit0 to10pt X\end{document}"#
        _ = try Baren.compile(entry: "first.tex", files: ["first.tex": saved])
        let second = #"\documentclass{baren}\begin{document}\setbox0=\vbox{\splitdiscards}\message{EMPTY=\the\ht0}X\end{document}"#
        let doc = try Baren.compile(entry: "second.tex", files: ["second.tex": second])
        XCTAssertEqual(doc.messages, ["EMPTY=0.0pt"])
    }

    func testUnsupportedPageBuilderDoesNotReturnAnEmptyList() throws {
        let source = #"\documentclass{baren}\begin{document}\savingvdiscards=1\vskip3pt X\par\setbox0=\vbox{\pagediscards}\end{document}"#
        XCTAssertThrowsError(try Baren.compile(entry: "main.tex", files: ["main.tex": source])) {
            XCTAssertTrue(String(describing: $0).contains("Page discards outside a supported explicit output list"))
        }
    }

    func testRestrictedHorizontalModeRejectsVerticalDiscards() throws {
        let source = #"\documentclass{baren}\begin{document}\hbox{\splitdiscards}\end{document}"#
        XCTAssertThrowsError(try Baren.compile(entry: "main.tex", files: ["main.tex": source])) {
            XCTAssertTrue(String(describing: $0).contains("Cannot insert vertical discards"))
        }
    }
}
