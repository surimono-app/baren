import BarenCore
import Foundation

/// Output choices belong to the immutable render request, not the typesetter's
/// cache key. A bitmap-origin change redraws the same Page IR at the new origin.
public struct ReaderHTMLRequest: Sendable {
    public let compilation: ReaderRequest
    public let bitmapOrigin: BarenBitmapOrigin

    public init(compilation: ReaderRequest, bitmapOrigin: BarenBitmapOrigin = .metafont) {
        self.compilation = compilation
        self.bitmapOrigin = bitmapOrigin
    }
}

public struct ReaderHTMLResult: Sendable {
    public let compilation: ReaderResult
    public let html: String
    public let bitmapOrigin: BarenBitmapOrigin
}

extension ReaderDocumentSession {
    /// HTML contains the already fixed logical pages. The host prints it without
    /// adding margins or applying another text-scale factor, then validates the
    /// PDF's page count and media boxes against compilation.output.document.
    public func renderHTML(_ request: ReaderHTMLRequest,
                           timeLimitMilliseconds: Int? = 30_000) throws -> ReaderHTMLResult {
        try withCompilation(request.compilation, timeLimitMilliseconds: timeLimitMilliseconds) { result in
            try Task.checkCancellation()
            let html = try Baren.html(result.output.document, bitmapOrigin: request.bitmapOrigin)
            try Task.checkCancellation()
            return ReaderHTMLResult(compilation: result, html: html, bitmapOrigin: request.bitmapOrigin)
        }
    }
}
