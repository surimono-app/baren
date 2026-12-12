import BarenCore
import Foundation
@testable import ReaderSessionExample
import XCTest

final class ReaderHTMLRequestTests: XCTestCase, @unchecked Sendable {
    #if os(macOS)
    func testConversionUsesTheSessionWorkerStack() async throws {
        let request = ReaderRequest(entry: "main.tex", files: ["main.tex":
            #"\documentclass{baren}\begin{document}Stack\end{document}"#], layout: nil)
        let size = try await ReaderDocumentSession().withCompilation(request, timeLimitMilliseconds: 30_000) { _ in
            XCTAssertFalse(Thread.isMainThread)
            return pthread_get_stacksize_np(pthread_self())
        }
        XCTAssertGreaterThanOrEqual(size, 32 * 1_048_576)
    }
    #endif

    func testOriginalRequestInitializerCanStillBeReferenced() {
        let make: (String, [String: String], ReaderPageLayout?, BarenFontProfile,
                   BarenEngineProfile, Int, Bool, Bool, String?) -> ReaderRequest
            = ReaderRequest.init(entry:files:layout:fontProfile:engineProfile:maxPasses:generateBibliography:generateIndex:indexStyle:)
        let request = make("main.tex", ["main.tex": "Source"], nil, .bundled, .standard, 5, false, false, nil)
        XCTAssertEqual(request.files["main.tex"], "Source")
        XCTAssertTrue(request.byteFiles.isEmpty)
    }

    func testCancelledOutputConversionKeepsThePreviousSuccessfulCache() async throws {
        let session = ReaderDocumentSession()
        let original = ReaderRequest(entry: "main.tex", files: ["main.tex":
            #"\documentclass{baren}\begin{document}Original\end{document}"#], layout: nil)
        let replacement = ReaderRequest(entry: "main.tex", files: ["main.tex":
            #"\documentclass{baren}\begin{document}Replacement\end{document}"#], layout: nil)
        _ = try await session.renderHTML(.init(compilation: original))
        do {
            let _: Void = try await session.withCompilation(replacement, timeLimitMilliseconds: 30_000) { _ in
                // Deterministically fail after the new typesetting completed,
                // at the same boundary as a cancelled HTML conversion.
                throw CancellationError()
            }
            XCTFail("Output conversion should have been cancelled")
        } catch is CancellationError {}
        let again = try await session.renderHTML(.init(compilation: original))
        XCTAssertTrue(again.compilation.reusedCompilation)
    }

    func testOutputProfileRedrawsWithoutInvalidatingTypesettingCache() async throws {
        let session = ReaderDocumentSession()
        let request = ReaderRequest(entry: "main.tex", files: ["main.tex":
            #"\documentclass{baren}\begin{document}\noindent Text\end{document}"#], layout: nil)
        let metafont = try await session.renderHTML(.init(compilation: request))
        let dvipdfmx = try await session.renderHTML(.init(compilation: request, bitmapOrigin: .dvipdfmx))
        XCTAssertEqual(metafont.bitmapOrigin, .metafont)
        XCTAssertEqual(dvipdfmx.bitmapOrigin, .dvipdfmx)
        XCTAssertTrue(dvipdfmx.compilation.reusedCompilation)
        XCTAssertEqual(try Baren.json(metafont.compilation.output.document),
                       try Baren.json(dvipdfmx.compilation.output.document))
        XCTAssertNotEqual(metafont.html, dvipdfmx.html)
        XCTAssertTrue(dvipdfmx.html.contains("dvipdfmx"))
    }

    @MainActor
    func testCoordinatorUsesRealBarenSessionWithImmutableOutputSettings() async throws {
        let session = ReaderDocumentSession()
        let coordinator = ReaderRenderCoordinator<ReaderHTMLRequest, ReaderHTMLResult> {
            try await session.renderHTML($0)
        }
        let request = ReaderRequest(entry: "main.tex", files: ["main.tex":
            #"\documentclass{baren}\begin{document}\noindent Ready\end{document}"#], layout: nil)
        try coordinator.submit(.init(compilation: request, bitmapOrigin: .dvipdfmx))
        await coordinator.waitForCurrentRequest()
        XCTAssertEqual(coordinator.state.phase, .ready)
        let displayed = try XCTUnwrap(coordinator.state.displayed)
        XCTAssertEqual(displayed.compilation.requestID, request.id)
        XCTAssertEqual(displayed.bitmapOrigin, .dvipdfmx)
        XCTAssertEqual(displayed.compilation.output.document.pages.count, 1)
        coordinator.close()
    }
}
