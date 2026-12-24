import Foundation
import XCTest
@testable import BarenCore

final class RGBPNGTests: XCTestCase {
    // Independently encoded zlib streams. The small RGB tile uses the
    // five filters in order, with its stream split into five-byte chunks.
    private let pixel = "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAIAAACQd1PeAAAAD0lEQVR4AQEEAPv/AAECAwAOAActojPsAAAAAElFTkSuQmCC"
    private let tile = "iVBORw0KGgoAAAANSUhEUgAAAAIAAAAFCAIAAADg0arLAAAABUlEQVR4AWNg4LL0aQQAAAAFSURBVJVSN3FkabEoYwAAAAVJREFUDE3KV1d8zyh6AAAABUlEQVRXZwoFA4mnpYEAAAAFSURBVOZVG7fbvT3rlAAAAAVJREFU7dvHAmJo94YMAAAABUlEQVSrqwMAkVRfdMEAAAADSURBVDAJ1fraNiAAAAAASUVORK5CYII="
    private let black = "iVBORw0KGgoAAAANSUhEUgAAAMAAAABICAIAAAAvXW3lAAAAPklEQVR4nO3BAQ0AAADCoPdP7ewBFAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA3okgAAQui7tsAAAAASUVORK5CYII="

    private func bytes(_ s: String) throws -> [UInt8] {
        Array(try XCTUnwrap(Data(base64Encoded: s)))
    }

