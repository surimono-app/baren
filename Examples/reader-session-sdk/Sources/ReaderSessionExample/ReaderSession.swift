import BarenCore
import Foundation

/// Values resolved by the host after orientation, original margins and imposition
/// slot selection. PDF points are 1/72 inch; TeX points are not accepted here.
public struct ResolvedReaderPage: Sendable {
    public let widthPDFPoints: Double
    public let heightPDFPoints: Double
    public let marginsMM: ReaderPageLayout.Margins
    public let textScalePercent: Int
    public let compactHandout: Bool

    public init(widthPDFPoints: Double, heightPDFPoints: Double,
                marginsMM: ReaderPageLayout.Margins, textScalePercent: Int,
                compactHandout: Bool = false) {
        self.widthPDFPoints = widthPDFPoints
        self.heightPDFPoints = heightPDFPoints
        self.marginsMM = marginsMM
        self.textScalePercent = textScalePercent
        self.compactHandout = compactHandout
    }

    /// Preserve fractional lengths. The compiler validates the complete frame;
    /// this boundary must not silently clamp a host's invalid dimensions.
    public var layout: ReaderPageLayout {
        var result = ReaderPageLayout(
            paperWidthMM: widthPDFPoints * 25.4 / 72,
            paperHeightMM: heightPDFPoints * 25.4 / 72,
            marginsMM: marginsMM, textScalePercent: textScalePercent
        )
        result.compactHandout = compactHandout
        return result
    }
}

/// A copy of this editor revision. Later mutations of the host's source dictionary
/// or layout cannot change a queued compilation. Original byte inputs are kept
/// separately, so a host must not silently decode a legacy-encoded TeX file.
public struct ReaderRequest: Sendable {
    public let id: UUID
    public let entry: String
    public let files: [String: String]
    public let byteFiles: [String: Data]
    public let origins: [String: String]
    public let distributionFiles: [String]
    public let layout: ReaderPageLayout?
    public let fontProfile: BarenFontProfile
    public let engineProfile: BarenEngineProfile
    public let maxPasses: Int
    public let generateBibliography: Bool
    public let generateIndex: Bool
    public let indexStyle: String?

    /// Keep the original initializer's complete function-reference signature.
    public init(entry: String, files: [String: String], layout: ReaderPageLayout?,
                fontProfile: BarenFontProfile = .bundled,
                engineProfile: BarenEngineProfile = .standard,
                maxPasses: Int = 5, generateBibliography: Bool = false,
                generateIndex: Bool = false, indexStyle: String? = nil) {
        self.init(entry: entry, files: files, layout: layout,
                  fontProfile: fontProfile, engineProfile: engineProfile,
                  maxPasses: maxPasses, generateBibliography: generateBibliography,
                  generateIndex: generateIndex, indexStyle: indexStyle, byteFiles: [:])
    }

    public init(entry: String, files: [String: String], layout: ReaderPageLayout?,
                fontProfile: BarenFontProfile = .bundled,
                engineProfile: BarenEngineProfile = .standard,
                maxPasses: Int = 5, generateBibliography: Bool = false,
                generateIndex: Bool = false, indexStyle: String? = nil,
                byteFiles: [String: Data], origins: [String: String] = [:],
                distributionFiles: [String] = []) {
        id = UUID()
        self.entry = entry
        self.files = files
        self.byteFiles = byteFiles.mapValues(readerOwnedBytes)
        self.origins = origins
        self.distributionFiles = distributionFiles
        self.layout = layout
        self.fontProfile = fontProfile
        self.engineProfile = engineProfile
        self.maxPasses = maxPasses
        self.generateBibliography = generateBibliography
        self.generateIndex = generateIndex
        self.indexStyle = indexStyle
    }
}

public struct ReaderResult: Sendable {
    public let requestID: UUID
    public let output: CompilationOutput
    public let reusedCompilation: Bool
}

/// One instance per open document. Actor isolation serializes mutation of the
/// single-document cache and keeps synchronous typesetting off the main actor.
/// Cancelling the calling task interrupts Baren at its regular cancellation points.
public actor ReaderDocumentSession {
    #if os(macOS)
    private nonisolated let executor = ReaderSessionExecutor()
    public nonisolated var unownedExecutor: UnownedSerialExecutor {
        executor.asUnownedSerialExecutor()
    }
    #endif

    private var cache = BarenCompilationCache()

    public init() {}

    public func compile(_ request: ReaderRequest, timeLimitMilliseconds: Int? = 30_000) throws -> ReaderResult {
        try withCompilation(request, timeLimitMilliseconds: timeLimitMilliseconds) { $0 }
    }

    /// Commit only after both typesetting and the requested output conversion
    /// succeed, including the deadline wrapper's final cancellation check.
    func withCompilation<Output: Sendable>(
        _ request: ReaderRequest, timeLimitMilliseconds: Int?,
        transform: @Sendable (ReaderResult) throws -> Output
    ) throws -> Output {
        // The deadline wrapper checks cancellation again after the compiler
        // returns. Commit this value only after that final check succeeds.
        var candidate = cache
        let result = try Baren.withTimeLimit(milliseconds: timeLimitMilliseconds) {
            let output = try candidate.compileProject(
                entry: request.entry, files: request.files, byteFiles: request.byteFiles,
                origins: request.origins, distributionFiles: request.distributionFiles,
                maxPasses: request.maxPasses,
                fontProfile: request.fontProfile, engineProfile: request.engineProfile,
                readerLayout: request.layout, generateBibliography: request.generateBibliography,
                generateIndex: request.generateIndex, indexStyle: request.indexStyle
            )
            return try transform(ReaderResult(requestID: request.id, output: output,
                                              reusedCompilation: candidate.reusedLastCompilation))
        }
        cache = candidate
        return result
    }

    /// Call after cancelling the document's pending tasks, or release the actor
    /// when the document closes. A reset does not change any other document.
    public func resetCache() { cache = BarenCompilationCache() }
}

/// The host owns this value on its UI actor. Cancellation alone cannot prevent a
/// result completed just before cancellation from overwriting a newer preview.
public struct ReaderResultGate: Sendable {
    public private(set) var requestedID: UUID?
    public private(set) var displayed: ReaderResult?

    public init() {}

    public mutating func request(_ request: ReaderRequest) { requestedID = request.id }

    @discardableResult
    public mutating func accept(_ result: ReaderResult) -> Bool {
        guard result.requestID == requestedID else { return false }
        displayed = result
        return true
    }

    /// Reject all outstanding results when a document closes.
    public mutating func close() {
        requestedID = nil
        displayed = nil
    }
}
