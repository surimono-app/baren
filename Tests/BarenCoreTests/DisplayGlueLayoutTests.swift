import Foundation
import XCTest
@testable import BarenCore

final class DisplayGlueLayoutTests: XCTestCase {
    private let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent()
    private let sp: Int64 = 65_536

    private struct Glyph: Decodable, Equatable {
        var text: String
        var xSP, ySP, advanceSP: Int64
    }

    private func specimen(measure: Int64? = nil, indent: Int64? = nil) throws -> [Glyph] {
        let folder = root.appendingPathComponent("Examples/displayglue")
        let main = try String(contentsOf: folder.appendingPathComponent("main.tex"), encoding: .utf8)
        var cls = try String(contentsOf: folder.appendingPathComponent("displayglue.cls"), encoding: .utf8)
        if let measure { cls = cls.replacingOccurrences(of: "{90pt}", with: "{\(measure)sp}") }
        if let indent { cls += "\n\\parindent=\(indent)sp\n" }
        let document = try Baren.compile(entry: "main.tex", files: ["displayglue.cls": cls, "main.tex": main])
        XCTAssertEqual(document.pages.count, 1)
        let runs = try XCTUnwrap(document.pages.first).runs
        let first = try XCTUnwrap(runs.first)
        var glyphs: [Glyph] = []
        for run in runs {
            let count = Int64(run.text.count)
            // WWWWWW is the only compound run; every character in it has the same advance.
            guard Set(run.text).count == 1, count > 0 else { throw BarenError("Unexpected specimen run") }
            XCTAssertEqual(run.advanceSP % count, 0)
            let step = run.advanceSP / count
            for (i, char) in run.text.enumerated() {
                glyphs.append(Glyph(text: String(char), xSP: run.xSP - first.xSP + Int64(i)*step,
                                    ySP: run.ySP - first.ySP, advanceSP: step))
            }
        }
        return glyphs
    }

    func testNaturalLongShortGroupedAndConsecutiveDisplays() throws {
        let glyphs = try specimen()
        XCTAssertEqual(glyphs.map(\.text).joined(), "AMBWWWWWWNCDPEFQGRSH")
        XCTAssertEqual(glyphs.map(\.ySP), [0,16,33,48,48,48,48,48,48,72,93,108,129,144,159,175,192,223,243,260].map { $0 * sp })
    }

    func testOneSpAtTheShortSkipBoundary() throws {
        // For A before centered M, M's left edge equals width(A) + two font quads at this measure.
        let normal = try specimen(measure: 4_204_790)
        let short = try specimen(measure: 4_204_791)
        XCTAssertEqual(normal[1].xSP, 1_802_240)
        XCTAssertEqual(short[1].xSP, normal[1].xSP + 1)
        XCTAssertEqual(normal[1].ySP, 24 * sp)
        XCTAssertEqual(short[1].ySP, 16 * sp)
        XCTAssertEqual(normal[2].ySP, (24 + 13 + 8) * sp)
        XCTAssertEqual(short[2].ySP, (16 + 13 + 4) * sp)
    }

    func testExactSpParityWithPdfTeX() throws {
        guard FileManager.default.isExecutableFile(atPath: "/usr/bin/pdftex") else {
            throw XCTSkip("pdfTeX unavailable")
        }
        let cases: [(Int64?, Int64?)] = [(nil, nil), (4_204_790, nil), (4_204_791, nil), (nil, 13 * sp)]
        for (measure, indent) in cases {
            let oracle = Process()
            oracle.executableURL = URL(fileURLWithPath: "/usr/bin/env")
            var arguments = ["python3", root.appendingPathComponent("Tools/display_glue_reference.py").path]
            if let measure { arguments += ["--measure-sp", String(measure)] }
            if let indent { arguments += ["--parindent-sp", String(indent)] }
            oracle.arguments = arguments
            let pipe = Pipe()
            oracle.standardOutput = pipe
            try oracle.run()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            oracle.waitUntilExit()
            XCTAssertEqual(oracle.terminationStatus, 0)
            let expected = try JSONDecoder().decode([Glyph].self, from: data)
            XCTAssertEqual(try specimen(measure: measure, indent: indent), expected)
        }
    }

    func testMissingParametersHaveZeroNaturalWidthAndNegativeSkipsRetainTheirSign() throws {
        let source = #"""
        \documentclass{baren}
        \abovedisplayshortskip=-2pt plus 1fil
        \begin{document}A\[M\]B\end{document}
        """#
        // The other 1fil is the final vfil inserted by LaTeX's newpage.
        // The two equal orders share the remaining 131pt, moving the display
        // and following line together by 65.5pt. A finite skip stays natural.
        for (input, extra) in [(source, 131*sp/2),
                               (source.replacingOccurrences(of: "1fil", with: "1pt"), 0)] {
            let doc = try Baren.compile(entry: "main.tex", files: ["main.tex": input])
            let runs = try XCTUnwrap(doc.pages.first).runs
            XCTAssertEqual(runs.map(\.text), ["A","M","B"])
            let y = try XCTUnwrap(runs.first).ySP
            XCTAssertEqual(runs.map { $0.ySP - y }, [0,11*sp + extra,24*sp + extra])
        }
    }
}
