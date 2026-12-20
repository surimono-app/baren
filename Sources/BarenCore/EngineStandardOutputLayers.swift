// LaTeX-derived box grouping follows latex.ltx's shipout picture overlay.
// See Notices/LaTeX-command-format.md for the original source and license.

// The hbox used by a picture hook sits one level above a body
// line. Its direct hbox children can therefore receive running links,
// even if there is no painted text or rule to put on the page.
enum PDFPictureCoverage {
    case empty
    case point(x: Int64, y: Int64)
    case unsupported

    func pointStart(for link: PDFLinkContinuation, box: PDFLinkBox) -> PDFLinkBoundary {
        PDFLinkBoundary(start: link.action, source: link.source, box: box, height: 0, depth: 0, continuation: link)
    }

    func prepend(to page: inout BarenPage, link: PDFLinkContinuation) throws {
        switch self {
        case .empty: return
        case .unsupported:
            throw EngineDiagnostic(point: link.source, reason: "Unsupported background in a PDF link continuation")
        case .point(let x, let y):
            let box = PDFLinkBox(.picture)
            let start = pointStart(for: link, box: box)
            let end = PDFLinkBoundary(start: nil, source: link.source, box: box, height: 0, depth: 0, continuation: link)
            let first = page.rules.count
            for boundary in [start, end] {
                page.rules.append(PageRule(xSP: x, ySP: y, widthSP: 0, heightSP: 0, pdfLink: PackedPDFLink(boundary)))
            }
            page.paintOrder?.insert(contentsOf: [PaintStep(kind: "rule", index: first),
                                                  PaintStep(kind: "rule", index: first + 1)], at: 0)
        }
    }
}

struct StandardShipoutLayers {
    var background: BarenPage?
    var foreground: BarenPage?
    var lastPage: BarenPage?
    var legacyPrefix: BarenPage?

    // Even an unpainted picture layer may contain an hbox at the
    // surrounding body's link depth.
    var backgroundCoverage = PDFPictureCoverage.empty
    var hasForegroundPicture = false

    func compose(on page: inout BarenPage) throws {
        if let link = page.edgeLink(incoming: true, role: .header) {
            guard legacyPrefix == nil, background == nil else {
                throw EngineDiagnostic(point: link.source, reason: "Unsupported background in a PDF link continuation")
            }
            try backgroundCoverage.prepend(to: &page, link: link)
        }
        if let link = page.edgeLink(incoming: false, role: .footer),
           hasForegroundPicture || foreground != nil || lastPage != nil {
            throw EngineDiagnostic(point: link.source, reason: "Unsupported foreground in a PDF link continuation")
        }
        // The original box already contains the legacy prefix by the time
        // the kernel wraps it in its own background and foreground.
        for case let background? in [legacyPrefix, background] {
            page.trackPaintOrder()
            let body = (page.paintOrder ?? []).map { $0.rebased(runs: background.runs.count, rules: 0) }
            page.paintOrder = (background.paintOrder ?? []) + body
            page.runs.insert(contentsOf: background.runs, at: 0)
        }
        if let foreground { page.appendContents(of: foreground, x: 0, y: 0) }
        if let lastPage { page.appendContents(of: lastPage, x: 0, y: 0) }
    }
}

extension EngineJob {
    private func standardOutputLayerTokens(_ source: String) throws -> [TeXToken] {
        var categories = TeXCategories()
        for character: Unicode.Scalar in ["@", "_", ":"] { categories[character] = 11 }
        let reader = TeXReader(file: "<standard shipout layer>", text: source)
        var result: [TeXToken] = []
        while let token = try reader.next(categories: categories, endLineCharacter: -1) { result.append(token) }
        return result
    }
    func hasStandardOutputHookCode(_ name: String) -> Bool {
        let hook = hookRegistry[name] ?? DocumentHook()
        return (hook.contributions(labels: hook.names, reversed: false) + hook.nextContributions)
            .contains { !$0.tokens.isEmpty }
    }

