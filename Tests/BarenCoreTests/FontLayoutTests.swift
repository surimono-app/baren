import Foundation
import XCTest
@testable import BarenCore

final class FontLayoutTests: XCTestCase {
    private struct Placement: Codable, Equatable {
        var text: String
        var xSP, ySP, advanceSP, sizeSP: Int64
    }

    private let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent()

    private func placements(_ tex: String) throws -> [Placement] {
        let doc = try Baren.compile(entry: "main.tex", files: ["main.tex": tex])
        XCTAssertEqual(doc.pages.count, 1)
        let runs = try XCTUnwrap(doc.pages.first).runs
        let origin = try XCTUnwrap(runs.first)
        return runs.map { Placement(text: $0.text, xSP: $0.xSP - origin.xSP,
                                    ySP: $0.ySP - origin.ySP, advanceSP: $0.advanceSP, sizeSP: $0.sizeSP) }
    }

    private func fixture() throws -> String {
        try String(contentsOf: root.appendingPathComponent("Tests/Fixtures/font-layout/main.tex"), encoding: .utf8)
    }

    func testMixedSizeKeepsThePartialWordAndUsesTheSpaceTokensFont() throws {
        let runs = try placements(fixture())
        XCTAssertEqual(runs.map(\.text), ["A","B","C","P","Z","A","g","H","Q"])
        XCTAssertEqual(runs.map(\.sizeSP), [655360,983040,655360,983040,655360,491520,655360,1966080,1310720])
        // Integer-sp measurements from the shipped TFM with pdfTeX.
        XCTAssertEqual(runs.map(\.advanceSP), [491520,695992,473170,668467,400425,368640,327680,1474560,1018430])
        XCTAssertEqual(runs[1].xSP, runs[0].advanceSP)
        XCTAssertEqual(runs[2].xSP - runs[1].xSP - runs[1].advanceSP, 327352)
        XCTAssertEqual(runs.map(\.ySP), [0,0,0,1310720,2162688,3014656,3014656,4587518,5963772])
    }

    func testSeparatedSpacesKeepBothSelectedGlueWidths() throws {
        let runs = try placements(#"\documentclass{baren}\begin{document}A{\fontsize{15}{18}\selectfont{} } B\end{document}"#)
        XCTAssertEqual(runs.map(\.text), ["A","B"])
        XCTAssertEqual(runs[1].xSP, 491520 + 327352 + 218235)
    }

    func testTheActualGapSizeChangesTheBreakDecision() throws {
        // 15 pt (first A) + 6.66 pt (space) + 7.5 pt (last A) exceeds 27 pt.
        let prefix = #"\documentclass{baren}\setlength{\textwidth}{27pt}\begin{document}"#
        let largeGap = try placements(prefix + #"{\fontsize{20}{25}\selectfont A }A\end{document}"#)
        let smallGap = try placements(prefix + #"{\fontsize{20}{25}\selectfont A} A\end{document}"#)
        XCTAssertEqual(largeGap.map(\.xSP), [0,0])
        XCTAssertGreaterThan(largeGap[1].ySP, largeGap[0].ySP)
        XCTAssertEqual(smallGap.map(\.ySP), [0,0])
        XCTAssertEqual(smallGap[1].xSP, 983040 + 218235)
    }

    private func pdfTeXReference(_ arguments: [String] = []) throws -> Data {
        guard FileManager.default.isExecutableFile(atPath: "/usr/bin/pdftex") else {
            throw XCTSkip("pdfTeX unavailable")
        }
        let oracle = Process()
        oracle.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        oracle.arguments = ["python3", root.appendingPathComponent("Tools/font_layout_reference.py").path] + arguments
        let output = Pipe()
        oracle.standardOutput = output
        try oracle.run()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        oracle.waitUntilExit()
        XCTAssertEqual(oracle.terminationStatus, 0)
        return data
    }

    func testZeroAndNegativeBaselinesAndTallFirstGlyphOnNewPage() throws {
        let tex = #"""
        \documentclass{baren}
        \setlength{\parskip}{0pt}
        \begin{document}
        g\par
        \fontsize{10}{0}\selectfont A\par
        \fontsize{10}{-2}\selectfont B\par
        \newpage\fontsize{80}{90}\selectfont H
        \end{document}
        """#
        let doc = try Baren.compile(entry: "main.tex", files: ["main.tex": tex])
        XCTAssertEqual(doc.pages.map { $0.runs.map(\.text) }, [["g","A","B"],["H"]])
        let baselines = doc.pages.map { $0.runs.map(\.ySP) }
        XCTAssertEqual(baselines, [[2949120,3604478,4259836],[3670015]])
        let reference = try JSONDecoder().decode([[Int64]].self, from: pdfTeXReference(["--vertical"]))
        XCTAssertEqual(baselines, reference)
    }

    func testReportsAFirstGlyphTallerThanThePaper() throws {
        let document = try Baren.compile(entry: "main.tex", files: [
            "main.tex": #"\documentclass{baren}\begin{document}\fontsize{400}{450}\selectfont H\end{document}"#
        ])
        let first = try XCTUnwrap(document.pages.first)
        XCTAssertGreaterThan(try XCTUnwrap(first.runs.first).ySP, first.heightSP)
        XCTAssertTrue(document.messages.contains("Overfull first line vertically on page 1"))
    }

    func testFontPlacementsMatchAnIndependentPdfTeXDVI() throws {
        let expected = try JSONDecoder().decode([Placement].self, from: pdfTeXReference())
        XCTAssertEqual(try placements(fixture()), expected)
    }
}
