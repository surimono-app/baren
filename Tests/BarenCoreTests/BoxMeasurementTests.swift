import XCTest
@testable import BarenCore

final class BoxMeasurementTests: XCTestCase {
    private func compile(_ source: String) throws -> PageDocument {
        try Baren.compile(entry: "main.tex", files: ["main.tex": source])
    }

    func testMeasureTextGlueAndScriptsInThePreamble() throws {
        let doc = try compile(#"""
        \documentclass{baren}
        \newlength\result
        \settowidth\result{AB\hskip2pt C}\typeout{WIDTH=\number\result}
        \settoheight\result{M}\typeout{HEIGHT=\number\result}
        \settodepth\result{g}\typeout{DEPTH=\number\result}
        \settoheight\result{M$^1$}\typeout{SCRIPT=\number\result}
        \begin{document}Body\end{document}
        """#)
        XCTAssertTrue(doc.messages.contains("WIDTH=1559757"))
        XCTAssertTrue(doc.messages.contains("HEIGHT=458751"))
        XCTAssertTrue(doc.messages.contains("DEPTH=131071"))
        XCTAssertTrue(doc.messages.contains("SCRIPT=558951"))
        XCTAssertEqual(doc.pages.flatMap(\.runs).map(\.text), ["Body"])
    }

    func testNestedMeasurementsPreserveTheOuterListAndScopedAssignments() throws {
        let doc = try compile(#"""
        \documentclass{baren}\newdimen\sizeone\newdimen\sizetwo
        \begin{document}A\settowidth\sizeone{B\settowidth\sizetwo{Long hidden text}C}D%
        \message{OUTER=\number\sizeone/\number\sizetwo}\end{document}
        """#)
        let metrics = try TeXFontMetrics(data: Baren.resource("barenroman","tfm"))
        let width = try XCTUnwrap(metrics.width(of:66,at:655360)) + (try XCTUnwrap(metrics.width(of:67,at:655360)))
        XCTAssertTrue(doc.messages.contains("OUTER=\(width)/0"))
        XCTAssertEqual(doc.pages.flatMap(\.runs).map(\.text).joined(), "AD")
    }

    func testDiscardDelayedOutputAndKeepImmediateEffects() throws {
        let result = try Baren.compileProject(entry: "main.tex", files: ["main.tex": #"""
        \documentclass{baren}\newlength\measure\newwrite\logfile
        \begin{document}\immediate\openout\logfile=side.txt
        \settowidth\measure{A\write\logfile{discard}\immediate\write\logfile{keep}}%
        \immediate\closeout\logfile A\end{document}
        """#])
        XCTAssertEqual(result.auxiliary.files["side.txt"], "keep\n")
    }

    func testForListExpandsFirstTokenAndPreservesBraceGroupedCommas() throws {
        let doc = try compile(#"""
        \documentclass{baren}\makeatletter
        \def\items{one,{two,three},,four}\let\item\relax
        \@for\item:=\items\do{\typeout{ITEM=\item}}
        \ifx\item\@nnil\typeout{END}\fi
        \def\item{kept}\@for\item:=\do{\typeout{BAD}}\typeout{EMPTY=\item}
        \makeatother\begin{document}X\end{document}
        """#)
        XCTAssertEqual(doc.messages, ["ITEM=one","ITEM=two,three","ITEM=","ITEM=four","END","EMPTY=kept"])
    }
}
