import Foundation
import XCTest
@testable import BarenCore

final class CommandCopyTests: XCTestCase {
    private struct Reference: Decodable {
        struct Run: Decodable, Equatable {
            let texFont: String?
            let texSlot: Int?
            let sizeSP, xSP, ySP, advanceSP: Int64
        }
        struct Page: Decodable { let runs: [Run] }
        struct Document: Decodable { let pages: [Page] }
        struct Case: Decodable {
            let exit: Int
            let trace: [String]
            let referenceDocument: Document?
        }
        let cases: [String: Case]
    }

    func testCopiesPreserveBehaviorAndLocalScopeAgainstOriginalTeX() throws {
        let dist = try ReferenceTeX.current.distribution()
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/command-copy")
        let expected = try JSONDecoder().decode(Reference.self,
            from: Data(contentsOf: root.appendingPathComponent("expected.json")))
        XCTAssertEqual(expected.cases.count, 83)
        XCTAssertEqual(expected.cases.values.filter { $0.exit != 0 }.count, 7)
        for name in expected.cases.keys.sorted() {
            let original = try XCTUnwrap(expected.cases[name])
            func compile() throws -> PageDocument {
                try Baren.compileProject(entry: name, root: root, texmf: dist,
                    fontProfile: .computerModern, engineProfile: .dvi).document
            }
            if original.exit != 0 {
                XCTAssertTrue(name.hasPrefix("negative/"), name)
                XCTAssertThrowsError(try compile(), name)
                continue
            }
            let document: PageDocument
            do { document = try compile() }
            catch { XCTFail(name + ": " + String(describing: error)); continue }
            let reference = try XCTUnwrap(original.referenceDocument, name)
            XCTAssertEqual(document.messages.filter { $0.hasPrefix("BAREN-COPY:") }, original.trace, name)
            XCTAssertEqual(document.pages.count, reference.pages.count, name)
            for (page, expectedPage) in zip(document.pages, reference.pages) {
                XCTAssertTrue(page.rules.isEmpty, name)
                XCTAssertEqual(page.runs.map {
                    Reference.Run(texFont: $0.texFont, texSlot: $0.texSlot.map(Int.init),
                        sizeSP: $0.sizeSP, xSP: $0.xSP, ySP: $0.ySP, advanceSP: $0.advanceSP)
                }, expectedPage.runs, name)
            }
        }
    }
}