    func executeLastPhysicalPageLayer(pageIndex: Int?) throws {
        guard try hasKernelMeaning(controlToken("@kernel@after@shipout@lastpage"), named: "@kernel@after@shipout@lastpage") else {
            throw fail("A changed kernel last-page program during standard output is unsupported")
        }
        guard hasStandardOutputHookCode("shipout/lastpage") else { return }
        let current = state.counts[shipoutRegister, default: 0]
        guard try lastPhysicalPageTarget() == current else { return }
        guard refs.handledLastPage == nil else { throw fail("Repeated final shipout layer") }
        standardOutputPageContext?.executingLastPageLayer = true
        defer { standardOutputPageContext?.executingLastPageLayer = false }
        let declarations = try executeStandardOutputLayer("shipout/lastpage", pageIndex: pageIndex)
        guard declarations.isEmpty else { throw fail("Driver declarations in a final shipout layer are unsupported") }
        // Its last inner hbox is not the repacked physical page. A
        // deferred write must not observe the temporary box's badness.
        lastBoxPacking = .unavailable("standard physical page packing")
        refs.handledLastPage = current
    }

    // Execute real box groups so assignments, mode tests and aftergroup keep
    // their ordinary TeX lifetime. Keep the shipped text separate from
    // the page builder until headers, columns and footers are complete.
    func executeStandardOutputLayer(_ name: String, pageIndex: Int?) throws -> [Int] {
        let background = name == "shipout/background"
        let before = controlToken("@kernel@before@shipout@background")
        let after = controlToken("@kernel@after@shipout@background")
        let hasBefore = try background && !hasKernelMeaning(before, named: "@kernel@before@shipout@background")
        guard hasStandardOutputHookCode(name) || hasBefore else { return [] }
        guard !isPackingStandardOutputLayer, !inMathMode, pending.isEmpty else {
            throw fail("Nested or pending text at a standard shipout layer is unsupported")
        }
        for primitive in ["setbox", "hbox", "vbox", "kern", "box", "wd", "ht", "dp", "hss", "vss", "ignorespaces"] {
            let token = controlToken(primitive)
            guard sameMeaning(getMeaning(token), nil, leftSymbol: token.symbol, rightSymbol: token.symbol) else {
                throw fail("A redefined " + primitive + " in a standard shipout layer is unsupported")
            }
        }
        guard try hasKernelMeaning(controlToken("baren@shipoutlayerbox"), named: "baren@shipoutlayerbox") else {
            throw fail("A redefined temporary box in a standard shipout layer is unsupported")
        }
        guard try hasKernelMeaning(controlToken("l__shipout_tmp_box"), named: "l__shipout_tmp_box") else {
            throw fail("A redefined temporary box in a standard shipout layer is unsupported")
        }
        // The supported physical output profile has the stock one-inch
        // origins. An emulated backend origin must not silently change the
        // box list observed by a layer program.
        guard !["pdfhorigin", "pdfvorigin", "pdfvariable"].contains(where: { isDefined(.control($0)) }) else {
            throw fail("A nonstandard backend origin in a standard shipout layer is unsupported")
        }
        var coverage = PDFPictureCoverage.unsupported
        let page = try captureStandardOutputLayer {
            let fuzz = state.dimensions["vfuzz", default: 6554]
            let badness = state.paragraph.verticalBadness
            // The original outer vbox suppresses packing warnings; its first
            // inner hbox restores the caller's values before evaluating the hook.
            try scanArgument(standardOutputLayerTokens("\\vfuzz1073741823sp\\vbadness2147483647 ")) {
                while let token = try nextExpanded(ordinaryExecution: true) { try execute(token) }
            }
            // The final hook is an ordinary hbox at the backend origin.
            // Only the picture layers move back by one inch, reset
            // unitlength and ignore leading spaces.
            let picture = name != "shipout/lastpage"
            let pictureStart = "\\kern-1in\\vbox to0pt{\\color_group_begin: \\kern-1in\\unitlength1pt\\relax" +
                "\\setbox\\baren@shipoutlayerbox=\\hbox to0pt{\\color_group_begin: \\ignorespaces"
            let pictureEnd = "\\hss\\color_group_end: }\\ht\\baren@shipoutlayerbox0pt\\dp\\baren@shipoutlayerbox0pt" +
                "\\box\\baren@shipoutlayerbox\\vss\\par\\color_group_end: }"
            let prefix = try standardOutputLayerTokens("{\\color_group_begin: \\setbox\\baren@shipoutlayerbox=\\hbox{\\color_group_begin: " +
                "\\vfuzz\(fuzz)sp\\vbadness\(badness) " + (picture ? pictureStart : ""))
            let suffix = try standardOutputLayerTokens((picture ? pictureEnd : "") + "\\color_group_end: }" +
                "\\wd\\baren@shipoutlayerbox0pt\\ht\\baren@shipoutlayerbox0pt\\dp\\baren@shipoutlayerbox0pt" +
                "\\box\\baren@shipoutlayerbox\\par\\color_group_end: }")
            let captured = try scanArgument((background ? [after] : []) + suffix) {
                try useNamedHook(name)
                if background { try push([before]) }
                try push(prefix)
                let box = try packVerticalBox(.vbox)
                // Ordinary aftergroup actions at the outer vbox finish before
                // restoring the output routine's packing-warning registers.
                while let token = try nextExpanded(ordinaryExecution: true) { try execute(token) }
                return box
            }
            try scanArgument(standardOutputLayerTokens("\\vfuzz\(fuzz)sp\\vbadness\(badness) ")) {
                while let token = try nextExpanded(ordinaryExecution: true) { try execute(token) }
            }
            if background, engineProfile == .pdfTeX, let layout = pageProbe {
                coverage = layout.pictureCoverage(captured, materials: knownBoxMaterials, wrapped: usesHPDFTeXPackage,
                    offsetX: state.dimensions["hoffset", default: 0], offsetY: state.dimensions["voffset", default: 0])
            }
            return captured
        }
        if let pageIndex, engineProfile == .pdfTeX {
            if background { shipoutLayers[pageIndex, default: StandardShipoutLayers()].backgroundCoverage = coverage }
            else { shipoutLayers[pageIndex, default: StandardShipoutLayers()].hasForegroundPicture = true }
        }
        if name == "shipout/lastpage" {
            return try registerShipoutLayer(page, at: \.lastPage, pageIndex: pageIndex)
        }
        return try registerShipoutLayer(page, at: background ? \.background : \.foreground,
                                         pageIndex: pageIndex)
    }

