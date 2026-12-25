// A direct shipout packs its operand and places that box at the backend origin, or
// at the host's text frame for a supported native Reader output handoff.
// It does not run @outputpage, add class heads, or advance the page counter.
package struct DirectShipoutBox: Sendable {
    let material: Int
    let width: Int64
    let height: Int64
    let depth: Int64
    let packedHeight: Int64?
    let writes: [Int: Int]
    let writeOrder: [Int]
    let destinationsAtWrites: [Int: String]?
    let marks: TeXMarkSnapshot
    let x: Int64
    let y: Int64
    let source: SourcePoint
}

extension EngineJob {
    // The graphics driver installs a nonempty LaTeX background layer.
    // Its false branch paints nothing, but the layer still repacks the box.
    // Check the live skip meanings as well as the delimiters: an alias
    // of \else or \fi in the body could make later tokens executable.
    private func directPDFBackground(at source: SourcePoint) throws -> Bool {
        let name = "@kernel@before@shipout@background"
        let token = controlToken(name)
        if try hasKernelMeaning(token, named: name) { return false }
        guard engineProfile == .pdfTeX, inputBudget.loadedTeXSources.contains("pdftex.def"),
              let symbols = standardOutputMacroSymbols(getMeaning(token)), symbols.count >= 2,
              symbols.first == .control("ifGPT@pagecolor"), symbols.last == .control("fi"),
              isOriginalPrimitive(controlToken("fi")) else {
            throw fail("A changed kernel shipout hook during direct shipout is unsupported", at: source)
        }
        guard primitiveName(controlToken("ifGPT@pagecolor")) == "iffalse" else {
            throw fail("Direct shipout with an active or unknown page color is unsupported", at: source)
        }
        for symbol in symbols.dropFirst().dropLast() {
            let item = TeXToken(symbol: symbol, point: source)
            if case .macro(let macro)? = getMeaning(item), macro.isOuter {
                throw fail("An outer command in the direct shipout background is unsupported", at: source)
            }
            if let op = primitiveName(item, skipped: true),
               conditionalCode(op) != nil || ["fi", "or", "else"].contains(op) {
                throw fail("A changed kernel shipout hook during direct shipout is unsupported", at: source)
            }
        }
        return true
    }

    private func checkDirectShipoutContext(at source: SourcePoint) throws -> Bool {
        guard !explicitOutput.packingDirectShipoutBox else {
            throw fail("Nested direct shipout while constructing its operand is unsupported", at: source)
        }
        guard explicitOutput.activeDimensions != nil,
              !isMeasuringNativeColumn, !isPackingStandardOutputLayer,
              !isApplyingPageCounterActions, !inMathMode, !inTwoColumns else {
            throw fail("Direct shipout requires a single-column explicit output routine", at: source)
        }
        guard readerPageFrame == nil || isRunningNativeCustomOutput else {
            throw fail("Direct shipout with a Reader page override is unsupported", at: source)
        }
        guard state.globalDefinitions == 0, afterAssignmentToken == nil else {
            throw fail("Direct shipout with nonzero globaldefs or pending afterassignment is unsupported", at: source)
        }
        guard try effectiveMagnification() == 1000 else {
            throw fail("Non-default physical page magnification is not supported by the renderer", at: source)
        }
        // LaTeX's first-page declarations can wrap this box in an hbox and
        // a vbox. The finite adapter does not omit observable box callbacks.
        guard (state.tokenLists[Self.everyHBoxRegister]?.isEmpty ?? true),
              (state.tokenLists[Self.everyVBoxRegister]?.isEmpty ?? true) else {
            throw fail("Direct shipout with nonempty box callbacks is unsupported", at: source)
        }
        for name in ["shipout/before", "shipout", "shipout/after", "shipout/foreground", "shipout/background", "shipout/lastpage"] {
            let hook = hookRegistry[name] ?? DocumentHook()
            guard !(hook.contributions(labels: hook.names, reversed: false) + hook.nextContributions)
                .contains(where: { !$0.tokens.isEmpty }) else {
                throw fail("Direct shipout with nonempty " + name + " hook is unsupported", at: source)
            }
        }
        for name in ["@kernel@after@shipout@background", "@kernel@after@shipout@lastpage"] {
            guard try hasKernelMeaning(controlToken(name), named: name) else {
                throw fail("A changed kernel shipout hook during direct shipout is unsupported", at: source)
            }
        }
        guard !["pdfhorigin", "pdfvorigin", "pdfvariable"].contains(where: { isDefined(.control($0)) }) else {
            throw fail("A nonstandard backend origin during direct shipout is unsupported", at: source)
        }
        return try directPDFBackground(at: source)
    }

