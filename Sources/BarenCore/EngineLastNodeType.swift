extension PackedVerticalNode {
    // e-TeX's public node codes differ from TeX's internal memory tags.
    // Previous-depth records are layout state, not nodes in the TeX list.
    var lastNodeType: Int? {
        switch self {
        case .box(let box): return box.verticalList == nil ? 1 : 2
        case .rule: return 3
        case .mark: return 5
        case .deferredIO, .color, .positionedSpecial, .destination, .pageSpecial, .pgfDeclaration: return 9
        case .glue: return 11
        case .kern: return 12
        case .penalty: return 13
        case .previousDepth: return nil
        }
    }
}

extension EngineJob {
    func lastNodeType() throws -> Int {
        // TeX expands a write in a temporary empty list, independently of
        // the node that caused the write or of the surrounding math list.
        if inWriteExpansion { return -1 }
        guard !inMathMode else { throw fail("Lastnodetype in math mode is unsupported") }
        if scanningInternalVerticalList, let inner = verticalBoxLevels.last {
            try requireAccessibleVerticalTail()
            for node in inner.nodes.reversed() {
                if let type = node.lastNodeType { return type }
            }
            return -1
        }
        guard !inRestrictedHorizontalBox else {
            throw fail("Lastnodetype in horizontal mode is unsupported")
        }
        if isApplyingPageCounterActions { return -1 }
        try advanceLayoutProbe()
        guard !explicitOutput.tracksListTail else {
            throw fail("Lastnodetype in the custom output page builder is unsupported")
        }
        guard let value = pageProbe?.currentLastNodeType else {
            throw fail("Lastnodetype in horizontal or unmodeled vertical material is unsupported")
        }
        if value == 1, let material = pageProbe?.currentLastNodeBoxMaterial {
            guard let box = knownBoxMaterials[material] else {
                throw fail("Lastnodetype requires the original stored box kind")
            }
            return box.representedVerticalNodeType ?? (box.verticalList == nil ? 1 : 2)
        }
        return value
    }
}