    @discardableResult
    func registerShipoutLayer(_ contents: BarenPage, at slot: WritableKeyPath<StandardShipoutLayers, BarenPage?>,
                              pageIndex: Int?) throws -> [Int] {
        var page = contents
        if slot == \.legacyPrefix, !page.rules.isEmpty {
            throw fail("Painted material other than text in a legacy shipout wrapper is unsupported")
        }
        page.trackPaintOrder()
        var declarations: [Int] = []
        var seen: Set<Int> = []
        var metadata: [DVIXMPMark] = []
        // Inspect only the final box list. Color instructions in discarded
        // boxes do not participate. Without painted content a balanced
        // scope restores the incoming color and has no observable effect.
        var colorDepth = 0
        for step in page.paintOrder ?? [] {
            if step.kind == "run" { continue }
            if step.kind == "colorPush" {
                guard colorDepth < DVIColorStack.maximumDepth else { throw fail("Color stack limit in a shipout layer") }
                colorDepth += 1
                continue
            }
            if step.kind == "colorPop" {
                guard colorDepth > 0 else { throw fail("Color stack underflow in a shipout layer") }
                colorDepth -= 1
                continue
            }
            guard step.kind == "rule", page.rules.indices.contains(step.index), seen.insert(step.index).inserted else {
                throw fail("Painted or observable material in a standard shipout layer is unsupported")
            }
            if let special = page.rules[step.index].documentView, case .xmp(let mark) = special.operation {
                guard slot == \.lastPage, metadata.count < 6 else {
                    throw fail("Misplaced or repeated dvips XMP declaration", at: special.source)
                }
                metadata.append(mark)
                continue
            }
            guard let marker = page.rules[step.index].pgf else {
                throw fail("Painted or observable material in a standard shipout layer is unsupported")
            }
            switch marker.body {
            case .setup(let index):
                declarations.append(index)
            case let .hatchDeclaration(id, cell):
                // Only the final background list precedes this page's ink.
                // Definitions from dropped boxes or future pages cannot paint it.
                // PGF uses its dvips driver for both standard and explicit DVI jobs.
                guard let pageIndex, slot == \.background, engineProfile == .dvi || engineProfile == .standard else {
                    throw fail("PGF hatch declarations require a DVI background layer", at: marker.source)
                }
                do { try dviOutput.registerHatch(id, cell: cell, page: pageIndex) }
                catch let error as BarenError { throw fail(error.description, at: marker.source) }
            default: throw fail("Unsupported special in a standard shipout layer")
            }
        }
        guard colorDepth == 0 else { throw fail("Unbalanced Color stack in a shipout layer") }
        guard seen.count == page.rules.count else {
            throw fail("Painted or observable material in a standard shipout layer is unsupported")
        }
        if !metadata.isEmpty {
            guard let pageIndex, dviOutput.metadata == nil, metadata.count == page.rules.count, page.runs.isEmpty else {
                throw fail("Unsupported mixed or repeated dvips XMP layer")
            }
            dviOutput.metadata = (pageIndex + 1, try DVIXMPMark.assembled(metadata))
        }
        if !page.runs.isEmpty {
            guard let pageIndex, page.rules.isEmpty else {
                throw fail("Layer text requires a physical page without mixed driver declarations")
            }
            let origin = PageCoordinateOrigin.physicalOneInchSP
            let x = origin + state.dimensions["hoffset", default: 0]
            let y = origin + state.dimensions["voffset", default: 0]
            page.runs = page.runs.map { $0.offset(byX: x, y: y) }
            guard shipoutLayers[pageIndex]?[keyPath: slot] == nil else { throw fail("Repeated shipout layer") }
            shipoutLayers[pageIndex, default: StandardShipoutLayers()][keyPath: slot] = page
        }
        // Exact setup declarations have no native painted output. Preserve
        // their shipped order (including duplicates) for classic DVI.
        return declarations
    }

