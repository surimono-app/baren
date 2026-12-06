import Foundation
import XCTest
import BarenCore

final class ReaderPageLayoutTests: XCTestCase {
    private let proof = ReaderPageLayout(paperWidthMM: 90, paperHeightMM: 66,
                                         marginsMM: .init(top: 10, right: 10, bottom: 8, left: 10))
    private func scaledPoints(mm: Double) -> Int64 { Int64((mm * 72.27 / 25.4 * 65_536).rounded()) }

    private func lineCount(_ doc: PageDocument) -> Int {
        doc.pages.reduce(0) { $0 + Set($1.runs.filter { $0.role == "body" }.map(\.ySP)).count }
    }

    func testLocalListMarginDoesNotMoveTheReadingFrame() throws {
        let layout = ReaderPageLayout(paperWidthMM: 105, paperHeightMM: 148,
                                      marginsMM: .init(top: 15, right: 12, bottom: 15, left: 12.5),
                                      textScalePercent: 137)
        let source = #"\documentclass{baren}\begin{document}\noindent A\par{\leftmargin=0pt\noindent B\par}\noindent C\par\end{document}"#
        let result = try Baren.compile(entry: "main.tex", files: ["main.tex": source], readerLayout: layout)
        let rows = result.pages.flatMap(\.runs).filter { ["A","B","C"].contains($0.text) }
        XCTAssertEqual(rows.map(\.text), ["A","B","C"])
        for run in rows { XCTAssertEqual(Double(run.xSP), 12.5 * 72.27 / 25.4 * 65_536, accuracy: 2) }
    }

    func testMarginsAndTextSizeIndependentlyReflowLinesPagesAndReferences() throws {
        let words = Array(repeating: "WORDS", count: 110).joined(separator: " ")
        let source = #"\documentclass{baren}\newcounter{example}\begin{document}\pageref{end}\par "# +
            words + #"\par\refstepcounter{example}\label{end}Last\end{document}"#
        let files = ["main.tex": source]
        var large = proof
        large.textScalePercent = 150
        var narrow = proof
        narrow.marginsMM.left = 25
        narrow.marginsMM.right = 25

        let results = try [proof, large, narrow].map {
            try Baren.compileProject(entry: "main.tex", files: files, readerLayout: $0)
        }
        let documents = results.map(\.document)
        XCTAssertEqual(documents.map { $0.pages.count }, [3, 6, 6])
        XCTAssertEqual(documents.map(lineCount), [30, 39, 57])
        for (request, result) in zip([proof, large, narrow], results) {
            let pages = result.document.pages
            XCTAssertEqual(result.auxiliary.status, .stable)
            XCTAssertEqual(result.auxiliary.passes, 2)
            XCTAssertEqual(result.auxiliary.unresolved, [])
            XCTAssertTrue(result.auxiliary.files["main.aux"]?.contains("{{1}{\(pages.count)}") == true)
            XCTAssertEqual(pages.last?.anchors.map(\.id), ["end"])
            XCTAssertEqual(pages.first?.runs.first { $0.role == "body" }?.text, String(pages.count))
            XCTAssertTrue(pages.allSatisfy { $0.widthSP == scaledPoints(mm: 90) && $0.heightSP == scaledPoints(mm: 66) })
            let body = pages.flatMap(\.runs).filter { $0.role == "body" }
            XCTAssertTrue(body.allSatisfy { $0.sizeSP == 10 * 65_536 * Int64(request.textScalePercent) / 100 })
            XCTAssertEqual(body.filter { $0.text == "WORDS" }.count, 110)
            XCTAssertEqual(try XCTUnwrap(body.map(\.xSP).min()), scaledPoints(mm: request.marginsMM.left), accuracy: 1)
            XCTAssertLessThanOrEqual(try XCTUnwrap(body.map { $0.xSP + $0.advanceSP }.max()),
                                     scaledPoints(mm: request.paperWidthMM - request.marginsMM.right) + 1)
        }
        let original = try Baren.compile(entry: "main.tex", files: files)
        let explicit = try Baren.compile(entry: "main.tex", files: files, readerLayout: nil)
        XCTAssertEqual(try Baren.json(original), try Baren.json(explicit))
    }

