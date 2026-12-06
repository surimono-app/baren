import XCTest
@testable import BarenCore

final class PaperNavigationTests: XCTestCase {
    func testHyperlinkUsesRawAnchorNameAndKeepsFollowingTextUnlinked() throws {
        let tex = #"\documentclass{baren}\begin{document}\hypertarget{page:one}{First}\par\newpage\noindent\hyperlink{page:one}{Back} X\end{document}"#
        let doc = try Baren.compile(entry: "paper.tex", files: ["paper.tex":tex])
        XCTAssertEqual(doc.pages.count, 2)
        XCTAssertEqual(doc.pages[0].anchors.map(\.id), ["page:one"])
        XCTAssertEqual(doc.pages[1].runs.filter { $0.link == "#page:one" }.map(\.text).joined(), "Back")
        XCTAssertTrue(doc.pages[1].runs.contains { $0.link == nil && $0.text.contains("X") })
    }
}
