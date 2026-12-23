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
    // A delimited text run in an hbox is used to test for ligatures.
    // During expansion of an undelimited run, TeX may still be looking
    // ahead for the next character. Never force a text boundary here.
    private func isolatedBoxTextTail() throws -> Int? {
        guard fontProfile == .computerModern, pending.isEmpty, !state.font.isNull,
              let level = horizontalBoxGroups.keys.max(), level > (verticalBoxLevels.last?.group ?? 0),
              !measuredGroups.keys.contains(where: { $0 > level }),
              !groups.dropFirst(level).contains(where: { $0.kind == .discretionary }) else { return nil }
        var boundary = false
        var text: String?
        // A group may select a face and restore it around a single run.
        // Reconstruct only this matched pair; explicit font selections
        // also emit a size event and still need a full horizontal list.
        var restored = false
        var runFace: BarenFontFace?
        for event in events.reversed() {
            switch event {
            case .textBoundary: boundary = true
            // This command is a no-op inside a restricted hbox.
            case .leaveVerticalMode: continue
            case .fontFace(let face):
                if text == nil {
                    guard !restored, face == state.font.face else { return nil }
                    restored = true
                } else {
                    guard restored, runFace == nil else { return nil }
                    runFace = face
                }
            case .text(let value, _) where boundary && text == nil:
                text = value
            case .beginHorizontalBox:
                guard restored == (runFace != nil), let text, text.utf8.allSatisfy({
                    $0 == 39 || (65...90).contains($0) || (97...122).contains($0) || (48...57).contains($0)
                }) else { return nil }
                let size = state.dimensions["fontsize"] ?? 655_360
                let face = try StockTextFace.select(runFace ?? state.font.face, at: size)
                var tail: StockTextGlyph?
                _ = try face.measure(text, at: size, tail: &tail)
                guard let tail else { return nil }
                if try face.rightBoundaryKernNode(after: tail.slot, at: size) != nil { return 12 }
                return tail.text.unicodeScalars.count > 1 ? 7 : 0
            default: return nil
            }
        }
        return nil
    }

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
        if inRestrictedHorizontalBox {
            if initialHorizontalGlue != nil { return 11 }
            if let type = try isolatedBoxTextTail() { return type }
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
