import XCTest
@testable import BarenCore

extension VectorPDFFixture {
    static func page(_ content: String = "0 0 20 20 re f\n", resources: String = "", page: String = "",
                     root: String = "", box: String = "0 0 24 60", parent: Int = 3,
                     objects: [[UInt8]] = []) -> [UInt8] {
        let base = [
            "<< /Title (A small plot) >>",
            "<< /Type /Catalog /Pages 3 0 R \(root)>>",
            "<< /Type /Pages /Kids [4 0 R] /Count 1 /MediaBox [\(box)] >>",
            "<< /Type /Page /Parent \(parent) 0 R /Contents 5 0 R /Resources 6 0 R \(page)>>"
        ].map { Array($0.utf8) }
        let body = stream(Array(content.utf8))
        let dictionary = Array("<< /ProcSet [/PDF /Text] \(resources)>>".utf8)
        return make(base + [body, dictionary] + objects)
    }
}

final class PDFVectorPageTests: XCTestCase {
    private typealias Fixture = VectorPDFFixture

    private func leafPDF(parentBox: String = "", pageBox: String = "/MediaBox [0 0 180 78]",
                         resources: String = "<< /ProcSet [/PDF /Text] >>", extra: String = "",
                         length: String = "5 0 R", integer: String? = nil,
                         ending: String = "\n") -> [UInt8] {
        let content = "13 7 110 39 re f\n"
        let begin = ending == "\r" ? "\r\n" : ending
        let objects = [
            "<</Pages 2 0 R/Type/Catalog>>",
            "<< \(parentBox) /Count 1 /Type /Pages /Kids [3 0 R] >>",
            "<< \(pageBox) /Resources \(resources) /Parent 2 0 R /Type /Page /Contents 4 0 R \(extra) >>",
            "<< /Length \(length)>>\(ending)stream\(begin)\(content)\(ending)endstream",
            integer ?? String(content.utf8.count)
        ]
        return Fixture.make(objects.map { Array($0.utf8) }, info: nil, root: 1, ending: ending)
    }

    func testPageTreeMediaAndIndirectLengthAcrossLineEndings() throws {
        for ending in ["\n", "\r", "\r\n"] {
            let page = try PDFVectorPage(leafPDF(parentBox: "/MediaBox [0 0 500 600]", ending: ending))
            XCTAssertEqual(page.widthBP, 180)
            XCTAssertEqual(page.heightBP, 78)
            XCTAssertEqual(page.importedObjectCount, 0)
            XCTAssertEqual(page.content, Array("13 7 110 39 re f\n".utf8))
            let inherited = try PDFVectorPage(leafPDF(parentBox: "/MediaBox [0 0 13 70]",
                                                       pageBox: "", resources: "<< >>", ending: ending))
            XCTAssertEqual(inherited.widthBP, 13)
            XCTAssertEqual(inherited.heightBP, 70)
        }
    }

    func testInlineResourcesCountOnlyCopiedObjectsAndDecodeAnIndirectCompressedLength() throws {
        let compressed: [UInt8] = [120, 156, 51, 84, 48, 82, 200, 85, 48, 86, 48,
                                   81, 200, 81, 8, 230, 2, 0, 20, 134, 2, 193]
        let page = """
        << /Type /Page /Parent 2 0 R /MediaBox [0 0 180 78]
           /Resources << /ExtGState << /GS1 8 0 R >> /Font << /F1 7 0 R >> >>
           /Contents 4 0 R >>
        """
        let bodies = ["<< /Type /Catalog /Pages 2 0 R >>",
                      "<< /Type /Pages /Count 1 /Kids [3 0 R] >>", page].map { Array($0.utf8) }
        let stream = Array("<< /Filter /FlateDecode /Length 5 0 R >>\nstream\n".utf8) +
            compressed + Array("\nendstream".utf8)
        let tail = [String(compressed.count), "<< /Producer (Example) >>",
                    "<< /Type /Font /Subtype /Type1 /Name /F1 /BaseFont /Symbol >>",
                    "<< /Type /ExtGState /ca 0.5 >>"].map { Array($0.utf8) }
        let data = Fixture.make(bodies + [stream] + tail, info: 6, root: 1)
        let expected = Array("1 2 m 3 4 l S\n".utf8)
        let parsed = try PDFVectorPage(data, remaining: expected.count)
        XCTAssertEqual(parsed.content, expected)
        XCTAssertEqual(parsed.importedObjectCount, 3) // Info, Symbol, graphics state
        XCTAssertEqual(parsed.importedStreamCount, 0)
        XCTAssertThrowsError(try PDFVectorPage(data, remaining: expected.count - 1))
    }

    func testIndirectLengthIsNotEnabledForImportedICCStreams() throws {
        let bytes = Fixture.colorProfile()
        let profile = Array("<< /Alternate /DeviceRGB /N 3 /Length 9 0 R >>\nstream\n".utf8)
            + bytes + Array("\nendstream".utf8)
        let data = Fixture.page(resources: "/ColorSpace <</sRGB 7 0 R>>",
                                objects: [Array("[/ICCBased 8 0 R]".utf8), profile, Array(String(bytes.count).utf8)])
        XCTAssertThrowsError(try PDFVectorPage(data)) { error in
            XCTAssertTrue(String(describing: error).contains("Unsupported indirect PDF stream length"))
        }
    }

