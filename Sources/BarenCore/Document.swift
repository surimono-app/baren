#if os(WASI)
import FoundationEssentials
#else
import Foundation
#endif
#if !os(WASI)
import BarenHTMLAssets
import Dispatch
#endif

/// The stored name of a text face. A later version can add names, and
/// ``GlyphRun/fontFace`` keeps a name that this version does not know.
/// `Baren.html` and `classicDVI()` reject a page that uses such a face.
public struct BarenFontFace: RawRepresentable, Hashable, Codable, Sendable {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }

    public static let regular = Self(rawValue: "regular")
    public static let bold = Self(rawValue: "bold")
    public static let slanted = Self(rawValue: "slanted")
    public static let smallCaps = Self(rawValue: "smallCaps")
    public static let italic = Self(rawValue: "italic")
    public static let sans = Self(rawValue: "sans")
}

public struct GlyphRun: Codable, Sendable {
    public let text: String
    public let xSP: Int64
    public let ySP: Int64
    public let sizeSP: Int64
    public let advanceSP: Int64
    public let role: String
    public let link: String?
    public let source: SourcePoint?
    /// Absent for the regular face and in older page files. A name written by
    /// a later version is kept, but `Baren.html` and `classicDVI()` reject it.
    public var fontFace: BarenFontFace? { textFace.map { BarenFontFace(rawValue: $0.rawValue) } }
    var textFace: TextFace? = nil
    /// Origins of the individual characters relative to xSP, for the fixed
    /// printable-ASCII face. Single-character runs need only xSP.
    public internal(set) var glyphOffsetsSP: [Int64]? = nil
    /// Original TeX font and encoding slot. A run may carry one shaped glyph
    /// for multiple Unicode letters, or no text for a repeated delimiter part.
    public internal(set) var texFont: String? = nil
    public internal(set) var texSlot: UInt8? = nil
    /// JFM origin and advance refer to DVI coordinates. The VF movement
    /// locates the physical outline relative to that origin.
    public internal(set) var japaneseFont: String? = nil
    public internal(set) var inkOffsetSP: Int64? = nil
    /// Present when an EUC pTeX job uses a JIS-coded VF, which scales the
    /// physical Japanese face independently of the selected JFM size.
    public internal(set) var japaneseDVICharacter: Int? = nil
    public internal(set) var outlineSizeSP: Int64? = nil
    /// Packed sRGB as 0xRRGGBB. Absent when the document uses default ink.
    public internal(set) var fillRGB: Int? = nil
    /// Exact RGB/gray components when eight-bit RGB would lose precision.
    public internal(set) var fillRGBComponents: RGBComponents? = nil
    /// Counterclockwise quarter turns of the physical glyph about its baseline
    /// origin. Advances and glyph offsets remain in the glyph's local axes.
    public internal(set) var quarterTurns: QuarterTurn? = nil
    /// Non-axis PGF glyph orientation, mutually exclusive with quarterTurns.
    public internal(set) var glyphMatrix: GlyphMatrix? = nil
    /// Autoexpanded TeX glyph, on its own horizontal axis. The original
    /// font and size are retained. The advance already includes expansion.
    public internal(set) var horizontalPermille: Int64? = nil
    /// True only when `link` names a destination that no shipped page has.
    /// The text remains. Neither the preview nor the DVI file links it.
    public internal(set) var unresolvedLink: Bool? = nil
    var dviBox: DVIBoxIdentity? = nil

    enum CodingKeys: String, CodingKey {
        case horizontalPermille
        case text, xSP, ySP, sizeSP, advanceSP, role, link, source
        case textFace = "fontFace"
        case glyphOffsetsSP, texFont, texSlot, japaneseFont, inkOffsetSP
        case japaneseDVICharacter, outlineSizeSP, fillRGB, fillRGBComponents, quarterTurns, glyphMatrix
        case unresolvedLink
    }
}

/// A zero-length DVI extension. It retains shipout order and position without
/// painting a rectangle or admitting arbitrary driver instructions.
///
/// - Experimental: This declaration can change in a minor release.
public enum DVIEmptySpecial: String, Codable, Sendable { case empty }

// Keep an optional glue prefix out of every ordinary rule's inline storage.
// Copies can share this immutable payload; updating a page creates a new one.
final class VerticalSpecialGluePrefix: Sendable {
    let value: PageFlex
    init(_ value: PageFlex) { self.value = value }
}

public struct PageRule: Codable, Sendable {
    public let xSP, ySP, widthSP, heightSP: Int64
    public internal(set) var fillRGB: Int? = nil
    /// Exact RGB/gray components when eight-bit RGB would lose precision.
    public internal(set) var fillRGBComponents: RGBComponents? = nil
    // A zero-size driver node follows the same box placement, vertical glue,
    // float and page-break translations as a rule. Resolve it before export.
    var pgf: PGFSpecial? = nil
    // A measured alignment may return to math mode. Preserve the
    // validated scale around its fixed symbol through that round trip.
    var centeredScaleMarker = false
    var dviPaper: DVIPaperSpecial? = nil
    var documentView: DocumentViewSpecial? = nil
    /// - Experimental: This declaration can change in a minor release.
    public internal(set) var dviEmptySpecial: DVIEmptySpecial? = nil
    /// - Experimental: This declaration can change in a minor release.
    public internal(set) var dviHyperref: DVIHyperrefSpecial? = nil
    var dviBox: DVIBoxIdentity? = nil
    // An outer vertical whatsit has its own glue prefix, separate from the
    // preceding box. This is layout state, never part of exported Page IR.
    var verticalSpecialGluePrefix: VerticalSpecialGluePrefix? = nil
    var positionedSpecialVerticalFlex: PageFlex? {
        get { verticalSpecialGluePrefix?.value }
        set { verticalSpecialGluePrefix = newValue.map(VerticalSpecialGluePrefix.init) }
    }
    var rotationAnchorID: String? = nil
    var pdfLink: PackedPDFLink? = nil
    // Nonpainting shipout nodes use the same translations as surrounding ink.
    // They are removed before a page is exported and are never JSON metadata.
    var deferredIO: Int? = nil
    var savesPosition = false
    enum CodingKeys: String, CodingKey { case xSP, ySP, widthSP, heightSP, fillRGB, fillRGBComponents, dviEmptySpecial, dviHyperref }
}

public struct PageAnchor: Codable, Sendable {
    public let id: String
    public let xSP, ySP: Int64
}

public struct PaintStep: Codable, Sendable, Equatable {
    public let kind: String
    public let index: Int
    // Color whatsits are resolved before export. Keep their original operands
    // through saved boxes and page composition without changing public order
    // records, whose only members remain kind and index.
    // Most paint rows have no color operand. Keep the three components out
    // of every row's inline storage, and share immutable operands when boxes
    // or page cuts copy a color whatsit.
    private final class InkPayload: Sendable, Equatable {
        let value: RGBComponents
        init(_ value: RGBComponents) { self.value = value }
        static func == (left: InkPayload, right: InkPayload) -> Bool {
            left.value == right.value
        }
    }
    private var storedInk: InkPayload? = nil
    var ink: RGBComponents? { storedInk?.value }
    enum CodingKeys: String, CodingKey { case kind, index }

