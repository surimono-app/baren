extension EngineJob {
    // Internal paragraphs retain their complete adjustment lists. The first
    // outer-page contract transports penalties only, without flattening or
    // silently dropping any other vertical material.
    func appendPackedVerticalAdjustment(at point: SourcePoint) throws {
        guard !inRestrictedHorizontalBox, innerMathList == nil else {
            throw fail("Vertical adjustments outside a packed paragraph are unsupported", at: point)
        }
        let packed = verticalBoxLevels.last?.paragraph == true
        if !packed {
            guard verticalBoxLevels.isEmpty, try inHorizontalList() else {
                throw fail("Vertical adjustments outside a packed paragraph are unsupported", at: point)
            }
        }
        let box = try packVerticalBox(.insertion, adjustment: true)
        guard let nodes = box.verticalList else { throw fail("Missing vertical adjustment list", at: point) }
        if packed {
            packedVerticalAdjustments[box.id] = nodes
            emit(.packedVerticalAdjustment(box.id, point))
        } else {
            var penalties: [Int64] = []
            for node in nodes {
                guard case .penalty(let value) = node else {
                    throw fail("Non-penalty material in an outer paragraph vertical adjustment is unsupported", at: point)
                }
                penalties.append(value)
            }
            emit(.outerParagraphAdjustment(box.id, penalties: penalties, point))
        }
    }
}
