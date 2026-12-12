import BarenCore
import Foundation
import ReaderSessionExample
import XCTest

final class ReaderSessionTests: XCTestCase, @unchecked Sendable {
    private var layout: ReaderPageLayout {
        .init(paperWidthMM: 90, paperHeightMM: 66,
              marginsMM: .init(top: 10, right: 10, bottom: 8, left: 10))
    }

    private func request(_ text: String, layout: ReaderPageLayout? = nil) -> ReaderRequest {
        ReaderRequest(entry: "main.tex", files: ["main.tex":
            "\\documentclass{baren}\\begin{document}\\noindent \(text)\\end{document}"],
            layout: layout ?? self.layout)
    }

    private func text(_ result: ReaderResult) -> String {
        result.output.document.pages.flatMap(\.runs).filter { $0.role == "body" }.map(\.text).joined()
    }

    func testConcurrentRequestsOnOneSessionCompleteOnceEach() async throws {
        let session = ReaderDocumentSession()
        for batch in 0..<3 {
            let requests = (0..<16).map { request("Item \(batch * 16 + $0)") }
            var received = Set<UUID>()
            try await withThrowingTaskGroup(of: ReaderResult.self) { group in
                for item in requests {
                    group.addTask { try await session.compile(item) }
                }
                for try await result in group {
                    XCTAssertTrue(received.insert(result.requestID).inserted)
                }
            }
            XCTAssertEqual(received, Set(requests.map(\.id)))
            await session.resetCache()
        }
    }