    init(kind: String, index: Int, ink: RGBComponents? = nil) {
        self.kind = kind
        self.index = index
        storedInk = ink.map(InkPayload.init)
    }

    func rebased(runs: Int, rules: Int) -> Self {
        switch kind {
        case "run": return PaintStep(kind: kind, index: index + runs)
        case "rule": return PaintStep(kind: kind, index: index + rules)
        default: return self
        }
    }
}

public struct BarenPage: Codable, Sendable {
    /// Logical paper used by the TeX class to position and break material.
    public let widthSP, heightSP: Int64
    /// Physical output extents when they differ from the corresponding logical extent.
    /// Legacy documents omit these fields. All positions use the same top-left origin.
    public internal(set) var mediaWidthSP: Int64? = nil
    public internal(set) var mediaHeightSP: Int64? = nil
    public internal(set) var runs: [GlyphRun] = []
    public internal(set) var rules: [PageRule] = []
    public internal(set) var anchors: [PageAnchor] = []
    public internal(set) var paintOrder: [PaintStep]? = nil
    public internal(set) var paths: [PagePath]? = nil
    public internal(set) var images: [PageImage]? = nil
    /// - Experimental: This declaration can change in a minor release.
    public internal(set) var dviBoxRanges: [DVIBoxRange]? = nil
    public internal(set) var pdfLinks: [PDFLinkAnnotation]? = nil
    var pdfLinkMargin: Int64 = 0
    // Anchors need a chronological order while page cuts and enclosing boxes
    // can still move them. This records why tracking began, not page contents.
    // Orders needed only for anchors or implicit black resets are omitted
    // from the public IR after both positions and inherited ink resolve.
    var anchorOnlyPaintOrder = false
    // Resolved after shipout and media selection, before publishing Page IR.
    var pendingHatches: [Int: HatchReference] = [:]

    enum CodingKeys: String, CodingKey {
        case widthSP, heightSP, mediaWidthSP, mediaHeightSP, runs, rules, anchors, paintOrder, paths, images, dviBoxRanges, pdfLinks
    }
}

extension BarenPage {
    mutating func trackPaintOrder(forAnchorsOnly: Bool = false) {
        if paintOrder == nil { anchorOnlyPaintOrder = forAnchorsOnly }
        else if !forAnchorsOnly { anchorOnlyPaintOrder = false }
        guard paintOrder == nil else { return }
        paintOrder = rules.indices.map { PaintStep(kind: "rule", index: $0) }
                   + runs.indices.map { PaintStep(kind: "run", index: $0) }
    }

    mutating func appendRun(_ run: GlyphRun) {
        paintOrder?.append(PaintStep(kind: "run", index: runs.count))
        runs.append(run)
    }

    mutating func prependRuns(_ head: [GlyphRun], ink: RGBComponents? = nil) {
        if ink != nil { trackPaintOrder() }
        if let order = paintOrder {
            var prefix = head.indices.map { PaintStep(kind: "run", index: $0) }
            if let ink { prefix = [DVIColorSpecial.pushRGB(ink).paintStep] + prefix + [DVIColorSpecial.pop.paintStep] }
            paintOrder = prefix + order.map { $0.rebased(runs: head.count, rules: 0) }
        }
        runs.insert(contentsOf: head, at: 0)
    }
}

public struct PageDocument: Codable, Sendable {
    public let version: Int
    public let units: String
    public let producer: String
    public internal(set) var pages: [BarenPage]
    public let inputs: [String]
    public internal(set) var messages: [String]
    /// Supported PostScript dependencies emitted once on the first DVI page.
    /// HTML rendering uses Baren's corresponding native drawing operations.
    ///
    /// - Experimental: This declaration can change in a minor release.
    public internal(set) var dviHeaderFiles: [String]? = nil
    /// Only validated PNGs referenced by a placement on a shipped page.
    public internal(set) var rasterImages: [String: PageRaster]? = nil
    /// Indices of complete, fixed PGF setup declarations in shipout order.
    /// Each index selects trusted bytes; manuscript PostScript is not stored.
    ///
    /// - Experimental: This declaration can change in a minor release.
    public internal(set) var dviPGFPrologs: [Int]? = nil
    /// Explicit pdfTeX glyph registrations from the final successful pass.
    /// Destinations remain hexadecimal data; an explicit suppression is distinct
    /// from an absent registration. Drawing does not apply this table; the
    /// supported WebKit bridge uses it for verified PDF text-map entries.
    /// Legacy documents and jobs without registrations omit it.
    public internal(set) var pdfGlyphToUnicodeMappings: [String: PDFGlyphUnicodeMapping]? = nil
    /// Final raw pdfgentounicode value, after the final auxiliary replay.
    /// The format default (1) is omitted, preserving legacy JSON documents.
    public internal(set) var pdfGenerateUnicode: Int64? = nil
    /// Explicit direct-PDF document text, keyed by the PDF name without its leading slash.
    public internal(set) var pdfInfo: [String: String]? = nil
    /// Expanded UTF-8 catalog metadata. The PDF bridge embeds the packet as data.
    public internal(set) var pdfMetadataXML: String? = nil
    /// Final DOCVIEW fields selected in physical shipout order.
    public internal(set) var documentView: DocumentView? = nil
    /// One-based physical page numbers of shipped empty Catalog PUT declarations.
    /// Duplicates retain box-copy effects; no manuscript PostScript is stored.
    ///
    /// - Experimental: This declaration can change in a minor release.
    public internal(set) var dviEmptyCatalogPuts: [Int]? = nil
    /// Nonempty literal dvips Catalog updates, in physical shipout order.
    ///
    /// - Experimental: This declaration can change in a minor release.
    public internal(set) var dviCatalogPuts: [DVICatalogPut]? = nil
    /// One-based physical page that installed the XMP packet through pdfmark.
    ///
    /// - Experimental: This declaration can change in a minor release.
    public internal(set) var dviMetadataPage: Int? = nil
    /// Only present for the pinned dvips protocol on a shipped DVI page.
    ///
    /// - Experimental: This declaration can change in a minor release.
    public internal(set) var dviHyperrefDestinations: [DVIHyperrefDestination]? = nil
    public internal(set) var dviHyperrefLinks: [DVIHyperrefLink]? = nil
    /// - Experimental: This declaration can change in a minor release.
    public internal(set) var dviHyperrefDefaultA4: Bool? = nil
    /// Physical positions for pdfTeX XYZ destinations use the scanned TeX
    /// inch. Set on the final document, after any Reader transformations.
    public internal(set) var pdfXYZDestinations: Bool? = nil
    public internal(set) var pdfOutlines: [PDFOutline]? = nil
    /// Page label ranges that direct PDF output declared in its catalog.
    /// On the DVI route the same ranges stay with their shipped special.
    public internal(set) var pdfPageLabels: [PDFPageLabel]? = nil
    /// Reader-only physical placement warnings. Omitted when none were found.
    public internal(set) var readerPaperWarnings: [ReaderPaperWarning]? = nil

