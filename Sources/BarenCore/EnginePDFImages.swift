#if os(WASI)
import FoundationEssentials
#else
import Foundation
#endif

/// One validated, unmodified, non-interlaced RGB8 or RGBA8 PNG in the virtual input.
/// The same stream can be used by several placements on different pages.
public struct PageRaster: Codable, Sendable {
    public let pixelWidth, pixelHeight: Int
    public let png: Data
}

/// Origin of an image within a TeX box. Coordinates have the same downward
/// vertical axis as the rest of the page. A form adds an explicit clip box.
struct PDFImageBox: Sendable, Equatable {
    let asset: Int
    let width, height: Int64
    let pixelBoxWidth, pixelBoxHeight: Int64
    var left: Int64 = 0
    var baseline: Int64 = 0
    var clips = false
    var vector: [PDFDrawing]? = nil
    var formObject: Int? = nil
    // Each RGBA scan owns a mask, even if its PNG bytes are shared.
    var alphaImage: Int? = nil

    /// A form's clip belongs to the form, not to the image inside it.
    /// Convert the downward TeX baseline offset to upward PDF coordinates.
    var vectorPlacement: [PDFDrawing]? {
        guard let vector, clips else { return vector }
        let unit = PGFDriver.spPerBP
        let frame = [Double(height) / unit, Double(width) / unit, 0, 0]
        let offset = [1, 0, 0, 1, Double(left) / unit, -Double(baseline) / unit]
        return [.save, .geometry(.rectangle(frame)), .clip(evenOdd: false), .geometry(.newPath),
                .geometry(.transform(offset))] + vector + [.restore]
    }
}

/// pdfTeX shares imported dictionaries only while the same PDF has
/// outstanding image references. Once they have all been written a new
/// image scan reopens the file. Copying an existing box never reopens it.
struct PDFImageWrites {
    private struct Pending {
        var remaining = 0
        var copied = false
    }

    private var pending: [String: Pending] = [:]
    private var sourceOf: [Int: (path: String, objects: Int, streams: Int)] = [:]
    private var forms = Set<Int>()
    private var masks = Set<Int>()
    private var importedObjects = 0
    private var importedStreams = 0
    private var groupReserved = false

    // The first RGBA scan reserves one shared transparency group. Its
    // dictionary is written only with the first mask. Each mask is itself
    // a stream and cannot be placed in a compressed object stream.
    mutating func reserveTransparencyGroup() { groupReserved = true }
    var formCount: Int { forms.count }
    var importedDictionaries: Int { importedObjects - importedStreams + (masks.isEmpty ? 0 : 1) }
    var count: Int { formCount + importedObjects + masks.count + (groupReserved ? 1 : 0) }
    var pages = 0
    var fonts = Set<String>()
    // PK fonts are embedded as Type 3. Each physical size needs its
    // own font object even when the TFM design name is shared.
    var bitmapFonts = Set<FontInstance>()

    // Page dictionaries, their resource dictionaries and content streams,
    // one parent per group of six pages, and one Type 1 object per face.
    // Upper tree nodes and font programs are written at document close.
    var pageObjects: Int { 3 * pages + (pages + 5) / 6 + fonts.count + bitmapFonts.count }

    mutating func register(_ id: Int, path: String, importedObjects: Int, streams: Int = 0) {
        pending[path, default: Pending()].remaining += 1
        sourceOf[id] = (path, importedObjects, streams)
    }

    mutating func include(_ box: PDFImageBox) {
        if let id = box.formObject { forms.insert(id) }
        if let id = box.alphaImage { masks.insert(id) }
        guard let file = sourceOf.removeValue(forKey: box.asset), var open = pending[file.path] else { return }
        if !open.copied {
            importedObjects += file.objects
            importedStreams += file.streams
        }
        open.copied = true
        open.remaining -= 1
        pending[file.path] = open.remaining == 0 ? nil : open
    }
}

