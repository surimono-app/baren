import XCTest
@testable import BarenCore

final class ClassRunningHeadTests: XCTestCase {
    private let definitions = #"""
    \makeatletter
    \def\ps@journal{\ps@empty\def\@oddhead{\hbox{}\normalfont\leftmark\hfil\thepage}}
    \def\ps@other{\ps@empty\def\@oddfoot{Proprietary output}}
    \def\leftmark{Old}
    \makeatother
    """#

    private func source(_ body: String) -> [String: String] {
        ["main.tex": #"\documentclass{baren}"# + definitions + #"\begin{document}"# + body + #"\end{document}"#]
    }

    func testStyleReadsMarkAtShipoutAndOnePageOverrideExpires() throws {
        let files = source(#"\pagestyle{journal}A\def\leftmark{First}\newpage\thispagestyle{empty}B\newpage\def\leftmark{Third}C"#)
        let document = try Baren.compile(entry: "main.tex", files: files, fontProfile: .computerModern)
        let heads = document.pages.map { $0.runs.filter { $0.role == "header" }.map(\.text).joined() }
        XCTAssertEqual(heads, ["First1", "", "Third3"])
        let job = EngineJob(project: try ProjectInputs(files: files), fontProfile: .computerModern)
        let events = try job.run("main.tex")
        var replay = try ParagraphLayout.start(profile: .computerModern)
        let replayed = try replay.build(events)
        XCTAssertEqual(replayed.pages.map { $0.runs.map(\.xSP) }, document.pages.map { $0.runs.map(\.xSP) })
    }

    func testParagraphCommandsAreLocalToTheJournalHeaderBox() throws {
        let files = source(#"\pagestyle{journal}\def\leftmark{A\par B\endgraf C\RawParEnd D}X"#)
        let document = try Baren.compile(entry: "main.tex", files: files, fontProfile: .computerModern)
        let heads = document.pages.map { $0.runs.filter { $0.role == "header" }.map(\.text).joined() }
        XCTAssertEqual(heads, ["ABCD1"])
    }

    func testClassRunningHeadUsesTheDeclaredFaceAtShipout() throws {
        let declaration = #"""
        \DeclareFontFamily{OT1}{cmss}{}
        \DeclareFontShape{OT1}{cmss}{m}{n}{<->cmss12}{}
        """#
        let body = #"\pagestyle{journal}\def\leftmark{\usefont{OT1}{cmss}{m}{n}Q}X"#
        let files = ["main.tex": #"\documentclass{baren}"# + definitions + declaration +
                     #"\begin{document}"# + body + #"\end{document}"#]
        let document = try Baren.compile(entry: "main.tex", files: files, fontProfile: .computerModern)
        let runs = try XCTUnwrap(document.pages.first).runs
        XCTAssertEqual(runs.first { $0.role == "header" && $0.text == "Q" }?.texFont, "cmss12")
        XCTAssertEqual(runs.first { $0.role == "body" && $0.text == "X" }?.texFont, "cmr10")
    }

    func testUnsupportedCustomMaterialReportsOnlyWhenShipped() throws {
        let skipped = source(#"\pagestyle{other}\thispagestyle{empty}A"#)
        XCTAssertEqual(try Baren.compile(entry: "main.tex", files: skipped).pages.count, 1)
        let shipped = source(#"\pagestyle{other}\thispagestyle{empty}A\newpage B"#)
        XCTAssertThrowsError(try Baren.compile(entry: "main.tex", files: shipped)) {
            XCTAssertTrue(String(describing: $0).contains("Unsupported page style head or footer template"))
        }
    }
}
