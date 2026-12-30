import Foundation
import XCTest
import BarenCore

final class XDVDriverTests: XCTestCase {
    private let base = "pdf:image matrix 1.0 0.0 0.0 1.0 0.0 0.0 page "
    private typealias Image = XDVInspection.ImageResource
    private let allowed = [Image("fig/図 A.png", pageCount: 1), Image("plates.pdf", pageCount: 2), Image("fig.jpg", pageCount: 1)]

    /// Use the same public Codable entry point as a client that edits a page
    /// or prepares a positioned list independently of the compiler.
    private func page(_ records: [Data]) throws -> XDVInspection {
        let specials: [[String: Any]] = records.enumerated().map { i, data in
            ["xSP": 301 - i * 300, "ySP": i * 218, "payload": data.base64EncodedString()]
        }
        let page: [String: Any] = [
            "specials": specials, "runs": [], "rules": [], "order": Array(repeating: "special", count: records.count),
            "counters": [1, 0, 0, 0, 0, 0, 0, 0, 0, 0],
        ]
        let doc: [String: Any] = [
            "pages": [page], "fonts": [], "version": 7, "maximumWidthSP": 655360, "maximumHeightSP": 655360,
        ]
        return try JSONDecoder().decode(XDVInspection.self, from: JSONSerialization.data(withJSONObject: doc))
    }

    private func document(_ texts: [String]) throws -> XDVInspection {
        try page(texts.map { Data($0.utf8) })
    }

    private func assertRejected(_ value: String, message: String = "xdvipdfmx image",
                                file: StaticString = #filePath, line: UInt = #line) throws {
        let input = try document([value])
        XCTAssertThrowsError(try input.encodedXDV(for: .xdvipdfmx, images: allowed), file: file, line: line) {
            XCTAssertTrue(String(describing: $0).contains(message), "\($0)", file: file, line: line)
        }
    }

    func testImageSpecialsKeepTheirDriverBytesAndCoordinates() throws {
        let inputs = [
            "pdf:pagesize default", "papersize=240bp,210bp",
            "pdf:image matrix 6.64175 0.0 0.0 6.64175 0.0 0.0 page 0 (./fig/図 A.png)",
            "pdf:image matrix 0.61424 0.16458 -0.16457 0.61424 2.98878 0.0 page 2 pagebox mediabox (./plates.pdf)",
            base + "0 (plates.pdf)", base + "0 (fig.jpg)", base + "1 pagebox trimbox (./plates.pdf)",
        ]
        let input = try document(inputs)
        let output = try input.encodedXDV(for: .xdvipdfmx, images: allowed)
        let decoded = try XDVInspection.inspect(output)
        XCTAssertEqual(decoded.pages[0].specials.map(\.payload), inputs.map { Data($0.utf8) })
        XCTAssertEqual(decoded.pages[0].specials.map(\.xSP), input.pages[0].specials.map(\.xSP))
        XCTAssertEqual(decoded.pages[0].specials.map(\.ySP), input.pages[0].specials.map(\.ySP))
        XCTAssertEqual(try decoded.encodedXDV(for: .xdvipdfmx, images: allowed), output)
    }

    func testOptInDoesNotGrantAccessOrChangeTheDefaultWriter() throws {
        let input = try document([base + "0 (./plates.pdf)"])
        XCTAssertThrowsError(try input.encodedXDV())
        XCTAssertThrowsError(try input.encodedXDV(for: .xdvipdfmx))
        XCTAssertThrowsError(try input.encodedXDV(for: .xdvipdfmx, images: [Image("Plates.pdf", pageCount: 1)]))
        _ = try input.encodedXDV(for: .xdvipdfmx, images: allowed)
        XCTAssertThrowsError(try input.encodedXDV())
        let ordinary = try document(["papersize=320bp,210bp", "color push gray 0.5", "color pop"])
        XCTAssertEqual(try ordinary.encodedXDV(), try ordinary.encodedXDV(for: .xdvipdfmx))
    }