    func testIndirectLengthsRequireOneStandaloneIntegerAndExactData() {
        for invalid in ["", "0", "-5", "5 0 R", "16", "19", "17 18", "2147483647", "2147483648", "\(Int.max)", "<< >>"] {
            XCTAssertThrowsError(try PDFVectorPage(leafPDF(integer: invalid)), invalid)
        }
        for invalid in ["0 0 R", "4 0 R", "6 0 R", "2147483648 0 R", "5 1 R", "5 0", "5 0 R /Length 17", "17"] {
            // A direct length also leaves the integer object unreferenced.
            XCTAssertThrowsError(try PDFVectorPage(leafPDF(length: invalid)), invalid)
        }
    }

    func testClosedPageAndResourceDictionaries() throws {
        let state = "/ExtGState << >>"
        let text = "/ProcSet [/Text /ImageC /PDF]"
        XCTAssertNoThrow(try PDFVectorPage(leafPDF(resources: "<< \(state) \(text) >>")))
        for invalid in [leafPDF(pageBox: ""), leafPDF(extra: "/Parent 2 0 R"),
                        leafPDF(extra: "/MediaBox [0 0 20 20]"), leafPDF(extra: "/Contents 4 0 R"),
                        leafPDF(extra: "/Resources << >>"), leafPDF(extra: "/CropBox [0 0 20 20]"),
                        leafPDF(resources: "<< \(text) \(text) >>"), leafPDF(resources: "<< \(state) \(state) >>"),
                        leafPDF(resources: "<< /ProcSet [/PDF /PDF] >>"), leafPDF(resources: "<< /XObject << >> >>")] {
            XCTAssertThrowsError(try PDFVectorPage(invalid))
        }
    }

    func testLatinFacesMayShareOneVerifiedEncoding() throws {
        let encoding = """
        << /Type /Encoding /BaseEncoding /WinAnsiEncoding
        /Differences [45/minus 96/quoteleft 144/dotlessi/grave/acute/circumflex/tilde/macron
        /breve/dotaccent/dieresis/.notdef/ring/cedilla/.notdef/hungarumlaut/ogonek/caron/space] >>
        """
        func make(_ encoding: String, _ face: PDFVectorPage.Font = .helvetica) throws -> PDFVectorPage {
            let objects = [
                "<< /Type /Font /Subtype /Type1 /Name /F2 /BaseFont \(face.rawValue) /Encoding 9 0 R >>",
                "<< /Type /Font /Subtype /Type1 /Name /F7 /BaseFont /Times-Roman /Encoding 9 0 R >>",
                encoding
            ].map { Array($0.utf8) }
            return try PDFVectorPage(Fixture.page(resources: "/Font << /F2 7 0 R /F7 8 0 R >>", objects: objects))
        }
        for face in [PDFVectorPage.Font.helvetica, .helveticaBold, .helveticaOblique, .helveticaBoldOblique] {
            XCTAssertEqual(try make(encoding, face).fonts, ["/F2": face, "/F7": .times])
            XCTAssertThrowsError(try make(encoding.replacingOccurrences(of: "/minus", with: "/hyphen"), face))
        }
    }

    func testDingbatsUsesItsOwnEncodingAndRespectsStrokedMarkers() throws {
        let face = "<< /Type /Font /Subtype /Type1 /Name /F1 /BaseFont /ZapfDingbats "
        func read(_ label: String, extra: String = "") throws -> [PDFDrawing] {
            let bytes = Fixture.page("BT /F1 1 Tf 1 Tr 12 0 0 12 3 4 Tm (\(label)) Tj 0 Tr ET",
                                     resources: "/Font << /F1 7 0 R >>", objects: [Array((face + extra + ">>").utf8)])
            let page = try PDFVectorPage(bytes)
            var program = PDFVectorProgram(page: page, at: SourcePoint(file: "markers.pdf", line: 1, column: 1))
            return try program.read()
        }
        let circle = try read("l")
        XCTAssertEqual(circle.filter { if case .geometry(.curve) = $0 { return true }; return false }.count, 4)
        XCTAssertTrue(circle.contains(.paint(.stroke, thenStroke: false)))
        XCTAssertFalse(circle.contains(.paint(.fill, thenStroke: false)))
        XCTAssertThrowsError(try read("a"))
        XCTAssertThrowsError(try read("l", extra: "/Encoding /WinAnsiEncoding "))
    }

