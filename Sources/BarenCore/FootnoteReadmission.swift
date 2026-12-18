extension PageBreakMetrics {
    /// Rebase every moving caller before replaying the column's breaks.
    /// Keep the admitted lists intact until the entire class is valid.
    func remeasureCarriedNote(from originals: [ColumnFootnote], translating cuts: PageCutTranslation,
                             boxes: [PageBox], footnotes: inout [ColumnFootnote]) throws {
        guard let first = originals.first, originals.contains(where: { $0.reservation.callerBox != nil }) else { return }
        // Replaying a split class uses one skip and one waiting list.
        // Whole paired-column insertions return above without a caller.
        let register = first.insertion?.register
        guard footnotes.count == originals.count,
              originals.allSatisfy({ $0.insertion?.register == register }),
              footnotes.allSatisfy({ $0.insertion?.register == register && $0.reservation.prefix == nil }) else {
            throw first.unsupportedSplit
        }

        // The receiver initially admitted the full list at the head of
        // the column. Restore that space except for the single class skip.
        let skip = footnotes[0].skip
        var admission = FootnoteReadmission(metrics: self, cuts: cuts, boxes: boxes,
            skipShrink: skip.shrink.amountSP, available: goal + footnoteReserve - skip.widthSP)
        let choices = try originals.indices.map { i in
            try admission.decide(originals[i], height: footnotes[i].height + footnotes[i].depth,
                                 index: i, count: originals.count)
        }
        for i in choices.indices {
            guard let choice = choices[i] else { continue }
            footnotes[i].callerSpacing = originals[i].callerSpacing
            footnotes[i].reservation = choice
        }
    }
}

/// Source-ordered reservation in the receiving column. A successful
/// decision can change the space or penalty for the next insertion, but
/// cannot ship a page, mutate any notes or re-enter the output routine.
private struct FootnoteReadmission {
    let metrics: PageBreakMetrics
    let cuts: PageCutTranslation
    let boxes: [PageBox]
    let skipShrink: Int64
    var available: Int64
    var waiting: SplitFootnoteClass?

    mutating func decide(_ note: ColumnFootnote, height: Int64, index: Int, count: Int) throws -> FootnoteReservation? {
        guard let original = note.reservation.callerBox,
              note.origin == .line || original != cuts.cut.boxes else {
            // A vertical insertion after the cut, before the next box,
            // now belongs to the head. The old preceding box has shipped.
            guard waiting == nil else { throw note.unsupportedSplit }
            available -= height
            return nil
        }
        let position = cuts.boxPosition(original)
        guard position > 0, position <= boxes.count else {
            throw EngineDiagnostic(point: note.source, reason: "Missing line for a carried insertion")
        }
        if let held = try waiting?.hold(note, afterBox: position) { return held }

        let line = boxes[position - 1]
        let room = available - metrics.total(at: line) - min(line.depth, metrics.maxDepth) - note.callerSpacing.width
        let shrink = line.cumulativeFlex.shrink + skipShrink + metrics.shrinkAdjustment + note.callerSpacing.shrink
        if height <= 0 || height <= room + shrink {
            available -= height
            return .measured(afterBox: position)
        }

        let choice = try note.carriedSplit(afterBox: position, room: room)
        if index + 1 < count {
            // A larger class skip or topskip may move the split earlier.
            // With a suffix we support only a later note split at its end.
            guard index > 0, case .end = choice, let split = SplitFootnoteClass(note, reservation: choice) else {
                throw note.unsupportedSplit
            }
            waiting = split
        }
        return choice
    }
}
