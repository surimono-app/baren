import XCTest
@testable import BarenCore

/// Byte-built fixtures keep object numbers independent of file order and
/// include binary bytes in stream lengths and cross-reference offsets.
enum VectorPDFFixture {
    static func make(_ bodies: [[UInt8]], info: Int? = 1, root: Int = 2, trailer: String? = nil,
                     ending: String = "\n", offset: (Int, Int) -> Int = { _, value in value }) -> [UInt8] {
        let recordEnd = ending == "\r\n" ? ending : " " + ending
        var result = Array("%PDF-1.4\(ending)".utf8) + [37, 255, 254, 250, 249]
        result += ending.utf8
        var offsets = [Int](repeating: 0, count: bodies.count + 1)
        for i in bodies.indices.reversed() {
            offsets[i + 1] = offset(i + 1, result.count)
            result += "\(i + 1) 0 obj\(ending)".utf8
            result += bodies[i]
            result += "\(ending)endobj\(ending)".utf8
        }
        let start = result.count, size = offsets.count
        result += "xref\(ending)0 \(size)\(ending)0000000000 65535 f\(recordEnd)".utf8
        for position in offsets.dropFirst() {
            result += ("0000000000" + String(position)).suffix(10).utf8
            result += " 00000 n\(recordEnd)".utf8
        }
        let reference = info.map { "/Info \($0) 0 R " } ?? ""
        let fields = trailer ?? "/Size \(size) \(reference)/Root \(root) 0 R"
        result += "trailer\(ending)<< \(fields) >>\(ending)".utf8
        result += "startxref\(ending)\(start)\(ending)%%EOF\(ending)".utf8
        return result
    }

    static func stream(_ data: [UInt8], fields: String = "", length: Int? = nil, filter: String = "") -> [UInt8] {
        Array("<< \(fields)/Length \(length ?? data.count) \(filter)>>\nstream\n".utf8) + data + Array("endstream".utf8)
    }
}

final class PDFObjectTableTests: XCTestCase {
    private let empty = Array("<<>>".utf8)
    private let compressed: [UInt8] = [120, 156, 51, 84, 48, 82, 200, 85, 48, 86, 48,
                                       81, 200, 81, 8, 230, 2, 0, 20, 134, 2, 193]

    private func decode(_ body: [UInt8], limit: Int = 100) throws -> [UInt8] {
        let table = try PDFObjectTable(VectorPDFFixture.make([empty, empty, body]))
        XCTAssertEqual(table.root, 2)
        XCTAssertEqual(table.info, 1)
        XCTAssertEqual(table.count, 3)
        var input = try table.reader(3)
        try input.expect("<<")
        return try input.stream(limit: limit)
    }

    func testStructuralIntegerDiagnosticsAreIndependentOfHostWordSize() throws {
        var last = PDFByteReader(Array("2147483647".utf8)[...])
        XCTAssertEqual(try last.unsigned(), Int(Int32.max))
        for digits in ["2147483648", "4294967295", "9223372036854775807", "9223372036854775808"] {
            let image = VectorPDFFixture.page(box: "0 0 \(digits) 100")
            XCTAssertThrowsError(try PDFVectorPage(image)) { error in
                XCTAssertTrue(String(describing: error).contains("Expected nonnegative PDF integer"))
            }
            let stream = Array("<< /Length \(digits) >>\nstream\nA\nendstream".utf8)
            XCTAssertThrowsError(try decode(stream)) { error in
                XCTAssertTrue(String(describing: error).contains("Expected nonnegative PDF integer"))
            }
        }
    }

    func testReadsExactBinaryLengthAndBoundedFlate() throws {
        let stream = VectorPDFFixture.stream(compressed, filter: "/Filter /FlateDecode")
        let expected = Array("1 2 m 3 4 l S\n".utf8)
        XCTAssertEqual(try decode(stream, limit: expected.count), expected)
        XCTAssertEqual(try decode(stream, limit: 100), expected)
        XCTAssertThrowsError(try decode(stream, limit: expected.count - 1))
        let binary = [0, 255] + Array("endstream\nendobj\nxref\n".utf8)
        XCTAssertEqual(try decode(VectorPDFFixture.stream(binary)), binary)
        XCTAssertThrowsError(try decode(VectorPDFFixture.stream(binary), limit: 2))
    }

