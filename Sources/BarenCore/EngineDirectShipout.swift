// A direct shipout places an already packed box at the backend origin, or
// at the host's text frame for a supported native Reader output handoff.
// It does not run @outputpage, add class heads, or advance the page counter.
public struct DirectShipoutBox: Sendable {
    let material: Int
    let width: Int64
    let height: Int64
    let depth: Int64
    let packedHeight: Int64?
    let writes: [Int: Int]
    let writeOrder: [Int]
    let marks: TeXMarkSnapshot
    let x: Int64
    let y: Int64
    let source: SourcePoint
}

extension EngineJob {
    func shipExplicitStoredBox(at source: SourcePoint) throws {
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
            let hook = namedHooks[name] ?? DocumentHook()
            guard !(hook.contributions(labels: hook.names, reversed: false) + hook.nextContributions)
                .contains(where: { !$0.tokens.isEmpty }) else {
                throw fail("Direct shipout with nonempty " + name + " hook is unsupported", at: source)
            }
        }
        for name in ["@kernel@before@shipout@background", "@kernel@after@shipout@background", "@kernel@after@shipout@lastpage"] {
            guard try hasKernelMeaning(controlToken(name), named: name) else {
                throw fail("A changed kernel shipout hook during direct shipout is unsupported", at: source)
            }
        }
        guard !["pdfhorigin", "pdfvorigin", "pdfvariable"].contains(where: { isDefined(.control($0)) }) else {
            throw fail("A nonstandard backend origin during direct shipout is unsupported", at: source)
        }
        let operand = try expandedOperand("stored box after shipout")
        guard let command = primitiveName(operand), command == "box" || command == "copy" else {
            throw fail("Direct shipout supports an already packed box or copy", at: operand.point)
        }
        let register = try countIndex()
        guard let box = state.boxes[register] else { return }
        try advanceLayoutProbe()
        guard pageProbe?.canCaptureExplicitOutput == true else {
            throw fail("Direct shipout requires an empty outer native page", at: source)
        }
        // The default first-page backend declaration has its existing exact
        // interpreter. Any other first-page hook remains an explicit boundary.
        let firstPage = pageProbe?.physicalShipoutCount == 0 && !firstPhysicalShipoutHookChecked
        if pageProbe?.physicalShipoutCount == 0 { try validateFirstPhysicalShipoutHook() }
        if firstPage {
            if !dviHeaderFiles.isEmpty || !firstPageDVIMaterial.isEmpty {
                try observeFirstPageBoxRepacking(box)
            } else if !usesBuiltinDocumentClass {
                let backend = controlToken("c_sys_backend_str")
                if !isDefined(backend.symbol) || primitiveName(backend) == "relax" {
                    // The compact format's default loader does not initialize
                    // an external class's backend unless package code asks for
                    // it. Its absent first-page wrapper cannot be mistaken for
                    // a shipout that preserves the preceding explicit pack.
                    lastBoxPacking = .unavailable("uninitialized backend first-page packing")
                }
            }
        }
        let replacements = try copyStoredOperations(box.writes, stored: false)
        if command == "box" { takeBox(register) }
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
            marks: activeOutputMarks ?? explicitOutput.marks,
            x: origin.x + state.dimensions["hoffset", default: 0],
            y: origin.y + state.dimensions["voffset", default: 0] + box.height, source: source)))
        // Delayed operations and deadcycles change at physical shipout,
        // before the next token in this same output routine is expanded.
        try advanceLayoutProbe()
    }
}
