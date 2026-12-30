import BarenCore
import Foundation
import XCTest

final class XDVRangeTests: XCTestCase {
    private let image = "pdf:image matrix 1 0 0 1 0 0 page 0 (plot.png)"
    private let begin = "pdf:bann<</Subtype/Link/A<</S/URI/URI(https://example.org/paper)>>>>"
    private let end = "pdf:eann"
    private let resources: [XDVInspection.ImageResource] = [.init("plot.png", pageCount: 1)]

    private func special(_ text: String) -> [UInt8] { [239, UInt8(text.utf8.count)] + text.utf8 }

    /// Build a v7 file directly. Do not ask the positioned writer to
    /// generate the push/pop sequences whose inspection is under test.
    private func inspect(_ pages: [[UInt8]], native: Bool = false) throws -> XDVInspection {
        func word(_ n: Int) -> [UInt8] {
            (0..<4).reversed().map { UInt8(truncatingIfNeeded: n >> ($0 * 8)) }
        }
        let units = word(25_400_000) + word(473_628_672) + word(1000)
        var file: [UInt8] = [247, 7] + units + [0]
        let font: [UInt8] = [252] + word(1) + word(655_360) + [0, 0, 1, 65] + word(0)
        if native { file += font }
        var last = -1
        for ops in pages {
            let offset = file.count
            file += [139] + Array(repeating: 0, count: 40) + word(last)
            file += ops + [140]
            last = offset
        }
        let post = file.count
        file += [248] + word(last) + units
        file += word(600_000) + word(600_000) + [2, 0, 0, UInt8(pages.count)]
        if native { file += font }
        file += [249] + word(post) + [7, 223, 223, 223, 223]
        while file.count % 4 != 0 { file.append(223) }
        return try XDVInspection.inspect(Data(file))
    }

    private func check(_ input: XDVInspection) throws -> XDVInspection {
        let first = try input.encodedXDV(for: .xdvipdfmx, images: resources)
        let next = try XDVInspection.inspect(first)
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        XCTAssertEqual(try encoder.encode(input), try encoder.encode(next))
        XCTAssertEqual(try next.encodedXDV(for: .xdvipdfmx, images: resources), first)
        return next
    }

    func testReturnToTheSameDepthStartsAnotherRectangle() throws {
        var ops: [UInt8] = [141, 143, 42]
        ops += special(begin) + special(image)
        ops += [142, 157, 37, 141, 143, 19]
        ops += special(image) + special(end) + [142]
        let input = try inspect([ops])
        XCTAssertThrowsError(try input.encodedXDV())
        let page = try check(input).pages[0]
        XCTAssertEqual(page.linkStack?.map(\.depth), [1, 1, 1, 1])
        XCTAssertEqual(page.linkStack?.map(\.unwindTo), [0, 1, 0, 1])
        XCTAssertEqual(page.specials.map(\.xSP), [42, 42, 19, 19])
        XCTAssertEqual(page.specials.map(\.ySP), [0, 0, 37, 37])
    }

    func testContinuationPagesKeepStackInformationAndResetOnClosure() throws {
        let open = [141] + special(begin) + special(image) + [142]
        let nested = [141, 141] + special(image) + [142, 142]
        let close = [141] + special(image) + special(end) + [142]
        let doc = try check(inspect([nested, open, nested, close, nested]))
        XCTAssertNil(doc.pages[0].linkStack)
        XCTAssertEqual(doc.pages[1].linkStack?.map(\.depth), [1, 1])
        XCTAssertEqual(doc.pages[2].linkStack?.map(\.depth), [2])
        XCTAssertEqual(doc.pages[3].linkStack?.map(\.depth), [1, 1])
        XCTAssertNil(doc.pages[4].linkStack)
    }

    func testIncompleteEmptyAndOverlappingRangesAreRejected() throws {
        let a = special(begin), z = special(end), pic = special(image)
        let rule: [UInt8] = [137, 0, 1, 0, 0, 0, 1, 0, 0]
        let nested = a + pic + a + pic + z + z
        let explicit = special("pdf:ann width 12pt height 8pt depth 0pt <</Subtype/Link/A<</S/URI/URI(https://example.org/)>>>>")
        let outside = [141] + a + [142] + pic + z
        for ops in [z, a, a + z, a + rule + z, outside, nested, a + pic + explicit + z, [141] + a + pic + [142]] {
            let doc = try inspect([ops])
            XCTAssertThrowsError(try doc.encodedXDV(for: .xdvipdfmx, images: resources))
        }
        let unbreakable = try inspect([a + pic, pic + z])
        XCTAssertThrowsError(try unbreakable.encodedXDV(for: .xdvipdfmx, images: resources))
    }

