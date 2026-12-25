// Only migrate material the outer page builder can reproduce in full.
// Keep finite and higher-order glue components and their original order.
package enum OuterAdjustmentNode: Sendable {
    case penalty(Int64)
    case mark(TeXPageMark, SourcePoint)
    case glue(TeXGlue)
    case kern(Int64)
    case zeroHeightRule(Int)
    case spacer(StoredBoxSnapshot)
}

private extension StoredHorizontalBox {
    // Zero width is not evidence of an empty box. Accept a vertical
    // list composed entirely of plain glue. Horizontal boxes also need
    // the original, unflattened list check at the point of migration.
    var canBeAdjustmentSpacer: Bool {
        guard width == 0, horizontalShift == 0, writes.isEmpty, rawWrites.isEmpty,
              trailingAdjustments.isEmpty, strutRule == nil, representedVerticalNodeType == nil else { return false }
        guard let verticalList else { return true }
        return verticalList.allSatisfy {
            if case .glue(_, nil) = $0 { return true }
            return false
        }
    }
}

extension EngineJob {
    // The adjustment belongs to the line containing \vspace. Do not
    // flush that line or consume the token following the space.
    func pushParagraphSpace(starred: Bool, amount: [TeXToken]) throws {
        let command = starred ? "baren@starredadjust" : "baren@plainadjust"
        try push([controlToken(command)] + braceKeyArgument(amount))
    }

    func executeVerticalSpace(at point: SourcePoint) throws {
        let starred = try takeStar()
        let amount = try argument()
        let outer = verticalBoxLevels.isEmpty && !inMathMode && !inRestrictedHorizontalBox
        if outer, try inHorizontalList() {
            try pushParagraphSpace(starred: starred, amount: amount)
            return
        }
        let spacing = try scanArgument(amount) { try readGlue() }
        if starred, !usesBuiltinDocumentClass, outer,
           let depth = pageProbe?.currentPreviousDepth {
            try appendStarredVerticalSpace(spacing, restoring: depth, at: point)
        } else {
            emit(starred ? .nonDiscardableSpace(spacing) : .addVerticalGlue(spacing))
            // Both kernel forms end in a zero skip. A following addvspace
            // sees that final node and retains the requested space.
            emit(.addVerticalGlue(TeXGlue()))
        }
    }

    // Packed paragraphs retain their complete internal vertical lists.
    func appendPackedVerticalAdjustment(at point: SourcePoint) throws {
        // A box inside a formula retains the enclosing math direction,
        // but observeMathBox leaves math mode while building its contents.
        // Only the inner paragraph may attach an adjustment to its own line.
        let packed = verticalBoxLevels.last?.paragraph == true
        guard !inRestrictedHorizontalBox, innerMathList == nil || (packed && !inMathMode) else {
            throw fail("Vertical adjustments outside a packed paragraph are unsupported", at: point)
        }
        if !packed {
            guard verticalBoxLevels.isEmpty, try inHorizontalList() else {
                throw fail("Vertical adjustments outside a packed paragraph are unsupported", at: point)
            }
        }
        let lineFrame = !packed && frames.last?.kernelTextBreak == true && frames.last?.cursor == 5
            ? frames.last : nil
        let box = try packVerticalBox(.insertion, adjustment: true)
        guard let nodes = box.verticalList else { throw fail("Missing vertical adjustment list", at: point) }
        if let lineFrame, try finishAdjustedTextBreak(lineFrame, nodes, at: point) { return }
        if packed {
            packedVerticalAdjustments[box.id] = nodes
            emit(.packedVerticalAdjustment(box.id, point))
        } else {
            emit(try outerAdjustmentEvent(box.id, nodes, at: point))
        }
    }

    // Empty and penalty-only lists have a compact public event. Once
    // any other material appears, preserve the entire list in order.
    private func outerAdjustmentEvent(_ id: Int, _ nodes: [PackedVerticalNode],
                                      at point: SourcePoint) throws -> EngineEvent {
        var penalties: [Int64] = []
        for node in nodes {
            guard case let .penalty(value) = node else {
                let material = try nodes.map { try outerAdjustmentNode($0, at: point) }
                return .outerParagraphMaterial(id, material, point)
            }
            penalties.append(value)
        }
        return .outerParagraphAdjustment(id, penalties: penalties, point)
    }

    private func outerAdjustmentNode(_ node: PackedVerticalNode, at point: SourcePoint) throws -> OuterAdjustmentNode {
        switch node {
        case let .penalty(value): return .penalty(value)
        case let .glue(glue, nil): return .glue(glue)
        case let .kern(width): return .kern(width)
        case let .mark(mark, source): return .mark(mark, source)
        case let .box(child) where child.canBeAdjustmentSpacer:
            knownBoxMaterials[child.material] = child
            return .spacer(StoredBoxSnapshot(box: child))
        case let .rule(nil, 0, 0, source):
            return zeroHeightAdjustmentRule(at: source)
        default:
            throw fail("Outer paragraph vertical adjustments support only penalties and plain glue, kerns, marks, empty spacers or zero-height running rules", at: point)
        }
    }

    // A literal kernel \@gnewline runs \nobreak\hfil\break before
    // the format's continuation and closing \fi.
    // Let TeX execute \unskip and build the actual adjustment first. Only
    // fold the three stock commands when the same frame resumes there:
    // a changed helper, aftergroup tokens or nonstandard material must
    // continue through normal execution. Leave the closing \fi to TeX.
    private func finishAdjustedTextBreak(_ frame: TeXFrame, _ nodes: [PackedVerticalNode],
                                         at point: SourcePoint) throws -> Bool {
        let continuation = engineProfile.isJapanese ? Self.japaneseBreakContinuation : []
        let ending = ["nobreak", "hfil", "break"] + continuation + ["fi"]
        guard frames.last === frame, frame.kernelTextBreak, frame.cursor == frame.tokenCount - ending.count,
              assignmentPrefixes.isEmpty, afterAssignmentToken == nil,
              primitiveAlignmentEntry == nil, tabularCellDepth == nil else { return false }
        let tail = frame.cursor
        for (offset, name) in ending.enumerated() {
            let token = frame.token(at: tail + offset)
            guard token.symbol == .control(name), !token.protected, !token.frozenRelax,
                  !token.alignmentEnd, token.alignmentRead == 0 else { return false }
        }
        guard try hasKernelMeaning(frame.token(at: tail), named: "nobreak"),
              try hasKernelMeaning(frame.token(at: tail + 2), named: "break"),
              try hasKernelMeaning(TeXToken(symbol: .control("@M"), point: point), named: "@M"),
              isOriginalPrimitive(frame.token(at: tail + 1)),
              isOriginalPrimitive(TeXToken(symbol: .control("penalty"), point: point)) else { return false }
        var rest = nodes[...]
        let starred: Bool
        if case .penalty(10_000)? = rest.first {
            starred = true
            rest = rest.dropFirst()
        } else { starred = false }
        let extra: TeXGlue?
        if case let .glue(value, nil)? = rest.first {
            extra = value
            rest = rest.dropFirst()
        } else { extra = nil }
        guard rest.isEmpty, starred || extra != nil else { return false }
        try JobDeadline.check()
        try spend(3)
        frame.cursor += 3
        emit(.adjustedTextLineBreak(starred: starred, extra: extra, point))
        return true
    }
}