    func testFileNamesUseExactBytesAndOnlyOneOptionalCurrentDirectory() throws {
        let input = try document([base + "1 (./café.pdf)"])
        XCTAssertThrowsError(try input.encodedXDV(for: .xdvipdfmx, images: [Image("cafe\u{301}.pdf", pageCount: 1)]))
        _ = try input.encodedXDV(for: .xdvipdfmx, images: [Image("caf\u{E9}.pdf", pageCount: 1)])
        for name in ["/a.pdf", "a//b.pdf", "././plates.pdf", "a/../b.pdf", "a\\b.pdf", "a.pdf\0",
                     "a(1).pdf", "Name.pdf ", "a.pdf\t", "fonts.OTF", "file:x.png", ".hidden.pdf", "-a.pdf",
                     "file.", String(repeating: "a", count: 252) + ".pdf"] {
            XCTAssertThrowsError(try input.encodedXDV(for: .xdvipdfmx, images: [Image("café.pdf", pageCount: 1), Image(name, pageCount: 1)]), name)
        }
        try assertRejected(base + "1 (././plates.pdf)")
        try assertRejected(base + "0 (../plates.pdf)")
        let malformed = try page([Data((base + "0 (fig/").utf8) + Data([255]) + Data(" A.png)".utf8)])
        XCTAssertThrowsError(try malformed.encodedXDV(for: .xdvipdfmx, images: [Image("fig/� A.png", pageCount: 1)]))
    }

    func testDistinctUTF8NamesKeepSeparatePageCountsAndRejectExactDuplicates() throws {
        let first = Image("caf\u{E9}.pdf", pageCount: 2)
        let second = Image("cafe\u{301}.pdf", pageCount: 5)
        XCTAssertEqual(first.name, second.name)
        let ok = try document([base + "2 (./\(first.name))", base + "5 (\(second.name))"])
        let overflow = try document([base + "3 (\(first.name))"])
        for resources in [[first, second], [second, first]] {
            _ = try ok.encodedXDV(for: .xdvipdfmx, images: resources)
            XCTAssertThrowsError(try overflow.encodedXDV(for: .xdvipdfmx, images: resources))
            XCTAssertThrowsError(try ok.encodedXDV(for: .xdvipdfmx, images: resources + [first]))
        }
    }

    func testCancelledDriverDoesNotEmitAnImage() async throws {
        let input = try document([base + "1 (plates.pdf)"])
        let images = allowed
        let task = Task.detached {
            withUnsafeCurrentTask { $0?.cancel() }
            return try input.encodedXDV(for: .xdvipdfmx, images: images)
        }
        do {
            _ = try await task.value
            XCTFail("Returned cancelled XDV output")
        } catch is CancellationError {}
    }

    func testImagePageAndPageBoxBounds() throws {
        try assertRejected(base + "2147483648 (plates.pdf)", message: "Expected an XDV image page in 0...32767")
        for name in ["media", "crop", "trim", "art", "bleed"] {
            let input = try document([base + "2 pagebox \(name)box (plates.pdf)"])
            _ = try input.encodedXDV(for: .xdvipdfmx, images: allowed)
        }
        for value in ["-1 (plates.pdf)", "3 (plates.pdf)", "65536 (plates.pdf)", "one (plates.pdf)",
                      "1 (fig.jpg)", "0 pagebox mediabox (fig.jpg)", "0 pagebox none (plates.pdf)",
                      "0 (plates.pdf", "0 (plates.pdf) <<>>", "0 (plates.pdf)\n"] {
            try assertRejected(base + value)
        }
        let input = try document([])
        for invalid in [Image("a.png", pageCount: 2), Image("b.pdf", pageCount: 0), Image("c.pdf", pageCount: 32768)] {
            XCTAssertThrowsError(try input.encodedXDV(for: .xdvipdfmx, images: [invalid]))
        }
    }

