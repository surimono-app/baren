import Foundation
import XCTest
@testable import BarenCore

final class HyperrefPositionTests: XCTestCase {
    private func parse(_ body: String) throws -> HyperrefPositionCommand {
        let command = try HyperrefPositionCommand.parse("ps:SDict begin " + body + " end")
        return try XCTUnwrap(command)
    }

    private func name(_ bytes: [UInt8]) throws -> HyperrefDestinationName {
        try HyperrefDestinationName(bytes)
    }

    private func fixture(_ relative: String) throws -> [String: Any] {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/" + relative)
        return try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as! [String: Any]
    }

    func testLiteralPositionInstructionsAndFieldOrder() throws {
        XCTAssertEqual(try parse("H.S"), .start)
        XCTAssertEqual(try parse("12 H.A"), .anchor(baseline: 12))
        XCTAssertEqual(try parse("12 H.L"), .line(baseline: 12))
        XCTAssertEqual(try parse("-3.25 H.A"), .anchor(baseline: -3.25))
        XCTAssertEqual(try parse("+.125 H.A"), .anchor(baseline: 0.125))
        XCTAssertEqual(try parse("H.R"), .rectangle)
        XCTAssertEqual(try parse("/HyperBorder{3 PDFToDvips}def"), .border(3))
        let expected = HyperrefPositionCommand.destination(try name(Array("point".utf8)))
        for text in [
            "[/View [/XYZ H.V]/Dest (point) cvn /DEST pdfmark",
            "[ /Dest (point) /View [/XYZ H.V] /DEST pdfmark",
            "[ /Dest /point /View [/XYZ H.V] /DEST pdfmark"
        ] { XCTAssertEqual(try parse(text), expected) }
        XCTAssertNil(try HyperrefPositionCommand.parse("color push rgb 0 0 0"))
        XCTAssertNil(try HyperrefPositionCommand.parse("ps:SDict begin [ {Catalog}<<>> /PUT pdfmark end"))
        for unrelated in ["(", "<abc>", "% comment", "ps:SDictOther begin H.S end"] {
            XCTAssertNil(try HyperrefPositionCommand.parse(unrelated), unrelated)
        }
    }