    func testEditorSharesOnlyEmittedBytesAndRechecksTheWholePNG() throws {
        // Two tiny generated RGB profiles differ only in their PNG keyword and CRC.
        let a = try bytes("AAAAW2lDQ1BEZW1vQQAAeJxjYGD4wQAETECcm1dSFOTupBARGaXAgAQSk4sLGGgH2MtLCkqA9A0gFikCWg5jpyOxk5DYRSFBzkD6DRDzpCOxk5DY6H4AgeTSojIYGwAceBo0lFDKSQ==")
        let b = try bytes("AAAAW2lDQ1BEZW1vQgAAeJxjYGD4wQAETECcm1dSFOTupBARGaXAgAQSk4sLGGgH2MtLCkqA9A0gFikCWg5jpyOxk5DYRSFBzkD6DRDzpCOxk5DY6H4AgeTSojIYGwAceBo0uSaIlA==")
        let text: [UInt8] = [0, 0, 16, 2, 116, 69, 88, 116, 116, 0]
            + Array(repeating: 88, count: 4096) + [38, 150, 12, 138]
        let rgb = try bytes(pixel)
        func png(_ profile: [UInt8]) -> Data {
            var bytes = Array(rgb.prefix(33))
            bytes += profile
            bytes += text
            bytes += rgb.dropFirst(33)
            return Data(bytes)
        }
        let probes = (0..<8).map { #"\IfFileExists{f\#($0).tex}{}{}"# }.joined()
        let draw = #"\noindent\pdfximage{plot.png}\pdfrefximage\pdflastximage"#
        var files = Dictionary(uniqueKeysWithValues: (0..<8).map {
            ("f\($0).tex", String(repeating: "x", count: ProjectInputs.fileLimit - 256))
        })
        files["main.tex"] = probes + draw
        var cache = BarenCompilationCache()
        func check(_ data: Data, _ reuse: Bool, origin: String? = "A") throws {
            let output = try cache.compileProject(entry: "main.tex", files: files,
                                                  byteFiles: ["plot.png": data],
                                                  origins: origin.map { ["plot.png": $0] } ?? [:],
                                                  engineProfile: .pdfTeX)
            XCTAssertEqual(cache.reusedLastCompilation, reuse)
            XCTAssertEqual(output.document.rasterImages?.values.first?.png, png([]))
        }
        try check(png(a), false)
        try check(png(a), true)
        try check(png(b), false)
        try check(png(b), true)
        try check(png(b), false, origin: "B")
        // Without metadata the project uses its plain memory representation.
        try check(png(b), false, origin: nil)
        try check(png(b), true, origin: nil)
        try check(png([]), false)
        try check(png([]), true)
        var bad = png([])
        bad[100] ^= 1
        XCTAssertThrowsError(try check(bad, false))
        XCTAssertThrowsError(try cache.compileProject(entry: "main.tex", files: files,
                                                      byteFiles: [:], engineProfile: .pdfTeX))

        // Both a project-only and a normal lookup must keep their own
        // spelling and resolution. Both can share one placement payload.
        files["main.tex"] = probes + #"\IfFileExists{./plot.png}{}{}"# + draw
        try check(png(a), false)
        try check(png(a), true)
        try check(png(b), false)

        // A scanned image without a placement is absent from the published
        // document. Its bytes would put this trace over the cache limit.
        files["main.tex"] = probes + #"\pdfximage{plot.png}X"#
        for _ in 0..<2 {
            let output = try cache.compileProject(entry: "main.tex", files: files,
                                                  byteFiles: ["plot.png": png(a)], engineProfile: .pdfTeX)
            XCTAssertNil(output.document.rasterImages)
            XCTAssertFalse(cache.reusedLastCompilation)
        }

        // A placement in a previous pass cannot pay for an input in
        // the editor trace after the placement disappears.
        files["main.tex"] = #"\documentclass{baren}\begin{document}\makeatletter"# + probes
            + #"\ifcsname r@here\endcsname\else "# + draw + #"\fi X\pageref{here}\label{here}\end{document}"#
        for _ in 0..<2 {
            let output = try cache.compileProject(entry: "main.tex", files: files,
                                                  byteFiles: ["plot.png": png(a)], engineProfile: .pdfTeX)
            XCTAssertGreaterThan(output.auxiliary.passes, 1)
            XCTAssertNil(output.document.rasterImages)
            XCTAssertFalse(cache.reusedLastCompilation)
        }
    }

    func testSharedRasterComparesBothSidesOfOmittedBytesFromASlice() throws {
        let original = Data([0, 1, 2, 3, 4, 5]).dropFirst()
        let display = Data([6, 1, 4, 5]).dropFirst()
        let shared = try XCTUnwrap(SharedRasterInput(source: original, display: display, profile: 1..<3))
        XCTAssertTrue(shared.matches(.bytes(original)))
        XCTAssertFalse(shared.matches(.text("12345")))
        XCTAssertFalse(shared.matches(.bytes(original.dropLast())))
        for i in original.indices {
            var changed = original
            changed[i] ^= 1
            XCTAssertFalse(shared.matches(.bytes(changed)))
        }
        XCTAssertNil(SharedRasterInput(source: original, display: display, profile: 2..<4))
        XCTAssertNil(SharedRasterInput(source: original, display: display, profile: nil))
    }

    func testProjectRevalidatesNewImagesAndRenumbersObjectsAfterAuxiliaryInput() throws {
        try compareImagePasses(adding: true)
        try compareImagePasses(adding: false)
    }

    private func compareImagePasses(adding: Bool) throws {
        let branch = adding ? "" : #"\else"#
        let source = #"""
        \documentclass{baren}\pagestyle{empty}
        \begin{document}\makeatletter
        \def\draw#1{\pdfximage{#1}\typeout{IMAGE=\the\pdflastximage}\pdfrefximage\pdflastximage}
        \noindent\draw{a.png}\draw{plot.pdf}%
        \ifcsname r@here\endcsname\#(branch)\draw{b.png}\fi
        \draw{a.png}\draw{plot.pdf}\pageref{here}\label{here}
        \end{document}
        """#
        let project = try ProjectInputs(files: ["main.tex": source], byteFiles: [
            "a.png": Data(try bytes(pixel)), "b.png": Data(try bytes(tile)),
            "plot.pdf": Data(VectorPDFFixture.page())
        ])
        let cold = try Baren.compileProject(entry: "main.tex", project: project, maxPasses: 5,
                                            reuseImageValidation: false, engineProfile: .pdfTeX)
        let reused = try Baren.compileProject(entry: "main.tex", project: project, maxPasses: 5,
                                              engineProfile: .pdfTeX)
        XCTAssertEqual(cold.work.reusedRasters, 0)
        XCTAssertEqual(cold.work.reusedFigures, 0)
        XCTAssertGreaterThan(reused.work.reusedRasters, 0)
        XCTAssertGreaterThan(reused.work.reusedFigures, 0)
        XCTAssertEqual(reused.output.auxiliary.status, .stable)
        XCTAssertGreaterThan(reused.output.auxiliary.passes, 1)
        let doc = reused.output.document
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("IMAGE=") }, (1...(adding ? 5 : 4)).map { "IMAGE=\($0)" })
        XCTAssertEqual(doc.rasterImages?.count, adding ? 2 : 1)
        XCTAssertEqual(doc.pages.first?.paths?.count, 2)
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        XCTAssertEqual(try encoder.encode(doc), try encoder.encode(cold.output.document))
        XCTAssertEqual(try encoder.encode(reused.output.auxiliary), try encoder.encode(cold.output.auxiliary))
    }

    func testPassReuseCopiesOnlyValidationAndChecksTheCurrentBudget() throws {
        let a = Data(try bytes(pixel))
        var first = PDFImageStore()
        let original = try first.raster(a, id: 5)
        XCTAssertEqual(original.id, 5)
        XCTAssertEqual(first.validatedScanlineBytes, 4)
        var next = first.nextPass()
        XCTAssertEqual(next.validatedScanlineBytes, 0)
        XCTAssertTrue(next.assets.isEmpty)
        // Same file with another base offset and a new object number.
        let sliced = (Data([0]) + a).dropFirst()
        XCTAssertEqual(try next.raster(sliced, id: 3).id, 3)
        XCTAssertEqual(try next.raster(a, id: 4).id, 3)
        XCTAssertEqual(next.reusedRasters, 1)
        XCTAssertEqual(next.validatedScanlineBytes, 4)
        XCTAssertEqual(next.assets[3]?.png, a)
        XCTAssertNil(next.assets[4])
        XCTAssertNil(next.assets[5])

        var changed = first.nextPass()
        var bad = a
        bad[bad.count - 1] ^= 1
        XCTAssertThrowsError(try changed.raster(bad, id: 1))
        XCTAssertEqual(changed.validatedScanlineBytes, 0)
        XCTAssertTrue(changed.assets.isEmpty)
        _ = try changed.raster(a, id: 2)
        XCTAssertEqual(changed.reusedRasters, 0)

        var limited = first.nextPass()
        limited.validatedScanlineBytes = PDFImageStore.validationLimit - 3
        XCTAssertThrowsError(try limited.raster(a, id: 3))
        XCTAssertTrue(limited.assets.isEmpty)
        XCTAssertEqual(limited.reusedRasters, 0)
        XCTAssertEqual(limited.validatedScanlineBytes, PDFImageStore.validationLimit - 3)
        var exact = first.nextPass()
        exact.validatedScanlineBytes = PDFImageStore.validationLimit - 4
        _ = try exact.raster(a, id: 7)
        XCTAssertEqual(exact.reusedRasters, 1)
        XCTAssertEqual(exact.validatedScanlineBytes, PDFImageStore.validationLimit)
    }

    func testInflateUpperBoundDoesNotWeakenExactScanlineChecks() throws {
        let compressed = try bytes("eJxzdHJ2AQACmAEL")
        for limit in [4, 5, 16_384] {
            var stream = try PNGInflate(compressed)
            XCTAssertEqual(try stream.decode(upTo: limit), Array("ABCD".utf8))
        }
        for limit in [0, 3, ProjectInputs.jobLimit + 1] {
            var stream = try PNGInflate(compressed)
            XCTAssertThrowsError(try stream.decode(upTo: limit))
        }
        var strict = try PNGInflate(compressed)
        XCTAssertThrowsError(try strict.decode(expected: 5))
        var trailing = try PNGInflate(compressed + [0])
        XCTAssertThrowsError(try trailing.decode(upTo: 32))
        var corrupt = try PNGInflate(Array(compressed.dropLast()) + [0])
        XCTAssertThrowsError(try corrupt.decode(upTo: 32))
    }

    func testStoredFixedAndDynamicStreamsAndAllRowFilters() throws {
        let one = try RGBPNG(bytes(pixel))
        XCTAssertEqual(one.pixels, [1, 2, 3])
        XCTAssertEqual(one.metrics.width, 1)
        XCTAssertEqual(one.metrics.height, 1)
        let test = try RGBPNG(bytes(tile))
        XCTAssertEqual(test.pixels, (0..<30).map { UInt8(truncatingIfNeeded: $0 * 13 + ($0 / 6) * 7) })
        XCTAssertEqual(test.scanlineBytes, 35)
        let image = try RGBPNG(bytes(black))
        XCTAssertEqual(image.pixels, [UInt8](repeating: 0, count: 192 * 72 * 3))
        XCTAssertEqual(image.scanlineBytes, 41544)
        for fixture in [pixel, tile, black] {
            let data = try bytes(fixture)
            let decoded = try RGBPNG(data)
            let checked = try RGBPNG.validate(data, remaining: decoded.scanlineBytes)
            XCTAssertEqual(checked.scanlineBytes, decoded.scanlineBytes)
            XCTAssertEqual(checked.metrics.width, decoded.metrics.width)
            XCTAssertEqual(checked.metrics.height, decoded.metrics.height)
            XCTAssertThrowsError(try RGBPNG.validate(data, remaining: decoded.scanlineBytes - 1))
        }
    }

    func testBackgroundAndExifDimensionsKeepSamplesAndRejectAmbiguousMetadata() throws {
        let image = try bytes(black)
        let background = try bytes("AAAABmJLR0QA/wD/AP+gvaeT")
        let big = try bytes("AAAAOGVYSWZNTQAqAAAACAABh2kABAAAAAEAAAAaAAAAAAACoAIABAAAAAEAAADAoAMABAAAAAEAAABIAAAAAO9l4KM=")
        let little = try bytes("AAAAOGVYSWZJSSoACAAAAAEAaYcEAAEAAAAaAAAAAAAAAAIAAqAEAAEAAADAAAAAA6AEAAEAAABIAAAAAAAAAJgiTtQ=")
        func insert(_ first: [UInt8], afterData last: [UInt8] = []) -> [UInt8] {
            var result = image
            result.insert(contentsOf: last, at: result.count - 12)
            result.insert(contentsOf: first, at: 33)
            return result
        }
        let pixels = try RGBPNG(image).pixels
        for valid in [insert(background), insert(big), insert(background + little), insert(background, afterData: big)] {
            XCTAssertEqual(try RGBPNG(valid).pixels, pixels)
            let metrics = try RGBPNG.validate(valid, remaining: 41544).metrics
            XCTAssertEqual(metrics.width, 192)
            XCTAssertEqual(metrics.height, 72)
            XCTAssertThrowsError(try RGBPNG.validate(valid, remaining: 41543))
        }

        // Independently checksummed examples: out-of-range background, missing
        // channels, mismatched width, orientation, bad offset and trailing bytes.
        let invalid = [
            "AAAABmJLR0QAAQEAAAPllqQQ", "AAAAAWJLR0Qx2dsdcg==",
            "AAAAOGVYSWZNTQAqAAAACAABh2kABAAAAAEAAAAaAAAAAAACoAIABAAAAAEAAAC/oAMABAAAAAEAAABIAAAAAE1THQU=",
            "AAAAOGVYSWZNTQAqAAAACAABh2kABAAAAAEAAAAaAAAAAAACARIAAwAAAAEABgAAoAMABAAAAAEAAABIAAAAAOijwmw=",
            "AAAAOGVYSWZNTQAqAAAACAABh2kABAAAAAEAAAAbAAAAAAACoAIABAAAAAEAAADAoAMABAAAAAEAAABIAAAAACD792s=",
            "AAAAOmVYSWZNTQAqAAAACAABh2kABAAAAAEAAAAaAAAAAAACoAIABAAAAAEAAADAoAMABAAAAAEAAABIAAAAAAAAZPnwyA==",
            "AAAAOGVYSWZJSSoACAAAAAEAaYcEAAEAAAAaAAAAAAAAAAIAAqAEAAEAAADAAAAAA6AEAAEAAABHAAAAAAAAAEECXHg="
        ]
        let rejected = try invalid.map { insert(try bytes($0)) } + [
            insert(background + background), insert([], afterData: background),
            insert(big + little), insert(little, afterData: big)
        ]
        for input in rejected {
            XCTAssertThrowsError(try RGBPNG(input)) {
                let error = String(describing: $0)
                XCTAssertTrue(error.contains("PNG background") || error.contains("PNG Exif"), error)
            }
            XCTAssertThrowsError(try RGBPNG.validate(input, remaining: 41544))
        }
    }

    func testSRGBRequiresOneValidRenderingIntentBeforeData() throws {
        // Complete, independently checksummed PNG chunks for intents 0...3.
        let intents = ["AAAAAXNSR0IArs4c6Q==", "AAAAAXNSR0IB2cksfw==",
                       "AAAAAXNSR0ICQMB9xQ==", "AAAAAXNSR0IDN8dNUw=="]
        let source = try bytes(pixel)
        for intent in intents {
            var data = source
            data.insert(contentsOf: try bytes(intent), at: 33)
            XCTAssertEqual(try RGBPNG(data).pixels, [1, 2, 3])
            XCTAssertEqual(try RGBPNG.validate(data, remaining: 4).scanlineBytes, 4)
        }

        let good = try bytes(intents[0])
        var badCRC = good
        badCRC[badCRC.count - 1] ^= 1
        for (chunk, at) in [(try bytes("AAAAAXNSR0IEqaPY8A=="), 33), // intent 4
                            (try bytes("AAAAAHNSR0IQHNPO"), 33),     // empty
                            (try bytes("AAAAAnNSR0IAAAt6e00="), 33), // two bytes
                            (good + good, 33), (badCRC, 33), (good, source.count - 12)] {
            var data = source
            data.insert(contentsOf: chunk, at: at)
            let failure = chunk == badCRC ? "Invalid PNG chunk checksum" : "Invalid PNG sRGB rendering intent"
            XCTAssertThrowsError(try RGBPNG(data)) { XCTAssertTrue(String(describing: $0).contains(failure), "\($0)") }
            XCTAssertThrowsError(try RGBPNG.validate(data, remaining: 4)) {
                XCTAssertTrue(String(describing: $0).contains(failure), "\($0)")
            }
        }
    }

    func testRGBMetadataKeepsPixelsAndScanlineBudget() throws {
        // Complete chunks with CRCs calculated independently using zlib.
        let srgb = try bytes("AAAAAXNSR0IArs4c6Q=="), gamma = try bytes("AAAABGdBTUEAALGPC/xhBQ==")
        let time = try bytes("AAAAB3RJTUUH0AIdFzs8DO1M5w=="), text = try bytes("AAAAC3RFWHRDcmVhdG9yAERvY35VrSg=")
        let original = try bytes(pixel)
        for prefix in [gamma + srgb, srgb + gamma, time, text, text + text,
                       try bytes("AAAAAnRFWHShAFs/UyQ="),
                       try bytes("AAAAAnRFWHRjAKLz5ug="), try bytes("AAAAVHRFWHRBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBAHRleHRdi6XE"), try bytes("AAAACnRFWHRD6SB0ZXN0AMAK3SZ6sg==")] {
            var image = original
            image.insert(contentsOf: prefix, at: 33)
            image.insert(contentsOf: text, at: image.count - 12)
            XCTAssertEqual(try RGBPNG(image).pixels, [1, 2, 3])
            XCTAssertEqual(try RGBPNG.validate(image, remaining: 4).scanlineBytes, 4)
            XCTAssertThrowsError(try RGBPNG.validate(image, remaining: 3))
        }
        var afterData = original
        afterData.insert(contentsOf: time + text, at: afterData.count - 12)
        XCTAssertEqual(try RGBPNG(afterData).pixels, [1, 2, 3])
    }

    func testMetadataRejectsAmbiguousColorTimeTextAndSplitData() throws {
        let original = try bytes(pixel)
        let srgb = try bytes("AAAAAXNSR0IArs4c6Q=="), gamma = try bytes("AAAABGdBTUEAALGPC/xhBQ==")
        let time = try bytes("AAAAB3RJTUUH0AIdFzs8DO1M5w=="), text = try bytes("AAAAC3RFWHRDcmVhdG9yAERvY35VrSg=")
        func reject(_ chunk: [UInt8], _ reason: String, in data: [UInt8], at index: Int = 33) {
            var image = data
            image.insert(contentsOf: chunk, at: index)
            XCTAssertThrowsError(try RGBPNG(image)) { XCTAssertTrue(String(describing: $0).contains(reason), "\($0)") }
            XCTAssertThrowsError(try RGBPNG.validate(image, remaining: 128)) {
                XCTAssertTrue(String(describing: $0).contains(reason), "\($0)")
            }
        }
        reject(gamma, "gamma without sRGB", in: original)
        reject(srgb + gamma + gamma, "Unsupported PNG gamma", in: original)
        reject(gamma, "Unsupported PNG gamma", in: original, at: original.count - 12)
        for code in ["AAAAAWdBTUEBKL8zWQ==", "AAAABGdBTUEAALGOfPtRkw==", "AAAABGdBTUEAAAAAiyVgTQ==",
                     "AAAABGdBTUEAALGQhvRs8A=="] {
            reject(srgb + (try bytes(code)), "Unsupported PNG gamma", in: original)
        }
        reject(time + time, "Invalid PNG modification time", in: original)
        for code in ["AAAAB3RJTUUHbAIdFzs8YeWf6Q==", "AAAAB3RJTUUH0A0dFzs8jr3bNg==", "AAAAB3RJTUUH0AIAFzs8rp7DpQ==",
                     "AAAAB3RJTUUH0AIdGDs8B7EL2g==", "AAAAB3RJTUUH0AIdFzw8Q6zaIA==", "AAAAB3RJTUUH0AIdFzs9e+p8cQ==",
                     "AAAAAXRJTUUA2SADdg==", "AAAAB3RJTUUH0AAdFzs8di0fhw=="] {
            reject(try bytes(code), "Invalid PNG modification time", in: original)
        }
        for code in ["AAAAAXRFWHRrlSZiNw==", "AAAABHRFWHQAYWJjfeFOmA==", "AAAABXRFWHQgYmFkALLYvcE=",
                     "AAAABXRFWHRiYWQgABCAUew=", "AAAABXRFWHRhICBiAMFUHP8=", "AAAABHRFWHRhAGIAY9VPCw==",
                     "AAAAUXRFWHRhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYQDaT83q", "AAAAAnRFWHSgAEIkYmU=", "AAAAAnRFWHR/AESEu7U=",
                     "AAAAAnRFWHQKABbMNgY="] {
            reject(try bytes(code), "Invalid PNG text", in: original)
        }
        for var chunk in [text, time, gamma] {
            chunk[chunk.count - 1] ^= 1
            reject(chunk, "Invalid PNG chunk checksum", in: original)
        }
        for chunk in [text, time] {
            reject(chunk, "Nonconsecutive PNG data chunks", in: try bytes(tile), at: 50)
        }
    }

    func testRGBAFiltersPreserveUnassociatedAlphaAndAllFourChannels() throws {
        // Three pixels per row, with each filter 0...4 applied once.
        let data = try bytes("iVBORw0KGgoAAAANSUhEUgAAAAMAAAAFCAYAAACAcVaiAAAALklEQVR4nGNgkLUKL5m47vQLViV7xuSGubtKoIApGQkwH7uaXJQDAW9YYKIgZQBBqxo7wyzW2wAAAABJRU5ErkJggg==")
        let image = try RGBPNG(data, remaining: 65)
        XCTAssertTrue(image.metrics.hasAlpha)
        XCTAssertTrue(try RGBPNG.validate(data, remaining: 65).metrics.hasAlpha)
        XCTAssertFalse(try RGBPNG(bytes(pixel)).metrics.hasAlpha)
        XCTAssertEqual(image.scanlineBytes, 65)
        XCTAssertEqual(image.pixels, (0..<60).map { UInt8(truncatingIfNeeded: $0 * 29 + ($0 / 12) * 7) })
        XCTAssertThrowsError(try RGBPNG(data, remaining: 64))
        XCTAssertThrowsError(try RGBPNG(data, remaining: .min))
        var rgba = try bytes("iVBORw0KGgoAAAANSUhEUgAAAAMAAAABCAYAAAAb4BS0AAAAFklEQVR4nGMQWXDpv9uCSw0VCy4xAAAsaAao8fEgZQAAAABJRU5ErkJggg==")
        let alpha = try RGBPNG(rgba)
        rgba.insert(contentsOf: try bytes("AAAABmJLR0QA/wD/AP+gvaeT"), at: 33)
        XCTAssertEqual(try RGBPNG(rgba).pixels, alpha.pixels)
        XCTAssertTrue(try RGBPNG.validate(rgba, remaining: 13).metrics.hasAlpha)
        XCTAssertEqual(alpha.pixels, [20,160,210,255, 70,160,210,128, 120,160,210,0])
    }

    func testInvalidRGBAStreamsAndOtherColorTypesStop() throws {
        for fixture in [
            "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADElEQVR4nGNgZGIGAAAOAAfXb+R4AAAAAElFTkSuQmCC", // one missing sample
            "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADklEQVR4nGNgZGJmYQUAACkAEDzro7kAAAAASUVORK5CYII=", // one extra sample
            "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR4nGNlZGJmAQAAMgAQvw7tDQAAAABJRU5ErkJggg==", // invalid filter
            "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR4nGNgZAIAAAcABHZJ4ygAAAAASUVORK5CYII=", // grayscale and alpha
            "iVBORw0KGgoAAAANSUhEUgAgAAAAAAABCAYAAADo5nRPAAAADUlEQVR4nGNgZGJmAQAAGQAL51pGpAAAAABJRU5ErkJggg==" // RGBA stride exceeds job limit
        ] {
            let data = try bytes(fixture)
            XCTAssertThrowsError(try RGBPNG(data))
            XCTAssertThrowsError(try RGBPNG.validate(data, remaining: PDFImageStore.validationLimit))
        }
    }

    func testNaturalGeometryAndIndependentAxisDensities() throws {
        func check(_ chunk: String, _ fallback: Int64, _ width: Int64, _ height: Int64,
                   file: StaticString = #filePath, line: UInt = #line) throws {
            var data = try bytes(black)
            data.insert(contentsOf: try bytes(chunk), at: 33)
            let image = try RGBPNG(data)
            let size = try image.metrics.dimensions(fallbackDPI: fallback)
            XCTAssertEqual(size.width, width, file: file, line: line)
            XCTAssertEqual(size.height, height, file: file, line: line)
        }
        try check("", 72, 12630098, 4736287)
        try check("", 0, 12630098, 4736287)
        try check("", 96, 9472573, 3552215)
        try check("AAAACXBIWXMAAA7EAAAdhwFQHw/0", 150, 9472573, 1776108)  // 3780 and 7559 per metre
        try check("AAAACXBIWXMAAA7XAAAO2AH2HiNz", 150, 9472573, 3515594)  // 3799 and 3800 per metre
        try check("AAAACXBIWXMAAAAAAAAAAAHqZRak", 72, 12630098, 4736287)
        try check("AAAACXBIWXMAAAABAAAAAgBkCJcV", 72, 12630098, 4736287)
        try check("", -1, 12630098, 4736287)
        try check("", 400000, 13876, 5204)
        try check("AAAACXBIWXMAAAAAAAAOxAFPbSnk", 101, 9003634, 3376363)
        try check("AAAACXBIWXMAAAABAAAAAQE4IvRA", 101, 9003634, 3376363)
        try check("AAAACXBIWXMALcbAAAAOxAGTO+pm", 90, 10104078, 3789029)
        try check("AAAACXBIWXMAAA7EAAAdhwFQHw/0", -1, 9472573, 1776108)
    }

    func testChunkStructureChecksumsAndLengths() throws {
        let data = try bytes(pixel)
        for length in data.indices {
            XCTAssertThrowsError(try RGBPNG(Array(data.prefix(length))), "prefix length " + String(length))
        }
        for index in data.indices {
            var corrupt = data
            corrupt[index] ^= 1
            XCTAssertThrowsError(try RGBPNG(corrupt), "byte " + String(index))
            XCTAssertThrowsError(try RGBPNG.validate(corrupt, remaining: .max), "byte " + String(index))
        }
        let header = Array(data[8..<33])
        XCTAssertThrowsError(try RGBPNG(data + [0]))
        XCTAssertThrowsError(try RGBPNG(Array(data.prefix(33)) + header + Array(data.dropFirst(33))))
        XCTAssertThrowsError(try RGBPNG(Array(data.prefix(33)) + Array(data.suffix(12))))
        let density = try bytes("AAAACXBIWXMAAA7EAAAdhwFQHw/0")
        XCTAssertThrowsError(try RGBPNG(Array(data.dropLast(12)) + density + Array(data.suffix(12))))
        var duplicate = data
        duplicate.insert(contentsOf: density + density, at: 33)
        XCTAssertThrowsError(try RGBPNG(duplicate))
    }

    func testMalformedAndUnsupportedPNGHaveValidChunkChecksums() throws {
        for (fixture, message) in [
            ("iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAIAAACQd1PeAAAADElEQVR4nGNlZGIGAAAiAAw7fcc7AAAAAElFTkSuQmCC", "Invalid PNG scanline filter"),
            ("iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAIAAACQd1PeAAAADklEQVR4nGNgZGJmAGIAADQADXMjh/AAAAAASUVORK5CYII=", "Invalid or oversized PNG block"),
            ("iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAIAAAHncGNIAAAADElEQVR4nGNgZGIGAAAOAAfXb+R4AAAAAElFTkSuQmCC", "non-interlaced 8-bit RGB"),
            ("iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAIAAACQd1PeAAAABnRSTlMAAAAAAABupgeRAAAADElEQVR4nGNgZGIGAAAOAAfXb+R4AAAAAElFTkSuQmCC", "Unsupported PNG chunk"),
            ("iVBORw0KGgoAAAANSUhEUn////8AAAACCAIAAACpwNYkAAAADElEQVR4nGNgZGIGAAAOAAfXb+R4AAAAAElFTkSuQmCC", "Invalid or oversized PNG dimensions"),
            ("iVBORw0KGgoAAAANSUhEUgAAAAP/////CAIAAABGKLsXAAAADElEQVR4nGNgZGIGAAAOAAfXb+R4AAAAAElFTkSuQmCC", "Invalid or oversized PNG dimensions")
        ] {
            XCTAssertThrowsError(try RGBPNG(bytes(fixture))) {
                XCTAssertTrue(String(describing: $0).contains(message), String(describing: $0))
            }
        }
        XCTAssertThrowsError(try RGBPNG(bytes(black), remaining: 41543))
        XCTAssertNoThrow(try RGBPNG(bytes(black), remaining: 41544))
    }

    func testValidationWrapsItsHistoryWithoutLosingFiltersLengthOrChecksum() throws {
        // zlib: 65 rows each consisting of a zero and 1023 bytes of 0xff.
        // Long overlapping copies wrap twice. Exercise the largest Adler sums.
        let compressed = try bytes("eJzt0zEBAAAIgDD7l9YYHmwJeJgFquY7AHjjf+jyP3T5H7r8D13+hy7/Q5f/ocv/0OV/6PI/dPkfuvwPXf6HLv9Dl/+hy//Q5X/o8j90+R+6/A9d/ocu/0OX/6HL/9Dlf+jyP3T5H7r8D13+hy7/Q5f/ocv/0OV/6PI/dPkfuvwPXf6HLv9Dl/+hy//Q5X/o8j90+R+6/A9d/ocu/0OX/6HL/9Dlf+jyP3T5H7r8D13+hy7/Q5f/ocv/0OV/6PI/dPkfuvwPXf6HLv9Dl/+h6wBH5cpg")
        func validate(_ data: [UInt8], rows: Int = 65, stride: Int = 1024) throws {
            var stream = try PNGInflate(data)
            try stream.validate(expected: rows * stride, rowBytes: stride)
        }
        try validate(compressed)
        XCTAssertThrowsError(try validate(compressed, rows: 64))
        XCTAssertThrowsError(try validate(compressed, rows: 66))
        XCTAssertThrowsError(try validate(compressed, rows: 130, stride: 512)) {
            XCTAssertTrue(String(describing: $0).contains("filter"))
        }
        var corrupt = compressed
        corrupt[corrupt.count - 1] ^= 1
        XCTAssertThrowsError(try validate(corrupt)) {
            XCTAssertTrue(String(describing: $0).contains("checksum"))
        }
        XCTAssertThrowsError(try validate(compressed + [0]))
    }

    func testRestrictedWindowAndReservedHuffmanSymbols() throws {
        // Fixed block: 'A', 256 copies at distance 1, three at distance
        // 257. Reducing CINFO to zero makes only the last match invalid.
        var normal = try PNGInflate([120, 156, 115, 28, 233, 0, 24, 0, 0, 169, 253, 66, 5])
        XCTAssertEqual(try normal.decode(expected: 260), [UInt8](repeating: 65, count: 260))
        var small = try PNGInflate([8, 29, 115, 28, 233, 0, 24, 0, 0, 169, 253, 66, 5])
        XCTAssertThrowsError(try small.decode(expected: 260)) {
            XCTAssertTrue(String(describing: $0).contains("back-reference"))
        }
        let blocks: [([UInt8], String)] = [
            ([27, 3], "Invalid or oversized PNG block"),
            ([27, 7], "Invalid or oversized PNG block"),
            ([115, 4, 62], "Invalid PNG distance code"),
            ([115, 4, 126], "Invalid PNG distance code"),
            ([245, 0, 0], "Invalid PNG Huffman alphabet size"),
            ([5, 0, 2, 36], "Invalid PNG code length repeat"),
            ([5, 0, 128, 228, 255, 31], "Excess PNG code lengths"),
            ([5, 0, 128, 228, 127, 27], "Missing PNG end-of-block code"),
            ([5, 0, 0, 9, 0], "Incomplete PNG Huffman table")
        ]
        for (block, message) in blocks {
            var stream = try PNGInflate([120, 156] + block + [0, 0, 0, 1])
            XCTAssertThrowsError(try stream.decode(expected: 260)) {
                XCTAssertTrue(String(describing: $0).contains(message), String(describing: $0))
            }
        }
    }

    func testHuffmanCodesOfEveryLengthAndTruncatedTails() throws {
        var packed: [UInt8] = [], used = 0
        func put(_ value: Int, _ count: Int) {
            for bit in 0..<count {
                if used.isMultiple(of: 8) { packed.append(0) }
                if value >> bit & 1 != 0 { packed[used / 8] |= 1 << (used % 8) }
                used += 1
            }
        }
        // Canonical codes, sent from the most significant bit.
        func table(_ widths: [Int]) -> [Int: (code: Int, width: Int)] {
            var result: [Int: (code: Int, width: Int)] = [:], code = 0
            for width in 1...15 {
                code <<= 1
                for symbol in widths.indices where widths[symbol] == width {
                    result[symbol] = (code, width)
                    code += 1
                }
            }
            return result
        }
        func send(_ symbol: Int, _ codes: [Int: (code: Int, width: Int)]) throws {
            let (code, width) = try XCTUnwrap(codes[symbol])
            for bit in (0..<width).reversed() { put(code >> bit & 1, 1) }
        }
        // One dynamic block. Bytes 0...14 have codes of 1...15 bits, and the
        // end-of-block code also has 15.
        put(1, 1); put(2, 2); put(0, 5); put(0, 5); put(15, 4)
        let widths = (0..<19).map { $0 < 13 ? 4 : 5 }
        for symbol in [16, 17, 18, 0, 8, 7, 9, 6, 10, 5, 11, 4, 12, 3, 13, 2, 14, 1, 15] { put(widths[symbol], 3) }
        let lengths = table(widths)
        for width in 1...15 { try send(width, lengths) }
        try send(18, lengths); put(127, 7)
        try send(18, lengths); put(92, 7)
        try send(15, lengths)
        try send(0, lengths)
        let codes = table(Array(1...15) + [Int](repeating: 0, count: 241) + [15])
        let expected = (0..<600).map { UInt8($0 * 7 % 15) } + [14, 0, 13, 8, 9, 0]
        for value in expected { try send(Int(value), codes) }
        try send(256, codes)
        var low = 1, high = 0
        for value in expected { low = (low + Int(value)) % 65521; high = (high + low) % 65521 }
        let checksum = [high >> 8, high & 255, low >> 8, low & 255].map { UInt8($0) }

        var stream = try PNGInflate([120, 156] + packed + checksum)
        XCTAssertEqual(try stream.decode(expected: expected.count), expected)
        for count in stride(from: 5, to: packed.count, by: 1) {
            var short = try PNGInflate([120, 156] + packed.prefix(count) + checksum)
            XCTAssertThrowsError(try short.decode(expected: expected.count), "\(count) bytes") {
                XCTAssertTrue(String(describing: $0).contains("Truncated PNG compressed data"), String(describing: $0))
            }
        }
    }

    func testInflateChecksTheEnclosingDeadline() throws {
        var stream = try PNGInflate([120, 156, 115, 28, 233, 0, 24, 0, 0, 169, 253, 66, 5])
        XCTAssertThrowsError(try Baren.withTimeLimit(milliseconds: 5) {
            Thread.sleep(forTimeInterval: 0.015)
            _ = try stream.decode(expected: 260)
            XCTFail("The decoder returned after its deadline")
        }) {
            XCTAssertTrue(String(describing: $0).contains("time limit exceeded"))
        }
    }

    func testZlibChecksEvenWhenContainerIsNotUsed() throws {
        let data = try bytes(pixel)
        let stored = Array(data[41..<(data.count - 16)])
        func decode(_ data: [UInt8], _ size: Int = 4) throws -> [UInt8] {
            var stream = try PNGInflate(data)
            return try stream.decode(expected: size)
        }
        XCTAssertEqual(try decode(stored), [0, 1, 2, 3])
        for index in [0, 1, 3, 5, 7, stored.count - 1] {
            var bytes = stored
            bytes[index] ^= 1
            XCTAssertThrowsError(try decode(bytes))
        }
        XCTAssertThrowsError(try decode(stored + [0]))
        XCTAssertThrowsError(try decode(stored, 3))
        XCTAssertThrowsError(try decode(stored, 5))
        XCTAssertThrowsError(try decode(stored, ProjectInputs.jobLimit + 1))
        // Empty history for a match, reserved block type, overfull table.
        for bytes: [UInt8] in [[3, 2, 0], [7], [5, 0, 146, 4]] {
            XCTAssertThrowsError(try decode([120, 156] + bytes + [0, 0, 0, 1]))
        }
    }
}