struct PDFImageStore {
    var written = PDFImageWrites()
    var assets: [Int: PageRaster] = [:]
    private typealias PNGInfo = (metrics: RGBPNG.Metrics, scanlineBytes: Int, profile: Range<Int>?)
    // Hashing reads the whole image. A pass looks each one up several times,
    // so carry the hash with the bytes. Equality still compares every byte.
    private struct Source: Hashable {
        let bytes: Data
        private let hash: Int
        init(_ bytes: Data) {
            self.bytes = bytes
            hash = bytes.hashValue
        }
        static func == (left: Self, right: Self) -> Bool { left.hash == right.hash && left.bytes == right.bytes }
        func hash(into hasher: inout Hasher) { hasher.combine(hash) }
    }
    private var validated: [Source: (id: Int, info: PNGInfo)] = [:]
    private var previous: [Source: PNGInfo] = [:]
    private(set) var reusedRasters = 0
    var figures = PDFFigureStore()
    var images: [Int: PDFImageBox] = [:]
    var forms: [Int: PDFImageBox] = [:]
    var lastImage = 0
    var lastForm = 0
    // Work budget across distinct assets. Each scan still has the
    // 8 MiB scanline ceiling and keeps at most 32 KiB of inflated history.
    static let validationLimit = 64 * 1024 * 1024
    var validatedScanlineBytes = 0
    var count: Int { images.count + forms.count }

    func nextPass() -> Self {
        var next = Self()
        next.figures = figures.nextPass()
        next.previous = validated.mapValues { $0.info }
        return next
    }

    func presentation(of source: Data, in document: PageDocument) -> (png: Data, profile: Range<Int>?)? {
        guard let known = validated[Source(source)],
              let output = document.rasterImages?["png" + String(known.id)] else { return nil }
        return (output.png, known.info.profile)
    }

    mutating func raster(_ bytes: Data, id: Int) throws -> (id: Int, metrics: RGBPNG.Metrics) {
        let source = Source(bytes)
        if let known = validated[source] { return (known.id, known.info.metrics) }
        let remaining = Self.validationLimit - validatedScanlineBytes
        let png: PNGInfo
        try JobDeadline.check()
        if let prior = previous.removeValue(forKey: source), prior.scanlineBytes <= remaining {
            png = prior
            reusedRasters += 1
        } else {
            // Retain at most one pass worth of input. If the budget changed,
            // validate again so failures still point at the current scan.
            previous = [:]
            png = try RGBPNG.validate(Array(bytes), remaining: remaining)
        }
        validatedScanlineBytes += png.scanlineBytes
        validated[source] = (id, png)
        // pdfTeX emits the original samples in DeviceRGB. Only the
        // presentation copy loses iCCP. Source identity, dependencies,
        // size, and the cache key use the full original bytes.
        var display = bytes
        if let range = png.profile {
            let base = display.startIndex
            display.removeSubrange((base + range.lowerBound)..<(base + range.upperBound))
        }
        assets[id] = PageRaster(pixelWidth: png.metrics.width, pixelHeight: png.metrics.height, png: display)
        return (id, png.metrics)
    }
}

extension EngineJob {
    func nextPDFAssetID(at point: SourcePoint, pattern: Bool = false) throws -> Int {
        if !preamble || !pattern { try advanceLayoutProbe() }
        let count = pdfImages.count + pdfResources.hatches.count
        let kind = pattern ? "pattern" : "image"
        guard count < 4096,
              let shipped = pageProbe?.pdfAssetShipoutCount ?? (preamble && pattern ? 0 : nil),
              shipped >= pdfImages.written.pages, shipped > 0 || !dviOutput.firstHookChecked else {
            throw fail("PDF \(kind) object numbering outside the supported range is unsupported", at: point)
        }
        if shipped > 0 {
            guard !pattern, pdfResources.hatches.isEmpty,
                  canNumberShippedImages,
                  !isRunningNativeCustomOutput, !isMeasuringNativeColumn,
                  !isApplyingPageCounterActions, standardOutputDimensions == nil,
                  !isPackingRunningPageMaterial, let pages = pageProbe?.shippedPDFPages else {
                throw fail("Unsupported PDF \(kind) object numbering after shipout", at: point)
            }
            try includeShippedPDFObjects(pages, at: point)
        }
        return nextPDFObjectNumber()
    }

    // The bound OT1 and T1 text VFs use one 8r face. Small caps mix
    // sizes of that same face. Do not infer a binding for arbitrary TFMs.
    private static let psnfssTextPDFNames: [String: String] = {
        let names = PSNFSSTimesFace.allCases.map(\.rawValue) + PSNFSSCourierFace.allCases.map(\.rawValue)
            + PSNFSSHelveticaFace.allCases.map(\.rawValue) + PSNFSSPalatinoFace.allCases.map(\.rawValue)
        return Dictionary(uniqueKeysWithValues: names.map { name in
            var stem = String(name.dropLast(2))
            if stem.last == "c" { stem.removeLast() }
            return (name, stem + "8r")
        })
    }()

