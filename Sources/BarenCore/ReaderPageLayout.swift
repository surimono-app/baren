#if os(WASI)
import FoundationEssentials
#else
import Foundation
#endif

/// The host's resolved logical sheet, before booklet or N-up imposition.
/// Omit this value to use the original manuscript's page geometry and magnification.
public struct ReaderPageLayout: Codable, Hashable, Sendable {
    public struct Margins: Codable, Hashable, Sendable {
        public var top, right, bottom, left: Double

        public init(top: Double, right: Double, bottom: Double, left: Double) {
            self.top = top
            self.right = right
            self.bottom = bottom
            self.left = left
        }
    }

    public var paperWidthMM, paperHeightMM: Double
    public var marginsMM: Margins
    public var textScalePercent: Int
    /// Shorten chapter gaps and reserve edge ink clearance and a folio on small handout slots.
    /// The class's font sizes and the requested reading scale remain in effect.
    public var compactHandout: Bool = false

    private enum CodingKeys: String, CodingKey {
        case paperWidthMM, paperHeightMM, marginsMM, textScalePercent, compactHandout
    }

    public init(paperWidthMM: Double, paperHeightMM: Double, marginsMM: Margins,
                textScalePercent: Int = 100) {
        self.paperWidthMM = paperWidthMM
        self.paperHeightMM = paperHeightMM
        self.marginsMM = marginsMM
        self.textScalePercent = textScalePercent
    }

    public init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        paperWidthMM = try fields.decode(Double.self, forKey: .paperWidthMM)
        paperHeightMM = try fields.decode(Double.self, forKey: .paperHeightMM)
        marginsMM = try fields.decode(Margins.self, forKey: .marginsMM)
        textScalePercent = try fields.decodeIfPresent(Int.self, forKey: .textScalePercent) ?? 100
        compactHandout = try fields.decodeIfPresent(Bool.self, forKey: .compactHandout) ?? false
    }

    public func encode(to encoder: Encoder) throws {
        var fields = encoder.container(keyedBy: CodingKeys.self)
        try fields.encode(paperWidthMM, forKey: .paperWidthMM)
        try fields.encode(paperHeightMM, forKey: .paperHeightMM)
        try fields.encode(marginsMM, forKey: .marginsMM)
        try fields.encode(textScalePercent, forKey: .textScalePercent)
        if compactHandout { try fields.encode(true, forKey: .compactHandout) }
    }
}

/// Compose in source-size units. A 125% reading scale fits 100/125 of the physical
/// measure and page goal. The ordinary font, math and cross-reference engines then
/// operate on the same geometry on every pass, including deferred writes at shipout.
struct ReaderPageFrame: Equatable {
    let width, height: Int64
    let logicalWidth, logicalHeight, left, top, measure, bodyHeight: Int64
    let percent, bottom: Int64
    let compactHandout: Bool

    init(_ layout: ReaderPageLayout) throws {
        guard (80...200).contains(layout.textScalePercent) else {
            throw BarenError("Reader textScalePercent must be a whole percent from 80 through 200")
        }
        let scale = Int64(layout.textScalePercent)
        let maximum: Int64 = 4_000 * 65_536

        func scaledPoints(_ millimeters: Double, physical: Bool = false) throws -> Int64 {
            let points = millimeters * (72.27 / 25.4) * 65_536
            let value = (physical ? points : points * 100 / Double(scale)).rounded()
            guard millimeters.isFinite, millimeters >= 0, value <= Double(maximum) else {
                throw BarenError("Reader paper and margins must be finite nonnegative lengths within 4000 TeX pt")
            }
            return Int64(value)
        }

        width = try scaledPoints(layout.paperWidthMM, physical: true)
        height = try scaledPoints(layout.paperHeightMM, physical: true)
        logicalWidth = try scaledPoints(layout.paperWidthMM)
        logicalHeight = try scaledPoints(layout.paperHeightMM)
        left = try scaledPoints(layout.marginsMM.left)
        top = try scaledPoints(layout.marginsMM.top)
        measure = logicalWidth - left - (try scaledPoints(layout.marginsMM.right))
        bottom = try scaledPoints(layout.marginsMM.bottom)
        bodyHeight = logicalHeight - top - bottom
        compactHandout = layout.compactHandout
        guard width > 0, height > 0, measure > 0, bodyHeight > 0,
              layout.marginsMM.left + layout.marginsMM.right < layout.paperWidthMM,
              layout.marginsMM.top + layout.marginsMM.bottom < layout.paperHeightMM else {
            throw BarenError("Reader margins must leave a positive text area within the supported page size")
        }
        percent = scale
    }

