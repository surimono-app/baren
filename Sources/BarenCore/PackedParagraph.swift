import BarenParagraph

/// A paragraph in an internal vertical list keeps each line as a box.
/// Its adjusted ink, unpackable nodes and preceding penalty belong together,
/// even when a discretionary prevents later unboxing of the raw list.
struct PackedParagraph {
    struct Line {
        let packed: ParagraphWord
        let raw: ParagraphWord?
        let marginKerns: ParagraphMarginKerns?
        let precedingPenalty: Int64
        let indent: Int64

        var fragmentCount: Int { packed.fragments.count + (raw?.fragments.count ?? 0) }

        func box(id: Int) -> StoredHorizontalBox {
            StoredHorizontalBox(id: id, material: id, writes: packed.fragments.flatMap(\.deferredOperationIDs),
                rawWrites: raw?.fragments.flatMap(\.storedOperationIDs) ?? [],
                marginKerns: marginKerns, precedingPenalty: precedingPenalty, trailingAdjustments: packed.verticalAdjustments,
                placement: .paragraph(indent: indent), width: packed.width, height: packed.height, depth: packed.depth)
        }
    }

    let source: SourcePoint
    private(set) var lines: [Line] = []
    // Display glue and penalties occupy their own positions between
    // lines. The final skip must survive even without a resumed line.
    private(set) var insertions: [Int: [PackedVerticalNode]] = [:]

    var recordingAlignment = false

    // Alignment rows already travel through the stored-box path. The
    // scanner also emits spacing fixed at row completion, including the
    // prevdepth reset that prevents a second automatic baseline skip.
    mutating func recordAlignmentSpacing(_ event: EngineEvent) {
        switch event {
        case .addVerticalGlue(let glue): insert(.glue(glue))
        case .verticalLeaders(let glue, let leader): insert(.glue(glue, leader: leader))
        case .verticalKern(let width): insert(.kern(width))
        case .penalty(let value, _): insert(.penalty(value))
        case .setPreviousDepth(let depth, _): insert(.previousDepth(depth))
        default: break
        }
    }

    mutating func insert(_ node: PackedVerticalNode) {
        insertions[lines.count, default: []].append(node)
    }

    mutating func displaySpacing(_ penalty: Int64, _ glue: TeXGlue?) {
        insert(.penalty(penalty))
        if let glue { insert(.glue(glue)) }
    }

    init(source: SourcePoint) { self.source = source }

    mutating func append(_ content: ParagraphWord, raw: ParagraphWord?, marginKerns: ParagraphMarginKerns? = nil,
                         precedingPenalty: Int64,
                         measure: LineMeasure, height: Int64, depth: Int64, size: Int64) {
        var packed = content
        // The line's shape shifts the box in its parent. Neither the
        // dimension read by wd nor the list recovered by lastbox includes it.
        let width = measure.widthSP
        if width != packed.width {
            let point = packed.fragments.last?.source ?? source
            packed.fragments.append(Fragment(text: "", source: point, link: nil, size: size, width: width - packed.width))
        }
        packed.width = width
        packed.height = height
        packed.depth = depth
        lines.append(Line(packed: packed, raw: raw, marginKerns: marginKerns,
                          precedingPenalty: precedingPenalty, indent: measure.indentSP))
    }
}
