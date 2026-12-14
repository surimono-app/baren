// A resolved paragraph line is kept separately from its page coordinates.
// The native column adapter can install its actual fragments in an isolated
// measurement layout before transferring the line to a TeX box register.
// Installing a line does not execute its delayed operations or page marks.
struct NativeParagraphLineMaterial: Sendable {
    let width: Int64
    let height: Int64
    let depth: Int64
    let shift: Int64
    let source: SourcePoint
    let precedingPenalty: Int64
    let deferredOperations: [Int]
    let migrations: [LayoutMark]
    // These are contribution-time coordinates, before column glue is set.
    // They identify the rendered line without claiming a final page position.
    let originX: Int64
    let baseline: Int64
    let pageIndex: Int
    private let installMaterial: @Sendable (Int, inout ParagraphLayout) throws -> StoredHorizontalBox

    init(width: Int64, height: Int64, depth: Int64, shift: Int64,
         source: SourcePoint, precedingPenalty: Int64, deferredOperations: [Int],
         migrations: [LayoutMark], originX: Int64, baseline: Int64, pageIndex: Int,
         install: @escaping @Sendable (Int, inout ParagraphLayout) throws -> StoredHorizontalBox) {
        self.width = width; self.height = height; self.depth = depth; self.shift = shift
        self.source = source; self.precedingPenalty = precedingPenalty
        self.deferredOperations = deferredOperations; self.migrations = migrations
        self.originX = originX; self.baseline = baseline; self.pageIndex = pageIndex
        self.installMaterial = install
    }

    // IDs come from the owning EngineJob, never from a second local counter.
    // A resolved line has no raw horizontal-list representation: operations
    // requiring one must keep the existing explicit unboxing boundary.
    func install(as id: Int, in layout: inout ParagraphLayout) throws -> StoredHorizontalBox {
        var box = try installMaterial(id, &layout)
        // The line material is relative to its own left edge. TeX keeps the
        // paragraph indentation in shift_amount on that line's box node, not
        // in its width or child glyphs. Preserve it when an output routine
        // receives box255 or returns already composed lines to the page.
        box.horizontalShift = shift
        return box
    }

    func offset(x: Int64, y: Int64, page: Int) -> NativeParagraphLineMaterial {
        NativeParagraphLineMaterial(width: width, height: height, depth: depth, shift: shift,
            source: source, precedingPenalty: precedingPenalty, deferredOperations: deferredOperations,
            migrations: migrations, originX: originX + x, baseline: baseline + y, pageIndex: page,
            install: installMaterial)
    }
}

// This is deliberately a slice of real paragraph lines, not a complete
// vertical list. Glue, penalties, leading whatsits, outer boxes and insertions
// still need their own node handoff before a native column can become box255.
struct NativeColumnLineSlice {
    let lines: [NativeParagraphLineMaterial]
    let selectedBoxCount: Int
    let goal: Int64
    let maximumDepth: Int64
    let outputPenalty: Int64
    let hasFloatingMaterial: Bool

    var containsUnrepresentedBoxes: Bool { selectedBoxCount != lines.count }
}
