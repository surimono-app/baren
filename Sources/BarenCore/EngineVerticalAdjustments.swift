extension EngineJob {
    // Keep post-line adjustment nodes separate from horizontal box material.
    // The supported path is a paragraph being packed into an internal vbox;
    // outer-page and restricted-hbox extraction require their own protocols.
    func appendPackedVerticalAdjustment(at point: SourcePoint) throws {
        guard verticalBoxLevels.last?.paragraph == true,
              !inRestrictedHorizontalBox, innerMathList == nil else {
            throw fail("Vertical adjustments outside a packed paragraph are unsupported", at: point)
        }
        let box = try packVerticalBox(.insertion, adjustment: true)
        guard let nodes = box.verticalList else { throw fail("Missing vertical adjustment list", at: point) }
        packedVerticalAdjustments[box.id] = nodes
        emit(.packedVerticalAdjustment(box.id, point))
    }
}