    func testContentScalingPreservesFontRolesMathPaintOrderAndLinkDestinations() throws {
        // Double both the physical sheet and the scale. The typesetter must see
        // the same measure and the resulting physical output must be exactly 2×.
        let ordinary = ReaderPageLayout(paperWidthMM: 101.6, paperHeightMM: 101.6,
                                        marginsMM: .init(top: 12.7, right: 12.7, bottom: 12.7, left: 12.7))
        let doubled = ReaderPageLayout(paperWidthMM: 203.2, paperHeightMM: 203.2,
                                       marginsMM: .init(top: 25.4, right: 25.4, bottom: 25.4, left: 25.4),
                                       textScalePercent: 200)
        let source = #"\documentclass{baren}\begin{document}\href{#target}{Visit}\par A $\frac{a}{b}$ term.\newpage\label{target}Target\end{document}"#
        for profile in [BarenFontProfile.bundled, .computerModern] {
            let input = ["main.tex": source]
            let normal = try Baren.compile(entry: "main.tex", files: input, fontProfile: profile, readerLayout: ordinary)
            let large = try Baren.compile(entry: "main.tex", files: input, fontProfile: profile, readerLayout: doubled)
            XCTAssertEqual(normal.pages.count, 2)
            XCTAssertEqual(normal.pages.count, large.pages.count)
            XCTAssertFalse(normal.pages[0].rules.isEmpty)
            XCTAssertFalse(normal.pages[1].anchors.isEmpty)
            for (a, b) in zip(normal.pages, large.pages) {
                XCTAssertEqual(a.paintOrder, b.paintOrder)
                XCTAssertEqual(a.runs.count, b.runs.count)
                XCTAssertEqual(a.rules.count, b.rules.count)
                XCTAssertEqual(a.anchors.count, b.anchors.count)
                for (x, y) in zip(a.runs, b.runs) {
                    XCTAssertEqual(x.text, y.text)
                    XCTAssertEqual(x.link, y.link)
                    XCTAssertEqual(x.texFont, y.texFont)
                    XCTAssertEqual(x.texSlot, y.texSlot)
                    XCTAssertEqual(x.source, y.source)
                    XCTAssertEqual(x.role, y.role)
                    XCTAssertEqual(x.sizeSP * 2, y.sizeSP)
                    XCTAssertEqual(x.advanceSP * 2, y.advanceSP)
                    XCTAssertEqual(x.xSP * 2, y.xSP)
                    XCTAssertEqual(x.ySP * 2, y.ySP)
                    XCTAssertEqual(x.glyphOffsetsSP?.map { $0 * 2 }, y.glyphOffsetsSP)
                }
                for (x, y) in zip(a.rules, b.rules) {
                    XCTAssertEqual(x.xSP * 2, y.xSP)
                    XCTAssertEqual(x.ySP * 2, y.ySP)
                    XCTAssertEqual(x.widthSP * 2, y.widthSP)
                    XCTAssertEqual(x.heightSP * 2, y.heightSP)
                }
                for (x, y) in zip(a.anchors, b.anchors) {
                    XCTAssertEqual(x.id, y.id)
                    XCTAssertEqual(x.xSP * 2, y.xSP)
                    XCTAssertEqual(x.ySP * 2, y.ySP)
                }
            }
        }
    }

