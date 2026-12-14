import Foundation
import XCTest
@testable import BarenCore

final class HTMLDisplayFaceTests: XCTestCase {
    func testVerbatimFaceSelectionKeepsEscapesAndNestedObjects() throws {
        let face = #"{"slots":[{"\u2126":0,"\u03a9":1},null],"text":"}{\"\\","other":{"brace":"}"}}"#
        let input = #"{"other":{},"f\u006fnt": \#(face), "unused":{"a":"font"}}"#
        let data = Data(("xx" + input).utf8).dropFirst(2)
        let selected = try Baren.bundledDisplayFaces(data, selecting: ["font", "missing"])
        XCTAssertEqual(selected, ["font": face])
        for invalid in [#"{"a":1}"#, #"{"a":{}}"# + "x", #"{"a":{},"a":{}}"#, "[]"] {
            XCTAssertThrowsError(try Baren.bundledDisplayFaces(Data(invalid.utf8), selecting: ["a"]))
        }
    }

    func testCMAndLatinModernPreserveBothGlyphVariants() throws {
        for (catalog, name) in [("cm-display", "cmr10"), ("BarenLatinModernDisplay", "rm-lmr10")] {
            let data = try Baren.resource(catalog, "json")
            let faces = try Baren.bundledDisplayFaces(data, selecting: [name])
            XCTAssertEqual(Set(faces.keys), [name])
            let face = try XCTUnwrap(faces[name])
            XCTAssertTrue(face.contains(#"{"\u2126":0,"\u03a9":1}"#))
        }
    }

    func testExportIncludesOnlySelectedFacesAndPreservesExactSlotKeys() throws {
        let document = try Baren.compile(entry: "main.tex", files: ["main.tex":
            #"\documentclass{baren}\begin{document}Ab\end{document}"#], fontProfile: .computerModern)
        let html = try Baren.html(document)
        let start = try XCTUnwrap(html.range(of: "<script>window.BarenCM="))
        let end = try XCTUnwrap(html.range(of: ";</script>", range: start.upperBound..<html.endIndex))
        let faces = html[start.upperBound..<end.lowerBound]
        XCTAssertTrue(faces.contains(#""cmr10":{"#))
        XCTAssertFalse(faces.contains(#""cmr12":{"#))
        XCTAssertTrue(faces.contains(#"{"\u2126":0,"\u03a9":1}"#))
        XCTAssertFalse(faces.contains("<"))
    }
}
