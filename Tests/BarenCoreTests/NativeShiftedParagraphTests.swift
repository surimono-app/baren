import Foundation
import XCTest
@testable import BarenCore

final class NativeShiftedParagraphTests: XCTestCase {
    private struct Reference: Decodable {
        struct Run: Decodable, Equatable {
            let texFont: String?
            let texSlot: Int?
            let sizeSP, xSP, ySP, advanceSP: Int64
        }
        struct Rule: Decodable, Equatable {
            let xSP, ySP, widthSP, heightSP: Int64
        }
        struct Page: Decodable {
            let widthSP, heightSP: Int64
            let runs: [Run]
            let rules: [Rule]
            let paintOrder: [PaintStep]
        }
        struct Document: Decodable { let pages: [Page] }
        struct Case: Decodable {
            let exit: Int
            let trace: [String]
            let referenceDocument: Document?
        }
        let cases: [String: Case]
    }

    private var fixtures: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/native-shifted-paragraphs")
    }

    private func compile(_ name: String) throws -> PageDocument {
        let input = try String(contentsOf: fixtures.appendingPathComponent(name), encoding: .utf8)
            .replacingOccurrences(of: #"\documentclass{article}"#, with: #"\documentclass{probe}"#)
        return try compile(input: input)
    }

    private func compile(input: String) throws -> PageDocument {
        let initial = #"""
        \def\normalsize{\fontsize{10pt}{12pt}\selectfont}\normalsize\MakeRobust\normalsize
        \paperwidth=8.5in\paperheight=11in
        \textwidth=345pt\textheight=550pt\oddsidemargin=62pt\evensidemargin=62pt
        \topmargin=16pt\headheight=12pt\headsep=25pt\footskip=30pt\columnsep=10pt
        \parskip=0pt plus1pt\parindent=15pt\maxdepth=5pt
        \onecolumn\raggedbottom\pagestyle{plain}
        """#
        return try Baren.compileProject(entry: "main.tex", files: ["main.tex": input, "probe.cls": initial],
            maxPasses: 1, fontProfile: .computerModern).document
    }

    func testSignedIndentsFollowTheSelectedPhysicalPageMargins() throws {
        // latex, pdflatex in DVI mode, platex and uplatex. A forced
        // interline cut moves the second line onto the opposite margin.
        for first in [1, 2] {
            for packed in [false, true] {
                let paragraph = #"""
                \interlinepenalty=-10000\clubpenalty=0\widowpenalty=0
                \rightskip=0pt plus1fil\pretolerance10000\relax
                \parshape=2 -7.125pt 36pt 9.375pt 40pt
                \noindent Ag\write16{PFX:A=\thepage}\penalty-10000 B\write16{PFX:B=\thepage}y\par
                """#
                let body = packed ? #"\setbox2=\vbox{"# + paragraph + #"}\unvbox2"# : paragraph
                let source = #"""
                \documentclass{probe}\makeatletter\@twosidetrue\makeatother
                \pagestyle{empty}\parskip=0pt\parindent=6pt\oddsidemargin=62pt\evensidemargin=41pt
                \begin{document}\setcounter{page}{\#(first)}
                \#(body)
                \end{document}
                """#
                let doc = try compile(input: source)
                XCTAssertEqual(doc.pages.map { $0.runs.map(\.text).joined() }, ["Ag", "By"])
                let starts = try doc.pages.map { try XCTUnwrap($0.runs.first?.xSP) }
                XCTAssertEqual(starts, first == 1 ? [8_332_575, 8_037_663] : [6_956_319, 9_413_919])
                XCTAssertEqual(doc.messages.filter { $0.hasPrefix("PFX:") }, ["PFX:A=\(first)", "PFX:B=\(first + 1)"])
            }
        }
    }

    func testSignedLineShiftsAndOutputOwnershipMatchTheIndependentOriginal() throws {
        let expected = try JSONDecoder().decode(Reference.self,
            from: Data(contentsOf: fixtures.appendingPathComponent("expected.json")))
        let names = expected.cases.keys.filter { !$0.hasPrefix("negative/") }.sorted()
        XCTAssertEqual(names.count, 24)
        for name in names {
            let reference = try XCTUnwrap(expected.cases[name])
            XCTAssertEqual(reference.exit, 0, name)
            let original = try XCTUnwrap(reference.referenceDocument, name)
            let document: PageDocument
            do { document = try compile(name) }
            catch { XCTFail(name + ": " + String(describing: error)); continue }
            XCTAssertEqual(document.messages.filter { $0.hasPrefix("SHIFT:") }, reference.trace, name)
            XCTAssertEqual(document.pages.count, original.pages.count, name)
            for (page, referencePage) in zip(document.pages, original.pages) {
                XCTAssertEqual(page.widthSP, referencePage.widthSP, name)
                XCTAssertEqual(page.heightSP, referencePage.heightSP, name)
                XCTAssertEqual(page.runs.map {
                    Reference.Run(texFont: $0.texFont, texSlot: $0.texSlot.map(Int.init), sizeSP: $0.sizeSP,
                        xSP: $0.xSP, ySP: $0.ySP, advanceSP: $0.advanceSP)
                }, referencePage.runs, name)
                XCTAssertEqual(page.rules.map {
                    Reference.Rule(xSP: $0.xSP, ySP: $0.ySP, widthSP: $0.widthSP, heightSP: $0.heightSP)
                }, referencePage.rules, name)
                XCTAssertEqual(page.paintOrder ?? page.runs.indices.map { PaintStep(kind: "run", index: $0) },
                    referencePage.paintOrder, name)
                XCTAssertTrue(page.anchors.isEmpty, name)
            }
        }
    }

    func testOuterMovementAndUnsupportedShipoutsRemainExplicit() throws {
        let cases = [
            ("outer-move", "Horizontal box movement outside a packed vertical list is unsupported"),
            ("outer-unbox", "A horizontally shifted box on the outer vertical list is unsupported"),
            ("persistent-geometry", "Persistent layout changes in a custom native output routine are unsupported"),
            ("constructor-nested-shipout", "Nested direct shipout while constructing its operand is unsupported"),
            ("constructor-global-everyhbox", "Direct shipout with nonempty box callbacks is unsupported")
        ]
        for (name, diagnostic) in cases {
            XCTAssertThrowsError(try compile("negative/" + name + ".tex"), name) {
                XCTAssertTrue(String(describing: $0).contains(diagnostic), "\(name): \($0)")
            }
        }
    }
}