    /// Decoding alone does not establish that the exporter understands
    /// the layout. Codable can discard fields from a newer format.
    func validateExportFormat() throws {
        guard version == 1, units == "sp" else {
            throw BarenError("Unsupported Baren page document: expected version 1 and units sp")
        }
        if let labels = pdfPageLabels {
            try PDFPageLabel.check(labels)
            guard let last = labels.last, last.index < pages.count else { throw BarenError("Invalid PDF page labels") }
            guard dviHyperrefDestinations == nil, dviHyperrefLinks == nil,
                  !pages.contains(where: { $0.rules.contains { $0.dviHyperref != nil } }) else {
                throw BarenError("Conflicting PDF page labels")
            }
        }
    }
}

/// Destination names of the shipped pages. The duplicate check rejects
/// canonically equivalent names, but a link needs the exact bytes that the
/// drivers and the browser compare.
struct ShippedDestinations {
    private var names: Set<[UInt8]>

    init(_ pages: [BarenPage]) {
        names = Set(pages.lazy.flatMap(\.anchors).map { Array($0.id.utf8) })
    }

    /// A text link can also name a destination of the hdvips driver.
    init(_ document: PageDocument) throws {
        self.init(document.pages)
        for row in document.dviHyperrefDestinations ?? [] {
            names.insert(try HyperrefDestinationName(hex: row.nameHex).bytes)
        }
    }

    func contains(_ name: String) -> Bool { contains(Array(name.utf8)) }
    fileprivate func contains(_ name: [UInt8]) -> Bool { names.contains(name) }
}

/// Looks up the destinations of text links. Every glyph of a link is a run
/// with the same name, which can be long. Look it up once per link and keep
/// each missing name only once.
struct TextLinkLookup {
    private let destinations: ShippedDestinations
    private var last: (link: String, missing: Bool)?
    private var seen: Set<[UInt8]> = []
    /// The distinct missing names in the order of the runs.
    private(set) var missing: [String] = []
    /// How many names were copied for a lookup.
    private(set) var copies = 0

    init(_ document: PageDocument) throws {
        destinations = try ShippedDestinations(document)
    }

    mutating func isMissing(_ link: String?) -> Bool {
        guard let link, link.hasPrefix("#") else { return false }
        if let last, isSameLink(last.link, link) { return last.missing }
        let name = Array(link.utf8.dropFirst())
        copies += 1
        let isMissing = !destinations.contains(name)
        if isMissing, seen.insert(name).inserted { missing.append(String(link.dropFirst())) }
        last = (link, isMissing)
        return isMissing
    }
}

extension PageDocument {
    fileprivate mutating func reportMissing(_ items: String, _ names: [String]) {
        guard let first = names.first else { return }
        let count = Set(names.map { Array($0.utf8) }).count
        messages.append("\(items) reference \(count) missing destination(s). First target: \(first.isEmpty ? "(empty)" : first)")
    }

    /// The driver destinations exist only after its positions resolve.
    fileprivate mutating func markMissingTextLinks() throws {
        var links = try TextLinkLookup(self)
        for (index, page) in pages.enumerated() {
            for (position, run) in page.runs.enumerated() where links.isMissing(run.link) {
                pages[index].runs[position].unresolvedLink = true
            }
        }
        // Every glyph of a text link is a run. Its count would mean nothing.
        reportMissing("Link warning: text link(s)", links.missing)
    }

    var hasConsistentTextLinks: Bool {
        get throws {
            var links = try TextLinkLookup(self)
            return pages.allSatisfy { page in
                page.runs.allSatisfy { $0.unresolvedLink == (links.isMissing($0.link) ? true : nil) }
            }
        }
    }
}

/// Text links agree only when their bytes do. String equality would merge
/// links to two destinations with canonically equivalent names.
func isSameLink(_ a: String?, _ b: String?) -> Bool {
    switch (a, b) {
    case (nil, nil): return true
    case let (a?, b?):
        // The glyphs of one link share the storage of its name, which can
        // be long. Do not read the name again for each of them.
        let isShared = a.utf8.withContiguousStorageIfAvailable { a in
            b.utf8.withContiguousStorageIfAvailable { a.baseAddress == $0.baseAddress && a.count == $0.count }
        }
        return isShared == true || a.utf8.elementsEqual(b.utf8)
    default: return false
    }
}

public struct BarenError: Error, CustomStringConvertible, Sendable {
    var requirement: TypesettingRequirement?
    /// The exact lookup that failed when BibTeX required an absent file.
    var missingInput: MissingTeXInput?
    public let description: String
    public init(_ message: String) { self.description = message }
}

/// Only files written by this job are exposed. Paths are relative virtual keys.
public struct AuxiliaryOutput: Codable, Sendable {
#if hasAttribute(nonexhaustive)
    @nonexhaustive
#endif
    public enum Status: String, Codable, Sendable { case singlePass, stable, passLimit, cycle }
    public let passes: Int
    public let status: Status
    public let files: [String: String]
    public let unresolved: [String]
    public let logOnly: [String]?
    public let toolSteps: [AuxiliaryToolStep]?
    /// Names that still differed at the terminating pass, for a cycle or pass limit.
    public let unstableFiles: [String]?
    public let cycleLength: Int?
}

/// Synchronous notifications from one job. A write is provisional until the
/// compile call returns successfully. The callback may cancel the owning Task.
#if hasAttribute(nonexhaustive)
@nonexhaustive
#endif
public enum CompilationEvent: Sendable {
    case startedPass(Int)
    case wroteVirtualFile(String)
}

public struct PortableProject: Codable, Sendable {
    public let entry: String
    public let files: [String: String]
    public let origins: [String: String]
    /// Inputs collected from the read-only TeX distribution. An explicit ./
    /// lookup excludes these names. Omitted in older, project-only requests.
    public var distributionFiles: [String]? = nil
    /// Original bytes for input files that are not valid UTF-8. Keys are disjoint from files.
    public var byteFiles: [String: Data]? = nil
    /// Observed bytes of the selected distribution's canonical Times TFM.
    /// Kept separate because it is not in the TeX source search path.
    public var stockTimesMetric: Data? = nil
    /// Other observed stock T1 metrics keyed by physical name (without .tfm).
    /// Older readers use the dedicated stockTimesMetric field for ptmr8t.
    public var stockT1Metrics: [String: Data]? = nil
    /// Only inputs whose modification date the document actually queried.
    public var fileTimes: [String: BarenFileTime]? = nil
    public var fontProfile: BarenFontProfile? = nil
    public var engineProfile: BarenEngineProfile? = nil
    public var latexEngine: LaTeXEngine? = nil
    public var readerLayout: ReaderPageLayout? = nil
    public var generateBibliography: Bool? = nil
    public var generateIndex: Bool? = nil
    public var indexStyle: String? = nil
    public var maxPasses: Int? = nil
}

public struct CompilationOutput: Sendable {
    public let document: PageDocument
    public let auxiliary: AuxiliaryOutput
}

/// Counters already maintained by the interpreter for its resource limits.
/// Totals include every pass of the measured job.
package struct CompilationWork: Equatable {
    package var passes = 0
    package var executionSteps = 0
    package var pushedTokens = 0
    package var sourceBytesRead = 0
    package var budgetedTextBytes = 0
    var reusedRasters = 0
    var reusedFigures = 0
    var reusedPreambles = 0
}

