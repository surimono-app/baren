import BarenCore
import Foundation
import ReaderSessionExample
import XCTest

final class ReaderInputSnapshotTests: XCTestCase, @unchecked Sendable {
    private let main = Data(#"\documentclass{baren}\begin{document}\noindent\input{body}\end{document}"#.utf8)
    private let bodyURL = URL(fileURLWithPath: "/approved/body.tex")

    func testMappedInputsAreOwnedByTheSnapshotAndQueuedRequest() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        try Data(repeating: 65, count: 524_288).write(to: url)
        let mapped = try Data(contentsOf: url, options: .alwaysMapped)
        let snapshot = try ReaderInputSnapshot(entry: "main.tex", editorData: mapped,
            references: [.init(logicalPath: "body.tex", url: url)], read: { _ in mapped })
        let request = ReaderRequest(entry: "main.tex", files: [:], layout: nil, byteFiles: ["main.tex": mapped])
        let writer = try FileHandle(forUpdating: url)
        try writer.write(contentsOf: Data([66]))
        try writer.close()
        XCTAssertEqual(snapshot.byteFiles["main.tex"]?.first, 65)
        XCTAssertEqual(snapshot.byteFiles["body.tex"]?.first, 65)
        XCTAssertEqual(request.byteFiles["main.tex"]?.first, 65)
        XCTAssertEqual(try Data(contentsOf: url).first, 66)
    }

    func testEditorEntryOverridesDiskAndByteCompanionsRemainUnmodified() async throws {
        let raw = Data("Alpha % ".utf8) + Data([0xFF, 10])
        let snapshot = try ReaderInputSnapshot(entry: "./main.tex", editorData: main,
            entryOrigin: "editor/main.tex", references: [
                .init(logicalPath: "main.tex", url: URL(fileURLWithPath: "/editor/main.tex")),
                .init(logicalPath: "body.tex", url: bodyURL, origin: "approved/body.tex")
            ], read: { reference in
                XCTAssertEqual(reference.logicalPath, "body.tex")
                return raw
            })
        XCTAssertEqual(snapshot.entry, "main.tex")
        XCTAssertEqual(snapshot.byteFiles["main.tex"], main)
        XCTAssertEqual(snapshot.byteFiles["body.tex"], raw)
        let result = try await ReaderDocumentSession().compile(snapshot.request(layout: nil))
        XCTAssertEqual(result.output.document.pages.flatMap(\.runs).filter { $0.role == "body" }.map(\.text).joined(), "Alpha")
        XCTAssertEqual(snapshot.origins["body.tex"], "approved/body.tex")
        XCTAssertTrue(result.output.document.inputs.contains("body.tex"))
    }

    func testInvalidManifestIsRejectedBeforeReadingAnyFile() throws {
        let invalid: [[ReaderFileReference]] = [
            [.init(logicalPath: "body.tex", url: bodyURL), .init(logicalPath: "./body.tex", url: bodyURL)],
            [.init(logicalPath: "../secret.tex", url: bodyURL)],
            [.init(logicalPath: "/absolute.tex", url: bodyURL)],
            [.init(logicalPath: "main.tex", url: bodyURL, isDistribution: true)]
        ]
        for references in invalid {
            XCTAssertThrowsError(try ReaderInputSnapshot(entry: "main.tex", editorData: main,
                references: references, read: { _ in XCTFail("Invalid manifest must not trigger I/O"); return Data() }))
        }
    }

    func testFileAndAggregateBoundsApplyBeforeCompilation() throws {
        XCTAssertThrowsError(try ReaderInputSnapshot(entry: "main.tex",
            editorData: Data(repeating: 0, count: ReaderInputSnapshot.maximumFileBytes + 1),
            references: [], read: { _ in Data() }))
        let references = (0..<9).map { ReaderFileReference(logicalPath: "\($0).tex", url: bodyURL) }
        XCTAssertThrowsError(try ReaderInputSnapshot(entry: "main.tex", editorData: main,
            references: references, read: { _ in Data(repeating: 32, count: ReaderInputSnapshot.maximumFileBytes) })) {
            XCTAssertEqual($0 as? ReaderInputSnapshot.SnapshotError, .inputsTooLarge)
        }
        let tooMany = (0..<256).map { ReaderFileReference(logicalPath: "\($0).tex", url: bodyURL) }
        XCTAssertThrowsError(try ReaderInputSnapshot(entry: "main.tex", editorData: main,
            references: tooMany, read: { _ in XCTFail("File count is validated before I/O"); return Data() })) {
            XCTAssertEqual($0 as? ReaderInputSnapshot.SnapshotError, .tooManyFiles)
        }
    }