    func testMatrixRequiresSixBoundedFiniteComponentsAndNonzeroDeterminant() throws {
        func image(_ fields: String) -> String { "pdf:image matrix \(fields) page 0 (plates.pdf)" }
        for matrix in ["0 1 -1 0 0 0", "1.0 0 0 -1 0.00001 -32768", "32767.99998 32767.99999 32767.99997 32767.99998 0 0"] {
            let input = try document([image(matrix)])
            _ = try input.encodedXDV(for: .xdvipdfmx, images: allowed)
        }
        for matrix in ["1 2 2 4 0 0", "0 0 0 0 0 0", "1 0 0 1 0 32768", "1 0 0 1 0 -32768.00001",
                       "1 0 0 1 0", "1 0 0 1 0 0 0", "- 0 0 1 0 0", "1e3 0 0 1 0 0", "nan 0 0 1 0 0",
                       "1.000001 0 0 1 0 0", "32767.99999 -32768 32767.99999 -32768 0 0"] {
            try assertRejected(image(matrix))
        }
    }

    func testDriverAndResourceLimits() throws {
        let input = try document([base + "0 (a.pdf)"])
        for n in [0, -1, 32768, Int.max] {
            XCTAssertThrowsError(try input.encodedXDV(for: .xdvipdfmx, images: [Image("a.pdf", pageCount: n)]))
        }
        var resources = (0..<4095).map { Image("\($0).pdf", pageCount: 1) }
        resources.append(Image("a.pdf", pageCount: 1))
        _ = try input.encodedXDV(for: .xdvipdfmx, images: resources)
        resources.append(Image("b.pdf", pageCount: 1))
        XCTAssertThrowsError(try input.encodedXDV(for: .xdvipdfmx, images: resources))
        try assertRejected(base + "0 (plates.pdf)" + String(repeating: " ", count: 2048))
        try assertRejected("pdf:literal 1 0 0 rg", message: "unsupported driver special")
    }

    private var rectangle: String { "pdf:ann width 24pt height 10pt depth 2pt " }
    private var goto: String { "/A<</S/GoTo/D(sec.2)>>" }
    private var web: String { "/A<</S/URI/URI(https://example.org/one?x=1&y=2)>>" }

    private func pages(_ parts: [[String]]) throws -> XDVInspection {
        let docs = try parts.map { try document($0) }
        let decoded = try docs.map { try JSONSerialization.jsonObject(with: JSONEncoder().encode($0)) as! [String: Any] }
        var output = decoded[0]
        output["pages"] = decoded.flatMap { $0["pages"] as! [Any] }
        return try JSONDecoder().decode(XDVInspection.self, from: JSONSerialization.data(withJSONObject: output))
    }

    func testExplicitLinkRectanglesKeepPaintOrderAndResolveForwardReferences() throws {
        let source = [
            [rectangle + "<</Subtype/Link/Type/Annot/F 4 /C [0.1 0 .6]/H/I/Border[0 0 1]" + goto + ">>",
             base + "0 (plates.pdf)", rectangle + "<< /Subtype /Link " + web + " >>"],
            ["pdf:dest (sec.2) [@thispage /XYZ @xpos @ypos null]",
             "pdf:ann width 12.5bp height 11bp depth 0bp <</A<</D (sec.2) /S/GoTo>>/Subtype/Link>>"],
        ]
        let input = try pages(source)
        let output = try input.encodedXDV(for: .xdvipdfmx, images: allowed)
        let actual = try XDVInspection.inspect(output)
        XCTAssertEqual(actual.pages.map { $0.specials.map(\.payload) }, source.map { $0.map { Data($0.utf8) } })
        XCTAssertEqual(actual.pages.map { $0.specials.map(\.xSP) }, input.pages.map { $0.specials.map(\.xSP) })
        XCTAssertEqual(actual.pages.map { $0.specials.map(\.ySP) }, input.pages.map { $0.specials.map(\.ySP) })
        XCTAssertEqual(try actual.encodedXDV(for: .xdvipdfmx, images: allowed), output)
        XCTAssertThrowsError(try document(source[1]).encodedXDV())
    }