    // Both the standard picture overlay and the page-anchor box execute
    // genuine groups. Suspend the outer builder until the list is sealed,
    // and reject persistent changes to its geometry or stored boxes.
    func captureStandardOutputLayer(pageAnchor: Bool = false,
                                    pack: () throws -> StoredHorizontalBox) throws -> BarenPage {
        guard !isPackingStandardOutputLayer, !inMathMode, pending.isEmpty else {
            throw fail("Nested or pending text at a standard shipout layer is unsupported")
        }
        let oldLayout = pageProbe
        let oldIndex = pageProbeIndex
        let firstEvent = events.count
        let oldState = state
        let firstLayerBox = nextStoredBoxID
        let oldGeometry = explicitGeometry
        let oldSpanningDirty = spanningSettingsDirty
        let oldGroupDepth = saved.count
        pageProbe = try standardOutputLayerLayout(pageAnchor: pageAnchor)
        attachBoxPackingObserver()
        pageProbeIndex = firstEvent
        isPackingStandardOutputLayer = true
        isPackingHyperrefPageAnchor = pageAnchor
        defer {
            events.removeSubrange(firstEvent..<events.count)
            pageProbe = oldLayout
            pageProbeIndex = oldIndex
            explicitGeometry = oldGeometry
            spanningSettingsDirty = oldSpanningDirty
            isPackingHyperrefPageAnchor = false
            isPackingStandardOutputLayer = false
        }
        let captured = try pack()
        try advanceStandardOutputLayerProbe()
        guard saved.count == oldGroupDepth, state.globalDefinitions == 0, afterAssignmentToken == nil else {
            throw fail("Unbalanced groups or pending assignment in a standard shipout layer")
        }
        guard state.dimensions == oldState.dimensions, state.numberedDimensions == oldState.numberedDimensions,
              state.glues == oldState.glues, state.paragraph == oldState.paragraph,
              state.font.hasSameNativeOutputState(as: oldState.font),
              state.spaceFactorCodes == oldState.spaceFactorCodes else {
            throw fail("Persistent layout or box changes in a standard shipout layer are unsupported")
        }
        // Rebinding a register can change the next page without changing its
        // stored value. Local aliases have already been restored by the real
        // box groups; a remaining change cannot reach the suspended builder.
        var layoutSymbols = Set(oldState.dimensions.keys.map { TeXSymbol.control($0) })
        layoutSymbols.formUnion(Self.glueParameterNames.map { TeXSymbol.control($0) })
        for (symbol, meaning) in oldState.definitions.entries {
            switch meaning {
            case .dimensionRegister, .skipRegister: layoutSymbols.insert(symbol)
            default: break
            }
        }
        guard layoutSymbols.allSatisfy({ symbol in
            sameMeaning(oldState.definitions[symbol], state.definitions[symbol],
                        leftSymbol: symbol, rightSymbol: symbol)
        }) else {
            throw fail("Persistent layout register rebinding in a standard shipout layer is unsupported")
        }
        guard captured.writes.isEmpty, captured.rawWrites.isEmpty,
              let layout = pageProbe else { throw fail("Delayed I/O in a standard shipout layer is unsupported") }
        try publishLayerBoxes(from: layout, previous: oldState, allocated: firstLayerBox..<nextStoredBoxID)
        let page = try layout.storedBoxPage(captured, role: "body", allowNavigation: pageAnchor && engineProfile == .pdfTeX)
        guard (!pageAnchor || page.runs.isEmpty), page.anchors.isEmpty || (pageAnchor && engineProfile == .pdfTeX),
              page.images?.isEmpty != false, page.paths?.isEmpty != false else {
            throw fail("Painted or observable material in a standard shipout layer is unsupported")
        }
        return page
    }