    func testHostPermissionErrorsAreNotReplacedByEmptyFiles() throws {
        struct AccessDenied: Error {}
        XCTAssertThrowsError(try ReaderInputSnapshot(entry: "main.tex", editorData: main,
            references: [.init(logicalPath: "body.tex", url: bodyURL)], read: { _ in throw AccessDenied() })) {
            XCTAssertTrue($0 is AccessDenied)
        }
    }

    func testByteChangeAndProvenanceChangeInvalidatePublicCache() throws {
        var cache = BarenCompilationCache()
        let first = Data("Alpha % ".utf8) + Data([0xFF, 10])
        let changedComment = Data("Alpha % ".utf8) + Data([0xFE, 10])
        func compile(_ bytes: Data, origin: String) throws -> CompilationOutput {
            try cache.compileProject(entry: "main.tex", files: [:],
                byteFiles: ["main.tex": main, "body.tex": bytes], origins: ["body.tex": origin])
        }
        _ = try compile(first, origin: "one/body.tex")
        _ = try compile(first, origin: "one/body.tex")
        XCTAssertTrue(cache.reusedLastCompilation)
        _ = try compile(changedComment, origin: "one/body.tex")
        XCTAssertFalse(cache.reusedLastCompilation, "Even a byte changed inside a comment invalidates the input snapshot")
        let renamedOrigin = try compile(changedComment, origin: "two/body.tex")
        XCTAssertFalse(cache.reusedLastCompilation)
        // Page IR uses logical paths; provenance remains a separate input label.
        XCTAssertTrue(renamedOrigin.document.inputs.contains("body.tex"))
        _ = try compile(changedComment, origin: "two/body.tex")
        XCTAssertTrue(cache.reusedLastCompilation)
        _ = try compile(changedComment, origin: "\u{00e9}/body.tex")
        _ = try compile(changedComment, origin: "e\u{0301}/body.tex")
        XCTAssertFalse(cache.reusedLastCompilation, "Canonically equivalent origin strings still differ in bytes")
    }

    func testDistributionStatusAndMissingFileAdditionInvalidatePublicCache() throws {
        let source = #"\documentclass{baren}\IfFileExists{shared.tex}{}{}\IfFileExists{./shared.tex}{\def\answer{Local}}{\def\answer{Missing}}\begin{document}\noindent\answer\end{document}"#
        var cache = BarenCompilationCache()
        func compile(_ files: [String: Data], distributed: [String]) throws -> String {
            let result = try cache.compileProject(entry: "main.tex", files: ["main.tex": source],
                byteFiles: files, origins: files.mapValues { _ in "same-label" }, distributionFiles: distributed)
            return result.document.pages.flatMap(\.runs).filter { $0.role == "body" }.map(\.text).joined()
        }
        XCTAssertEqual(try compile([:], distributed: []), "Missing")
        XCTAssertEqual(try compile([:], distributed: []), "Missing")
        XCTAssertTrue(cache.reusedLastCompilation)
        let bytes = ["shared.tex": Data("Content".utf8)]
        XCTAssertEqual(try compile(bytes, distributed: ["shared.tex"]), "Missing")
        XCTAssertFalse(cache.reusedLastCompilation)
        XCTAssertEqual(try compile(bytes, distributed: []), "Local")
        XCTAssertFalse(cache.reusedLastCompilation)
        XCTAssertEqual(try compile(bytes, distributed: []), "Local")
        XCTAssertTrue(cache.reusedLastCompilation)
    }
}