    // Shared with shipout-time positions so a reader scale rounds each absolute
    // point by the same rule as the final glyph and rule coordinates.
    func physical(_ value: Int64) -> Int64 {
        let scaled = value * percent
        return (scaled + (scaled < 0 ? -50 : 50)) / 100
    }

    func physicalDocument(_ original: PageDocument) throws -> PageDocument {
        guard original.pages.allSatisfy({ $0.widthSP == logicalWidth && $0.heightSP == logicalHeight }) else {
            throw BarenError("Changing the paper size inside a document with a fixed reader layout is unsupported")
        }
        if percent == 100 { return original }

        // All source coordinates are generated by the bounded typesetter. Keep the
        // output in its Page IR integer units, including selectable glyph positions.
        let pages = try original.pages.map { page in
            try JobDeadline.check()
            let runs = try page.runs.map { run in
                let origin = physical(run.xSP)
                // The stored offsets are relative. Round each absolute glyph
                // origin once so grouping several glyphs cannot move one by 1 sp.
                func offset(_ value: Int64) -> Int64 { physical(run.xSP + value) - origin }
                func size(_ value: Int64) throws -> Int64 { try GlyphRun.checkedFontSize(physical(value)) }
                if let matrix = run.glyphMatrix { try matrix.checkSize(size(run.sizeSP)) }
                return try GlyphRun(text: run.text, xSP: origin, ySP: physical(run.ySP),
                         sizeSP: size(run.sizeSP), advanceSP: physical(run.advanceSP),
                         role: run.role, link: run.link, source: run.source, textFace: run.textFace,
                         glyphOffsetsSP: run.glyphOffsetsSP?.map(offset), texFont: run.texFont, texSlot: run.texSlot,
                         japaneseFont: run.japaneseFont, inkOffsetSP: run.inkOffsetSP.map(offset),
                         japaneseDVICharacter: run.japaneseDVICharacter, outlineSizeSP: run.outlineSizeSP.map(size), fillRGB: run.fillRGB, fillRGBComponents: run.fillRGBComponents, quarterTurns: run.quarterTurns, glyphMatrix: run.glyphMatrix,
                         horizontalPermille: run.horizontalPermille, dviBox: run.dviBox)
            }
            let rules = page.rules.map {
                PageRule(xSP: physical($0.xSP), ySP: physical($0.ySP),
                         widthSP: physical($0.widthSP), heightSP: physical($0.heightSP), fillRGB: $0.fillRGB, fillRGBComponents: $0.fillRGBComponents, dviEmptySpecial: $0.dviEmptySpecial, dviHyperref: $0.dviHyperref, dviBox: $0.dviBox)
            }
            let anchors = page.anchors.map { PageAnchor(id: $0.id, xSP: physical($0.xSP), ySP: physical($0.ySP)) }
            var projection = PagePath.ClipProjection()
            return BarenPage(widthSP: width, heightSP: height, runs: runs, rules: rules, anchors: anchors,
                             paintOrder: page.paintOrder, paths: page.paths?.map { $0.mapDimensions(physical, projection: &projection) },
                             images: page.images?.map { $0.mapDimensions(physical) }, dviBoxRanges: page.dviBoxRanges,
                             pdfLinks: page.pdfLinks?.map { $0.mapEdges(physical) })
        }
        return PageDocument(version: original.version, units: original.units, producer: original.producer,
                            pages: pages, inputs: original.inputs, messages: original.messages,
                            dviHeaderFiles: original.dviHeaderFiles,
                            dviPGFPrologs: original.dviPGFPrologs,
                            pdfGlyphToUnicodeMappings: original.pdfGlyphToUnicodeMappings,
                            pdfGenerateUnicode: original.pdfGenerateUnicode, pdfInfo: original.pdfInfo,
                            pdfMetadataXML: original.pdfMetadataXML,
                            documentView: original.documentView,
                            dviEmptyCatalogPuts: original.dviEmptyCatalogPuts,
                            dviCatalogPuts: original.dviCatalogPuts,
                            dviMetadataPage: original.dviMetadataPage)
    }
}

