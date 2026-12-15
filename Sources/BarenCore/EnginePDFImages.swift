#if os(WASI)
import FoundationEssentials
#else
import Foundation
#endif

/// One validated, unmodified, non-interlaced RGB8 PNG in the virtual input.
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

/// Extra pdfTeX object numbers belong to written resources, not scanned
/// image nodes. Two main XObjects for one source share its imported objects.
/// A clipped form, in contrast, needs its own resource dictionary.
struct PDFImageWrites {
    private var imports = Set<String>()
    private var forms = Set<Int>()
    var formCount: Int { forms.count }
    private(set) var count = 0

    mutating func include(_ box: PDFImageBox, sources: [Int: PDFImageStore.Source]) {
        if let id = box.formObject, forms.insert(id).inserted { count += 1 }
        if let source = sources[box.asset], imports.insert(source.path).inserted {
            count += source.importedObjects
        }
    }
}

struct PDFImageStore {
    struct Source {
        let path: String
        let importedObjects: Int
    }

    var sources: [Int: Source] = [:]
    var immediate = PDFImageWrites()
    var assets: [Int: PageRaster] = [:]
    var validated: [Data: (id: Int, metrics: RGBPNG.Metrics)] = [:]
    var images: [Int: PDFImageBox] = [:]
    var forms: [Int: PDFImageBox] = [:]
    var lastImage = 0
    var lastForm = 0
    var decodedBytes = 0
    var count: Int { images.count + forms.count }
}

extension EngineJob {
    func nextPDFAssetID(at point: SourcePoint, pattern: Bool = false) throws -> Int {
        // A page, a destination or an open action can allocate writer objects
        // whose numbers Baren does not model. Never manufacture an identifier.
        let count = pdfImages.count + pdfResources.hatches.count
        if !preamble || !pattern { try advanceLayoutProbe() }
        guard pageProbe?.physicalShipoutCount == 0 || (preamble && pattern && pageProbe == nil),
              !firstPhysicalShipoutHookChecked,
              pdfCatalogView?.destination == nil, count < 4096 else {
            let kind = pattern ? "pattern" : "image"
            throw fail("PDF \(kind) object numbering after shipout or outside the supported range is unsupported", at: point)
        }
        let extra = pdfImages.immediate.count
        guard let streams = pdfResources.objectStreamCount(including: pdfImages.immediate) else {
            throw fail("PDF image resources exceed the supported object stream", at: point)
        }
        return pdfResources.reserved + streams + count + extra + 1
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
        guard let input = try pdfFileInput(deferBranchAt: nil) else {
            throw fail("Missing PDF image input", at: point)
        }
        if let asset = io.convertedEPS[input.path]?.image {
            let id = try nextPDFAssetID(at: point)
            let box = PDFImageBox(asset: id, width: asset.widthSP, height: asset.heightSP,
                pixelBoxWidth: asset.widthSP, pixelBoxHeight: asset.heightSP, vector: asset.commands)
            pdfImages.images[id] = box
            pdfImages.sources[id] = .init(path: input.path, importedObjects: asset.importedObjectCount)
            if immediate { pdfImages.immediate.include(box, sources: pdfImages.sources) }
            pdfImages.lastImage = id
            return
        }
        let bytes: Data
        switch input.file {
        case .bytes(let data), .decodedUTF8(_, let data): bytes = data
        case .text: throw fail("Expected a binary RGB PNG input", at: point)
        }
        let id = try nextPDFAssetID(at: point)
        let asset: Int, width: Int64, height: Int64
        do {
            let density = state.pdfIntegerParameters.imageResolution
            if let known = pdfImages.validated[bytes] {
                asset = known.id
                (width, height) = try known.metrics.dimensions(fallbackDPI: density)
            } else {
                let png = try RGBPNG(Array(bytes), remaining: ProjectInputs.jobLimit - pdfImages.decodedBytes)
                let metrics = png.metrics
                (width, height) = try metrics.dimensions(fallbackDPI: density)
                asset = id
                pdfImages.decodedBytes += png.scanlineBytes
                pdfImages.validated[bytes] = (id, metrics)
                pdfImages.assets[id] = PageRaster(pixelWidth: metrics.width, pixelHeight: metrics.height, png: bytes)
            }
        } catch let error as BarenError {
            throw fail(error.description, at: point)
        }
        pdfImages.images[id] = PDFImageBox(asset: asset, width: width, height: height,
                                          pixelBoxWidth: width, pixelBoxHeight: height)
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
            throw fail("Expected one untransformed RGB PNG or converted EPS image in a PDF form", at: point)
        }
        takeBox(index)
        let form = PDFImageBox(asset: inner.asset, width: box.width, height: box.height,
                               pixelBoxWidth: inner.width, pixelBoxHeight: inner.height,
                               left: marker.xSP, baseline: marker.ySP, clips: true,
                               vector: inner.vector, formObject: id)
        pdfImages.forms[id] = form
        if immediate { pdfImages.immediate.include(form, sources: pdfImages.sources) }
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