    func testPageTreeAndResourcesLeaveNoUnresolvedReferences() throws {
        let objects = [
            "<< /Type /Font /Subtype /Type1 /Name /F6 /BaseFont /Symbol >>",
            "<< /Type /ExtGState /ca 0.25 >>",
            "<< /Type /ExtGState /CA 0.5 >>"
        ].map { Array($0.utf8) }
        let content = "q /GS1 gs /GS257 gs 1 2 10 12 re B Q\n"
        let data = Fixture.page(content,
            resources: "/Font <</F6 7 0 R>> /ExtGState <</GS1 8 0 R /GS257 9 0 R>>", objects: objects)
        let page = try PDFVectorPage(data)
        XCTAssertEqual(page.widthBP, 24)
        XCTAssertEqual(page.heightBP, 60)
        XCTAssertEqual(page.fonts, ["/F6": .symbol])
        XCTAssertEqual(page.alpha, ["/GS1": .init(value: 0.25, stroke: false), "/GS257": .init(value: 0.5, stroke: true)])
        XCTAssertEqual(page.importedObjectCount, 4)
        XCTAssertEqual(page.content, Array(content.utf8))
        XCTAssertFalse(page.hasSRGB)
        XCTAssertThrowsError(try PDFVectorPage(data, remaining: page.content.count - 1))
    }

    func testUnknownEffectsAndDanglingObjectsAreRejected() throws {
        for data in [
            Fixture.page(root: "/OpenAction 3 0 R"),
            Fixture.page(page: "/Rotate 90"), Fixture.page(page: "/Annots []"),
            Fixture.page(box: "1 0 24 60"), Fixture.page(box: "0 0 0 60"),
            Fixture.page(box: "0 0 14401 24"), Fixture.page(parent: 4),
            Fixture.page(resources: "/Font << /F2 7 0 R >>"),
            Fixture.page(resources: "/ExtGState << /GS1 6 0 R >>"),
            Fixture.page(resources: "/ColorSpace <</sRGB /DeviceCMYK>>"),
            Fixture.page(objects: [Array("<<>>".utf8)])
        ] {
            XCTAssertThrowsError(try PDFVectorPage(data))
        }
    }

    func testRejectsPartialOrAmbiguousGraphicsStates() throws {
        for fields in ["/ca 1 /CA 1", "/BM /Multiply", "/CA 1.1", "/ca -0.01", "/ca .1 /SMask /None"] {
            let item = Array("<< /Type /ExtGState \(fields) >>".utf8)
            let data = Fixture.page(resources: "/ExtGState << /GS1 7 0 R >>", objects: [item])
            XCTAssertThrowsError(try PDFVectorPage(data))
        }
        let item = Array("<< /Type /ExtGState /CA 1 >>".utf8)
        let data = Fixture.page(resources: "/ExtGState << /GS1 7 0 R /GS1 8 0 R >>", objects: [item, item])
        XCTAssertThrowsError(try PDFVectorPage(data))
    }
}

extension VectorPDFFixture {
    static func colorProfile() -> [UInt8] {
        func be(_ n: Int) -> [UInt8] { [24, 16, 8, 0].map { UInt8(truncatingIfNeeded: n >> $0) } }
        let colors = [("wtpt", [0xf351, 0x10000, 0x116cc]), ("rXYZ", [0x6fa2, 0x38f5, 0x0390]),
                      ("gXYZ", [0x6299, 0xb785, 0x18da]), ("bXYZ", [0x24a0, 0x0f84, 0xb6cf])]
        var bytes = [UInt8](repeating: 0, count: 128)
        bytes[8] = 2
        bytes.replaceSubrange(12..<24, with: "mntrRGB XYZ ".utf8)
        bytes.replaceSubrange(36..<40, with: "acsp".utf8)
        bytes.replaceSubrange(68..<80, with: [0xf6d6, 0x10000, 0xd32d].flatMap(be))
        bytes += be(7)
        var payload: [UInt8] = []
        let first = 132 + 12 * 7
        for (name, xyz) in colors {
            bytes += Array(name.utf8) + be(first + payload.count) + be(20)
            payload += Array("XYZ ".utf8) + be(0) + xyz.flatMap(be)
        }
        for name in ["rTRC", "gTRC", "bTRC"] {
            bytes += Array(name.utf8) + be(first + payload.count) + be(2060)
        }
        bytes += payload
        bytes += Array("curv".utf8) + be(0) + be(1024)
        for j in 0..<1024 {
            let c = Double(j) / 1023
            let v = c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
            bytes += be(Int((v * 65535).rounded())).suffix(2)
        }
        bytes.replaceSubrange(0..<4, with: be(bytes.count))
        return bytes
    }
}

extension PDFVectorPageTests {
    func testPDFRGBUsesTheMatrixAndTransferFunction() throws {
        func withProfile(_ bytes: [UInt8]) throws -> PDFVectorPage {
            let profile = Fixture.stream(bytes, fields: "/Alternate /DeviceRGB /N 3 ")
            return try PDFVectorPage(Fixture.page(resources: "/ColorSpace <</sRGB 7 0 R>>",
                                                  objects: [Array("[/ICCBased 8 0 R]".utf8), profile]))
        }
        let rgb = Fixture.colorProfile()
        XCTAssertTrue(try withProfile(rgb).hasSRGB)
        for index in [132 + 7 * 12 + 20 + 10, rgb.count - 901] {
            var changed = rgb
            changed[index] ^= 1
            XCTAssertTrue(RGBDisplayProfile.accepts(changed))
            XCTAssertThrowsError(try withProfile(changed))
        }
    }
}