extension EngineJob {
    private var settingUpReaderMargins: Bool {
        beginningDocument && document && saved.isEmpty && io.shippingPage == nil &&
            !isPackingRunningHead && !isPackingRunningPageMaterial && !isPackingStandardOutputLayer &&
            !isRunningNativeCustomOutput && !isMeasuringNativeColumn &&
            standardOutputDimensions == nil && !isApplyingPageCounterActions
    }

    /// A class may independently select a measure. Do not silently replace
    /// it on a margin reset: a later assignment can hide the conflict after
    /// a hook already captured the measure in a macro, length or box.
    func noteReaderColumnWidth(_ width: Int64) throws {
        let host = columnMeasure(textWidth: state.dimensions["textwidth", default: 0], two: inTwoColumns)
        if width != host {
            if let change = pendingReaderMarginChange { throw change }
            readerColumnWidthOverridden = true
        }
    }

    /// Save the first source location in case material makes the change unsafe.
    func noteReaderMarginChange() throws {
        let change = pendingReaderMarginChange ?? fail("Changing the page margins inside a document with a fixed reader layout is unsupported")
        guard settingUpReaderMargins, !readerColumnWidthOverridden else { throw change }
        pendingReaderMarginChange = change
    }

    func finishReaderMarginSetup() throws {
        guard let change = pendingReaderMarginChange else { return }
        guard let frame = readerPageFrame, settingUpReaderMargins else { throw change }
        try advanceLayoutProbe()
        guard !explicitOutput.hasPending, pageProbeIndex == events.count,
              pageProbe?.canFinishReaderMarginSetup == true else { throw change }
        try applyReaderPageFrame(frame)
        pendingReaderMarginChange = nil
    }