    func testSourceAndSettingsAreValueSnapshots() async throws {
        var source = ["main.tex": #"\documentclass{baren}\begin{document}\noindent Original\end{document}"#]
        var settings = layout
        let snapshot = ReaderRequest(entry: "main.tex", files: source, layout: settings)
        source["main.tex"] = #"\noSuchCommand"#
        settings.marginsMM.left = 40
        settings.textScalePercent = 200
        let result = try await ReaderDocumentSession().compile(snapshot)
        XCTAssertEqual(text(result), "Original")
        let run = try XCTUnwrap(result.output.document.pages.first?.runs.first)
        XCTAssertEqual(run.sizeSP, 655_360)
        XCTAssertEqual(run.xSP, Int64((10 * 72.27 / 25.4 * 65_536).rounded()), accuracy: 1)
    }

    func testPDFPointsAndFractionalMarginsAreNotRoundedToWholeMillimeters() async throws {
        let resolved = ResolvedReaderPage(
            widthPDFPoints: 114.88 * 72 / 25.4, heightPDFPoints: 83 * 72 / 25.4,
            marginsMM: .init(top: 12, right: 10, bottom: 20, left: 12.5),
            textScalePercent: 137, compactHandout: true
        )
        XCTAssertEqual(resolved.layout.paperWidthMM, 114.88, accuracy: 1e-10)
        XCTAssertEqual(resolved.layout.paperHeightMM, 83, accuracy: 1e-10)
        XCTAssertEqual(resolved.layout.marginsMM.left, 12.5)
        let result = try await ReaderDocumentSession().compile(request("Text", layout: resolved.layout))
        let page = try XCTUnwrap(result.output.document.pages.first)
        let body = try XCTUnwrap(page.runs.first { $0.role == "body" })
        XCTAssertEqual(page.widthSP, Int64((114.88 * 72.27 / 25.4 * 65_536).rounded()))
        XCTAssertEqual(body.xSP, Int64((12.5 * 72.27 / 25.4 * 65_536).rounded()), accuracy: 1)
        XCTAssertEqual(body.sizeSP, 897_843)
    }

    // The uncached reference invokes the synchronous core directly. Give
    // it the main thread's stack, independently of the session executor.
    @MainActor
    func testAllReaderSettingsInvalidateTheDocumentCache() async throws {
        let session = ReaderDocumentSession()
        let base = request("Text")
        _ = try await session.compile(base)
        let reused = try await session.compile(base)
        XCTAssertTrue(reused.reusedCompilation)
        var variants: [ReaderPageLayout] = []
        var changed = layout; changed.textScalePercent = 137; variants.append(changed)
        changed = layout; changed.marginsMM.top += 5; variants.append(changed)
        changed = layout; changed.marginsMM.right += 5; variants.append(changed)
        changed = layout; changed.marginsMM.bottom += 5; variants.append(changed)
        changed = layout; changed.marginsMM.left += 5; variants.append(changed)
        changed = layout; changed.paperWidthMM += 10; variants.append(changed)
        changed = layout; changed.paperHeightMM += 10; variants.append(changed)
        changed = layout; changed.compactHandout = true; variants.append(changed)
        for settings in variants {
            _ = try await session.compile(base)
            let updatedRequest = request("Text", layout: settings)
            let updated = try await session.compile(updatedRequest)
            XCTAssertFalse(updated.reusedCompilation)
            let repeated = try await session.compile(updatedRequest)
            XCTAssertTrue(repeated.reusedCompilation)
            let direct = try Baren.compileProject(entry: updatedRequest.entry, files: updatedRequest.files,
                                                  readerLayout: settings)
            XCTAssertEqual(try Baren.json(updated.output.document), try Baren.json(direct.document))
        }
    }

    func testReflowChangesPagesAndPageReferenceTogether() async throws {
        let source = #"\documentclass{baren}\newcounter{example}\begin{document}\pageref{end}\par "#
            + Array(repeating: "WORDS", count: 110).joined(separator: " ")
            + #"\par\refstepcounter{example}\label{end}Last\end{document}"#
        let session = ReaderDocumentSession()
        var large = layout; large.textScalePercent = 150
        var narrow = layout; narrow.marginsMM.left = 25; narrow.marginsMM.right = 25
        for (settings, expectedPages) in [(layout, 3), (large, 6), (narrow, 6)] {
            let result = try await session.compile(
                ReaderRequest(entry: "main.tex", files: ["main.tex": source], layout: settings))
            XCTAssertEqual(result.output.document.pages.count, expectedPages)
            XCTAssertEqual(result.output.auxiliary.status, .stable)
            XCTAssertEqual(result.output.auxiliary.unresolved, [])
            XCTAssertEqual(result.output.document.pages.first?.runs.first { $0.role == "body" }?.text,
                           String(expectedPages))
            XCTAssertTrue(result.output.auxiliary.files["main.aux"]?.contains("{{1}{\(expectedPages)}") == true)
            XCTAssertEqual(result.output.document.pages.last?.anchors.map(\.id), ["end"])
        }
    }

    func testAChangedDependencyInvalidatesTheCacheWithUnchangedPageSettings() async throws {
        let main = #"\documentclass{baren}\begin{document}\input{body}\end{document}"#
        let session = ReaderDocumentSession()
        let first = ReaderRequest(entry: "main.tex", files: ["main.tex": main, "body.tex": "Before"], layout: layout)
        let second = ReaderRequest(entry: "main.tex", files: ["main.tex": main, "body.tex": "After"], layout: layout)
        _ = try await session.compile(first)
        let changed = try await session.compile(second)
        XCTAssertFalse(changed.reusedCompilation)
        XCTAssertEqual(text(changed), "After")
    }

    func testCancelledAndInvalidRequestsPreserveTheSuccessfulCache() async throws {
        let session = ReaderDocumentSession()
        let good = request("Ready")
        _ = try await session.compile(good)
        let cancelled = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await session.compile(good)
        }
        do { _ = try await cancelled.value; XCTFail("Expected cancellation") }
        catch is CancellationError {}
        var invalid = layout; invalid.marginsMM.right = 90
        do { _ = try await session.compile(request("Invalid", layout: invalid)); XCTFail("Expected geometry error") }
        catch let error as BarenError { XCTAssertTrue(error.description.contains("positive text area")) }
        let recovered = try await session.compile(good)
        XCTAssertTrue(recovered.reusedCompilation)
        XCTAssertEqual(text(recovered), "Ready")
        await session.resetCache()
        let reset = try await session.compile(good)
        XCTAssertFalse(reset.reusedCompilation)
    }

    func testDocumentsWithIdenticalEntryNamesDoNotShareState() async throws {
        let first = ReaderDocumentSession(), second = ReaderDocumentSession()
        async let a = first.compile(request("First"))
        async let b = second.compile(request("Second"))
        let results = try await (a, b)
        XCTAssertEqual(text(results.0), "First")
        XCTAssertEqual(text(results.1), "Second")
        XCTAssertFalse(results.0.reusedCompilation)
        XCTAssertFalse(results.1.reusedCompilation)
    }

    func testOutdatedAndClosedDocumentResultsCannotReplaceThePreview() async throws {
        let session = ReaderDocumentSession()
        let first = request("Old"), second = request("New")
        let oldResult = try await session.compile(first)
        let newResult = try await session.compile(second)
        var gate = ReaderResultGate()
        gate.request(first)
        XCTAssertTrue(gate.accept(oldResult))
        gate.request(second)
        // Keep the previous good preview while new typesetting is in progress.
        XCTAssertEqual(text(try XCTUnwrap(gate.displayed)), "Old")
        XCTAssertTrue(gate.accept(newResult))
        XCTAssertFalse(gate.accept(oldResult))
        XCTAssertEqual(text(try XCTUnwrap(gate.displayed)), "New")
        gate.close()
        XCTAssertNil(gate.displayed)
        XCTAssertFalse(gate.accept(newResult))
    }
}
