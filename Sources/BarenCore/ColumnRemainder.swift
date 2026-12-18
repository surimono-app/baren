/// What the next column still owns after a selected page break. Offsets and
/// paint indices refer to the original, unmodified column until replay.
struct ColumnRemainder {
    let cut: PageCut
    let boxes: [PageBox]
    let nativeLines: [NativeParagraphLineMaterial]
    let nativeNodes: [NativeColumnNode]
    let points: [PageBreakPoint]
    let runs: [GlyphRun]
    let rules: [PageRule]
    let order: [PaintStep]?
    let anchorOnlyOrder: Bool
    let anchors: [PageAnchor]
    let marks: [ColumnMark]
    let writes: [Int]

    /// Snapshot before the output routine replaces any of the held paint.
    /// Keep all original boxes and native nodes available to pack the selected
    /// prefix. Only the page, marks and writes are trimmed for shipout.
    init(splitting page: inout BarenPage, marks: inout [ColumnMark]?, writes: inout [Int]?,
         after cut: PageCut, boxes: [PageBox], history: PageBreakHistory,
         nativeLines: [NativeParagraphLineMaterial], nativeNodes: [NativeColumnNode],
         rebuiltDestinations: [String]? = nil) throws {
        guard (0...boxes.count).contains(cut.boxes),
              (0...nativeLines.count).contains(cut.nativeLines),
              (0...nativeNodes.count).contains(cut.nativeNodes),
              (0...page.runs.count).contains(cut.runs),
              (0...page.rules.count).contains(cut.rules),
              (0...page.paintCount).contains(cut.painted),
              (0...page.anchors.count).contains(cut.anchors),
              (0...(marks?.count ?? 0)).contains(cut.marks),
              (0...(writes?.count ?? 0)).contains(cut.writes) else {
            throw BarenError("Selected page break lies outside the current column")
        }
        self.cut = cut
        self.boxes = Array(boxes.dropFirst(cut.boxes))
        self.nativeLines = Array(nativeLines.dropFirst(cut.nativeLines))
        self.nativeNodes = Array(nativeNodes.dropFirst(cut.nativeNodes))
        points = history.suffix(after: cut)
        runs = Array(page.runs.dropFirst(cut.runs))
        rules = Array(page.rules.dropFirst(cut.rules))
        order = page.paintOrder.map { Array($0.dropFirst(cut.painted)) }
        anchorOnlyOrder = page.anchorOnlyPaintOrder
        anchors = Array(page.anchors.dropFirst(cut.anchors))
        self.marks = Array((marks ?? []).dropFirst(cut.marks))
        self.writes = Array((writes ?? []).dropFirst(cut.writes))
        // A native routine can return a replacement for the whole suffix.
        // Do not surrender its original paint until ownership is proven.
        if let rebuiltDestinations, rebuiltDestinations != anchors.map(\.id) {
            throw BarenError("The rebuilt contribution suffix lost or reordered a destination")
        }
        page.runs.removeSubrange(cut.runs...)
        page.rules.removeSubrange(cut.rules...)
        page.paintOrder?.removeSubrange(cut.painted...)
        page.anchors.removeSubrange(cut.anchors...)
        marks?.removeSubrange(cut.marks...)
        writes?.removeSubrange(cut.writes...)
    }

    // Native nodes and breakpoints describe the same layout. Only page
    // material starts a new column. The caller checks carried insertions.
    var hasMaterial: Bool {
        !boxes.isEmpty || !writes.isEmpty || !marks.isEmpty || !anchors.isEmpty
            || !runs.isEmpty || !rules.isEmpty || !(order?.isEmpty ?? true)
    }

    func leadingMaterial() throws -> CarriedPagePrefix? {
        guard boxes.isEmpty, runs.isEmpty else { return nil }
        return try CarriedPagePrefix(rules: rules, ruleOffset: cut.rules, order: order,
                                     anchors: anchors, pageMarks: marks)
    }
}
