import XCTest
@testable import BarenCore

final class ExplAlignmentScopeTests: XCTestCase {
    private func compile(_ input: String) throws -> PageDocument {
        let source = #"\documentclass{baren}\pagestyle{empty}\begin{document}\baselineskip=12pt\ExplSyntaxOn"# + "\n" + input
            + #"\typeout{SIZE=\number\wd0/\number\ht0/\number\dp0}\box0\ExplSyntaxOff\end{document}"#
        return try Baren.compile(entry: "main.tex", files: ["main.tex": source], fontProfile: .computerModern)
    }

    // Measured with the unmodified LaTeX format. P opens the alignment
    // entry before the expandable helpers are scanned.
    func testPreserveTabDelimiterAndResumeTheNextColumn() throws {
        let page = try compile(#"""
        \def\Try#1&#2\Stop{#2#1}
        \setbox0=\vbox{\halign{#&#\cr
          P\group_align_safe_begin:\Try A&B\Stop\group_align_safe_end:&C\cr
          D&E\cr}}
        """#)
        XCTAssertEqual(page.messages, ["SIZE=1875062/1234260/0"])
        XCTAssertEqual(page.pages.flatMap(\.runs).map(\.text).joined(), "PBACDE")
    }

    func testNestedScopesAndAliases() throws {
        let page = try compile(#"""
        \let\Enter\group_align_safe_begin:\let\Exit\group_align_safe_end:
        \def\Try#1&#2\Stop{#2#1}
        \setbox0=\vbox{\halign{#&#\cr
          P\Enter\Enter\Try A&B\Stop\Exit\Try C&D\Stop\Exit&E\cr}}
        """#)
        XCTAssertEqual(page.messages, ["SIZE=2821695/447828/0"])
        XCTAssertEqual(page.pages.flatMap(\.runs).map(\.text).joined(), "PBADCE")
    }

    func testPreserveRowDelimiterInsideMacroArguments() throws {
        let page = try compile(#"""
        \def\Try#1\cr#2\Stop{#2#1}
        \setbox0=\vbox{\halign{#&#\cr
          P\group_align_safe_begin:\Try A\cr B\Stop\group_align_safe_end:&C\cr}}
        """#)
        XCTAssertEqual(page.messages, ["SIZE=1875062/447828/0"])
        XCTAssertEqual(page.pages.flatMap(\.runs).map(\.text).joined(), "PBAC")
    }

    func testExpandableAndDoNotLocalizeAssignments() throws {
        let page = try compile(#"""
        \def\mytest{A}
        \edef\joined{X\group_align_safe_begin: Y\group_align_safe_end: Z}
        \typeout{EXPAND=\joined}
        \group_align_safe_begin:\def\mytest{B}\group_align_safe_end:
        \typeout{SCOPE=\mytest}
        \setbox0=\hbox{\joined\mytest}
        """#)
        XCTAssertEqual(page.messages, ["EXPAND=XYZ", "SCOPE=B", "SIZE=1847755/447828/0"])
        XCTAssertEqual(page.pages.flatMap(\.runs).map(\.text).joined(), "XYZB")
    }

    func testRestoreBeforeAnImmediateColumnSeparator() throws {
        let page = try compile(#"""
        \setbox0=\vbox{\halign{#&#\cr P\group_align_safe_begin:\group_align_safe_end:&Q\cr}}
        """#)
        XCTAssertEqual(page.messages, ["SIZE=955736/447828/127431"])
        XCTAssertEqual(page.pages.flatMap(\.runs).map(\.text).joined(), "PQ")
    }

    func testUnprotectedTabStillEndsTheColumn() {
        XCTAssertThrowsError(try compile(#"""
        \def\Try#1&#2\Stop{#2#1}
        \setbox0=\vbox{\halign{#&#\cr
          P\Try A&B\Stop&C\cr}}
        """#)) { error in
            XCTAssertTrue(String(describing: error).contains("Forbidden alignment template end"))
        }
    }

    func testSafeGroupWithinNoAlign() throws {
        let page = try compile(#"""
        \setbox0=\vbox{\halign{#&#\cr A&B\cr
        \noalign{\group_align_safe_begin:\hbox{P}\group_align_safe_end:}
         C&D\cr}}
        """#)
        XCTAssertEqual(page.messages, ["SIZE=992144/2020692/0"])
        XCTAssertEqual(page.pages.flatMap(\.runs).map(\.text).joined(), "ABPCD")
    }

    func testSafeGroupWithinNestedAlignment() throws {
        let page = try compile(#"""
        \setbox0=\vbox{\halign{#&#\cr
        P\vbox{\halign{#&#\cr X\group_align_safe_begin:\group_align_safe_end:&Y\cr}}&Q\cr}}
        """#)
        XCTAssertEqual(page.messages, ["SIZE=1938778/447828/127431"])
        XCTAssertEqual(page.pages.flatMap(\.runs).map(\.text).joined(), "PXYQ")
    }
}
