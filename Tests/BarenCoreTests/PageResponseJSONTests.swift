#if !os(WASI) && compiler(>=6.0) && canImport(Synchronization)
import Dispatch
#endif
import Foundation
import XCTest
@testable import BarenCore

final class PageResponseJSONTests: XCTestCase {
    private struct Response: Encodable {
        let ok: Bool
        var document: PageDocument?
        var auxiliary: AuxiliaryOutput?
        var dvi: Data?
        var error: String?
    }

    private func check(_ response: Response, file: StaticString = #filePath, line: UInt = #line) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let expected = try encoder.encode(response)
        let parts = try PageResponseJSON().encode(response)
        let actual = parts.reduce(into: Data()) { $0.append($1) }
        XCTAssertEqual(actual, expected, file: file, line: line)
    }

    func testBatchesAndOptionalPageFieldsMatchUnsplitFoundationBytes() throws {
        let tex = #"\documentclass{baren}\pagestyle{empty}\begin{document}\noindent\pdfliteral{q 0 0 1 1 re f Q}X\end{document}"#
        let result = try Baren.compileProject(entry: "a.tex", files: ["a.tex": tex],
                                              fontProfile: .computerModern, engineProfile: .pdfTeX)
        let first = try XCTUnwrap(result.document.pages.first)
        let path = try XCTUnwrap(first.paths?.first)
        let glyph = try XCTUnwrap(first.runs.first)
        let blank = BarenPage(widthSP: first.widthSP, heightSP: first.heightSP)
        try check(Response(ok: true, document: result.document, auxiliary: result.auxiliary))
        for count in [0, 1, 255, 256, 257, 512, 513] {
            var page = blank
            page.paths = Array(repeating: path, count: count)
            page.runs = Array(repeating: glyph, count: count)
            page.rules = Array(repeating: PageRule(xSP: 1, ySP: 0, widthSP: 7, heightSP: 6), count: count)
            page.paintOrder = (0..<count).map { PaintStep(kind: "rule", index: $0) }
            var doc = PageDocument(version: 1, units: "sp", producer: "baren-swift", pages: [page, blank],
                                   inputs: ["a.tex"], messages: [#"日本語 "pages":[] / "paths":[] \ "#])
            let image = PageRaster(pixelWidth: 1, pixelHeight: 1, png: Data([1, 2, 255]))
            doc.rasterImages = ["png2": image, "png10": image]
            doc.pdfGenerateUnicode = 0
            doc.pdfXYZDestinations = true
            try check(Response(ok: true, document: doc, auxiliary: result.auxiliary))
            // Exercise the native path across two worker batches too.
            let multi = PageDocument(version: 1, units: "sp", producer: "baren-swift",
                                     pages: [blank, page, first, blank, page], inputs: ["a.tex"], messages: [])
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            let expected = try encoder.encode(multi)
            XCTAssertEqual(try Baren.json(multi), expected, "\(count) elements")
            #if !os(WASI) && compiler(>=6.0) && canImport(Synchronization)
            if #available(macOS 15, iOS 18, watchOS 11, tvOS 18, visionOS 2, *) {
                XCTAssertEqual(try PageResponseJSON.encodeDocument(multi), expected, "\(count) elements")
            }
            #endif
        }
    }

    #if !os(WASI)
    func testUnresolvedPatternStopsBeforeStagingPages() throws {
        for reference in [HatchReference.pdf(1), .dvips(2)] {
            var page = BarenPage(widthSP: 65536, heightSP: 65536)
            page.pendingHatches[0] = reference
            let document = PageDocument(version: 1, units: "sp", producer: "baren-swift", pages: [page],
                                        inputs: [], messages: [])
            XCTAssertThrowsError(try Baren.buildHTML(document, psnfssMath: nil, newTX: nil, psnfssTimes: nil,
                                                      bitmapOrigin: .metafont) { _ in XCTFail("Unexpected write") }) {
                XCTAssertEqual(($0 as? BarenError)?.description, "Unresolved hatch fill in output document")
            }
        }
    }
    #endif

    private func document(pages count: Int, invalid: Bool = false) -> PageDocument {
        let pages = (0..<count).map { index -> BarenPage in
            var page = BarenPage(widthSP: 700, heightSP: 900)
            var run = GlyphRun(text: "段 \(index) </script> / \"\\", xSP: Int64(index), ySP: 50, sizeSP: 10,
                               advanceSP: 20, role: "text", link: nil, source: nil)
            if invalid && index == 5 { run.glyphMatrix = GlyphMatrix(x: .infinity, y: 0.25) }
            page.runs = [run]
            if index.isMultiple(of: 3) { page.mediaWidthSP = Int64(index + 800) }
            return page
        }
        var value = PageDocument(version: 1, units: "sp", producer: "baren-swift", pages: pages,
                                 inputs: ["本文.tex"], messages: ["\n", #"{"pages":[1,2]}"#])
        value.pdfInfo = ["Z": "X", "a": "z", "鳥": "二", "x10": "a", "x2": "b"]
        value.pdfXYZDestinations = true
        let image = PageRaster(pixelWidth: 1, pixelHeight: 1, png: Data([0, 1, 255]))
        value.rasterImages = ["p10": image, "p2": image]
        return value
    }

    func testDocumentOrderAndDictionaryKeysMatchFoundation() throws {
        let reference = JSONEncoder()
        reference.outputFormatting = [.sortedKeys]
        for count in [0, 1, 3, 4, 5, 8, 9, 100] {
            let value = document(pages: count)
            XCTAssertEqual(try Baren.json(value), try reference.encode(value), "\(count) pages")
            #if !os(WASI) && compiler(>=6.0) && canImport(Synchronization)
            if #available(macOS 15, iOS 18, watchOS 11, tvOS 18, visionOS 2, *) {
                XCTAssertEqual(try PageResponseJSON.encodeDocument(value), try reference.encode(value))
            }
            #endif
            try check(Response(ok: true, document: value))
        }
    }

    func testConcurrentDocumentExportsHaveIndependentResults() async throws {
        let reference = JSONEncoder()
        reference.outputFormatting = [.sortedKeys]
        let values = [document(pages: 9), document(pages: 15)]
        let expected = try values.map { try reference.encode($0) }
        try await withThrowingTaskGroup(of: (Int, Data).self) { group in
            for n in 0..<12 {
                let index = n % values.count
                group.addTask { (index, try Baren.json(values[index])) }
            }
            for try await (index, bytes) in group { XCTAssertEqual(bytes, expected[index]) }
        }
    }

    func testLaterPageChunksKeepSourceOrderAndGlobalErrorIndex() throws {
        func make(_ invalid: Bool) -> PageDocument {
            let pages = (0..<6).map { pageIndex -> BarenPage in
                var page = BarenPage(widthSP: 700, heightSP: 900)
                if pageIndex == 5 {
                    page.runs = (0..<513).map { index in
                        var glyph = GlyphRun(text: "文\(index)🌿", xSP: Int64(index), ySP: 5,
                                             sizeSP: 10, advanceSP: 10, role: "text", link: nil, source: nil)
                        if invalid && index == 512 { glyph.glyphMatrix = GlyphMatrix(x: .nan, y: 0.5) }
                        return glyph
                    }
                }
                return page
            }
            return PageDocument(version: 1, units: "sp", producer: "baren-swift", pages: pages,
                                inputs: ["paper.tex"], messages: [])
        }
        let reference = JSONEncoder()
        reference.outputFormatting = [.sortedKeys]
        let valid = make(false)
        XCTAssertEqual(try Baren.json(valid), try reference.encode(valid))
        let invalid = make(true)
        // Bypass the public API's error fallback to check the batched encoder itself.
        #if !os(WASI) && compiler(>=6.0) && canImport(Synchronization)
        if #available(macOS 15, iOS 18, watchOS 11, tvOS 18, visionOS 2, *) {
            XCTAssertEqual(try PageResponseJSON.encodeDocument(valid), try reference.encode(valid))
            XCTAssertThrowsError(try PageResponseJSON.encodeDocument(invalid)) { error in
                guard case EncodingError.invalidValue = error else {
                    return XCTFail("Unexpected encoding error: \(error)")
                }
            }
        }
        #endif
        func indices(_ work: () throws -> Data) throws -> [Int] {
            do {
                _ = try work()
                XCTFail("A nonfinite value reached the output")
                return []
            } catch EncodingError.invalidValue(_, let context) {
                return context.codingPath.compactMap(\.intValue)
            }
        }
        let expected = try indices { try reference.encode(invalid) }
        XCTAssertEqual(expected, [5, 512])
        XCTAssertEqual(try indices { try Baren.json(invalid) }, expected)
        #if !os(WASI)
        XCTAssertThrowsError(try Baren.prepareHTML(invalid, psnfssMath: nil, newTX: nil, psnfssTimes: nil,
                                                    bitmapOrigin: .metafont) { _ in XCTFail("Unexpected write") })
        #endif
    }

    func testInvalidGlyphPreservesFullFoundationCodingPath() throws {
        let value = document(pages: 9, invalid: true)
        func path(_ attempt: () throws -> Data) throws -> [String] {
            do {
                _ = try attempt()
                XCTFail("Nonfinite glyph matrix was encoded")
                return []
            } catch EncodingError.invalidValue(_, let context) {
                return context.codingPath.map { $0.stringValue }
            }
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let expected = try path { try encoder.encode(value) }
        XCTAssertEqual(expected.first, "pages")
        #if !os(WASI) && compiler(>=6.0) && canImport(Synchronization)
        if #available(macOS 15, iOS 18, watchOS 11, tvOS 18, visionOS 2, *) {
            let local = try path { try PageResponseJSON.encodeDocument(value) }
            XCTAssertEqual(local.last, expected.last)
        }
        #endif
        XCTAssertEqual(try path { try Baren.json(value) }, expected)
    }

    #if !os(WASI) && compiler(>=6.0) && canImport(Synchronization)
    @available(macOS 15, iOS 18, watchOS 11, tvOS 18, visionOS 2, *)
    func testBatchEncoderObservesCallerDeadline() throws {
        let value = document(pages: 9)
        XCTAssertThrowsError(try Baren.withTimeLimit(milliseconds: 5) {
            Thread.sleep(forTimeInterval: 0.015)
            let bytes = try PageResponseJSON.encodeDocument(value)
            XCTFail("Expired encoding returned bytes before leaving the time limit scope")
            return bytes
        }) { XCTAssertEqual(String(describing: $0), "Compilation time limit exceeded") }
        XCTAssertFalse(try PageResponseJSON.encodeDocument(value).isEmpty)
    }

    // A small document has always been encoded in one step, with one check
    // afterwards, so an invalid value is reported before an expired limit or
    // a cancellation. A longer one checks between its batches of pages.
    @available(macOS 15, iOS 18, watchOS 11, tvOS 18, visionOS 2, *)
    func testInvalidValueAndInterruptionKeepTheirOrder() async throws {
        func make(_ count: Int, invalid: Bool) -> PageDocument {
            let pages = (0..<count).map { index -> BarenPage in
                var page = BarenPage(widthSP: 700, heightSP: 900)
                page.runs = (0..<(60_000 / count)).map {
                    GlyphRun(text: "文", xSP: Int64($0), ySP: 5, sizeSP: 10, advanceSP: 10, role: "text", link: nil, source: nil)
                }
                if invalid && index == count - 1 {
                    page.runs[page.runs.count - 1].glyphMatrix = GlyphMatrix(x: .infinity, y: 0.5)
                }
                return page
            }
            return PageDocument(version: 1, units: "sp", producer: "baren-swift", pages: pages, inputs: [], messages: [])
        }
        func outcome(_ work: () throws -> Data) -> String {
            do { _ = try work() }
            catch is EncodingError { return "invalid" }
            catch is CancellationError { return "cancelled" }
            catch { return String(describing: error) }
            return "bytes"
        }
        let clock = ContinuousClock()
        for (count, expectsInvalid) in [(1, true), (2, true), (3, true), (4, false)] {
            for invalid in [true, false] {
                let document = make(count, invalid: invalid)
                let complete = invalid ? "invalid" : "bytes"
                XCTAssertEqual(outcome { try Baren.json(document) }, complete)
                let elapsed = clock.measure { _ = outcome { try Baren.json(document) } }
                // An interruption after the last check can leave the complete outcome unchanged.
                // The invalid value alone cannot show that an interruption occurred.
                func interrupted(
                    _ kind: String,
                    expecting expected: String,
                    _ attempt: (Int) async -> (result: String, didInterrupt: Bool)
                ) async {
                    let context = "\(count) pages (invalid: \(invalid))"
                    for divisor in [4, 8, 16, 3, 32, 2, 4, 8, 16, 64] {
                        let (result, didInterrupt) = await attempt(max(1, Int(elapsed / .milliseconds(1)) / divisor))
                        if result == expected && didInterrupt { return }
                        XCTAssertEqual(result, complete, "\(kind), \(context)")
                    }
                    XCTFail("No \(kind) during encoding of \(context)")
                }
                let reportsValue = invalid && expectsInvalid
                let timedOut = "Compilation time limit exceeded"
                await interrupted("deadline expiry", expecting: reportsValue ? "invalid" : timedOut) { limit in
                    var expired = false
                    let result = outcome {
                        try Baren.withTimeLimit(milliseconds: limit) {
                            // Observe the active deadline before leaving its task-local scope.
                            defer {
                                do { try JobDeadline.check() }
                                catch { expired = error is BarenTimeLimitError }
                            }
                            return try Baren.json(document)
                        }
                    }
                    return (result, expired || result == timedOut)
                }
                await interrupted("cancellation", expecting: reportsValue ? "invalid" : "cancelled") { limit in
                    // A single cooperative worker may be busy encoding until
                    // the task finishes. Deliver cancellation independently,
                    // counting from the start of the encoding task.
                    let started = DispatchSemaphore(value: 0)
                    let task = Task.detached {
                        started.signal()
                        var cancelled = false
                        let result = outcome {
                            defer { cancelled = Task.isCancelled }
                            return try Baren.json(document)
                        }
                        return (result, cancelled)
                    }
                    Thread.detachNewThread {
                        started.wait()
                        Thread.sleep(forTimeInterval: Double(limit) / 1_000)
                        task.cancel()
                    }
                    return await task.value
                }
            }
        }
    }
    #endif

    func testCancelledDocumentDoesNotReachOutput() async throws {
        for count in [0, 3, 4, 8] {
            let value = document(pages: count)
            let task = Task {
                withUnsafeCurrentTask { $0?.cancel() }
                do {
                    _ = try Baren.json(value)
                    XCTFail("Cancelled document was encoded")
                } catch is CancellationError {}
                #if !os(WASI) && compiler(>=6.0) && canImport(Synchronization)
                if #available(macOS 15, iOS 18, watchOS 11, tvOS 18, visionOS 2, *) {
                    do {
                        _ = try PageResponseJSON.encodeDocument(value)
                        XCTFail("Cancelled batch returned bytes")
                    } catch is CancellationError {}
                }
                #endif
            }
            try await task.value
        }
    }

    func testEmptyDocumentAndNonPageCommandsMatchFoundation() throws {
        let empty = PageDocument(version: 1, units: "sp", producer: "baren-swift",
                                 pages: [], inputs: [], messages: [], rasterImages: [:])
        try check(Response(ok: true, document: empty))
        try check(Response(ok: true, dvi: Data([0, 1, 2, 254, 255])))
        try check(Response(ok: false, error: "入力 / a\nb"))
    }

    func testUnrecognizedEnvelopeCannotDropNestedFields() {
        struct Nested: Encodable {
            enum Key: CodingKey { case ok, other }
            func encode(to encoder: Encoder) throws {
                var box = encoder.container(keyedBy: Key.self)
                try box.encode(true, forKey: .ok)
                var values = box.nestedUnkeyedContainer(forKey: .other)
                try values.encode("must not disappear")
            }
        }
        XCTAssertThrowsError(try PageResponseJSON().encode(Nested()))
    }
}
