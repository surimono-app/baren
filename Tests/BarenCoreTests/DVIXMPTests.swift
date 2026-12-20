import Foundation
import XCTest
@testable import BarenCore

final class DVIXMPTests: XCTestCase {
    private let xml = "<?xpacket begin=\"\u{feff}\" id=\"W5M0MpCehiHzreSzNTczkc9d\"?>\n<x>Title (資料)</x>\n<?xpacket end=\"w\"?>\n"
    private func specials(_ packet: String) -> [String] {
        let hex = packet.utf8.map { String(format: "%02X", Int($0)) }.joined()
        let data = DVIXMPMark.prefix + #"(\pdfunescapehex{"# + hex + "})" + DVIXMPMark.suffix
        // The second space in the driver's dictionary comes from expansion.
        let dictionary = DVIXMPMark.streamType.replacingOccurrences(of: "  /PUT", with: #" \space/PUT"#)
        return [DVIXMPMark.start, DVIXMPMark.objectDefinition, dictionary,
                data, DVIXMPMark.attach, DVIXMPMark.finish].map { #"\special{"# + $0 + "}" }
    }

    private func compile(_ hook: String, layer: String = "lastpage", reader: ReaderPageLayout? = nil) throws -> PageDocument {
        let source = #"""
        \documentclass{proof}
        \pagestyle{empty}
        \AddToHook{shipout/\#(layer)}{\#(hook)}
        \begin{document}
        \noindent First\newpage\noindent Last
        \end{document}
        """#
        return try Baren.compileProject(entry: "main.tex", files: ["main.tex": source, "proof.cls": ""],
            fontProfile: .computerModern, engineProfile: .dvi, readerLayout: reader).document
    }

    func testFinalLayerKeepsTheExactOctetsAndOnlyEmitsHex() throws {
        let reader = ReaderPageLayout(paperWidthMM: 148, paperHeightMM: 210,
            marginsMM: .init(top: 12.25, right: 8.5, bottom: 16.25, left: 5.125), textScalePercent: 137)
        for frame in [nil, reader] {
            let document = try compile(specials(xml).joined(), reader: frame)
            let doc = try JSONDecoder().decode(PageDocument.self, from: Baren.json(document))
            XCTAssertEqual(doc.pages.count, 2)
            XCTAssertEqual(doc.dviMetadataPage, 2)
            XCTAssertEqual(Array(try XCTUnwrap(doc.pdfMetadataXML).utf8), Array(xml.utf8))
            let dvi = try doc.classicDVI()
            XCTAssertNil(dvi.range(of: Data(xml.utf8)))
            let hex = xml.utf8.map { String(format: "%02x", Int($0)) }.joined()
            XCTAssertNotNil(dvi.range(of: Data((DVIXMPMark.prefix + "<" + hex + ">" + DVIXMPMark.suffix).utf8)))
            XCTAssertEqual(String(decoding: dvi, as: UTF8.self).components(separatedBy: DVIXMPMark.start).count, 2)
        }
    }

    func testDiscardedAndDuplicatedPacketBoxesHaveDifferentEffects() throws {
        let box = #"\setbox0=\hbox{"# + specials(xml).joined() + "}"
        let unused = try compile(box)
        XCTAssertNil(unused.dviMetadataPage)
        XCTAssertNil(unused.pdfMetadataXML)
        XCTAssertEqual(try compile(box + #"\copy0"#).pdfMetadataXML, xml)
        XCTAssertThrowsError(try compile(box + #"\copy0\box0"#))
    }

    func testOnlyCompleteOrderedPacketsInTheFinalLayerAreAccepted() throws {
        let marks = specials(xml)
        for index in marks.indices {
            var changed = marks
            changed.remove(at: index)
            XCTAssertThrowsError(try compile(changed.joined()), String(index))
        }
        XCTAssertThrowsError(try compile(marks.reversed().joined()))
        XCTAssertThrowsError(try compile(marks.joined(), layer: "background"))
        XCTAssertThrowsError(try compile(marks.joined(), layer: "foreground"))
        XCTAssertThrowsError(try compile(marks.joined() + "Text"))
        XCTAssertThrowsError(try compile(marks.joined().replacingOccurrences(of: "/Subtype /XML", with: "/Subtype /Other")))
    }

    func testLiteralDelimitersAndExactByteLimit() throws {
        let point = SourcePoint(file: "test.tex", line: 1, column: 1)
        func parse(_ input: String) throws -> DVIXMPMark? {
            try DVIXMPMark.parse(DVIXMPMark.prefix + "(" + input + ")" + DVIXMPMark.suffix, at: point)
        }
        let escaped = xml.replacingOccurrences(of: "(資料)", with: #"\(資料\)"#)
        XCTAssertEqual(try parse(escaped), .packet(xml))
        let decoded = try XCTUnwrap(compile(specials(escaped).joined()).pdfMetadataXML)
        XCTAssertEqual(Array(decoded.utf8), Array(xml.utf8))
        let limit = xml.replacingOccurrences(of: "Title", with: String(repeating: "a", count: 65_535 - xml.utf8.count + 5))
        XCTAssertEqual(try parse(limit), .packet(limit))
        let atLimit = try compile(specials(limit).joined())
        let packet = try XCTUnwrap(atLimit.pdfMetadataXML)
        XCTAssertEqual(Array(packet.utf8), Array(limit.utf8))
        let hex = limit.utf8.map { String(format: "%02x", Int($0)) }.joined()
        let dvi = try atLimit.classicDVI()
        XCTAssertNotNil(dvi.range(of: Data((DVIXMPMark.prefix + "<" + hex + ">" + DVIXMPMark.suffix).utf8)))
        XCTAssertThrowsError(try parse(limit.replacingOccurrences(of: "資料", with: "資料A")))
        for bad in [")", "((x)", #"\n"#, "\r", #"\)("#, ") pop ("] {
            let packet = xml.replacingOccurrences(of: "Title", with: bad)
            XCTAssertThrowsError(try parse(packet))
            XCTAssertThrowsError(try compile(specials(packet).joined()))
        }
    }

    func testDecodedPageAndPacketAreCheckedAgain() throws {
        var doc = try compile(specials(xml).joined())
        for page in [nil, 0, -1, 3] as [Int?] {
            doc.dviMetadataPage = page
            XCTAssertThrowsError(try doc.classicDVI())
        }
        doc.dviMetadataPage = 2
        doc.pdfMetadataXML = nil
        XCTAssertThrowsError(try doc.classicDVI())
        for bad in ["", #"\n"#, "\u{0}", "\r", String(repeating: "x", count: 65_536)] {
            doc.pdfMetadataXML = bad.isEmpty ? bad : xml.replacingOccurrences(of: "Title", with: bad)
            XCTAssertThrowsError(try doc.classicDVI())
        }
    }
}