    // VF warning packets, the T1 compound word mark and the visible
    // space (drawn with rules) do not select an 8r font in the PDF.
    private func usesPhysicalTextFont(_ font: String, run: GlyphRun) throws -> Bool {
        func usesFont(_ slot: UInt8) -> Bool {
            guard slot != 32, slot != 23 || !font.hasSuffix("8t") else { return false }
            return PSNFSSTimesFace(rawValue: font)?.missingGlyph(slot) == nil
                && PSNFSSCourierFace(rawValue: font)?.missingGlyph(slot) == nil
                && PSNFSSHelveticaFace(rawValue: font)?.missingGlyph(slot) == nil
                && PSNFSSPalatinoFace(rawValue: font)?.missingGlyph(slot) == nil
        }
        if let slot = run.texSlot { return usesFont(slot) }
        guard run.texFont == nil else { throw fail("Missing virtual text slot for PDF image numbering") }
        let face = try StockTextFace.select(run.textFace ?? .regular, at: run.sizeSP)
        return try face.shape(run.text, at: run.sizeSP).glyphs.contains { usesFont($0.slot) }
    }

    private func includeShippedPDFFonts(_ runs: [GlyphRun], at point: SourcePoint) throws {
        for run in runs {
            guard fontProfile == .computerModern, run.link == nil, run.japaneseFont == nil,
                  run.texFont != nil || run.role != "math" else {
                throw fail("PDF image numbering requires known Computer Modern page fonts", at: point)
            }
            // The probe precedes expandStockText, so ordinary text may
            // still be a whole run. Use the same optical substitution.
            let font = try run.texFont ?? StockTextFace.select(run.textFace ?? .regular, at: run.sizeSP).name
            if PSNFSSCompanion.names.contains(font) {
                // Each supported packet in these Times and Courier
                // 8c VFs paints one glyph from the same 8r face as
                // the body. A symbol must not reserve a second font.
                guard let slot = run.texSlot, PSNFSSCompanion.supportedSlots.contains(slot) else {
                    throw fail("Unsupported TS1 packet for PDF image numbering after shipout", at: point)
                }
                pdfImages.written.fonts.insert(String(font.dropLast()) + "r")
                continue
            }
            if let physical = Self.psnfssTextPDFNames[font] {
                if !pdfImages.written.fonts.contains(physical), try usesPhysicalTextFont(font, run: run) {
                    pdfImages.written.fonts.insert(physical)
                }
                continue
            }
            if let math = PSNFSSMath(rawValue: font), let slot = run.texSlot {
                pdfImages.written.fonts.insert(try math.physicalPDFName(slot))
                continue
            }
            if font.hasPrefix("bbm"), try MathFont.catalog.get()[font] != nil {
                pdfImages.written.bitmapFonts.insert(FontInstance(name: font, size: run.sizeSP))
                continue
            }
            // The stock Computer Modern TS1 faces are physical fonts.
            // Each design has its own PDF font, shared by all its slots.
            // PSNFSS companions above are virtual and share the body face.
            if font.hasPrefix("tc"), let slot = run.texSlot,
               try TextCompanion.physicalWidth(of: slot, in: font, at: run.sizeSP) != nil {
                pdfImages.written.fonts.insert(font)
                continue
            }
            guard try StockTextFace.catalog.get()[font] != nil ||
                    ((font.hasPrefix("cm") || font.hasPrefix("msam") || font.hasPrefix("msbm"))
                     && MathFont.catalog.get()[font] != nil) else {
                throw fail("Unsupported PDF font for image numbering after shipout", at: point)
            }
            pdfImages.written.fonts.insert(font)
        }
    }

    // LaTeX writes a plain label to the auxiliary file. Baren keeps a
    // position for the reader, but pdfTeX allocates no destination for
    // that write. Keep rejecting unclassified targets and text links.
    private var canNumberShippedImages: Bool {
        guard pdfDestinationFeatures.intersection([.link, .unclassifiedAnchor]).isEmpty else { return false }
        return !pdfDestinationFeatures.contains(.logicalAnchor)
            || (!usesHPDFTeXPackage && pdfResources.hyperrefPageAnchors.isEmpty)
    }

