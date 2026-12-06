import XCTest
@testable import BarenCore

final class ContentsTests: XCTestCase {
    func testContentsAreAvailableInTheNextPassAndPreserveProtectedText() throws {
        let source = #"""
        \documentclass{baren}
        \makeatletter\def\l@section#1#2{\noindent #1/#2\par}\def\showlist{\@starttoc{toc}}\makeatother
        \begin{document}
        \showlist\noindent Body\par\newpage\noindent Tail\par
        \def\itemname{First}\addcontentsline{toc}{section}{\itemname}
        \def\itemname{Second}\end{document}
        """#
        let out = try Baren.compileProject(entry:"main.tex",files:["main.tex":source])
        XCTAssertEqual(out.auxiliary.passes,2)
        XCTAssertEqual(out.auxiliary.status,.stable)
        XCTAssertEqual(out.auxiliary.files["main.toc"],"\\contentsline {section}{First}{2}{}%\n")
        XCTAssertTrue(out.document.pages[0].runs.map(\.text).joined().contains("First/2"))
    }

    func testUnopenedListsProduceOnlyAuxiliaryRecords() throws {
        let source = #"\documentclass{baren}\begin{document}A\addtocontents{foo}{Plain}\end{document}"#
        let out = try Baren.compileProject(entry:"main.tex",files:["main.tex":source])
        XCTAssertEqual(out.auxiliary.files,["main.aux":"\\@writefile{foo}{Plain}\n"])
        XCTAssertEqual(out.auxiliary.passes,1)
    }

    func testStaleListIsClearedOnTheFollowingPass() throws {
        let source = #"\documentclass{baren}\begin{document}\makeatletter\@starttoc{toc}\makeatother Current\end{document}"#
        let out = try Baren.compileProject(entry:"main.tex",files:["main.tex":source,"main.toc":"Old\\par\n"])
        XCTAssertEqual(out.auxiliary.passes,2)
        XCTAssertEqual(out.auxiliary.files["main.toc"],"")
        XCTAssertFalse(out.document.pages.flatMap(\.runs).map(\.text).joined().contains("Old"))
    }
}
