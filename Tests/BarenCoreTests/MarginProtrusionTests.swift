import Foundation
import XCTest
@testable import BarenCore

final class MarginProtrusionTests: XCTestCase {
    private let fixtures = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Fixtures/margin-protrusion")

    private func compile(_ name: String) throws -> PageDocument {
        try Baren.compileProject(entry: name + ".tex", root: fixtures,
            maxPasses: 1, texmf: ReferenceTeX.current.distribution(),
            fontProfile: .computerModern, engineProfile: .dvi).document
    }

    private func rows(_ document: PageDocument) -> [[Int64]] {
        document.pages.flatMap { page in
            var rows: [[Int64]] = []
            var y: Int64?
            for run in page.runs {
                if run.ySP != y {
                    rows.append([])
                    y = run.ySP
                }
                rows[rows.count - 1].append(run.xSP)
            }
            return rows
        }
    }

    func testCodesFollowPhysicalInstanceAndIgnoreGrouping() throws {
        let document = try compile("01-state")
        XCTAssertEqual(document.messages.filter { $0.hasPrefix("MT:") }, [
            "MT:initial=0/0/0", #"MT:identity=\pdfprotrudechars/\lpcode/\rpcode"#,
            "MT:metrics=655361/491521/182045/0", "MT:after=1/100/0", "MT:inside=1/100/200",
            "MT:outside=0/100/200", "MT:other=0/0", "MT:clamped=-3/-1000/1000",
            "MT:negative=-3/-111/12", "MT:missing=90/123"
        ])
    }

    func testPackingRecomputesSpacingAndRoundsSignedQuads() throws {
        let doc = try compile("02-edges")
        XCTAssertEqual(rows(doc), [
            [8799519, 9726123, 10190338],
            [8733983, 9857195, 10321410],
            [8799519, 9726123, 10190338],
            [8865710, 9593741, 10057956],
            [8733328, 9858506, 10322721]
        ])
        XCTAssertEqual(doc.pages.flatMap(\.runs).map(\.advanceSP),
                       Array(repeating: [491521, 464215, 182045], count: 5).flatMap { $0 })
    }

