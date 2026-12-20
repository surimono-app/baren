import Foundation
import XCTest
@testable import BarenCore

final class MinipageFootnoteTests: XCTestCase {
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
            .appendingPathComponent("Fixtures/minipage-footnotes")
    }

    func testOversizedFootnoteMarkReportsTheCounterFailureDuringProtectedExpansion() throws {
        let dist = try ReferenceTeX.current.distribution()
        for profile in [BarenEngineProfile.dvi, .pdfTeX] {
            XCTAssertThrowsError(try Baren.compileProject(entry: "negative/badmark.tex",
                root: fixtures, texmf: dist, fontProfile: .computerModern, engineProfile: profile)) { error in
                XCTAssertTrue(String(describing: error).contains("LaTeX error: Counter too large"), "\(profile): \(error)")
            }
        }
    }

    func testLocalFootnoteMarksTextAndSeparatorsMatchOriginalDVI() throws {
        let dist = try ReferenceTeX.current.distribution()
        let expected = try JSONDecoder().decode(Reference.self,
            from: Data(contentsOf: fixtures.appendingPathComponent("expected.json")))
        let names = expected.cases.keys.filter { !$0.hasPrefix("negative/") }.sorted()
        XCTAssertEqual(names.count, 26)
        for name in names {
            let reference = try XCTUnwrap(expected.cases[name])
            XCTAssertEqual(reference.exit, 0, name)
            let original = try XCTUnwrap(reference.referenceDocument, name)
            let document: PageDocument
            do {
                let output = try Baren.compileProject(entry: name, root: fixtures, texmf: dist,
                    fontProfile: .computerModern, engineProfile: .dvi)
                document = output.document
                if name.hasPrefix("ref-") {
                    XCTAssertEqual(output.auxiliary.status, .stable, name)
                    XCTAssertTrue(output.auxiliary.files.values.contains { $0.contains(#"\newlabel{key}"#) }, name)
                }
                if name == "nested.tex" {
                    XCTAssertTrue(document.messages.contains { $0.contains("Nested minipage: footnotes may be misplaced") })
                }
            } catch { XCTFail(name + ": " + String(describing: error)); continue }
            XCTAssertEqual(document.messages.filter { $0.hasPrefix("MP:") }, reference.trace, name)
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
                if name.hasPrefix("ref-") {
                    // The label follows the final m in "Bottom" in these seven inputs.
                    let end = try XCTUnwrap(referencePage.runs.last { $0.texSlot == 109 }, name)
                    XCTAssertEqual(page.anchors.map(\.id), ["key"], name)
                    XCTAssertEqual(page.anchors.first?.xSP, end.xSP + end.advanceSP, name)
                    XCTAssertEqual(page.anchors.first?.ySP, end.ySP, name)
                } else {
                    XCTAssertTrue(page.anchors.isEmpty, name)
                }
            }
        }
    }
}
