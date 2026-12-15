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

    func testScoringUsesTheNonfinalRightEdgeAtLevelTwoAndAbove() throws {
        let doc = try compile("10-scoring")
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("R134:") },
                       ["R134:lines--1=3", "R134:lines-0=3", "R134:lines-1=3",
                        "R134:lines-2=2", "R134:lines-3=2"])
        XCTAssertEqual(Array(rows(doc).suffix(4)), Array(repeating: [
            [8799519, 9487648, 9979169], [8799519, 9200017]
        ], count: 2).flatMap { $0 })
    }

    func testOnlyCanonicalZeroFinalFillExposesTheScoringRightEdge() throws {
        let enabled = try compile("11-zero-fill")
        let masked = try compile("12-masked-fill")
        let original = ["R134:lines--1=2", "R134:lines-0=2", "R134:lines-1=2"]
        XCTAssertEqual(enabled.messages.filter { $0.hasPrefix("R134:") },
                       original + ["R134:lines-2=1", "R134:lines-3=1"])
        XCTAssertEqual(masked.messages.filter { $0.hasPrefix("R134:") },
                       original + ["R134:lines-2=2", "R134:lines-3=2"])
        XCTAssertEqual(Array(rows(enabled).suffix(2)), Array(repeating: [8799519, 9487648, 9979169], count: 2))
        XCTAssertEqual(Array(rows(masked).suffix(4)), [[8799519], [8799519, 9291040], [8799519], [8799519, 9291040]])
    }

    func testNegativeRightMarginStillOverflowsAfterAWinnerWithMaskedScore() throws {
        let doc = try compile("13-signed-masked")
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("R134:") },
                       ["R134:lines--1=1", "R134:lines-0=1", "R134:lines-1=1",
                        "R134:lines-2=1", "R134:lines-3=1"])
        XCTAssertEqual(rows(doc), Array(repeating: [8799519, 9487648, 9979169], count: 5))
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("Overfull line") },
                       Array(repeating: "Overfull line on page 1, 116511 sp", count: 3))
    }

    func testNegativeRightMarginCanSplitTheFinalLineWhenTheFillIsZero() throws {
        let doc = try compile("14-signed-zero")
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("R134:") },
                       ["R134:lines--1=1", "R134:lines-0=1", "R134:lines-1=1",
                        "R134:lines-2=2", "R134:lines-3=2"])
        XCTAssertEqual(Array(rows(doc).suffix(4)), [[8799519], [8799519, 9291040], [8799519], [8799519, 9291040]])
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("Overfull line") },
                       ["Overfull line on page 1, 116511 sp"])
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
        var scoringFiles = files
        scoringFiles["test.tex"] = source.replacingOccurrences(of: "pdfprotrudechars=1", with: "pdfprotrudechars=2")
        XCTAssertThrowsError(try Baren.compile(entry: "test.tex", files: scoringFiles, fontProfile: .computerModern,
                                              engineProfile: .dvi, readerLayout: reader)) {
            XCTAssertTrue(String(describing: $0).contains("with Reader layout"), "\($0)")
        }
        for (profile, fonts) in [(BarenEngineProfile.pTeX, BarenFontProfile.computerModern),
                                 (.upTeX, .computerModern), (.standard, .bundled)] {
            for sample in [files, scoringFiles] {
                XCTAssertThrowsError(try Baren.compile(entry: "test.tex", files: sample, fontProfile: fonts,
                                                      engineProfile: profile)) {
                    XCTAssertTrue(String(describing: $0).contains("pdfprotrudechars"), "\($0)")
                }
            }
        }
    }

    func testScoringPreservesNeutralLevelsAndSamplesEffectiveCodesAfterGlyphEntry() throws {
        let source = #"""
        \documentclass{probe}\begin{document}
        \hsize=19pt \parindent=0pt \spaceskip=3pt \rightskip=0pt plus 100pt \parfillskip=0pt
        \pdfprotrudechars=3 \noindent A A.\par\edef\lines{\the\prevgraf}\typeout{R134:neutral=\lines}
        \pdfprotrudechars=1 \noindent A A.\rpcode\font46=200 \pdfprotrudechars=2 \par
        \edef\lines{\the\prevgraf}\typeout{R134:live=\lines}
        {\advance\pdfprotrudechars1\relax \noindent A A.\par
         \edef\lines{\the\prevgraf}\typeout{R134:scoped=\the\pdfprotrudechars/\lines}}
        \rpcode\font46=0 \noindent A A.\par\edef\lines{\the\prevgraf}\typeout{R134:clear=\the\pdfprotrudechars/\lines}
        \end{document}
        """#
        let cl = #"\def\normalsize{\fontsize{10pt}{12pt}\selectfont}\normalsize"#
        let doc = try Baren.compile(entry: "test.tex", files: ["test.tex": source, "probe.cls": cl],
                                    fontProfile: .computerModern, engineProfile: .dvi)
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("R134:") },
                       ["R134:neutral=2", "R134:live=1", "R134:scoped=3/1", "R134:clear=2/2"])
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
            (#"\lpcode\font65=100 \pdfprotrudechars=2 \pretolerance=-1 \noindent AB\par"#,
             "with discretionary, emergency, or overfull line breaking"),
            (#"\lpcode\font65=100 \pdfprotrudechars=2 \hsize=10pt \noindent AAAAA\par"#,
             "with discretionary, emergency, or overfull line breaking"),
            (#"\lpcode\font65=100 \pdfprotrudechars=2 \noindent A\discretionary{-}{C}{}B\par"#,
             "requires ordinary unindented"),
            (#"\lpcode\font65=100 \pdfprotrudechars=2 \setbox0=\vbox{\noindent AB\par}\box0"#,
             "requires ordinary unindented"),
            (#"\lpcode\font65=100 \pdfprotrudechars=2 \font\foreign=cmtt10 \foreign \noindent AB\par"#,
             "unsupported OT1 roman margin protrusion edge"),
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