    func testLevelOneDoesNotChangeTheLineBreakSelection() throws {
        let doc = try compile("03-breaks")
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("MT:") }, ["MT:lines-0=3", "MT:lines-1=3"])
        XCTAssertEqual(rows(doc), [
            [8799519], [8799519, 9291040], [8799519, 9200017],
            [8733983], [8733983, 9225504], [8799519, 9200017]
        ])
    }

    func testPackSamplesCodeAndLevelAfterGlyphEntry() throws {
        XCTAssertEqual(rows(try compile("04-scoped")), [
            [8865055, 9857195, 10321410],
            [8799519, 9726123, 10190338],
            [8865055, 9857195, 10321410]
        ])
    }

    func testPackingCanBecomeOverfullWithoutChangingTheBreak() throws {
        let doc = try compile("05-overfull")
        XCTAssertEqual(rows(doc), [[8930591, 9618720, 10082935]])
        XCTAssertTrue(doc.messages.contains("MT:packed=1/1000000"))
        XCTAssertTrue(doc.messages.contains("Overfull line on page 1, 220277 sp"))
    }

    func testReaderAndNonPdfTeXProfilesRejectTheActiveSubset() throws {
        let reader = ReaderPageLayout(paperWidthMM: 105, paperHeightMM: 148,
                                      marginsMM: .init(top: 10, right: 10, bottom: 10, left: 10), textScalePercent: 100)
        let source = #"""
        \documentclass{probe}
        \begin{document}
        \pdfprotrudechars=1 \noindent AB\par
        \end{document}
        """#
        let files = ["test.tex": source,
                     "probe.cls": #"\def\normalsize{\fontsize{10pt}{12pt}\selectfont}\normalsize"#]
        XCTAssertThrowsError(try Baren.compile(entry: "test.tex", files: files, fontProfile: .computerModern,
                                              engineProfile: .dvi, readerLayout: reader)) {
            XCTAssertTrue(String(describing: $0).contains("with Reader layout"), "\($0)")
        }
        let preamble = source.replacingOccurrences(
            of: #"\begin{document}"# + "\n" + #"\pdfprotrudechars=1 "#,
            with: #"\pdfprotrudechars=1 \lpcode\font65=100"# + "\n" + #"\begin{document}"# + "\n")
        XCTAssertTrue(preamble.components(separatedBy: "\n")[1].hasPrefix(#"\pdfprotrudechars"#))
        var preambleFiles = files
        preambleFiles["test.tex"] = preamble
        XCTAssertThrowsError(try Baren.compile(entry: "test.tex", files: preambleFiles, fontProfile: .computerModern,
                                               engineProfile: .dvi, readerLayout: reader)) {
            XCTAssertTrue(String(describing: $0).contains("test.tex:2:"), "\($0)")
            XCTAssertTrue(String(describing: $0).contains("with Reader layout"), "\($0)")
        }
        for profile in [BarenEngineProfile.pTeX, .upTeX] {
            XCTAssertThrowsError(try Baren.compile(entry: "test.tex", files: files, fontProfile: .computerModern,
                                                  engineProfile: profile)) {
                XCTAssertTrue(String(describing: $0).contains("pdfprotrudechars"), "\($0)")
            }
        }
    }

    func testCumulativeGlueRoundingDoesNotInventAnOverfullLine() throws {
        let doc = try compile("06-cumulative")
        XCTAssertEqual(rows(doc), [[8799519, 9537860, 10248895, 10987236, 11451451],
                                   [8799519, 9537873, 10248920, 10987274, 11451489]])
        XCTAssertFalse(doc.messages.contains(where: { $0.contains("Overfull") }))
    }

    func testZeroCodesRetainDefaultBreaksAndPacking() throws {
        let doc = try compile("07-zero-codes")
        let actual = rows(doc)
        XCTAssertEqual(actual.count, 6)
        XCTAssertEqual(Array(actual.prefix(2)), Array(actual.dropFirst(2).prefix(2)))
        XCTAssertEqual(Array(actual.prefix(2)), Array(actual.suffix(2)))
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("R133:") },
                       ["R133:lines0=2", "R133:lines1=2", "R133:cleared=2"])
    }

    func testSignedHalfTiesAreAsymmetricAndLiveQuadRemainsExplicitlyUnsupported() throws {
        XCTAssertEqual(rows(try compile("08-half-rounding")), [[8471838], [9127199]])
        XCTAssertThrowsError(try compile("09-live-quad-boundary")) {
            XCTAssertTrue(String(describing: $0).contains("Only interword space font parameters can be assigned"), "\($0)")
        }
    }

    func testUnsupportedProfilesAndMaterialAreNotSilentlyAccepted() throws {
        let boundary: [(String, String)] = [
            (#"\pdfprotrudechars=2 \noindent AB\par"#, "line-break scoring"),
            (#"\lpcode\font256=5 \noindent AB\par"#, "eight-bit character code"),
            (#"\advance\lpcode\font65 by 1 \noindent AB\par"#, "register"),
            (#"\lpcode\font65=100 \pdfprotrudechars=1 \noindent A\discretionary{-}{C}{}B\par"#, "requires ordinary unindented"),
            (#"\lpcode\font65=100 \pdfprotrudechars=1 \setbox0=\vbox{\noindent AB\par}\box0"#, "requires ordinary unindented")
        ]
        for (body, expected) in boundary {
            let source = #"""
            \documentclass{probe}
            \begin{document}
            \#(body)
            \end{document}
            """#
            XCTAssertThrowsError(try Baren.compileProject(entry: "test.tex", files: ["test.tex": source,
                                      "probe.cls": #"\def\normalsize{\fontsize{10pt}{12pt}\selectfont}\normalsize"#],
                                      maxPasses: 1, fontProfile: .computerModern, engineProfile: .dvi)) {
                XCTAssertTrue(String(describing: $0).localizedCaseInsensitiveContains(expected), "\(body): \($0)")
            }
        }
    }
}
