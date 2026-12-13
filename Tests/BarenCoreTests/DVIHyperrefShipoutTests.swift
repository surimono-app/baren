import Foundation
import XCTest
@testable import BarenCore

final class DVIHyperrefShipoutTests: XCTestCase {
    private let source = SourcePoint(file: "source.tex", line: 3, column: 5)
    private let x: Int64 = 8_981_564, y: Int64 = 8_865_055

    private func page(_ commands: [HyperrefPositionCommand?]) -> BarenPage {
        var page = BarenPage(widthSP: 39_158_276, heightSP: 55_380_990)
        for command in commands {
            page.rules.append(PageRule(xSP: x, ySP: y, widthSP: 0, heightSP: 0,
                                     dviHyperref: DVIHyperrefSpecial(command, at: source)))
        }
        page.trackPaintOrder()
        return page
    }

    private func document(_ pages: [BarenPage]) -> PageDocument {
        PageDocument(version: 1, units: "sp", producer: "test", pages: pages, inputs: [], messages: [],
                     dviHyperrefDefaultA4: true)
    }

    func testPrescanAndNameTableFollowActualPhysicalOrder() throws {
        let empty = try HyperrefDestinationName([])
        let bytes = try HyperrefDestinationName([0, 0xff, 0x80, 0x5c, 40, 41])
        let first = page([.start, .anchor(baseline: 12), .destination(bytes), .destination(empty)])
        let last = page([nil, .rectangle, .start, .destination(bytes)])
        var doc = document([first, last])
        try doc.resolveHyperrefDestinations()
        let values = try XCTUnwrap(doc.dviHyperrefDestinations)
        XCTAssertEqual(values.map(\.nameHex), ["", "00ff805c2829"])
        XCTAssertEqual(values.map(\.page), [1, 2])
        XCTAssertEqual(values.first?.xBP, 136.802094)
        XCTAssertEqual(values.first?.yBP, 716.894531)
        XCTAssertNotEqual(values.first?.yBP, values.last?.yBP)
        let dvi = try doc.classicDVI()
        XCTAssertNotNil(dvi.range(of: Data(#"(\000\377\200\134\050\051) /DEST"#.utf8)))
        XCTAssertNil(dvi.range(of: Data(#"(\000\377\200\134\050\051) cvn /DEST"#.utf8)))
        XCTAssertNotNil(dvi.range(of: Data("() cvn /DEST".utf8)))
        let serialized = try JSONEncoder().encode(doc)
        let copy = try JSONDecoder().decode(PageDocument.self, from: serialized)
        XCTAssertEqual(try copy.classicDVI(), dvi)
        XCTAssertEqual(copy.pages.last?.rules.last?.dviHyperref?.source, source)
        doc.dviHyperrefDestinations = []
        XCTAssertThrowsError(try doc.classicDVI())
    }

    func testPackageDeclarationsKeepTheirOrderAndCannotBeReplayedInTheBody() throws {
        let origin = PageCoordinateOrigin.physicalOneInchSP
        func prefix(_ first: Bool) -> PageRule {
            PageRule(xSP: origin, ySP: origin, widthSP: 0, heightSP: 0,
                     dviHyperref: DVIHyperrefSpecial(pagePrefix: first, at: source))
        }
        func sheet(_ rules: [PageRule]) -> BarenPage {
            var value = page([])
            value.rules = rules
            value.paintOrder = rules.indices.map { PaintStep(kind: "rule", index: $0) }
            return value
        }
        let start = prefix(true), patch = prefix(false)
        let first = sheet([start, patch]), second = sheet([patch])
        var good = document([first, second])
        good.dviHeaderFiles = ["l3backend-dvips.pro"]
        try good.resolveHyperrefDestinations()
        let data = try good.classicDVI()
        var offset = 0
        for token in [DVIHyperrefSpecial.setup, DVIHyperrefSpecial.defaultInfo, DVIHyperrefSpecial.prolog,
                      "papersize=", "header=l3backend-dvips.pro", DVIHyperrefSpecial.distiller,
                      "papersize=", DVIHyperrefSpecial.distiller] {
            offset = try XCTUnwrap(data.range(of: Data(token.utf8), in: offset..<data.count)).upperBound
        }
        for sheets in [[sheet([patch, start])], [sheet([start])], [first, first], [first, page([])],
                       [first, sheet([patch, patch])], [second], [second, first]] {
            var invalid = document(sheets)
            XCTAssertThrowsError(try invalid.resolveHyperrefDestinations())
        }
        for text in [DVIHyperrefSpecial.setup, DVIHyperrefSpecial.defaultInfo, DVIHyperrefSpecial.distiller] {
            XCTAssertNil(try DVIHyperrefSpecial.parse(text, at: source))
        }
    }

    func testPrologPageStateAndInvalidCarriers() throws {
        let name = try HyperrefDestinationName([65])
        var missing = document([page([.start, .rectangle, .destination(name)])])
        XCTAssertThrowsError(try missing.resolveHyperrefDestinations())
        var cross = document([page([nil, .start]), page([.rectangle, .destination(name)])])
        XCTAssertThrowsError(try cross.resolveHyperrefDestinations())
        var conflicting = page([nil, .start, .rectangle, .destination(name)])
        conflicting.anchors = [PageAnchor(id: "A", xSP: 123, ySP: 456)]
        var collision = document([conflicting])
        XCTAssertThrowsError(try collision.resolveHyperrefDestinations())
        var carrier = page([nil, .start])
        carrier.rules[1].dviEmptySpecial = .empty
        var mixed = document([carrier])
        XCTAssertThrowsError(try mixed.resolveHyperrefDestinations())
        carrier.rules[1].dviEmptySpecial = nil
        carrier.paintOrder = [PaintStep(kind: "rule", index: 1)]
        var hidden = document([carrier])
        XCTAssertThrowsError(try hidden.resolveHyperrefDestinations())
        var wide = page([nil])
        wide.rules[0] = PageRule(xSP: 0, ySP: 0, widthSP: 1, heightSP: 0, dviHyperref: wide.rules[0].dviHyperref)
        var painted = document([wide])
        XCTAssertThrowsError(try painted.resolveHyperrefDestinations())
    }

    func testDestinationBytesSurviveNameAndLiteralStringOperands() throws {
        // The two spellings of the accented word must remain distinct.
        let keys: [[UInt8]] = [[], [0], [0, 65], [0, 66], [65, 0], [0xfe], [0xff],
                              Array("caf\u{e9}".utf8), Array("cafe\u{301}".utf8),
                              [0] + [UInt8](repeating: 0xff, count: 1023)]
        let names = try keys.map { try HyperrefDestinationName($0) }
        var commands: [HyperrefPositionCommand?] = [.start, .rectangle]
        for name in names {
            let cmd = HyperrefPositionCommand.destination(name)
            let payload = DVIHyperrefSpecial.payload(cmd)
            XCTAssertEqual(payload.contains(") cvn /DEST"), !name.bytes.contains(0))
            let parsed = try XCTUnwrap(DVIHyperrefSpecial.parse(payload, at: source))
            XCTAssertEqual(try parsed.command(), cmd)
            commands.append(cmd)
        }
        var doc = document([page([nil] + commands)])
        try doc.resolveHyperrefDestinations()
        XCTAssertEqual(doc.dviHyperrefDestinations?.map(\.nameHex), names.map(\.hex).sorted())
        XCTAssertNoThrow(try doc.classicDVI())
    }

    func testOnlyTypedDataReachesDriver() throws {
        let byteName = try HyperrefDestinationName(Array(0...255))
        let commands: [HyperrefPositionCommand] = [
            .start, .rectangle, .border(-0.125), .anchor(baseline: 1e-7), .destination(byteName)
        ]
        for command in commands {
            let payload = DVIHyperrefSpecial.payload(command)
            let parsed = try XCTUnwrap(DVIHyperrefSpecial.parse(payload, at: source))
            XCTAssertEqual(try parsed.command(), command)
        }
        XCTAssertNil(try DVIHyperrefSpecial.parse(DVIHyperrefSpecial.prolog + " ", at: source))
        XCTAssertNotNil(try DVIHyperrefSpecial.parse(DVIHyperrefSpecial.prolog, at: source))
        for value in ["F0", "1", "()", "g0", "1 ", String(repeating: "00", count: 1025)] {
            XCTAssertThrowsError(try HyperrefDestinationName(hex: value))
        }
        let json = try JSONEncoder().encode(DVIHyperrefSpecial(.start, at: source))
        var raw = try XCTUnwrap(JSONSerialization.jsonObject(with: json) as? [String: Any])
        for (key, value) in [("nameHex", "00" as Any), ("operand", 3 as Any)] {
            var bad = raw
            bad[key] = value
            let data = try JSONSerialization.data(withJSONObject: bad)
            let decoded = try JSONDecoder().decode(DVIHyperrefSpecial.self, from: data)
            XCTAssertThrowsError(try decoded.command())
        }
        raw["kind"] = "anchor"
        raw["operand"] = 16_385
        let data = try JSONSerialization.data(withJSONObject: raw)
        let decoded = try JSONDecoder().decode(DVIHyperrefSpecial.self, from: data)
        XCTAssertThrowsError(try decoded.command())
    }

    func testDecodedCarrierAndBoxInvariantsAreCheckedAtExport() throws {
        func check(_ pages: [BarenPage]) throws {
            var value = document(pages)
            value.dviHyperrefDestinations = []
            let data = try JSONEncoder().encode(value)
            let decoded = try JSONDecoder().decode(PageDocument.self, from: data)
            XCTAssertThrowsError(try decoded.classicDVI())
        }
        let original = page([nil, .start, .rectangle])
        let marker = original.rules[1]
        for bad in [
            PageRule(xSP: x, ySP: y, widthSP: 0, heightSP: 0, dviEmptySpecial: .empty, dviHyperref: marker.dviHyperref),
            PageRule(xSP: x, ySP: y, widthSP: 1, heightSP: 0, dviHyperref: marker.dviHyperref),
            PageRule(xSP: x, ySP: y, widthSP: 0, heightSP: 0, fillRGB: 0x0000ff, dviHyperref: marker.dviHyperref)
        ] {
            var value = original
            value.rules[1] = bad
            try check([value])
        }
        let pair = DVIBoxRange(first: 0, last: 1)
        for ranges in [[pair, DVIBoxRange(first: 1, last: 2)], [DVIBoxRange(first: 3, last: 3)],
                       Array(repeating: pair, count: 500)] {
            var value = original
            value.dviBoxRanges = ranges
            try check([value])
        }
        var extra = page([])
        extra.dviBoxRanges = [pair]
        try check([original, extra])
    }

    func testBoxRangesUseTheShippedOrderAndRejectInvalidIntervals() throws {
        var boxed = page([nil, .start, .rectangle])
        let tag = DVIBoxIdentity()
        boxed.rules[1].dviBox = tag
        boxed.rules[2].dviBox = tag
        try boxed.retainDVIBoxRanges()
        XCTAssertEqual(boxed.dviBoxRanges, [DVIBoxRange(first: 1, last: 2)])
        var good = document([boxed])
        try good.resolveHyperrefDestinations()
        let data = try good.classicDVI()
        let copy = try JSONDecoder().decode(PageDocument.self, from: JSONEncoder().encode(good))
        XCTAssertEqual(try copy.classicDVI(), data)
        for range in [DVIBoxRange(first: 2, last: 1), DVIBoxRange(first: -1, last: 0),
                      DVIBoxRange(first: 1, last: 3)] {
            boxed.dviBoxRanges = [range]
            var failed = document([boxed])
            XCTAssertThrowsError(try failed.resolveHyperrefDestinations())
        }
    }
}