    func testPostScriptNameBytesAndEscapesArePreserved() throws {
        let rows: [(String, [UInt8])] = [
            ("()", []),
            (#"(a\(b\)c\\d)"#, Array("a(b)c\\d".utf8)),
            (#"(\050\051\134\303\251)"#, [40, 41, 92, 0xc3, 0xa9]),
            ("(a(b)c)", Array("a(b)c".utf8)),
            ("(a\\\r\nb)", Array("ab".utf8)),
            ("(a\r\nb)", Array("a\nb".utf8)),
            (#"(\n\r\t\b\f)"#, [10, 13, 9, 8, 12]),
            (#"(\000\377\400)"#, [0, 255, 0]),
            ("(é)", [0xc3, 0xa9])
        ]
        for (literal, bytes) in rows {
            XCTAssertEqual(try parse("[/View [/XYZ H.V]/Dest " + literal + " cvn /DEST pdfmark"),
                           .destination(try name(bytes)), literal)
        }
        XCTAssertNotEqual(try name(Array("é".utf8)), try name(Array("e\u{301}".utf8)))
    }

    func testNonliteralUnsupportedAndIncompleteFormsAreRejected() throws {
        for body in [
            "H.S H.R", "H.L", "1 2 add H.L", "H.V", "H.B", "1 2 add H.A", "null H.A",
            "1e2 H.A", "NaN H.A", "16385 H.A", "1.2.3 H.A", "0.00000000000000000000000000000000000000000000000001 H.A",
            "/HyperBorder{1 2 add PDFToDvips}def",
            "[/View [/Fit] /Dest (x) /DEST pdfmark",
            "[/View [/XYZ H.V] /Dest <78> /DEST pdfmark",
            "[/View [/XYZ H.V] /Dest (x) /Dest (y) /DEST pdfmark",
            "[/View [/XYZ H.V] /View [/XYZ H.V] /Dest (x) /DEST pdfmark",
            "[/View [/XYZ H.V] /Dest (x) cvn ] /DEST pdfmark",
            "[/View [/XYZ H.V] /Dest (unterminated /DEST pdfmark",
            "[/View [/XYZ H.V] /Dest (x) executable /DEST pdfmark",
            "[/View [/XYZ H.V] /DEST pdfmark",
            "[/Dest (x) /DEST pdfmark",
            "H.S % hidden suffix"
        ] { XCTAssertThrowsError(try parse(body), body) }
        XCTAssertThrowsError(try HyperrefPositionCommand.parse("ps:SDict begin H.S"))
        XCTAssertThrowsError(try parse("[/View [/XYZ H.V]/Dest (" + String(repeating: "a", count: 1025) + ") /DEST pdfmark"))
        XCTAssertThrowsError(try parse(String(repeating: "H.S ", count: 65)))
        XCTAssertThrowsError(try parse(String(repeating: "H.S ", count: 2100)))
    }

    func testFiveOriginalProcedureTracesMatchEveryRegisterExactly() throws {
        let rows = try fixture("hyperref-position-core/expected.json")["cases"] as! [[String: Any]]
        XCTAssertEqual(rows.count, 5)
        var observations = 0
        for row in rows {
            var state = HyperrefPositionState()
            var currentPage = 1
            for step in row["steps"] as! [[String: Any]] {
                let payload = step["payload"] as! String
                let command = try XCTUnwrap(HyperrefPositionCommand.parse(payload))
                let page = step["page"] as! Int
                if page != currentPage { state = HyperrefPositionState(); currentPage = page }
                let point = (step["currentpoint"] as? [NSNumber]) ?? [0, 0]
                let destination = try state.apply(command,
                    currentPoint: .init(x: point[0].floatValue, y: point[1].floatValue),
                    paperHeightBP: (step["paperHeightBP"] as? NSNumber)?.floatValue ?? 792,
                    page: page)
                guard let expected = step["expected"] as? [String: Any] else { continue }
                observations += 1
                let fields: [(String, Float?)] = [
                    ("llx", state.lowerLeftX), ("lly", state.lowerLeftY),
                    ("urx", state.upperRightX), ("ury", state.upperRightY),
                    ("hoff", state.horizontalView), ("voff", state.verticalView),
                    ("baselineMinusTwoPt", state.baselinePoints),
                    ("baselineMinusTwoDevice", state.baselineDevice)
                ]
                for (key, actual) in fields {
                    XCTAssertEqual(actual, (expected[key] as? NSNumber)?.floatValue,
                                   "\(row["case"]!) \(payload) \(key)")
                }
                if case .destination = command {
                    XCTAssertEqual(destination?.page, page)
                    XCTAssertEqual(destination?.xBP, (expected["hoff"] as? NSNumber)?.floatValue)
                    XCTAssertEqual(destination?.yBP, (expected["voff"] as? NSNumber)?.floatValue)
                }
            }
        }
        XCTAssertEqual(observations, 39)
    }

    func testTwentyFourOriginalDestinationsRetainDriverPaperAndFloatOrder() throws {
        let rows = try fixture("dvips-paper/expected.json")["cases"] as! [[String: Any]]
        XCTAssertEqual(rows.count, 8)
        for row in rows {
            let dimensions = row["texPaperSP"] as! [Int64]
            let geometry = try Dvips600PageGeometry(paper: DVIPaperEncoding(widthSP: dimensions[0], heightSP: dimensions[1]))
            let navigation = row["navigation"] as! [String: [String: Any]]
            for (index, position) in [(538, 523), (642, 523), (640, 496)].enumerated() {
                var state = HyperrefPositionState()
                let point = try geometry.currentPoint(deviceX: Int32(position.0), deviceY: Int32(position.1))
                _ = try state.apply(.start, currentPoint: point, paperHeightBP: geometry.paperHeightBP, page: 1)
                _ = try state.apply(.anchor(baseline: 12), currentPoint: point, paperHeightBP: geometry.paperHeightBP, page: 1)
                let destination = try XCTUnwrap(state.apply(.destination(try name([])), currentPoint: point,
                                                           paperHeightBP: geometry.paperHeightBP, page: 1))
                let expected = navigation["p\(index)"]!["view"] as! [Any]
                XCTAssertEqual(destination.xBP, (expected[1] as! NSNumber).floatValue, "\(row["case"]!) p\(index)")
                XCTAssertEqual(destination.yBP, (expected[2] as! NSNumber).floatValue, "\(row["case"]!) p\(index)")
            }
        }
    }

    func testThreeOriginalRectangleUpdatesUseDifferentVerticalFormula() throws {
        let rows = try fixture("hyperref-position-core/expected.json")["rectangles"] as! [[String: Any]]
        XCTAssertEqual(rows.count, 3)
        for row in rows {
            let point = row["currentpoint"] as! [NSNumber]
            let current = Dvips600PageGeometry.Point(x: point[0].floatValue, y: point[1].floatValue)
            var state = HyperrefPositionState()
            _ = try state.apply(.rectangle, currentPoint: current,
                                paperHeightBP: (row["paperHeightBP"] as! NSNumber).floatValue, page: 1)
            let expected = row["expected"] as! [String: NSNumber]
            XCTAssertEqual(state.upperRightX, expected["urx"]!.floatValue)
            XCTAssertEqual(state.upperRightY, expected["ury"]!.floatValue)
            XCTAssertEqual(state.verticalView, expected["voff"]!.floatValue)
            XCTAssertNil(state.horizontalView)
            XCTAssertNil(state.baselinePoints)
        }
    }

    func testPartialStateIsCheckedAtDestinationAndIsNotConsumed() throws {
        let point = Dvips600PageGeometry.Point(x: 515.000061, y: 440.000031)
        let dest = HyperrefPositionCommand.destination(try name([]))
        var state = HyperrefPositionState()
        _ = try state.apply(.anchor(baseline: 12), currentPoint: point, paperHeightBP: 792, page: 1)
        XCTAssertThrowsError(try state.apply(dest, currentPoint: point, paperHeightBP: 792, page: 1)) {
            XCTAssertTrue(String(describing: $0).contains("pdf@hoff"))
        }
        _ = try state.apply(.start, currentPoint: point, paperHeightBP: 792, page: 1)
        let before = state
        let first = try state.apply(dest, currentPoint: point, paperHeightBP: 792, page: 1)
        let second = try state.apply(dest, currentPoint: .init(x: 800, y: 800), paperHeightBP: 792, page: 1)
        XCTAssertEqual(first, second)
        XCTAssertEqual(state, before)
        var newPage = HyperrefPositionState()
        _ = try newPage.apply(.start, currentPoint: point, paperHeightBP: 792, page: 2)
        XCTAssertThrowsError(try newPage.apply(dest, currentPoint: point, paperHeightBP: 792, page: 2)) {
            XCTAssertTrue(String(describing: $0).contains("pdf@voff"))
        }
    }

    func testBorderUpdateAffectsSubsequentRectangleWithoutChangingView() throws {
        let point = Dvips600PageGeometry.Point(x: 500, y: 400)
        var state = HyperrefPositionState()
        _ = try state.apply(.start, currentPoint: point, paperHeightBP: 792, page: 1)
        _ = try state.apply(.anchor(baseline: 12), currentPoint: point, paperHeightBP: 792, page: 1)
        let before = state
        _ = try state.apply(.border(3), currentPoint: point, paperHeightBP: 792, page: 1)
        XCTAssertEqual(state.lowerLeftX, before.lowerLeftX)
        XCTAssertEqual(state.lowerLeftY, before.lowerLeftY)
        XCTAssertEqual(state.horizontalView, before.horizontalView)
        XCTAssertEqual(state.verticalView, before.verticalView)
        _ = try state.apply(.rectangle, currentPoint: point, paperHeightBP: 792, page: 1)
        XCTAssertEqual(state.baselinePoints, before.baselinePoints)
        XCTAssertNotEqual(state.upperRightX, before.upperRightX)
        XCTAssertNotEqual(state.verticalView, before.verticalView)
    }

    func testDocumentTableUsesByteIdentityAndLastShippedDefinition() throws {
        let key = try name([0xc3, 0xa9])
        var table = HyperrefDestinationTable()
        let first = HyperrefPositionState.Destination(page: 1, xBP: 72, yBP: 700)
        let second = HyperrefPositionState.Destination(page: 2, xBP: 100, yBP: 600)
        try table.record(key, destination: first)
        try table.record(try name([0xc3, 0xa9]), destination: second)
        XCTAssertEqual(table.values.count, 1)
        XCTAssertEqual(table.values[key], second)
        try table.record(try name([]), destination: first)
        XCTAssertEqual(table.values.count, 2)
    }

    func testPageTransitionClearsPartialCoordinatesAndBorder() throws {
        var state = HyperrefPositionState()
        let point = Dvips600PageGeometry.Point(x: 515, y: 440)
        _ = try state.apply(.border(3), currentPoint: point, paperHeightBP: 792, page: 1)
        _ = try state.apply(.start, currentPoint: point, paperHeightBP: 792, page: 1)
        _ = try state.apply(.anchor(baseline: 12), currentPoint: point, paperHeightBP: 792, page: 1)
        _ = try state.apply(.anchor(baseline: 12), currentPoint: point, paperHeightBP: 792, page: 2)
        XCTAssertEqual(state.activePage, 2)
        XCTAssertEqual(state.borderPoints, 1)
        XCTAssertNil(state.horizontalView)
        XCTAssertNil(state.lowerLeftX)
        XCTAssertThrowsError(try state.apply(.destination(try name([])), currentPoint: point,
                                            paperHeightBP: 792, page: 2)) {
            XCTAssertTrue(String(describing: $0).contains("pdf@hoff"))
        }
    }

    func testInvalidNumericalContextDoesNotPartiallyMutateRegisters() throws {
        var state = HyperrefPositionState()
        let initial = state
        for point in [Dvips600PageGeometry.Point(x: .infinity, y: 0), .init(x: 0, y: .nan),
                      .init(x: 16_777_218, y: 0)] {
            XCTAssertThrowsError(try state.apply(.start, currentPoint: point, paperHeightBP: 792, page: 1))
            XCTAssertEqual(state, initial)
        }
        for baseline in [Float.infinity, .nan, 16_385] {
            XCTAssertThrowsError(try state.apply(.anchor(baseline: baseline), currentPoint: .init(x: 0, y: 0),
                                                paperHeightBP: 792, page: 1))
            XCTAssertEqual(state, initial)
        }
    }
}
