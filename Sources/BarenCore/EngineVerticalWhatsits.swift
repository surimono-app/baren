// These driver instructions take effect in final shipout order. Preserve
// their source and identity through vsplit, unboxing and output routines.
enum VerticalPageSpecial: Sendable {
    case paper(DVIPaperSpecial)
    case view(DocumentViewSpecial)

    var source: SourcePoint {
        switch self {
        case .paper(let value): return value.source
        case .view(let value): return value.source
        }
    }

    var event: EngineEvent {
        switch self {
        case .paper(let value): return .dviPaperSpecial(value, value.source)
        case .view(let value): return .documentViewSpecial(value, value.source)
        }
    }

    var mark: LayoutMark {
        switch self {
        case .paper(let value): return .dviPaper(value)
        case .view(let value): return .documentView(value)
        }
    }
}

extension EngineJob {
    // A box retains the driver instruction, including its source,
    // until the box is discarded or shipped.
    func readPackedVerticalSpecial(_ token: TeXToken) throws -> PackedVerticalNode {
        let payload = try specialPayload(at: token)
        if payload.isEmpty {
            guard !isPackingRunningHead else {
                throw fail("An empty special in a running head is unsupported", at: token.point)
            }
            return .positionedSpecial(.empty, token.point)
        } else if acceptsHDvipsPositions, let value = try DVIHyperrefSpecial.parse(payload, at: token.point) {
            guard !isPackingRunningHead else {
                throw fail("A hyperref position in a running head is unsupported", at: token.point)
            }
            return .positionedSpecial(.hyperref(value), token.point)
        } else if let value = try pageSpecial(payload, at: token.point) {
            return .pageSpecial(value)
        } else if let instruction = try driverColorSpecial(payload, at: token.point) {
            return .color(instruction, token.point)
        } else if let special = try PGFSpecial.parse(payload, at: token.point),
                  case .object = special.body {
            return .pgfDeclaration(special)
        } else {
            let reason = "Unsupported material in a packed vbox: " + token.symbol.notation
                + " (" + String(payload.prefix(160)) + ")"
            throw EngineDiagnostic(point: token.point, reason: reason)
        }
    }

    func pageSpecial(_ payload: String, at source: SourcePoint) throws -> VerticalPageSpecial? {
        if let paper = try dviPaperSpecial(payload, at: source) {
            guard !isPackingRunningHead else {
                throw fail("A papersize special inside a running head is unsupported", at: source)
            }
            guard engineProfile.usesPDFTeXPrimitives else {
                throw fail("Direct papersize special requires the latex or pdflatex profile", at: source)
            }
            return .paper(paper)
        }
        if let view = try DocumentViewSpecial.parse(payload, at: source)
            ?? DocumentViewSpecial.parseEmptyCatalogPut(payload, at: source) {
            return .view(view)
        }
        return nil
    }

    // Measure a zero-width carrier without reserving the name on the
    // physical page. Only the occurrence that actually ships owns it.
    func verticalDestinationMaterial(_ name: String, at source: SourcePoint) -> StoredHorizontalBox {
        let id = allocateBoxID()
        emit(.beginBoxMeasurement(source))
        emit(.inlineAnchor(name, source))
        emit(.storeMeasuredBox(id))
        return StoredHorizontalBox(id: id, mathDirection: innerMathList != nil,
                                   material: id, writes: [], width: 0, height: 0, depth: 0)
    }

    func verticalSpecialMaterial(_ value: PositionedDVISpecial, at source: SourcePoint) -> StoredHorizontalBox {
        verticalMarkerMaterial(.positionedSpecial(value, source), at: source)
    }

    func verticalMarkerMaterial(_ event: EngineEvent, at source: SourcePoint) -> StoredHorizontalBox {
        let id = allocateBoxID()
        emit(.beginBoxMeasurement(source))
        emit(event)
        emit(.storeMeasuredBox(id))
        return StoredHorizontalBox(id: id, mathDirection: innerMathList != nil,
                                   material: id, writes: [], width: 0, height: 0, depth: 0)
    }

    func verticalPGFDeclarationMaterial(_ special: PGFSpecial) -> StoredHorizontalBox {
        let id = allocateBoxID()
        emit(.beginBoxMeasurement(special.source))
        emit(.pgfSpecial(special, special.source))
        emit(.storeMeasuredBox(id))
        return StoredHorizontalBox(id: id, mathDirection: innerMathList != nil,
                                   material: id, writes: [], width: 0, height: 0, depth: 0)
    }

    func verticalColorMaterial(_ instruction: DVIColorSpecial,
                               at source: SourcePoint) -> StoredHorizontalBox {
        let id = allocateBoxID()
        emit(.beginBoxMeasurement(source))
        emit(.colorSpecial(instruction, source))
        emit(.storeMeasuredBox(id))
        return StoredHorizontalBox(id: id, mathDirection: innerMathList != nil,
                                   material: id, writes: [], width: 0, height: 0, depth: 0)
    }

    // A vertical whatsit has no dimensions and does not affect prevdepth.
    // Its renderer carrier is separate from the real vertical list node:
    // representing it as a box in that list would change vtop and lastbox.
    func verticalOperationMaterial(_ operation: Int, savesPosition: Bool,
                                   at source: SourcePoint) -> StoredHorizontalBox {
        let id = allocateBoxID()
        emit(.beginBoxMeasurement(source))
        emit(.deferredIO(operation, savesPosition: savesPosition))
        emit(.storeMeasuredBox(id))
        return StoredHorizontalBox(id: id, mathDirection: innerMathList != nil,
                                   material: id, writes: [operation], width: 0, height: 0, depth: 0)
    }

    // Unboxing exposes a fresh physical occurrence of the stored operation.
    // Keep the unexpanded tokens in storedWrites until an enclosing box, if
    // any, is copied to a page. Independent copies must not share pending IDs.
    func appendStoredVerticalOperation(_ operation: Int, savesPosition: Bool,
                                       at source: SourcePoint) throws {
        let replacements = try copyStoredOperations([operation], stored: storesBoxWrites)
        guard let id = replacements[operation] else {
            throw EngineDiagnostic(point: source, reason: "Missing copied vertical stream operation")
        }
        emit(.deferredIO(id, savesPosition: savesPosition))
    }
}