public enum Baren {
    /// Typeset a complete virtual project without touching the host filesystem.
    public static func compile(entry: String, files: [String: String], fontProfile: BarenFontProfile = .bundled, engineProfile: BarenEngineProfile = .standard) throws -> PageDocument {
        try compile(entry: entry, files: files, fontProfile: fontProfile, engineProfile: engineProfile, readerLayout: nil)
    }

    public static func compile(entry: String, files: [String: String], fontProfile: BarenFontProfile = .bundled, engineProfile: BarenEngineProfile = .standard, readerLayout: ReaderPageLayout?) throws -> PageDocument {
        try compileProject(entry: entry, files: files, fontProfile: fontProfile, engineProfile: engineProfile, readerLayout: readerLayout).document
    }

    public static func compileProject(entry: String, files: [String: String], maxPasses: Int = 5, fontProfile: BarenFontProfile = .bundled, engineProfile: BarenEngineProfile = .standard,
                                      onEvent: (@Sendable (CompilationEvent) -> Void)? = nil) throws -> CompilationOutput {
        try compileProject(entry: entry, files: files, maxPasses: maxPasses, fontProfile: fontProfile,
                           engineProfile: engineProfile, readerLayout: nil, onEvent: onEvent)
    }

    public static func compileProject(entry: String, files: [String: String], maxPasses: Int = 5, fontProfile: BarenFontProfile = .bundled, engineProfile: BarenEngineProfile = .standard, readerLayout: ReaderPageLayout?, generateBibliography: Bool = false, generateIndex: Bool = false, indexStyle: String? = nil,
                                      onEvent: (@Sendable (CompilationEvent) -> Void)? = nil) throws -> CompilationOutput {
        try compileProject(entry: entry, project: ProjectInputs(files: files), maxPasses: maxPasses, fontProfile: fontProfile, engineProfile: engineProfile, readerLayout: readerLayout, generateBibliography: generateBibliography, generateIndex: generateIndex, indexStyle: indexStyle, onEvent: onEvent).output
    }

    /// Compile mixed-encoding input without transcoding it on the host.
    public static func compileProject(entry: String, files: [String: String], byteFiles: [String: Data], origins: [String: String] = [:],
                                      distributionFiles: [String] = [], fileTimes: [String: BarenFileTime] = [:],
                                      stockTimesMetric: Data? = nil, stockT1Metrics: [String: Data] = [:], maxPasses: Int = 5, fontProfile: BarenFontProfile = .bundled,
                                      engineProfile: BarenEngineProfile = .standard, readerLayout: ReaderPageLayout? = nil,
                                      generateBibliography: Bool = false, generateIndex: Bool = false,
                                      indexStyle: String? = nil) throws -> CompilationOutput {
        try compileProject(entry: entry, project: ProjectInputs(files: files, byteFiles: byteFiles, origins: origins, distributionFiles: distributionFiles,
                                                                   fileTimes: fileTimes, stockTimesMetric: stockTimesMetric, stockT1Metrics: stockT1Metrics),
                           maxPasses: maxPasses, fontProfile: fontProfile, engineProfile: engineProfile,
                           readerLayout: readerLayout, generateBibliography: generateBibliography,
                           generateIndex: generateIndex, indexStyle: indexStyle).output
    }

    struct MeasuredOutput {
        let output: CompilationOutput
        let engineNS: UInt64, layoutNS: UInt64
        let events: Int
        let work: CompilationWork
        let portable: PortableProject?
    }