    func testFractionalScaleRoundsTheAbsoluteOriginsOfBundledGroupedGlyphsOnce() throws {
        let base = ReaderPageLayout(paperWidthMM: 100, paperHeightMM: 100,
                                    marginsMM: .init(top: 10, right: 10, bottom: 10, left: 10))
        let larger = ReaderPageLayout(paperWidthMM: 113, paperHeightMM: 113,
                                      marginsMM: .init(top: 11.3, right: 11.3, bottom: 11.3, left: 11.3),
                                      textScalePercent: 113)
        let source = ["p.tex": #"\documentclass{baren}\begin{document}\noindent Typesetting words\end{document}"#]
        let plain = try Baren.compile(entry: "p.tex", files: source, readerLayout: base)
        let zoom = try Baren.compile(entry: "p.tex", files: source, readerLayout: larger)
        let before = plain.pages[0].runs, after = zoom.pages[0].runs
        XCTAssertEqual(before.map(\.text), after.map(\.text))
        XCTAssertTrue(before.contains { ($0.glyphOffsetsSP?.count ?? 0) > 2 })
        for (a, b) in zip(before, after) {
            let expected = try XCTUnwrap(a.glyphOffsetsSP).map { ((a.xSP + $0) * 113 + 50) / 100 }
            XCTAssertEqual(try XCTUnwrap(b.glyphOffsetsSP).map { b.xSP + $0 }, expected)
        }
    }

    func testFractionalMillimetersAndWholePercentReachBodyMacros() throws {
        let request = ReaderPageLayout(paperWidthMM: 148, paperHeightMM: 210,
                                       marginsMM: .init(top: 12.5, right: 15, bottom: 11, left: 6.35),
                                       textScalePercent: 113)
        let files = ["main.tex": #"""
        \documentclass{baren}
        \AtBeginDocument{\ifdim\textwidth=\hsize\else\errmessage{wrong measure}\fi
        \ifdim\textwidth=\linewidth\else\errmessage{wrong line width}\fi
        \ifdim\vsize=\textheight\else\errmessage{wrong page goal}\fi}
        \begin{document}\noindent Text\end{document}
        """#]
        let doc = try Baren.compile(entry: "main.tex", files: files, readerLayout: request)
        let page = try XCTUnwrap(doc.pages.first)
        let run = try XCTUnwrap(page.runs.first)
        XCTAssertEqual(run.sizeSP, 740_557)
        XCTAssertEqual(run.xSP, scaledPoints(mm: 6.35), accuracy: 1)
        XCTAssertEqual(page.widthSP, scaledPoints(mm: 148))
        XCTAssertEqual(page.heightSP, scaledPoints(mm: 210))
    }

    func testUnsupportedGeometryIsReportedAndCannotAffectTheNextCompilation() throws {
        let source = #"\documentclass{baren}\begin{document}Text\end{document}"#
        var invalid = proof
        for bad in [-1, .infinity, .nan, Double.greatestFiniteMagnitude] as [Double] {
            invalid.paperWidthMM = bad
            XCTAssertThrowsError(try Baren.compile(entry: "p.tex", files: ["p.tex": source], readerLayout: invalid))
        }
        invalid = proof
        invalid.marginsMM.top = 70
        XCTAssertThrowsError(try Baren.compile(entry: "p.tex", files: ["p.tex": source], readerLayout: invalid))
        invalid = proof
        for bad in [79, 201] {
            invalid.textScalePercent = bad
            XCTAssertThrowsError(try Baren.compile(entry: "p.tex", files: ["p.tex": source], readerLayout: invalid))
        }
        for (text, message) in [
            ("Plain text", "document environment"),
            (#"\documentclass{baren}\begin{document}A\newpage\textwidth=120pt B\end{document}"#, "page margins"),

            (#"\documentclass{baren}\begin{document}A\newpage\paperwidth=180pt B\end{document}"#, "paper size"),
        ] {
            XCTAssertThrowsError(try Baren.compile(entry: "p.tex", files: ["p.tex": text], readerLayout: proof)) {
                XCTAssertTrue(String(describing: $0).contains(message), String(describing: $0))
            }
        }
        let original = try Baren.compile(entry: "p.tex", files: ["p.tex": source])
        XCTAssertEqual(original.pages.first?.widthSP, 360 * 65_536)
    }
}
