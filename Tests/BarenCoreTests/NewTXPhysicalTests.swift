import Foundation
import XCTest
@testable import BarenCore

final class NewTXPhysicalTests: XCTestCase {
    private func compile(_ body: String, profile: BarenFontProfile = .computerModern) throws -> PageDocument {
        try Baren.compile(entry: "main.tex", files: ["main.tex":
            #"\documentclass{baren}\pagestyle{empty}\begin{document}\noindent"# +
            body + #"\end{document}"#], fontProfile: profile)
    }

    func testNewTXPhysicalWidthsKernLigatureAndDVI() throws {
        let font = "ntx-Regular-tlf-ot1"
        let doc = try compile(#"\font\demo=ntx-Regular-tlf-ot1 at 10pt\demo AVfi"#)
        let runs = doc.pages.flatMap(\.runs)
        XCTAssertEqual(runs.map(\.texFont), [font, font, font])
        XCTAssertEqual(runs.map(\.texSlot), [65, 86, 12])
        XCTAssertEqual(runs.map(\.text), ["A", "V", "fi"])
        XCTAssertEqual(runs[1].xSP - runs[0].xSP, 473170 - 85197)
        XCTAssertEqual(runs[2].xSP - runs[0].xSP, 861143)
        let dvi = try doc.classicDVI()
        let definition: [UInt8] = [
            243, 0, 0x56, 0x0b, 0x6e, 0x83, 0, 10, 0, 0, 0, 10, 0, 0, 0, UInt8(font.utf8.count)
        ]
        let entry = try XCTUnwrap(dvi.range(of: Data(definition + Array(font.utf8) + [235, 0])))
        // Position the first glyph on the page before applying its AV kern.
        let bytes = Array(dvi[entry.upperBound...].prefix(18))
        XCTAssertEqual(bytes.count, 18)
        guard bytes.count == 18 else { return }
        XCTAssertEqual([bytes[0], bytes[5]], [146, 160])
        XCTAssertEqual(Array(bytes[10...]), [65, 146, 255, 254, 179, 51, 86, 12])
        let decoded = try JSONDecoder().decode(PageDocument.self, from: Baren.json(doc))
        XCTAssertEqual(try decoded.classicDVI(), dvi)
        #if !os(WASI)
        XCTAssertThrowsError(try Baren.html(doc)) {
            XCTAssertTrue(String(describing: $0).contains("NewTX display catalog required"))
        }
        #endif
    }

    func testPhysicalNamesAreFiniteAndProfilesRemainDisjoint() throws {
        for name in NewTXFonts.names {
            let face = try XCTUnwrap(BarenFontFace(rawValue: name))
            XCTAssertEqual(try StockTextFace.select(face, at: 655360).name, name)
        }
        XCTAssertNil(BarenFontFace(rawValue: "ntx-Regular-tlf-ot1r"))
        XCTAssertThrowsError(try compile(#"\font\demo=rm-qhvr\demo A"#, profile: .bundled))
        for name in ["ntxsy", "ts1-qtmr", "ntx-Unknown"] {
            XCTAssertThrowsError(try compile(#"\font\demo="# + name + #"\demo Hello"#))
        }
    }
}