    // NFSS and font switches emit deltas. Initialize the separate box
    // builder with the actual output-routine font and spacing.
    @inline(never)
    private func standardOutputLayerLayout(pageAnchor: Bool) throws -> ParagraphLayout {
        var layout = try ParagraphLayout.start(profile: fontProfile, japaneseOutput: engineProfile.isJapanese)
        guard !pageAnchor else { return layout }
        if let shipoutBoxes { try layout.borrowShipoutBoxes(shipoutBoxes) }
        try layout.consume(.fontFace(state.font.face))
        try layout.consume(.fontSelection(sizeSP: state.dimensions["fontsize", default: 655360],
                                          baselineSP: state.dimensions["baselineskip", default: 12 * 65536]))
        try layout.consume(.spaceFactorCodes(state.spaceFactorCodes))
        for (instance, parameters) in fontParameters {
            for (number, value) in parameters {
                try spend()
                try layout.consume(.textFontParameter(instance.name, instance.size, number, value))
            }
        }
        return layout
    }

    private func publishLayerBoxes(from layout: ParagraphLayout, previous: TeXState,
                                   allocated: Range<Int>) throws {
        let unsupported = "Persistent layout or box changes in a standard shipout layer are unsupported"
        guard previous.boxes.keys.allSatisfy({ state.boxes[$0] != nil }) else { throw fail(unsupported) }
        var pending: [StoredHorizontalBox] = []
        for (register, box) in state.boxes {
            if let old = previous.boxes[register], box.id == old.id, box.width == old.width,
               box.height == old.height, box.depth == old.depth { continue }
            guard !isPackingHyperrefPageAnchor, shipoutBoxes != nil,
                  let list = box.verticalList else { throw fail(unsupported) }
            // Empty vboxes share the enclosing builder's immutable sentinel.
            if list.isEmpty, box.material == StoredHorizontalBox.emptyVerticalMaterial,
               allocated.contains(box.id) { continue }
            guard allocated.contains(box.material) else { throw fail(unsupported) }
            pending.append(box)
        }
        guard let shipoutBoxes, !pending.isEmpty else { return }
        var roots: Set<Int> = []
        while let box = pending.popLast() {
            guard allocated.contains(box.material), roots.insert(box.material).inserted else { continue }
            guard box.writes.isEmpty, box.rawWrites.isEmpty, box.trailingAdjustments.isEmpty else {
                throw fail(unsupported)
            }
            for node in box.verticalList ?? [] {
                switch node {
                case .box(let child): pending.append(child)
                case .glue(_, nil), .kern, .penalty, .previousDepth: break
                default: throw fail(unsupported)
                }
            }
        }
        let boxes = try layout.runningBoxContents(roots.sorted(), allocated: allocated, materials: knownBoxMaterials)
        shipoutBoxes.additions.append(boxes)
    }