    func testRejectsIncorrectStreamsAndUnconsumedData() throws {
        for length in [0, 1, 20, 23, Int.max] {
            XCTAssertThrowsError(try decode(VectorPDFFixture.stream(compressed, length: length)))
        }
        for filter in ["/Filter /LZWDecode", "/Length 22", "0 R", "/Filter /FlateDecode /DecodeParms <<>>"] {
            XCTAssertThrowsError(try decode(VectorPDFFixture.stream(compressed, filter: filter)))
        }
        let bad = Array(compressed.dropLast()) + [0]
        XCTAssertThrowsError(try decode(VectorPDFFixture.stream(bad, filter: "/Filter /FlateDecode")))
        XCTAssertThrowsError(try decode(VectorPDFFixture.stream(compressed) + [65]))
    }

    private let id = "<Da7b0bF6e8cfd9d7e010020304050607><ef8bbff6e8cfd9d7e010020304050607>"

    private func trailer(_ fields: String) -> [UInt8] {
        VectorPDFFixture.make([empty, empty], trailer: fields)
    }

    func testTrailerKeyOrderAndOptionalID() throws {
        let table = try PDFObjectTable(trailer("/ID[\(id)]/Root 2 0 R/Size 3/Info 1 0 R"))
        XCTAssertEqual(table.root, 2)
        XCTAssertEqual(table.info, 1)
        XCTAssertNil(try PDFObjectTable(trailer("/Root 1 0 R/Size 3")).info)
    }

    func testOnlyClosedTrailersAndGenerationZeroReferences() {
        let required = "/Root 2 0 R/Size 3"
        for invalid in ["/Size 3", "/Root 1 0 R", "/Size 2/Root 1 0 R", "/Size 3/Root 2 1 R",
                        required + "/Root 2 0 R", required + "/Info 1 0 R/Info 1 0 R",
                        required + "/Size 3", required + "/Info 0 0 R",
                        required + "/ID [\(id)]/ID[\(id)]", required + "/ID[]",
                        required + "/ID [<0000><1100>]", required + "/ID [\(id)<>]",
                        required + "/ID [<X\(id.dropFirst(2))]", required + "/Prev 0",
                        required + "/Encrypt 1 0 R", required + "/XRefStm 15"] {
            XCTAssertThrowsError(try PDFObjectTable(trailer(invalid)), invalid)
        }
    }

    func testLineEndingsDoNotChangeRecordWidthOrBinaryPayload() throws {
        let bytes = VectorPDFFixture.make([empty, empty])
        let free = try XCTUnwrap(bytes.indices.first { bytes[$0...].starts(with: "65535 f".utf8) }) + 7
        for ending: [UInt8] in [[32, 10], [32, 13], [13, 10], [10], [13, 10, 10], [32, 32], [10, 32]] {
            var modified = bytes
            modified.replaceSubrange(free..<(free + 2), with: ending)
            if ending.count == 2 && (ending[1] == 10 || ending[1] == 13) {
                XCTAssertNoThrow(try PDFObjectTable(modified))
            } else {
                XCTAssertThrowsError(try PDFObjectTable(modified))
            }
        }
        let payload: [UInt8] = [10, 13, 255, 10]
        for ending in ["\n", "\r\n"] {
            let body = Array("<< /Length 4 >>\rstream\(ending)".utf8) + payload + Array("\rendstream".utf8)
            XCTAssertEqual(try decode(body), payload)
        }
        XCTAssertThrowsError(try decode(Array("<< /Length 1 >>\nstream\rA\nendstream".utf8)))
    }

    func testRejectsBadOffsetsOutOfRangeReferencesAndRevisions() throws {
        let bodies = [empty, empty]
        let bytes = VectorPDFFixture.make(bodies)
        let table = try PDFObjectTable(bytes)
        XCTAssertThrowsError(try table.reader(0))
        XCTAssertThrowsError(try table.reader(3))
        XCTAssertThrowsError(try PDFObjectTable(VectorPDFFixture.make(bodies, info: 2)))
        XCTAssertThrowsError(try PDFObjectTable(VectorPDFFixture.make(bodies, root: 3)))
        XCTAssertThrowsError(try PDFObjectTable(VectorPDFFixture.make(bodies) { _, _ in 15 }))
        XCTAssertThrowsError(try PDFObjectTable(VectorPDFFixture.make(bodies) { _, x in x + 1 }))
        XCTAssertThrowsError(try PDFObjectTable(VectorPDFFixture.make(Array(repeating: empty, count: 65))))
        XCTAssertThrowsError(try PDFObjectTable(bytes + bytes))
        for i in 0..<(bytes.count - 1) {
            XCTAssertThrowsError(try PDFObjectTable(Array(bytes.prefix(i))))
        }
    }
}
