extension EngineJob {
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
        let id = allocateBoxID()
        emit(.beginBoxMeasurement(source))
        emit(.positionedSpecial(value, source))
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