    static func compileProject(entry: String, project: ProjectInputs, maxPasses: Int, captureInputs: Bool = false, reuseImageValidation: Bool = true, reusePreamble: Bool = true, fontProfile: BarenFontProfile = .bundled, engineProfile: BarenEngineProfile = .standard, readerLayout: ReaderPageLayout? = nil, generateBibliography: Bool = false, generateIndex: Bool = false, indexStyle: String? = nil,
                                       editorPreamble: EditorPreamble? = nil,
                                       definitionFormat: DefinitionFormat? = nil,
                                       onEvent: (@Sendable (CompilationEvent) -> Void)? = nil) throws -> MeasuredOutput {
        // Editor checkpoints and portable captures do not carry an external
        // definition format. Do not let either lose or replace this overlay.
        guard definitionFormat == nil || (editorPreamble == nil && !captureInputs) else {
            throw BarenError("Definition formats require an independent project")
        }
        let style = try (generateIndex || indexStyle != nil) ? MakeIndexStyle(indexStyle) : nil
        guard (1...8).contains(maxPasses) else { throw BarenError("Pass limit must be between 1 and 8") }
        let frame = try readerLayout.map(ReaderPageFrame.init)
        var history = AuxiliaryPassHistory(limit: maxPasses)
        var captured = PortableInputCapture()
        var tools = AuxiliaryToolState()
        var engineNS: UInt64 = 0, layoutNS: UInt64 = 0, events = 0
        var work = CompilationWork()
        let pdfTime = PDFCreationTime.start()
        var nextImages = PDFImageStore()
        let checkpoint = maxPasses > 1 && reusePreamble ? PassPreamble(project, editor: editorPreamble) : nil
        for pass in 1...maxPasses {
            try JobDeadline.check()
            let firstPass = pass == 1 ? checkpoint : nil
            let job = EngineJob(project: firstPass?.recording ?? project, fontProfile: fontProfile,
                                engineProfile: engineProfile, outputProduct: .document)
            job.passCheckpoint = firstPass
            job.definitionFormat = definitionFormat
            job.jobPDFTime = pdfTime
            job.pdfImages = nextImages
            nextImages = PDFImageStore()
            job.readerPageFrame = frame
            job.io.inherited = history.inherited
            if captureInputs { job.io.capture = PortableInputCapture() }
            job.io.onEvent = onEvent
            onEvent?(.startedPass(pass))
            #if !os(WASI)
            let start = DispatchTime.now().uptimeNanoseconds
            #endif
            // A pass notification may have changed the physical inputs.
            // Validate after it and before executing any of the saved lists.
            let resumed = try pass > 1 ? checkpoint?.restore(job) == true
                : firstPass?.resumeEditor(job, entry: entry) == true
            if resumed { work.reusedPreambles += 1 }
            let result = try job.run(entry, resumingPreamble: resumed)
            if frame != nil && !job.appliedReaderPageFrame {
                throw BarenError("Reader layout requires a LaTeX document environment")
            }
            #if !os(WASI)
            let expanded = DispatchTime.now().uptimeNanoseconds
            #endif
            var document = try layout(result, job: job)
            #if !os(WASI)
            let finished = DispatchTime.now().uptimeNanoseconds
            engineNS += expanded - start
            layoutNS += finished - expanded
            #endif
            events += result.events.count
            work.passes += 1
            work.executionSteps += job.execution.count
            work.pushedTokens += job.expansion.allocated
            work.sourceBytesRead += job.inputBudget.bytesRead
            work.budgetedTextBytes += job.outputBytes
            work.reusedRasters += job.pdfImages.reusedRasters
            work.reusedFigures += job.pdfImages.figures.reusedFigures
            // Empty is the initial content for an opened TeX stream without
            // records. Tools add their own presence markers below.
            var initial = job.refs.initialLists
            initial.merge(job.refs.initialPartAux) { _, value in value }
            initial[job.io.auxPath] = job.refs.initialAux ?? ""
            var written = Dictionary(uniqueKeysWithValues: initial.keys.map { ($0, job.io.files[$0] ?? "") })
            var toolWarnings = try job.runAuxiliaryTools(state: &tools, pass: pass, indexStyle: style,
                                                        bibtex: generateBibliography, initial: &initial, written: &written)
            if let inputs = job.io.capture { try captured.merge(inputs) }
            guard let completion = try history.finish(pass: pass, initial: initial, written: written,
                                                       references: job.refs, tools: tools, files: job.io.files) else {
                if reuseImageValidation { nextImages = job.pdfImages.nextPass() }
                continue
            }
            guard !job.refs.missedLastPage else {
                throw BarenError("The final shipout layer requires another auxiliary pass")
            }
            if let warning = completion.warning(pass: pass) { toolWarnings.append(warning) }
            if !toolWarnings.isEmpty {
                document = PageDocument(version: document.version, units: document.units, producer: document.producer,
                                        pages: document.pages, inputs: document.inputs, messages: document.messages + toolWarnings,
                                        dviHeaderFiles: document.dviHeaderFiles,
                                        dviPGFPrologs: document.dviPGFPrologs,
                                        pdfGlyphToUnicodeMappings: document.pdfGlyphToUnicodeMappings,
                                        pdfGenerateUnicode: document.pdfGenerateUnicode, pdfInfo: document.pdfInfo,
                                        pdfMetadataXML: document.pdfMetadataXML,
                                        documentView: document.documentView,
                                        dviEmptyCatalogPuts: document.dviEmptyCatalogPuts,
                                        dviCatalogPuts: document.dviCatalogPuts)
            }
            document = try job.resolveOutputMedia(document)
            try verifyResolvedPaint(document)
            if let frame { document = try frame.physicalDocument(document) }
            if job.pdfDestinationFeatures.contains(.namedXYZ), document.pages.contains(where: { !$0.anchors.isEmpty }) {
                document.pdfXYZDestinations = true
            }
            if !job.pdfResources.outlines.isEmpty {
                document.pdfOutlines = job.pdfResources.outlines
                document.pdfXYZDestinations = true
            }
            document.pdfPageLabels = job.pdfPageLabels
            try finishNavigation(&document)
            try document.resolveHyperrefDestinations()
            try document.markMissingTextLinks()
            try document.bindImages(job.pdfImages)
            if case let .recording(_, reads) = project {
                try reads.shareRasters(job.pdfImages, in: document)
            }
            if frame != nil { try document.checkReaderPaper() }
            let auxiliary = AuxiliaryOutput(passes: pass, status: completion.status, files: try history.retaining(job.io.files),
                                            unresolved: job.refs.unresolved.sorted(), logOnly: job.io.logOnly.isEmpty ? nil : job.io.logOnly,
                                            toolSteps: tools.steps.isEmpty ? nil : tools.steps,
                                            unstableFiles: completion.unstableFiles, cycleLength: completion.cycleLength)
            var portable: PortableProject? = nil
            if captureInputs {
                var packet = captured.project(entry: entry)
                packet.fontProfile = fontProfile == .bundled ? nil : fontProfile
                packet.engineProfile = engineProfile == .standard ? nil : engineProfile
                packet.readerLayout = readerLayout
                packet.generateBibliography = generateBibliography ? true : nil
                packet.generateIndex = (generateIndex || indexStyle != nil) ? true : nil
                packet.indexStyle = indexStyle
                packet.maxPasses = maxPasses == 5 ? nil : maxPasses
                portable = packet
            }
            return MeasuredOutput(output: CompilationOutput(document: document, auxiliary: auxiliary),
                                  engineNS: engineNS, layoutNS: layoutNS, events: events, work: work, portable: portable)
        }
        throw BarenError("Invalid pass limit")
    }

    // The final builder is a large value. Do not reserve its temporaries
    // during macro expansion and any synchronous output callbacks.
    @inline(never)
    private static func layout(_ result: EngineResult, job: EngineJob) throws -> PageDocument {
        var document: PageDocument
        if let rendered = job.renderedDocument {
            document = rendered
        } else if var layout = job.pageProbe {
            // Transfer the live builder to avoid a second pass over rendered
            // pages or copy-on-write duplication of its page storage.
            job.pageProbe = nil
            document = try layout.build(result, fromEvent: job.pageProbeIndex)
        } else {
            var layout = try ParagraphLayout.start(profile: job.fontProfile, compactHandout: job.readerPageFrame?.compactHandout == true,
                                                   trackDVIBoxes: job.acceptsHDvipsPositions,
                                                   japaneseOutput: job.engineProfile.isJapanese)
            layout.observeActiveT1ProtrusionEdge = job.activeT1ProtrusionEdgeObserver
            document = try layout.build(result)
        }
        // A page probe can finish before the final auxiliary replay. Publish
        // the completed job's registrations, not the probe's earlier snapshot.
        document.pdfGlyphToUnicodeMappings = result.pdfGlyphToUnicodeMappings.isEmpty ? nil : result.pdfGlyphToUnicodeMappings
        document.pdfGenerateUnicode = result.pdfGenerateUnicode
        document.pdfInfo = result.pdfInfo
        document.pdfMetadataXML = result.pdfMetadataXML
        return document
    }

    #if !os(WASI)
    public static func compile(entry: String, root: URL) throws -> PageDocument {
        try compile(entry: entry, root: root, readerLayout: nil)
    }

    public static func compile(entry: String, root: URL, readerLayout: ReaderPageLayout?) throws -> PageDocument {
        try compileProject(entry: entry, root: root, readerLayout: readerLayout).document
    }

    public static func compileProject(entry: String, root: URL, maxPasses: Int = 5, texmf: URL? = nil, fontProfile: BarenFontProfile = .bundled, engineProfile: BarenEngineProfile = .standard,
                                      onEvent: (@Sendable (CompilationEvent) -> Void)? = nil) throws -> CompilationOutput {
        try compileProject(entry: entry, root: root, maxPasses: maxPasses, texmf: texmf, fontProfile: fontProfile,
                           engineProfile: engineProfile, readerLayout: nil, onEvent: onEvent)
    }

    public static func compileProject(entry: String, root: URL, maxPasses: Int = 5, texmf: URL? = nil, fontProfile: BarenFontProfile = .bundled, engineProfile: BarenEngineProfile = .standard, readerLayout: ReaderPageLayout?, generateBibliography: Bool = false, generateIndex: Bool = false, indexStyle: String? = nil,
                                      onEvent: (@Sendable (CompilationEvent) -> Void)? = nil) throws -> CompilationOutput {
        let project = try ProjectInputs.sources(root: root, texmf: texmf, engineProfile: engineProfile)
        return try compileProject(entry: entry, project: project, maxPasses: maxPasses, fontProfile: fontProfile, engineProfile: engineProfile, readerLayout: readerLayout, generateBibliography: generateBibliography, generateIndex: generateIndex, indexStyle: indexStyle, onEvent: onEvent).output
    }

