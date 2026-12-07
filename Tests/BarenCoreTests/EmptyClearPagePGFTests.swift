import Foundation
import XCTest
@testable import BarenCore

final class EmptyClearPagePGFTests: XCTestCase {
    private struct Reference: Decodable {
        struct Case: Decodable { let exit: Int; let trace: [String] }
        let cases: [String: Case]
    }
    private var fixtures: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/empty-clearpage-pgf")
    }
    private func compile(_ source: String) throws -> PageDocument {
        let initial = #"""
        \def\normalsize{\fontsize{10pt}{12pt}\selectfont}\normalsize\MakeRobust\normalsize
        \paperwidth=8.5in\paperheight=11in
        \textwidth=345pt\textheight=550pt\oddsidemargin=62pt\evensidemargin=62pt
        \topmargin=16pt\headheight=12pt\headsep=25pt\footskip=30pt\columnsep=10pt
        \parskip=0pt plus1pt\parindent=15pt\maxdepth=5pt
        \onecolumn\pagestyle{plain}
        """#
        let text = source.replacingOccurrences(of: #"\documentclass{article}"#, with: #"\documentclass{probe}"#)
        return try Baren.compile(entry: "main.tex", files: ["main.tex": text, "probe.cls": initial],
                                 fontProfile: .computerModern)
    }
    private func source(_ name: String) throws -> String {
        try String(contentsOf: fixtures.appendingPathComponent(name), encoding: .utf8)
    }
    private func compare(_ name: String, width: Int64? = nil, length: Int64? = nil) throws {
        let reference = try JSONDecoder().decode(Reference.self,
            from: Data(contentsOf: fixtures.appendingPathComponent("expected.json")))
        let expected = try XCTUnwrap(reference.cases[name])
        XCTAssertEqual(expected.exit, 0)
        let document = try compile(source(name))
        XCTAssertEqual(document.messages.filter { $0.hasPrefix("EMPTY-PGF:") }, expected.trace)
        XCTAssertEqual(document.pages.count, 1)
        let page = try XCTUnwrap(document.pages.first)
        XCTAssertEqual(page.runs.map(\.text).joined(), "X")
        guard let width, let length else { XCTAssertTrue(page.paths?.isEmpty != false); return }
        let path = try XCTUnwrap(page.paths?.first)
        XCTAssertEqual(page.paths?.count, 1)
        XCTAssertEqual(path.style, .stroke)
        XCTAssertEqual(path.widthSP, width)
        XCTAssertEqual(path.segments.map(\.kind), [.move, .line])
        let run = try XCTUnwrap(page.runs.last)
        XCTAssertEqual(path.segments[0].pointsSP, [run.xSP + run.advanceSP, run.ySP])
        XCTAssertEqual(path.segments[1].pointsSP, [run.xSP + run.advanceSP + length, run.ySP])
    }

    func testSavedOutputReturnsTheShippedDeclaration() throws {
        try compare("01-return-declaration.tex", width: 131_564, length: 526_254)
    }
    func testSplitAndCopiedDeclarationsKeepTheirPhysicalOrder() throws {
        try compare("02-copy-declaration.tex", width: 131_564, length: 526_254)
    }
    func testDiscardedDeclarationCannotDefineTheDriverObject() throws {
        XCTAssertThrowsError(try compile(source("03-discard-declaration.tex"))) {
            XCTAssertTrue(String(describing: $0).contains("Undefined PGF object pgf1"), String(describing: $0))
        }
    }
    func testOutputCanCreateADeclarationForTheFollowingPage() throws {
        try compare("04-created-declaration.tex", width: 263_127, length: 263_127)
    }
    func testUnshippedDeclarationsRemainDimensionlessWhatsits() throws {
        try compare("05-declaration-node-shape.tex")
    }
    func testPendingPGFDrawingIsNotAcceptedAsADeclaration() throws {
        XCTAssertThrowsError(try compile(#"\documentclass{article}\begin{document}\special{ps: }\output{\setbox0\box255}\clearpage X\end{document}"#)) {
            XCTAssertTrue(String(describing: $0).contains("a PGF special"), String(describing: $0))
        }
    }
    func testPackedPGFDrawingIsNotAcceptedAsADeclaration() throws {
        XCTAssertThrowsError(try compile(#"\documentclass{article}\begin{document}\setbox0\vbox{\special{ps: }}X\end{document}"#)) {
            XCTAssertTrue(String(describing: $0).contains(#"Unsupported material in a packed vbox: \special"#), String(describing: $0))
        }
    }
}