    func includeShippedPDFObjects(_ pages: ArraySlice<BarenPage>, at point: SourcePoint) throws {
        for page in pages.dropFirst(pdfImages.written.pages) {
            try spend(page.runs.count + page.rules.count + 1)
            if usesHPDFTeXPackage || !pdfResources.hyperrefPageAnchors.isEmpty {
                let index = pdfImages.written.pages
                guard pdfResources.hyperrefPageAnchors.indices.contains(index) else {
                    throw fail("Missing PDF page anchor state before image scan", at: point)
                }
                if let anchor = pdfResources.hyperrefPageAnchors[index].target { pdfResources.includeDestination(anchor) }
            }
            if !pdfDestinationFeatures.contains(.logicalAnchor) {
                for target in page.anchors { pdfResources.includeDestination(target) }
            } else if pdfDestinationFeatures.contains(.namedXYZ), !page.anchors.isEmpty {
                guard pdfResources.anchorOrigins.complete else {
                    throw fail("PDF anchor origin limit exceeded for image numbering after shipout", at: point)
                }
                try spend(page.anchors.count)
                for target in page.anchors {
                    switch pdfResources.anchorOrigins[target.id] {
                    case .destination: pdfResources.includeDestination(target)
                    case .label: continue
                    case .ambiguous: throw fail("Ambiguous PDF destination for image numbering after shipout", at: point)
                    }
                }
            }
            try includeShippedPDFFonts(page.runs, at: point)
            // The probe still owns the uncomposed body. A previous picture
            // or wrapper can have selected a font never used in that body.
            // Only text layers survive registerShipoutLayer. Count their
            // resources without copying the page or resolving its links.
            if let layers = shipoutLayers[pdfImages.written.pages] {
                for case let layer? in [layers.legacyPrefix, layers.background, layers.foreground, layers.lastPage] {
                    try spend(layer.runs.count)
                    try includeShippedPDFFonts(layer.runs, at: point)
                }
            }
            if let incoming = page.edgeLink(incoming: true, role: .header),
               let coverage = shipoutLayers[pdfImages.written.pages]?.backgroundCoverage,
               case .point = coverage {
                pdfResources.includeLink(coverage.pointStart(for: incoming, box: PDFLinkBox(.picture)))
            }
            for rule in page.rules {
                if let link = rule.pdfLink { pdfResources.includeLink(link.boundary) }
                guard let marker = rule.pgf else { continue }
                switch marker.body {
                case .pdfImage(let image): pdfImages.written.include(image)
                case .pdfLiteral, .pageTransform: break
                default: throw fail("Unknown PDF page resources after shipout", at: point)
                }
            }
            pdfImages.written.pages += 1
        }
    }

    func scanPDFImage(at point: SourcePoint, immediate: Bool = false) throws {
        try checkPDFHeader(at: point)
        guard !isPackingRunningHead, !isPackingStandardOutputLayer, !inMathMode else {
            throw fail("A PDF image in this output context is unsupported", at: point)
        }
        if try glueKeyword("attr") {
            guard try expandedPDFText().isEmpty else { throw fail("PDF image attributes are unsupported", at: point) }
        }
        if try glueKeyword("page") {
            guard try integer() == 1 else { throw fail("Only page 1 of an image is supported", at: point) }
        }
        for keyword in ["mediabox", "cropbox", "bleedbox", "trimbox", "artbox"] {
            if try glueKeyword(keyword) { break }
        }
        guard let input = try pdfFileInput(deferBranchAt: nil, imageAt: point) else {
            throw fail("Missing PDF image input", at: point)
        }
        if let asset = io.convertedEPS[input.path]?.image {
            let id = try nextPDFAssetID(at: point)
            let box = PDFImageBox(asset: id, width: asset.widthSP, height: asset.heightSP,
                pixelBoxWidth: asset.widthSP, pixelBoxHeight: asset.heightSP, vector: asset.commands)
            pdfImages.images[id] = box
            pdfImages.written.register(id, path: input.path, importedObjects: asset.importedObjectCount)
            if immediate { pdfImages.written.include(box) }
            pdfImages.lastImage = id
            return
        }
        let bytes: Data
        switch input.file {
        case .bytes(let data), .decodedUTF8(_, let data): bytes = data
        case .text: throw fail("Expected a binary RGB or RGBA PNG input", at: point)
        }
        let id = try nextPDFAssetID(at: point)
        if bytes.starts(with: "%PDF-".utf8) {
            guard let header = pdfResources.header, header.major > 1 || header.minor >= 4 else {
                throw fail("PDF figure requires PDF 1.4 or later", at: point)
            }
            let figure: PDFFigureStore.Figure
            do { figure = try pdfImages.figures.resolve(bytes, at: point) }
            catch let error as BarenError { throw fail(error, at: point) }
            // As in pdfTeX, report every scan, even on a cache hit. The
            // version does not authorize any additional content operators.
            if header.major == 1, figure.minorVersion > header.minor {
                try recordTranscript("pdfTeX warning (file \(input.path)): PDF inclusion: found PDF version "
                    + "<1.\(figure.minorVersion)>, but at most version <1.\(header.minor)> allowed")
            }
            let box = PDFImageBox(asset: id, width: figure.width, height: figure.height,
                                  pixelBoxWidth: figure.width, pixelBoxHeight: figure.height, vector: figure.commands)
            pdfImages.images[id] = box
            pdfImages.written.register(id, path: input.path, importedObjects: figure.objects, streams: figure.streams)
            if immediate { pdfImages.written.include(box) }
            pdfImages.lastImage = id
            return
        }
        let asset: Int, width: Int64, height: Int64, metrics: RGBPNG.Metrics
        do {
            let density = state.pdfIntegerParameters.imageResolution
            (asset, metrics) = try pdfImages.raster(bytes, id: id)
            (width, height) = try metrics.dimensions(fallbackDPI: density)
        } catch let error as BarenError {
            throw fail(error, at: point)
        }
        if metrics.hasAlpha {
            guard let header = pdfResources.header, header.major > 1 || header.minor >= 4 else {
                throw fail("RGBA PNG requires PDF 1.4 or later", at: point)
            }
            pdfImages.written.reserveTransparencyGroup()
        }
        let box = PDFImageBox(asset: asset, width: width, height: height,
                              pixelBoxWidth: width, pixelBoxHeight: height,
                              alphaImage: metrics.hasAlpha ? id : nil)
        pdfImages.images[id] = box
        if immediate { pdfImages.written.include(box) }
        pdfImages.lastImage = id
    }