    private func constructDirectShipoutBox(_ operand: TeXToken) throws -> StoredHorizontalBox {
        explicitOutput.packingDirectShipoutBox = true
        defer { explicitOutput.packingDirectShipoutBox = false }
        guard let box = try boxOperand(operand) else {
            throw fail("Missing constructed direct shipout box", at: operand.point)
        }
        return box
    }

    func shipExplicitStoredBox(at source: SourcePoint) throws {
        var pdfBackground = try checkDirectShipoutContext(at: source)
        let operand = try expandedNonRelaxOperand("box after shipout")
        var box: StoredHorizontalBox
        let consumedRegister: Int?
        switch primitiveName(operand) {
        case "box", "copy":
            let register = try boxIndex()
            guard let stored = state.boxes[register] else { return }
            box = stored
            consumedRegister = primitiveName(operand) == "box" ? register : nil
        case "hbox", "vbox":
            // Use the ordinary box readers, including real groups, extents,
            // local assignments and deferred operations. No temporary TeX
            // register is exposed and aftergroup tokens run after shipout.
            box = try constructDirectShipoutBox(operand)
            consumedRegister = nil
            // A constructor can make global changes. The backend wrappers
            // must still observe their current callbacks and page contract.
            pdfBackground = try checkDirectShipoutContext(at: source)
        default:
            throw fail("Direct shipout supports a stored box, copy, hbox, or vbox", at: operand.point)
        }
        let operandID = box.id
        try advanceLayoutProbe()
        guard pageProbe?.canCaptureExplicitOutput == true else {
            throw fail("Direct shipout requires an empty outer native page", at: source)
        }
        // The default first-page backend declaration has its existing exact
        // interpreter. Any other first-page hook remains an explicit boundary.
        let firstPage = pageProbe?.physicalShipoutCount == 0 && !dviOutput.firstHookChecked
        try advanceShipoutCounters()
        if pageProbe?.physicalShipoutCount == 0 { try validateFirstPhysicalShipoutHook() }
        let declaredFirstPage = firstPage && dviOutput.hasFirstPageWrapper
        // External LaTeX classes use the dvips opening special even if the
        // compact loader did not need to initialize the backend explicitly.
        let implicitDvips = firstPage && pageProfileActive && !usesBuiltinDocumentClass &&
            (engineProfile == .standard || engineProfile == .dvi)
        if declaredFirstPage || implicitDvips || pdfBackground {
            if let list = box.verticalList {
                // The zero-sized background precedes the unpacked list. A
                // trailing kern clears its depth. Pack to the current total,
                // so both the glue setting and running widths are recomputed.
                // The source register of a copy and nested boxes stay intact.
                box = try packVerticalNodes(list + [.kern(0)], to: .to(box.height + box.depth),
                    maxDepth: 0, at: source)
            } else {
                lastBoxPacking = .unavailable("first-page horizontal shipout wrapping")
            }
        }
        if firstPage && !declaredFirstPage && !pdfBackground && !usesBuiltinDocumentClass {
            let backend = controlToken("c_sys_backend_str")
            if !isDefined(backend.symbol) || primitiveName(backend) == "relax" {
                // The compact loader cannot certify the badness observation
                // of a first-page hook that it did not execute.
                lastBoxPacking = .unavailable("uninitialized backend first-page packing")
            }
        }
        var destinations: [Int: String]?
        if isRunningNativeCustomOutput, let layout = pageProbe {
            destinations = try replacementDestinations([], box: box, layout: layout)
        }
        let replacements = try copyStoredOperations(box.writes, stored: false)
        if let register = consumedRegister { takeBox(register) }
        let origin: (x: Int64, y: Int64)
        if readerPageFrame != nil {
            guard let requested = readerDirectShipoutOrigin else {
                throw fail("A Reader direct shipout requires an applied host frame", at: source)
            }
            origin = requested
        } else {
            origin = (PageCoordinateOrigin.physicalOneInchSP, PageCoordinateOrigin.physicalOneInchSP)
        }
        emit(.directShipout(DirectShipoutBox(material: box.material, width: box.width,
            height: box.height, depth: box.depth, packedHeight: box.packedHeight,
            writes: replacements, writeOrder: box.writes.map { replacements[$0]! },
            destinationsAtWrites: destinations,
            marks: activeOutputMarks ?? explicitOutput.marks,
            x: origin.x + state.dimensions["hoffset", default: 0],
            y: origin.y + state.dimensions["voffset", default: 0] + box.height, source: source)))
        // Delayed operations and deadcycles change at physical shipout,
        // before the next token in this same output routine is expanded.
        try advanceLayoutProbe()
        if let register = consumedRegister {
            try recordClassFloatShipout(register: register, boxID: operandID)
        }
    }
}