    /// At begin-document the class has resolved its stock, list registers and header.
    /// Apply the host frame before body hooks, column measurements and deferred writes.
    func applyReaderPageFrame(_ frame: ReaderPageFrame) throws {
        if !appliedReaderPageFrame, let paperWidth = state.dimensions["paperwidth"],
           let paperHeight = state.dimensions["paperheight"] {
            manuscriptPaperBeforeReaderFrame = (paperWidth, paperHeight)
        }
        // Keep the selected margins when they already accommodate the folio.
        // Small slots with no bottom margin otherwise place the class's page number outside the sheet.
        var bodyHeight = frame.bodyHeight
        var textTop = frame.top
        var textLeft = frame.left
        var textWidth = frame.measure
        if frame.compactHandout {
            let folioSpacing = max(state.dimensions["footskip", default: 0], normalRunningSize)
            let reserve = max(0, folioSpacing + normalRunningSize / 2 - frame.bottom)
            // JFM boxes can be smaller than the visible Gothic outlines.
            // A wrapped title in a zero-margin slot otherwise loses edge
            // strokes even though every glyph baseline is inside the paper.
            let topReserve = max(0, normalRunningSize / 4 - frame.top)
            let leftReserve = max(0, normalRunningSize / 4 - frame.left)
            let rightMargin = frame.logicalWidth - frame.left - frame.measure
            let rightReserve = max(0, normalRunningSize / 4 - rightMargin)
            textTop += topReserve
            textLeft += leftReserve
            textWidth -= leftReserve + rightReserve
            bodyHeight -= reserve + topReserve
            guard bodyHeight > 0 else { throw fail("Compact handout leaves no body height after reserving the folio") }
            // A class can supply its own section compositor. Insert the break
            // after any chapter labels and deferred writes, before that compositor runs.
            let section = controlToken("@startsection")
            if !appliedReaderPageFrame, case .macro(var definition)? = getMeaning(section) {
                let boundary = [controlToken("if@nobreak"), controlToken("penalty")]
                    + symbolList("0 ", section.point) + [controlToken("fi")]
                try definition.editBody(in: self) { $0.insert(contentsOf: boundary, at: 0) }
                assign(section.symbol, .macro(definition), global: false)
            }
        }
        let width = columnMeasure(textWidth: textWidth, two: inTwoColumns)
        guard width > 0 else { throw fail("Reader margins and column separation must leave room for both columns") }
        // Folio changes in compact mode and column separation in two-column
        // mode can change a measure without writing to its register. Never
        // replace a measure the hook could already have saved.
        if let change = pendingReaderMarginChange,
           textWidth != state.dimensions["textwidth"] || bodyHeight != state.dimensions["textheight"] ||
           width != state.dimensions["columnwidth"] || width != state.dimensions["linewidth"] ||
           width != state.dimensions["hsize"] {
            throw change
        }
        // The host's physical margins also anchor a native custom output box.
        // Keep the TeX registers unchanged: only offset changes after this
        // override are additional movement relative to the requested frame.
        readerDirectShipoutOrigin = (textLeft - state.dimensions["hoffset", default: 0],
                                     textTop - state.dimensions["voffset", default: 0])
        for (key, value) in [("paperwidth", frame.logicalWidth), ("paperheight", frame.logicalHeight),
                             ("textwidth", textWidth), ("textheight", bodyHeight)] {
            state.dimensions[key] = value
            emit(.dimension(key, value))
        }
        for key in ["columnwidth", "linewidth", "hsize"] { state.dimensions[key] = width }
        emit(.columnWidth(inTwoColumns ? width : nil))
        if appliedReaderPageFrame {
            // The page builder observes these independently of textheight.
            // Restore any goals set by the hook in both the live and replayed list.
            if state.dimensions["@colht"] != bodyHeight { emit(.outputParameter(.columnHeight(bodyHeight), global: false)) }
            if state.dimensions["@colroom"] != bodyHeight { emit(.outputParameter(.columnRoom(bodyHeight), global: false)) }
            if state.dimensions["vsize"] != bodyHeight { emit(.outputParameter(.verticalPageSize(bodyHeight), global: false)) }
        }
        for key in ["vsize", "@colht", "@colroom"] { state.dimensions[key] = bodyHeight }
        if state.paragraph.paragraphMeasureSP != nil {
            state.paragraph.paragraphMeasureSP = width
            emit(.paragraphParameters(state.paragraph))
        }
        let topSkip = glue(.parameter("topskip")).widthSP
        if usesColumnGeometry {
            let inch = PageCoordinateOrigin.physicalOneInchSP
            let side = textLeft - inch - state.dimensions["hoffset", default: 0]
            state.dimensions["oddsidemargin"] = side
            state.dimensions["evensidemargin"] = side
            state.dimensions["topmargin"] = textTop - inch - state.dimensions["voffset", default: 0]
                - state.dimensions["headheight", default: 0] - state.dimensions["headsep", default: 0]
        } else {
            state.dimensions["leftmargin"] = textLeft
            state.dimensions["topmargin"] = textTop + topSkip
        }
        emit(.columnMargins(odd: textLeft, even: textLeft))
        emit(.textAreaTopOffset(topSkip))
        emit(.dimension("topmargin", textTop + topSkip))
        appliedReaderPageFrame = true
    }
}