    func scanPDFImageForm(at point: SourcePoint, immediate: Bool = false) throws {
        let index = try boxIndex()
        guard !inMathMode, !isPackingRunningHead, !isPackingStandardOutputLayer,
              let box = state.boxes[index], box.verticalList == nil, box.depth == 0,
              box.width > 0, box.height > 0, box.writes.isEmpty, box.rawWrites.isEmpty,
              box.trailingAdjustments.isEmpty else {
            throw fail("Expected a horizontal image box with zero depth for a PDF form", at: point)
        }
        let id = try nextPDFAssetID(at: point)
        guard let layout = pageProbe else { throw fail("Missing PDF form material", at: point) }
        let page = try layout.storedBoxPage(box, role: "body")
        guard page.runs.isEmpty, page.anchors.isEmpty, page.paths?.isEmpty != false,
              page.rules.count == 1, let marker = page.rules.first,
              case .pdfImage(let inner)? = marker.pgf?.body, !inner.clips,
              page.paintOrder?.allSatisfy({ $0.kind == "rule" && $0.index == 0 }) != false else {
            throw fail("Expected one untransformed PNG or converted EPS image in a PDF form", at: point)
        }
        takeBox(index)
        let form = PDFImageBox(asset: inner.asset, width: box.width, height: box.height,
                               pixelBoxWidth: inner.width, pixelBoxHeight: inner.height,
                               left: marker.xSP, baseline: marker.ySP, clips: true,
                               vector: inner.vector, formObject: id, alphaImage: inner.alphaImage)
        pdfImages.forms[id] = form
        if immediate { pdfImages.written.include(form) }
        pdfImages.lastForm = id
    }

    func referencePDFImage(form: Bool, at point: SourcePoint) throws {
        let id = try integer()
        guard let box = form ? pdfImages.forms[id] : pdfImages.images[id] else {
            throw fail("Unknown PDF image or form reference", at: point)
        }
        guard !inMathMode, !isPackingRunningHead, !isPackingStandardOutputLayer, try inHorizontalList() else {
            throw fail("A PDF image reference requires a horizontal list", at: point)
        }
        emit(.pgfSpecial(PGFSpecial(body: .pdfImage(box), source: point), point))
    }
}

extension PageDocument {
    mutating func bindImages(_ resources: PDFImageStore) throws {
        var assets: [String: PageRaster] = [:]
        var count = 0
        for page in pages {
            guard let images = page.images else { continue }
            count += images.count
            guard count <= 16_384 else { throw BarenError("Too many PNG placements") }
            for image in images where assets[image.asset] == nil {
                guard let id = Int(image.asset.dropFirst(3)), let raster = resources.assets[id] else {
                    throw BarenError("Missing PNG resource")
                }
                assets[image.asset] = raster
            }
        }
        if !assets.isEmpty { rasterImages = assets }
    }
}