    func testEditingWithoutStackInformationOrWithImpossibleNestingFails() throws {
        let doc = try inspect([[141] + special(begin) + special(image) + special(end) + [142]])
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(doc)) as? [String: Any])
        let page = try XCTUnwrap((json["pages"] as? [[String: Any]])?.first)
        for (low, high) in [(-1, -1), (2, 3), (1, 0), (0, 513), (0, -1)] {
            var edited = page
            if low < 0 { edited.removeValue(forKey: "linkStack") }
            else if high < 0 { edited["linkStack"] = [] as [Any] }
            else {
                var steps = try XCTUnwrap(page["linkStack"] as? [[String: Any]])
                steps[1] = ["unwindTo": low, "depth": high]
                edited["linkStack"] = steps
            }
            json["pages"] = [edited]
            let bad = try JSONDecoder().decode(XDVInspection.self, from: JSONSerialization.data(withJSONObject: json))
            XCTAssertThrowsError(try bad.encodedXDV(for: .xdvipdfmx, images: resources))
        }
    }

    func testGlyphsParticipateInTheRangeButAnEmptyRunDoesNot() throws {
        // fnt_num_1, set_glyphs with a one-point width and one offset pair.
        let select: [UInt8] = [172, 253, 0, 1, 0, 0, 0]
        let one = select + [1, 0, 0, 0, 4, 0, 0, 0, 6, 0, 23]
        let before = [141] + special(begin)
        let after = special(end) + [142]
        let input = try inspect([before + one + after], native: true)
        let pages = try check(input).pages
        XCTAssertEqual(pages[0].runs[0].glyphs.first?.id, 23)
        XCTAssertEqual(pages[0].linkStack?.map(\.depth), [1, 1, 1])
        let noGlyph = try inspect([before + select + [0] + after], native: true)
        XCTAssertThrowsError(try noGlyph.encodedXDV(for: .xdvipdfmx))
    }

    func testDriverDepthLimitIsIndependentOfTheInspectionLimit() throws {
        let body = special(begin) + special(image) + special(end)
        func source(_ depth: Int) throws -> XDVInspection {
            try inspect([Array(repeating: 141, count: depth) + body + Array(repeating: 142, count: depth)])
        }
        _ = try check(source(256))
        XCTAssertNoThrow(try source(256).encodedFigureDVI(images: resources))
        for depth in [257, 512] {
            let input = try source(depth)
            XCTAssertEqual(input.pages[0].linkStack?.first?.depth, UInt16(depth))
            XCTAssertThrowsError(try input.encodedXDV(for: .xdvipdfmx, images: resources)) {
                XCTAssertTrue(String(describing: $0).contains("xdvipdfmx link stack exceeds 256"))
            }
            XCTAssertThrowsError(try input.encodedFigureDVI(images: resources)) {
                XCTAssertTrue(String(describing: $0).contains("Figure DVI output: dvipdfmx link stack exceeds 256"))
            }
        }
        XCTAssertThrowsError(try source(513))
    }

    func testReaderAndWriterCountExactlyTwoMillionInstructions() throws {
        let ops = special(begin) + Array(repeating: special(image), count: 3898).flatMap { $0 } + special(end)
        let doc = try inspect([ops])
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(doc)) as? [String: Any])
        var page = try XCTUnwrap((json["pages"] as? [[String: Any]])?.first)
        // Four page/postamble opcodes, 3,900 specials, and two stack
        // operations per level, including the final return to depth zero.
        var frames = Array(repeating: ["unwindTo": 0, "depth": 256], count: 3898)
        frames += Array(repeating: ["unwindTo": 0, "depth": 80], count: 2)
        page["linkStack"] = frames
        func write(dvi: Bool = false) throws -> Data {
            json["pages"] = [page]
            let value = try JSONDecoder().decode(XDVInspection.self, from: JSONSerialization.data(withJSONObject: json))
            if dvi { return try value.encodedFigureDVI(images: resources) }
            return try value.encodedXDV(for: .xdvipdfmx, images: resources)
        }
        XCTAssertNoThrow(try write(dvi: true))
        let inspected = try XDVInspection.inspect(write())
        XCTAssertEqual(inspected.pages[0].linkStack?.count, 3900)
        var specials = try XCTUnwrap(page["specials"] as? [[String: Any]])
        specials[3899]["xSP"] = 1 // one more movement instruction
        page["specials"] = specials
        XCTAssertThrowsError(try write()) { XCTAssertTrue(String(describing: $0).contains("too many XDV instructions")) }
        XCTAssertThrowsError(try write(dvi: true)) { XCTAssertTrue(String(describing: $0).contains("too many DVI instructions")) }
    }

    func testInspectionRespondsToCancellation() async throws {
        let data = try inspect([[141] + special(begin) + special(image) + special(end) + [142]])
            .encodedXDV(for: .xdvipdfmx, images: resources)
        let task = Task.detached {
            withUnsafeCurrentTask { $0?.cancel() }
            return try XDVInspection.inspect(data)
        }
        do {
            _ = try await task.value
            XCTFail("Inspected cancelled data")
        } catch is CancellationError {}
    }

    func testFigureDVIKeepsPositionsPaintOrderAndContinuationPages() throws {
        let rule: [UInt8] = [132, 0, 1, 0, 0, 0, 2, 0, 0]
        let first = [141, 143, 251] + special(begin) + special(image) + rule + [142]
        let last = [141, 157, 40] + special(image) + special(end) + [142]
        let input = try inspect([first, last])
        let xdv = try input.encodedXDV(for: .xdvipdfmx, images: resources)
        var dvi = try input.encodedFigureDVI(images: resources)
        let trailer = try XCTUnwrap(dvi.lastIndex { $0 != 223 })
        XCTAssertEqual(dvi.count % 4, 0)
        XCTAssertEqual(Array(dvi.prefix(2)), [247, 2])
        XCTAssertEqual(dvi[trailer - 5], 249)
        XCTAssertEqual(dvi[trailer], 2)
        XCTAssertThrowsError(try XDVInspection.inspect(dvi))
        // Every byte other than the two version markers has the same
        // meaning for this subset of DVI and XDV.
        dvi[1] = 7
        dvi[trailer] = 7
        XCTAssertEqual(dvi, xdv)
        let pages = try XDVInspection.inspect(dvi).pages
        XCTAssertEqual(pages[0].rules.first?.xSP, -5)
        XCTAssertEqual(pages[1].specials.first?.ySP, 40)
        XCTAssertEqual(pages[1].linkStack?.map(\.depth), [1, 1])
    }

    func testFigureDVIRejectsUnrepresentableFontsAndRuns() throws {
        let unused = try inspect([special(image)], native: true)
        let withRun = try inspect([[172, 253, 0, 1, 0, 0, 0, 0]], native: true)
        var edited = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(withRun)) as? [String: Any])
        edited["fonts"] = []
        let runOnly = try JSONDecoder().decode(XDVInspection.self, from: JSONSerialization.data(withJSONObject: edited))
        XCTAssertEqual(runOnly.pages.first?.runs.count, 1)
        for input in [unused, withRun, runOnly] {
            XCTAssertThrowsError(try input.encodedFigureDVI(images: resources)) { error in
                XCTAssertTrue(String(describing: error).contains("native fonts or glyph runs"))
            }
        }
    }

    func testFigureDVIValidatesAllResourcesAndRanges() throws {
        let input = try inspect([special(image)])
        XCTAssertThrowsError(try input.encodedFigureDVI()) { error in
            XCTAssertTrue(String(describing: error).contains("invalid dvipdfmx image special:"))
        }
        let missingEnd = try inspect([[141] + special(begin) + special(image) + [142]])
        XCTAssertThrowsError(try missingEnd.encodedFigureDVI(images: resources)) {
            XCTAssertTrue(String(describing: $0).contains("Unclosed XDV link range"))
        }
        let unsupported = try inspect([special(image), special("other:do")])
        XCTAssertThrowsError(try unsupported.encodedFigureDVI(images: resources)) {
            XCTAssertTrue(String(describing: $0).contains("unsupported driver special"))
        }
    }
}