    public static func portableProject(entry: String, root: URL, texmf: URL? = nil, maxPasses: Int = 5, fontProfile: BarenFontProfile = .bundled, engineProfile: BarenEngineProfile = .standard) throws -> PortableProject {
        try portableProject(entry: entry, root: root, texmf: texmf, maxPasses: maxPasses, fontProfile: fontProfile,
                            engineProfile: engineProfile, readerLayout: nil)
    }

    public static func portableProject(entry: String, root: URL, texmf: URL? = nil, maxPasses: Int = 5, fontProfile: BarenFontProfile = .bundled, engineProfile: BarenEngineProfile = .standard, readerLayout: ReaderPageLayout?, generateBibliography: Bool = false, generateIndex: Bool = false, indexStyle: String? = nil) throws -> PortableProject {
        let project = try ProjectInputs.sources(root: root, texmf: texmf, engineProfile: engineProfile)
        let measured = try compileProject(entry: entry, project: project, maxPasses: maxPasses, captureInputs: true, fontProfile: fontProfile, engineProfile: engineProfile, readerLayout: readerLayout, generateBibliography: generateBibliography, generateIndex: generateIndex, indexStyle: indexStyle)
        guard let portable = measured.portable else { throw BarenError("Project inputs were not captured") }
        return portable
    }

    package static func compileMeasured(entry: String, root: URL) throws -> (document: PageDocument, engineNS: UInt64, layoutNS: UInt64, events: Int) {
        let result = try measureJob(entry: entry, root: root)
        return (result.document, result.engineNS, result.layoutNS, result.events)
    }

    package static func measureJob(entry: String, root: URL, texmf: URL? = nil, fontProfile: BarenFontProfile = .bundled, engineProfile: BarenEngineProfile = .standard) throws ->
        (document: PageDocument, engineNS: UInt64, layoutNS: UInt64, events: Int, work: CompilationWork) {
        let project = try ProjectInputs.sources(root: root, texmf: texmf, engineProfile: engineProfile)
        let measured = try compileProject(entry: entry, project: project, maxPasses: 5, fontProfile: fontProfile, engineProfile: engineProfile)
        return (measured.output.document, measured.engineNS, measured.layoutNS, measured.events, measured.work)
    }

    #endif

    // An earlier pass can still change its page list after aux replay. Check
    // the document actually returned, including single-pass and unstable jobs.
    static func finishNavigation(_ document: inout PageDocument) throws {
        // Working layout claims can outlive a detached box or miss a name
        // spliced by unpacking. Collect all shipped names first for forward links.
        var shippedNames: Set<String> = []
        for (index, page) in document.pages.enumerated() {
            for anchor in page.anchors {
                guard !anchor.id.isEmpty, shippedNames.insert(anchor.id).inserted else {
                    throw BarenError("Empty or duplicate anchor on shipped page \(index + 1): \(anchor.id)")
                }
            }
        }
        let destinations = ShippedDestinations(document.pages)
        if let items = document.pdfOutlines {
            document.pdfOutlines = try PDFOutline.finalized(items, targets: destinations)
        }
        // pdfTeX ships the page and warns about a name that no page defines.
        // Keep every item of the manuscript, but mark it as inert.
        var links: [String] = []
        for (index, page) in document.pages.enumerated() {
            for (position, link) in (page.pdfLinks ?? []).enumerated() {
                if let uri = link.uri {
                    guard link.target.isEmpty, PDFLinkAnnotation.validURI(uri) else { throw BarenError("Invalid PDF URI") }
                } else if !destinations.contains(link.target) {
                    document.pages[index].pdfLinks?[position].unresolved = true
                    links.append(link.target)
                }
            }
        }
        document.reportMissing("pdfTeX warning: \(links.count) link(s)", links)
        let bookmarks = (document.pdfOutlines ?? []).filter { $0.unresolved == true }.map(\.target)
        document.reportMissing("pdfTeX warning: \(bookmarks.count) bookmark(s)", bookmarks)
    }

    private static func verifyResolvedPaint(_ document: PageDocument) throws {
        guard document.pages.allSatisfy({ $0.pendingHatches.isEmpty }) else {
            throw BarenError("Unresolved hatch fill in output document")
        }
    }

    /// Export a complete document, observing cancellation and the caller's
    /// time limit before encoding and before returning any bytes.
    public static func json(_ document: PageDocument) throws -> Data {
        try PageResponseJSON.joined(jsonParts(document))
    }

