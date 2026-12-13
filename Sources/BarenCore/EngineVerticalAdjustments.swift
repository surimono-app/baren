// Only migrate material the outer page builder can reproduce in full.
// Keep finite and higher-order glue components and their original order.
public enum OuterAdjustmentNode: Sendable {
    case penalty(Int64)
    case glue(TeXGlue)
}

extension EngineJob {
    // Packed paragraphs retain their complete internal vertical lists.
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
            var material: [OuterAdjustmentNode]?
            for node in nodes {
                switch node {
                case let .penalty(value):
                    if material == nil { penalties.append(value) }
                    else { material?.append(.penalty(value)) }
                case let .glue(glue, nil):
                    if material == nil { material = penalties.map(OuterAdjustmentNode.penalty) }
                    material?.append(.glue(glue))
                default:
                    throw fail("Outer paragraph vertical adjustments support only penalties and plain glue", at: point)
                }
            }
            if let material { emit(.outerParagraphMaterial(box.id, material, point)) }
            else { emit(.outerParagraphAdjustment(box.id, penalties: penalties, point)) }
        }
    }
}