    func checkStandardOutputLayerToken(_ token: TeXToken) throws {
        guard isPackingStandardOutputLayer else { return }
        if ["mark", "marks", "insert", "vadjust", "pdfsavepos"].contains(primitiveName(token) ?? "") {
            throw fail("Painted or observable material in a standard shipout layer is unsupported")
        }
    }

    func advanceStandardOutputLayerProbe() throws {
        flushText()
        while pageProbeIndex < events.count {
            let event = events[pageProbeIndex]
            let legacy = !isPackingHyperrefPageAnchor && standardOutputPageContext?.holdsLegacyPage == true
            let inParagraph = legacy && pageProbe?.isPackingLayerParagraph == true
            switch event {
            case .anchor, .setSpaceFactor:
                guard isPackingHyperrefPageAnchor && engineProfile == .pdfTeX else {
                    throw fail("Painted or observable material in a standard shipout layer is unsupported")
                }
            case .text(let text, _):
                let spaces = text.allSatisfy { $0 == " " }
                guard spaces || inParagraph || (!isPackingHyperrefPageAnchor && pageProbe?.isPackingBoxText == true) else {
                    throw fail("Unboxed text in a standard shipout layer is unsupported")
                }
            case .fontFace, .fontSelection:
                guard !isPackingHyperrefPageAnchor else { throw fail("Font selection in a page anchor is unsupported") }
            case .colorSpecial:
                break
            case .penalty(10_000, _) where isPackingHyperrefPageAnchor:
                break
            case .penalty, .controlSpace:
                guard inParagraph || (!isPackingHyperrefPageAnchor && pageProbe?.isPackingBoxText == true) else {
                    throw fail("Horizontal material outside a shipout layer box is unsupported")
                }
            case .takeLastHorizontalBox, .pagePenalties:
                guard inParagraph else { throw fail("Paragraph material outside a legacy layer box is unsupported") }
            case .inlineMath(let source, _, let parameters):
                // A centered LaTeX parbox is returned to its hbox as one
                // captured vcenter. Leave general formulas outside this path.
                guard legacy, pageProbe?.isPackingBoxText == true, source == "\\barenvcenter 0 ",
                      parameters.capturedBoxes.count == 1 else {
                    throw fail("Unsupported math in a shipout layer")
                }
            case .hyperrefSpecial:
                guard isPackingHyperrefPageAnchor else {
                    throw fail("Painted or observable material in a standard shipout layer is unsupported")
                }
            case .documentViewSpecial(let special, _):
                guard case .xmp = special.operation, !isPackingHyperrefPageAnchor else {
                    throw fail("Painted or observable material in a standard shipout layer is unsupported")
                }
            case .pgfSpecial(let instruction, _):
                switch instruction.body {
                case .setup, .hatchDeclaration: break
                default:
                    throw fail("Painted or observable material in a standard shipout layer is unsupported")
                }
            case .beginPackedParagraph, .storePackedParagraph:
                guard legacy else {
                    throw fail("Painted or observable material in a standard shipout layer is unsupported")
                }
            case .textBoundary, .completedNaturalBoxPack, .beginBoxMeasurement, .endBoxMeasurement, .storeMeasuredBox,
                 .beginHorizontalBox, .endHorizontalBox, .endHorizontalLeader, .positionedRegisterBoxes, .appendStoredBox,
                 .unpackHorizontalBox, .horizontalKern, .horizontalGlue, .horizontalGap,
                 .removeLastGlue, .removeLastPenalty, .removeLastKern, .paragraphParameters, .dimension, .verticalGlue,
                 .emptyBox, .indent, .leaveVerticalMode:
                break
            default:
                throw fail("Painted or observable material in a standard shipout layer is unsupported")
            }
            guard var builder = pageProbe else { throw fail("Missing standard shipout layer layout") }
            pageProbe = nil
            do { try builder.consume(event) }
            catch { pageProbe = builder; throw error }
            pageProbe = builder
            pageProbeIndex += 1
        }
    }
}