    private static func jsonParts(_ document: PageDocument) throws -> [Data] {
        try document.validateExportFormat()
        try verifyResolvedPaint(document)
        try JobDeadline.check()
        #if !os(WASI) && compiler(>=6.0) && canImport(Synchronization)
        if #available(macOS 15, iOS 18, watchOS 11, tvOS 18, visionOS 2, *), !document.pages.isEmpty {
            let short = document.pages.count < 4
            do {
                return try PageResponseJSON.documentParts(document)
            } catch where short || error is EncodingError {
                // Reproduce the full Foundation coding path, including page
                // and array indices, for a malformed caller-supplied value.
                // In a short document that value also takes precedence over
                // an interruption, which is reported after the encoding.
                if !short { try JobDeadline.check() }
            }
        }
        #endif
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let bytes = try encoder.encode(document)
        try JobDeadline.check()
        return [bytes]
    }

    #if !os(WASI)
    static func resource(_ name: String, _ ext: String) throws -> Data {
        if name == "barenroman", ext == "tfm" { return Data(PackageResources.barenroman_tfm) }
        guard let url = BarenHTMLAssets.url(forResource: name, withExtension: ext) else {
            throw BarenError("Missing bundled resource: " + name + "." + ext)
        }
        return try Data(contentsOf: url)
    }

    /// Only the outer dictionary uses Swift keys. Within a face, JavaScript
    /// indexes glyphs by exact scalar sequence. Bridging those objects through
    /// [String: Any] can merge e.g. U+2126 and U+03A9 on Linux.
    static func bundledDisplayFaces(_ data: Data, selecting names: Set<String>) throws -> [String: String] {
        let malformed = BarenError("Malformed bundled glyph data")
        guard let catalog = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              catalog.values.allSatisfy({ $0 is [String: Any] }) else { throw malformed }

        // The input is validated JSON with an object per face. Copy just the
        // selected objects verbatim, ignoring braces inside JSON strings.
        var selected: [String: String] = [:]
        var seen = Set<String>()
        var depth = 0, objectStart = 0
        var quoted: Int?, name: String?
        var escaped = false
        let decoder = JSONDecoder()
        // Data's iterator is an opaque call per byte. Copy a large catalog
        // in blocks instead of holding it twice.
        let block = 64 * 1024
        let bytes = stride(from: data.startIndex, to: data.endIndex, by: block).lazy.flatMap {
            [UInt8](data[$0..<min($0 + block, data.endIndex)])
        }
        for (index, byte) in zip(data.indices, bytes) {
            if let start = quoted {
                if escaped { escaped = false }
                else if byte == 0x5C { escaped = true }
                else if byte == 0x22 {
                    if depth == 1 {
                        name = try decoder.decode(String.self, from: data[start...index])
                    }
                    quoted = nil
                }
            } else if byte == 0x22 {
                quoted = index
            } else if byte == 0x7B {
                if depth == 1 { objectStart = index }
                depth += 1
            } else if byte == 0x7D {
                depth -= 1
                if depth == 1 {
                    guard let key = name, seen.insert(key).inserted else { throw malformed }
                    if names.contains(key) {
                        selected[key] = String(decoding: data[objectStart...index], as: UTF8.self)
                    }
                    name = nil
                }
            }
        }
        guard seen == Set(catalog.keys) else { throw malformed }
        return selected
    }

    public static func html(_ document: PageDocument) throws -> String {
        try html(document, psnfssTimes: nil)
    }

    /// Choose a bitmap origin for both the displayed SVG and its printed PDF.
    /// The document's logical positions and compilation cache remain unchanged.
    public static func html(_ document: PageDocument, bitmapOrigin: BarenBitmapOrigin) throws -> String {
        try html(document, psnfssTimes: nil, bitmapOrigin: bitmapOrigin)
    }

    /// Export with optional, locally prepared ps2pk35 outlines. The TeX metrics
    /// and source text come from the same page document in both cases.
    ///
    /// - Experimental: This declaration can change in a minor release.
    public static func html(_ document: PageDocument, psnfssTimes: PSNFSSTimesPrintCatalog?) throws -> String {
        try html(document, psnfssTimes: psnfssTimes, bitmapOrigin: .metafont)
    }

    /// - Experimental: This declaration can change in a minor release.
    public static func html(_ document: PageDocument, psnfssTimes: PSNFSSTimesPrintCatalog?, bitmapOrigin: BarenBitmapOrigin) throws -> String {
        try html(document, newTX: nil, psnfssTimes: psnfssTimes, bitmapOrigin: bitmapOrigin)
    }

    /// Use a caller-supplied local catalog for NewTX glyphs. No font files
    /// are located or opened on behalf of a TeX input.
    ///
    /// - Experimental: This declaration can change in a minor release.
    public static func html(_ document: PageDocument, newTX: NewTXDisplayCatalog?,
                            psnfssTimes: PSNFSSTimesPrintCatalog? = nil,
                            bitmapOrigin: BarenBitmapOrigin = .metafont) throws -> String {
        try html(document, psnfssMath: nil, newTX: newTX, psnfssTimes: psnfssTimes, bitmapOrigin: bitmapOrigin)
    }

    /// Render virtual PSNFSS math with a locally generated, verified catalog.
    /// Only faces used by the document are embedded in the resulting HTML.
    ///
    /// - Experimental: This declaration can change in a minor release.
    public static func html(_ document: PageDocument, psnfssMath: PSNFSSMathDisplayCatalog?,
                            newTX: NewTXDisplayCatalog? = nil, psnfssTimes: PSNFSSTimesPrintCatalog? = nil,
                            bitmapOrigin: BarenBitmapOrigin = .metafont) throws -> String {
        try buildHTML(document, psnfssMath: psnfssMath, newTX: newTX, psnfssTimes: psnfssTimes,
                      bitmapOrigin: bitmapOrigin, writePages: nil)
    }

    // The CLI stages pages.json before auxiliary data and HTML. Use exactly
    // those bytes in the template. Never accept bytes supplied by a caller.
    // Standalone HTML keeps its original validation and encoding order.
    package static func buildHTML(_ document: PageDocument, psnfssMath: PSNFSSMathDisplayCatalog?,
                                  newTX: NewTXDisplayCatalog?, psnfssTimes: PSNFSSTimesPrintCatalog?,
                                  bitmapOrigin: BarenBitmapOrigin, writePages: ((Data) throws -> Void)?) throws -> String {
        try prepareHTML(document, psnfssMath: psnfssMath, newTX: newTX, psnfssTimes: psnfssTimes,
                        bitmapOrigin: bitmapOrigin, writePages: writePages.map { write in
                            { parts in try write(PageResponseJSON.joined(parts)) }
                        }).string()
    }

    package static func prepareHTML(_ document: PageDocument, psnfssMath: PSNFSSMathDisplayCatalog?,
                                    newTX: NewTXDisplayCatalog?, psnfssTimes: PSNFSSTimesPrintCatalog?,
                                    bitmapOrigin: BarenBitmapOrigin, glyphMetadata: Bool = true,
                                    writePages: (([Data]) throws -> Void)?) throws -> PreparedPageHTML {
        let encoded: [Data]?
        if let writePages {
            let data = try jsonParts(document)
            try writePages(data)
            encoded = data
        } else {
            try document.validateExportFormat()
            encoded = nil
        }
        let usedFaces = Set(document.pages.lazy.flatMap { $0.runs.compactMap(\.textFace) })
        try TextFace.requireKnown(usedFaces)
        // A caller may have decoded and edited the link table. Recompute
        // its device rectangles from the actual paint order before handing
        // a hit area to the DOM, even for repeated links to the same name.
        if document.dviHyperrefLinks != nil || document.pages.contains(where: { page in
            page.rules.contains { $0.dviHyperref?.kind == .annotation }
        }) {
            _ = try document.classicDVI()
        }
        var template = String(decoding: try resource("page", "html"), as: UTF8.self)
        if !glyphMetadata {
            // Keep the complete embedded PageDocument, including origins and source positions.
            // The host only needs to avoid duplicating those fields on every SVG glyph.
            template = template.replacingOccurrences(of: #"<main id="pages">"#,
                                                     with: #"<main id="pages" data-baren-glyph-metadata="off">"#)
        }
        if bitmapOrigin != .metafont {
            template = template.replacingOccurrences(
                of: "<script type=\"application/json\" id=\"baren-document\">",
                with: "<script type=\"application/json\" id=\"baren-document\" data-bitmap-origin=\"" + bitmapOrigin.rawValue + "\">")
        }
        var values = [String: String]()
        for (face, file, marker) in [(TextFace.bold, "cmunbx", "__BAREN_BOLD_FONT_DATA__"),
                                      (.slanted, "cmunsl", "__BAREN_SLANTED_FONT_DATA__")] {
            if usedFaces.contains(face) {
                values[marker] = try resource(file, "ttf").base64EncodedString()
            } else {
                template = template.components(separatedBy: "\n").filter { !$0.contains(marker) }.joined(separator: "\n")
            }
        }
        let japaneseFonts = Set(document.pages.flatMap { $0.runs.compactMap(\.japaneseFont) })
        for (metrics, file, marker) in [(["jis", "min5", "min6", "min7", "min8", "min9", "min10", "upjisr-h", "ujlreq", "ujlreq-jidori"], "BarenJPMincho", "__BAREN_JP_FONT__"),
                                       (["jisg", "goth5", "goth6", "goth7", "goth8", "goth9", "goth10", "upjisg-h", "ujlreqg", "ujlreqg-jidori"], "BarenJPGothic", "__BAREN_JP_GOTHIC__")] {
            if !japaneseFonts.isDisjoint(with: metrics) {
                values[marker] = try resource(file, "woff2").base64EncodedString()
            } else {
                template = template.components(separatedBy: "\n").filter { !$0.contains(marker) }.joined(separator: "\n")
            }
        }
        var cmNames = Set(document.pages.flatMap { $0.runs.compactMap(\.texFont) })
        if usedFaces.contains(.smallCaps) { cmNames.insert("cmcsc10") }
        if usedFaces.contains(.italic) { cmNames.insert("cmti10") }
        let needsECOriginal = cmNames.contains { $0.hasPrefix("ec") || $0.hasPrefix("tc") }
        let fontArchives: String
        if needsECOriginal {
            let archive = try resource("EC-Original", "zip").base64EncodedString()
            fontArchives = "<details class=\"screen-only\"><summary>Font sources</summary><p><a download=\"EC-Original.zip\" href=\"data:application/zip;base64," + archive + "\">Original EC font distribution and license (ZIP)</a></p></details>"
        } else { fontArchives = "" }
        values["__BAREN_FONT_ARCHIVES__"] = fontArchives
        var cm = "{}"
        var notice = String(decoding: try resource("CMU-Fonts-OFL", "txt"), as: UTF8.self)
        if document.pages.contains(where: { $0.runs.contains { $0.japaneseFont != nil } }) {
            notice += "\n\n" + String(decoding: try resource("HaranoAji-OFL", "txt"), as: UTF8.self)
        }
        if !cmNames.isEmpty {
            var used: [String: String] = [:]
            func catalog(_ font: String) -> String {
                if DvipsTextFace.accepts(font) { return "BarenDvipsDisplay" }
                if PSNFSSTimesFace(rawValue: font) != nil { return "BarenPSNFSSTimesDisplay" }
                if PSNFSSCompanion.names.contains(font) { return "BarenPSNFSSCompanionDisplay" }
                if PSNFSSCourierFace(rawValue: font) != nil { return "BarenPSNFSSCourierDisplay" }
                if PSNFSSHelveticaFace(rawValue: font) != nil { return "BarenPSNFSSHelveticaDisplay" }
                if PSNFSSPalatinoFace(rawValue: font) != nil { return "BarenPSNFSSPalatinoDisplay" }
                if font.hasPrefix("lm") || font.hasPrefix("rm-lm") { return "BarenLatinModernDisplay" }
                if font.hasPrefix("bbm") { return "BarenBBMDisplay" }
                if font.hasPrefix("ec") { return "BarenECDisplay" }
                return font.hasPrefix("tc") ? "BarenCompanionDisplay" : "cm-display"
            }
            var packaged = cmNames
            func addLocal(_ names: Set<String>, _ display: LocalDisplayCatalog?, required: String) throws {
                guard !names.isEmpty else { return }
                guard let display else { throw BarenError(required) }
                let faces = try display.displayFaces(names, in: document)
                try used.merge(faces) { _, _ in throw BarenError("Duplicate TeX display face") }
                notice += "\n\n" + display.notice
                packaged.subtract(names)
            }
            try addLocal(packaged.intersection(PSNFSSMath.allCases.map(\.rawValue)), psnfssMath?.display,
                         required: "PSNFSS math display requires virtual font outlines")
            try addLocal(packaged.intersection(NewTXFonts.names), newTX?.display,
                         required: "NewTX display catalog required. See Notices/NewTX.md")
            for name in packaged.intersection(FontAwesomeFree.names) {
                guard let asset = FontAwesomeFree.displayAsset(name) else {
                    throw BarenError("Unavailable Font Awesome display face")
                }
                for page in document.pages {
                    for run in page.runs where run.texFont == name {
                        guard run.texSlot == FontAwesomeFree.circle else {
                            throw BarenError("Unavailable Font Awesome display slot")
                        }
                    }
                }
                used[name] = String(decoding: try resource(asset, "json"), as: UTF8.self)
                packaged.remove(name)
            }
            if packaged.remove(TXTextRing.font) != nil {
                for page in document.pages {
                    for run in page.runs where run.texFont == TXTextRing.font {
                        guard run.texSlot == TXTextRing.slot else { throw BarenError("Unavailable TX display slot") }
                    }
                }
                used[TXTextRing.font] = String(decoding: try resource("BarenTXRing", "json"), as: UTF8.self)
            }
            let groups = Dictionary(grouping: packaged, by: catalog)
            for (database, license) in [("cm-display", "AMS-Fonts-OFL"),
                                        ("BarenCompanionDisplay", "EC-Fonts-License"),
                                        ("BarenBBMDisplay", "BarenBBM-License"),
                                        ("BarenECDisplay", "EC-Fonts-License"),
                                        ("BarenLatinModernDisplay", "BarenLatinModern-License"),
                                        ("BarenPSNFSSTimesDisplay", "BarenPSNFSSTimes-License"),
                                        ("BarenPSNFSSCompanionDisplay", "BarenPSNFSSCompanion-License"),
                                        ("BarenDvipsDisplay", "BarenDvips-License"),
                                        ("BarenPSNFSSCourierDisplay", "BarenPSNFSSCourier-License"),
                                        ("BarenPSNFSSHelveticaDisplay", "BarenPSNFSSHelvetica-License"),
                                        ("BarenPSNFSSPalatinoDisplay", "BarenPSNFSSPalatino-License")] {
                guard let names = groups[database] else { continue }
                let data = try resource(database, "json")
                // Only the local Times overlay needs mutable faces. Its keys
                // are checked for canonical collisions by test_cm_glyph_metadata.
                if database == "BarenPSNFSSTimesDisplay", let psnfssTimes {
                    guard let all = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                        throw BarenError("Malformed bundled glyph data: " + database)
                    }
                    for name in names {
                        guard let original = all[name] as? [String: Any] else {
                            throw BarenError("Missing PSNFSS Times display face: " + name)
                        }
                        let face = try psnfssTimes.displayFace(name, original: original)
                        let bytes = try JSONSerialization.data(withJSONObject: face, options: [.sortedKeys, .withoutEscapingSlashes])
                        used[name] = String(decoding: bytes, as: UTF8.self)
                    }
                    notice += "\n\n" + psnfssTimes.notice
                } else {
                    let faces = try bundledDisplayFaces(data, selecting: Set(names))
                    try used.merge(faces) { _, _ in throw BarenError("Duplicate TeX display face") }
                    notice += "\n\n" + String(decoding: try resource(license, "txt"), as: UTF8.self)
                }
            }
            guard used.count == cmNames.count else { throw BarenError("Unknown TeX display font in page document") }
            let encoder = JSONEncoder()
            let members = try used.sorted { $0.key < $1.key }.map { name, face in
                String(decoding: try encoder.encode(name), as: UTF8.self) + ":" + face
            }
            cm = ("{" + members.joined(separator: ",") + "}").replacingOccurrences(of: "<", with: "\\u003c")
        }
        let script = String(decoding: try resource("render", "js"), as: UTF8.self)
        let json = try encoded ?? jsonParts(document)
        values["__BAREN_FONT_DATA__"] = try resource("cmunrm", "otf").base64EncodedString()
        values["__BAREN_FONT_LICENSE__"] = notice.replacingOccurrences(of: "--", with: "- -")
        values["__BAREN_CM_DISPLAY__"] = cm
        values["__BAREN_RENDERER__"] = script
        return try PreparedPageHTML(template: template, values: values, chunks: json)
    }
    #endif
}
