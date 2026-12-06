import Foundation
import XCTest
@testable import BarenCore

final class ParagraphIndentTests: XCTestCase {
    private let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent()
    private let sp: Int64 = 65_536

    private func fixture() throws -> [GlyphRun] {
        let dir = root.appendingPathComponent("Tests/Fixtures/paragraph-indent")
        var files: [String: String] = [:]
        for file in ["main.tex", "body.tex"] {
            files[file] = try String(contentsOf: dir.appendingPathComponent(file), encoding: .utf8)
        }
        let doc = try Baren.compile(entry: "main.tex", files: files)
        XCTAssertEqual(doc.pages.count, 1)
        XCTAssertTrue(doc.messages.isEmpty)
        return try XCTUnwrap(doc.pages.first).runs
    }

    func testAutomaticExplicitInlineAndScopedIndentation() throws {
        let runs = try fixture()
        XCTAssertEqual(runs.prefix(4).map(\.xSP), [30,25,34,30].map { $0*sp })
        let e = runs[4], fg = runs[5]
        XCTAssertEqual(fg.xSP - e.xSP - e.advanceSP, 5 * sp)
        // The assignment after H changes future indent boxes. H and I stay in the same word.
        XCTAssertEqual(runs[6].text, "HI")
        XCTAssertEqual(runs[6].xSP, 30 * sp)
        XCTAssertEqual(runs.last?.xSP, 22 * sp)
        XCTAssertTrue(runs.allSatisfy { !$0.text.isEmpty })
    }

    func testTheIndentBoxAffectsBreaksOnlyOnTheFirstLine() throws {
        let js = try fixture().filter { $0.text == "J" }
        XCTAssertEqual(js.count, 8)
        // At 32 pt, four words fit on one line with no indent. A 5 pt indent leaves room for three.
        XCTAssertEqual(js.map { $0.ySP - js[0].ySP }, [0,0,0,13,26,26,26,26].map { $0*sp })
        XCTAssertEqual([js[0].xSP,js[3].xSP,js[4].xSP], [30,25,25].map { $0*sp })
    }

    func testAllIndentSpecimenGlyphsMatchPdfTeX() throws {
        guard FileManager.default.isExecutableFile(atPath: "/usr/bin/pdftex") else { throw XCTSkip("pdfTeX unavailable") }
        let oracle = Process()
        oracle.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        oracle.arguments = ["python3", root.appendingPathComponent("Tools/paragraph_indent_reference.py").path]
        let output = Pipe()
        oracle.standardOutput = output
        try oracle.run()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        oracle.waitUntilExit()
        XCTAssertEqual(oracle.terminationStatus, 0)
        let sampled = try JSONDecoder().decode([[Int64]].self, from: data)
        let tfm = root.appendingPathComponent("Sources/BarenCore/Resources/barenroman.tfm")
        let metrics = try TeXFontMetrics(data: Data(contentsOf: tfm))
        let runs = try fixture()
        let y0 = try XCTUnwrap(runs.first).ySP
        var origins: [[Int64]] = []
        for run in runs {
            var x = run.xSP - 25 * sp
            for code in run.text.utf8 {
                origins.append([x, run.ySP - y0])
                x += try XCTUnwrap(metrics.width(of: code, at: run.sizeSP))
            }
        }
        XCTAssertEqual(origins, sampled)
    }

    func testNewParagraphAndInlineIndentAfterADisplay() throws {
        let source = #"""
        \documentclass{baren}
        \parindent=7pt\abovedisplayshortskip=3pt
        \begin{document}A\[M\]B\par \indent C\[N\]\indent D\par E\end{document}
        """#
        let document = try Baren.compile(entry: "main.tex", files: ["main.tex": source])
        let body = document.pages.flatMap(\.runs).filter { $0.role == "body" }
        XCTAssertEqual(body.map(\.text), ["A","B","C","D","E"])
        XCTAssertEqual(body.map(\.xSP), [32,25,32,32,32].map { $0*sp })
    }
}