    func testInternalTargetsAreLiteralCompleteAndUniqueAcrossTheDocument() throws {
        let link = rectangle + "<</Subtype/Link " + goto + " >>"
        for view in ["XYZ @xpos @ypos null", "Fit", "FitB", "FitH @ypos", "FitBH @ypos", "FitV @xpos", "FitBV @xpos"] {
            let dest = "pdf:dest (sec.2) [@thispage /\(view)]"
            _ = try document([link, dest, link]).encodedXDV(for: .xdvipdfmx)
            XCTAssertThrowsError(try pages([[dest], [link, dest]]).encodedXDV(for: .xdvipdfmx))
        }
        try assertRejected(link, message: "Unresolved")
        let mismatch = "pdf:dest (SEC.2) [@thispage /Fit]"
        XCTAssertThrowsError(try document([link, mismatch]).encodedXDV(for: .xdvipdfmx))
        for bad in ["() [@thispage /Fit]", "(sec.2) [@other /Fit]", "(a) [@thispage /FitH @xpos]",
                    "(a) [@thispage /Fit] extra", "(a\\)b) [@thispage /Fit]"] {
            try assertRejected("pdf:dest " + bad, message: "link special")
        }
    }

    func testLinksRejectAmbiguousActionsAndUnverifiedTargets() throws {
        for url in ["https://example.org/", "mailto:a@example.org", "http://docs.example.org:80/a%20b"] {
            let entry = rectangle + "<</Subtype/Link/A<</URI(" + url + ")/S/URI>>>>"
            _ = try document([entry]).encodedXDV(for: .xdvipdfmx)
        }
        for action in ["/S/URI /URI(file:///tmp/a)", "/S/URI /URI(https://ex ample.org)",
                       "/S/URI /URI(https://bad..test/)", "/S/URI /URI(https://example.org/%0A)",
                       "/S/URI /URI(https://example.org) /Next<<>>", "/S/GoTo /URI(https://example.org)",
                       "/S/URI /D(https://example.org)", "/S/URI /URI(https://example.org\\057a)",
                       "/S/URI /URI(https://example.org/\(String(repeating: "z", count: 1024)))",
                       "/S/GoTo /D [@thispage /Fit]", "/S/GoTo /S/URI"] {
            try assertRejected(rectangle + "<</Subtype/Link /A<<" + action + ">>>>", message: "link special")
        }
        for fragment in ["/Type/Other", "/H zI", "/Border[1 0 1]", "/C [0 0 2]", "/F 8", "/Next <<>>", web, "/Subtype/Link"] {
            try assertRejected(rectangle + "<</Subtype/Link " + fragment + " " + web + ">>", message: "link special")
        }
        try assertRejected(rectangle + "<</Subtype/Link>>", message: "link special")
        try assertRejected(rectangle + "<<" + web + ">>", message: "link special")
        try assertRejected("pdf:bann<</Subtype/Link " + web + ">>", message: "unsupported driver")
    }

    func testExplicitLinkDimensionAndResourceBoundaries() throws {
        let dict = " <</Subtype/Link" + web + ">>"
        _ = try document(["pdf:ann width .01pt height 16383bp depth 0bp" + dict]).encodedXDV(for: .xdvipdfmx)
        for width in ["1", "0pt", "-1pt", ".bp", "0.001pt", "0.123456bp", "1e1pt", "16383.01bp", "1in"] {
            try assertRejected("pdf:ann width " + width + " height 5pt depth 0pt" + dict, message: "dimension")
        }
        let item = rectangle + dict
        let full = item + String(repeating: " ", count: 4096 - item.utf8.count)
        _ = try document([full]).encodedXDV(for: .xdvipdfmx)
        try assertRejected(full + " ", message: "bounded")
        let many = Array(repeating: item, count: 8192)
        _ = try document(many).encodedXDV(for: .xdvipdfmx)
        XCTAssertThrowsError(try pages([many, [item]]).encodedXDV(for: .xdvipdfmx))
    }
}
