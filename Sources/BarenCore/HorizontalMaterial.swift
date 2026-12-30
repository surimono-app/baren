import BarenParagraph

/// A running mark with the TeX control-space positions retained across expansion.
package struct RunningHeadText: Sendable {
    package var text: String
    // Indices among interword separators. TeX's control-space always uses
    // normal interword glue, even if the preceding word ends a sentence.
    package var controlSpaces: Set<Int>
    // The old outer-folio adapter can draw plain marks only. Preserve an
    // explicit boundary when a paired TeX mark carries actual box material.
    var legacyDiagnostic: String?
    var isEmpty: Bool { text.isEmpty && legacyDiagnostic == nil }

    package init(text: String = "", controlSpaces: Set<Int> = []) {
        self.text = text
        self.controlSpaces = controlSpaces
    }
}

struct RunningMark {
    let left: RunningHeadText?
    let right: RunningHeadText
}

enum LayoutMark: Sendable {
    // Rare marks must not enlarge every text fragment, line-breaking
    // temporary and native column node. Keep small IDs and colors inline.
    indirect case enlargement(Int64, SourcePoint)
    indirect case footnote(ColumnFootnote)
    indirect case float(TypesetFloat)
    indirect case pageMark(ColumnMark)
    case positionedSpecial(PositionedDVISpecial)
    indirect case pdfLink(PDFLinkBoundary)
    case color(DVIColorSpecial)
    indirect case pgf(PGFSpecial)
    case dviPaper(DVIPaperSpecial)
    case documentView(DocumentViewSpecial)
    case write(Int)
    case savePosition(Int)
    case anchor(String)
    case leadingDestination(String, afterTopSpace: Int64?)

    // Both use a zero-ink carrier at the vertical cursor. A paragraph
    // takes care of the inline case with the line's own baseline.
    var usesVerticalPosition: Bool {
        switch self {
        case .positionedSpecial, .anchor: return true
        default: return false
        }
    }

    var deferredOperationID: Int? {
        switch self {
        case .write(let id), .savePosition(let id): return id
        default: return nil
        }
    }
}

// TeX's hlist_out and vlist_out share the same integer leader arithmetic.
// Positions are relative to the enclosing box, after its glue adjustment.
package enum LeaderAlignment: Sendable {
    case aligned, centered, expanded

    init(_ primitive: String) {
        switch primitive {
        case "cleaders": self = .centered
        case "xleaders": self = .expanded
        default: self = .aligned
        }
    }
}

struct LeaderPlacement {
    let first, stride, count: Int64

    init?(_ alignment: LeaderAlignment, origin: Int64, start: Int64, span: Int64, extent: Int64) {
        guard span > 0, extent > 0 else { return nil }
        // The ten-sp tolerance participates in the remainder, but never
        // increases the amount by which the actual glue advances.
        let length = span + 10
        var next = start
        var gap: Int64 = 0
        switch alignment {
        case .aligned:
            next = origin + (start - origin) / extent * extent
            if next < start { next += extent }
        case .centered:
            next += length % extent / 2
        case .expanded:
            let tiles = length / extent
            let remainder = length % extent
            gap = remainder / (tiles + 1)
            next += (remainder - (tiles - 1) * gap) / 2
        }
        let edge = start + length
        guard next + extent <= edge else { return nil }
        first = next
        stride = extent + gap
        count = 1 + (edge - next - extent) / stride
    }
}

struct HorizontalLeader {
    let alignment: LeaderAlignment
    let width: Int64
    let height: Int64
    let depth: Int64
    let fragments: [Fragment]
}

final class InlineFormula: Sendable {
    let box: MathBox
    let surround: Int64
    let closingSurround: Int64
    let discardableTail: Bool
    let isRule: Bool
    init(_ box: MathBox, surround: Int64, closingSurround: Int64 = 0, discardableTail: Bool = false, isRule: Bool = false) {
        self.isRule = isRule
        self.box = box
        self.surround = surround
        self.closingSurround = closingSurround
        self.discardableTail = discardableTail
    }
}

extension MathBox {
    func addElasticity(to total: inout LineElasticity) {
        for space in inlineGlues { total.add(space.glue) }
    }

    /// Use the enclosing list's accumulator so successive glue widths are
    /// rounded cumulatively, including across text and formula boundaries.
    /// The original box can still be packed again for another line.
    func packingGlues(using adjustment: inout LineGlueAdjustment) throws -> MathBox {
        guard !inlineGlues.isEmpty else { return self }
        var box = self
        var run = 0, rule = 0, displacement: Int64 = 0
        func moveInk(untilRun endRun: Int, untilRule endRule: Int) {
            if displacement != 0 {
                for i in run..<endRun { box.runs[i].xSP += displacement }
                for i in rule..<endRule { box.rules[i].xSP += displacement }
            }
            run = endRun
            rule = endRule
        }
        for space in inlineGlues {
            moveInk(untilRun: space.firstFollowingRun, untilRule: space.firstFollowingRule)
            displacement += try adjustment.width(of: space.glue) - space.glue.widthSP
        }
        moveInk(untilRun: box.runs.count, untilRule: box.rules.count)
        box.widthSP += displacement
        box.inlineGlues.removeAll()
        // The natural display edge refers to the original glue list.
        // This copy is for painting the already packed box only.
        box.displayEdge = nil
        return box
    }
}

// Horizontally packed material keeps glyphs, math and marks together so that
// its position can be decided after all glue in the enclosing list is known.
// A packed paragraph can retain many copies of the same fragment. Keep
// infrequently used payloads off the common path and share their immutable
// values until a new box resolves a rule, changes a tail, or replaces a mark.
struct Fragment: Sendable {
    var shiftedBaselineSP: Int64 = 0
    var packedJapaneseLength = 0
    var packedJapaneseTailLength = 0
    var endsJapaneseBox: Bool { packedJapaneseTailLength > 0 }
    var japaneseBoxPadding = false
    var inhibitsJapaneseGlue = false
    var suppressesLeadingJFM = false
    var suppressesTrailingJFM = false
    var automaticJapaneseGlue = false
    var japaneseSpacingAdjustment = false
    @PendingMaterial var japanese: JapaneseGlyph? = nil
    var paragraphIndent = false
    // Keep overprint and accent metrics out of every ordinary text, glue
    // and rule fragment. Once packed, boxes and lines share a frozen value.
    final class Encoded: Sendable {
        let glyph: EncodedTextGlyph
        init(_ glyph: EncodedTextGlyph) { self.glyph = glyph }
    }
    var encoded: Encoded? = nil
    var encodedGlyph: EncodedTextGlyph? { encoded?.glyph }

    // Japanese and encoded glyphs carry their own character data.
    var hasTextGlyph: Bool { japanese != nil || encodedGlyph != nil || !text.isEmpty }

    var expandedGlyphs: [FontExpansionMeasurement.Placement]? = nil
    @PendingMaterial var stockTail: StockTextGlyph? = nil
    var needsStockMeasurement = false
    var origins: [(offset: Int, point: SourcePoint)] = []
    func origin(at offset: Int) -> SourcePoint {
        origins.last(where: { $0.offset <= offset })?.point ?? source
    }
    // A TeX rule with an omitted height/depth inherits that dimension
    // from the actual enclosing box (after line breaking or a box edit).
    @PendingMaterial var verticalRule: (height: Int64?, depth: Int64?)? = nil
    // A link uses running rule dimensions too, but is a whatsit. Only
    // an actual rule stops a search for a protruding margin character.
    var isRule: Bool { mark == nil && (verticalRule != nil || formula?.isRule == true) }

    mutating func resolveRule(height: Int64, depth: Int64) {
        guard let spec = verticalRule else { return }
        let up = spec.height ?? height, down = spec.depth ?? depth
        // Running links take the same parent-box dimensions as a rule,
        // including edits to a saved box. They never contribute ink.
        if case .pdfLink(var link) = mark {
            link.height = up
            link.depth = down
            mark = .pdfLink(link)
            verticalRule = nil
            return
        }
        var box = MathBox(widthSP: width)
        if width > 0 && up + down > 0 {
            box.addRule(MathRule(xSP: 0, ySP: -up, widthSP: width, heightSP: up + down))
        }
        formula = InlineFormula(box, surround: 0, isRule: true)
        verticalRule = nil
    }

    mutating func resolveRunningWidth(_ enclosing: Int64, _ spec: (height: Int64, depth: Int64)) {
        guard width != enclosing else { return }
        var box = MathBox(widthSP: width, ascentSP: max(0, spec.height), descentSP: max(0, spec.depth))
        if enclosing > 0 && spec.height + spec.depth > 0 {
            box.addRule(MathRule(xSP: 0, ySP: -spec.height, widthSP: enclosing, heightSP: spec.height + spec.depth))
        }
        formula = InlineFormula(box, surround: 0, isRule: true)
    }

    // Retain penalty nodes inside packed hboxes for tail-sensitive operations.
    enum BreakPlaceholder { case penalty, discretionaryGlue, manualHyphenGlue }
    var breakPlaceholder: BreakPlaceholder? = nil
    // Breakpoints, displacement nodes and math boundaries can move
    // with unpacked material. Their width counts, but they don't set
    // the last visible position before a displayed formula.
    var hasNoDisplayEdge = false
    // An empty box still counts when measuring the line before a display.
    var isEmptyBox = false
    var horizontalPenalty: Int64? = nil
    var explicitKern = false
    // The primitive and the font-command path can both supply the
    // measured correction that precedes a restored interword space.
    var italicCorrectionKern = false
    var isInlineMathBoundary = false
    enum PackedMathEdge { case opaque, verticalBox, scriptGlyph }
    var packedMathEdge: PackedMathEdge? = nil
    var singleMathCharacter = false
    @PendingMaterial var inlineMathEdges: InlineMathEdges? = nil
    var formula: InlineFormula? = nil
    @PendingMaterial var leader: HorizontalLeader? = nil
    @PendingMaterial var flexGlue: TeXGlue? = nil
    var role: String = "body"
    var font: TextFace = .regular
    @PendingMaterial var mark: LayoutMark? = nil
    // An adjustment has no horizontal dimensions or ink. Paragraph packing
    // extracts its original vertical list after the line containing this node.
    var verticalAdjustment: Int? = nil
    var text: String
    var source: SourcePoint
    let link: String?
    let size: Int64
    var width: Int64

    var hasElasticity: Bool { flexGlue != nil || formula?.box.inlineGlues.isEmpty == false }

    func addElasticity(to total: inout LineElasticity) {
        if let flexGlue { total.add(flexGlue) }
        formula?.box.addElasticity(to: &total)
    }

    /// Math glyphs and rules keep their natural geometry until the surrounding
    /// line or hbox has selected one glue ratio for all its nodes.
    mutating func packInlineMath(using adjustment: inout LineGlueAdjustment) throws {
        guard let formula, !formula.box.inlineGlues.isEmpty else { return }
        let box = try formula.box.packingGlues(using: &adjustment)
        width += box.widthSP - formula.box.widthSP
        self.formula = InlineFormula(box, surround: formula.surround, closingSurround: formula.closingSurround,
                                     discardableTail: formula.discardableTail)
    }
}

struct HorizontalLeaderPacking {
    private var remaining = 65_536

    mutating func expand(_ leader: HorizontalLeader, from start: Int64, width: Int64, origin: Int64,
                                point: SourcePoint, size: Int64) throws -> [Fragment] {
        guard let plan = LeaderPlacement(leader.alignment, origin: origin, start: start,
                                         span: width, extent: leader.width) else { return [] }
        let count = plan.count
        var next = plan.first
        // Bound the cumulative output of a whole job, including formula glyphs
        // and rules inside the tile, before allocating its repeated fragments.
        var weight = 1
        for fragment in leader.fragments {
            if let formula = fragment.formula {
                // Color changes are separate paint steps, even in a tile
                // containing just one glyph. Charge them on each repetition.
                weight += max(1, formula.box.runs.count + formula.box.rules.count, formula.box.paintOrder.count)
            } else { weight += max(1, fragment.text.utf8.count) }
        }
        guard count <= 32_768, count <= remaining / weight else {
            throw EngineDiagnostic(point: point, reason: "Horizontal leader replication limit exceeded")
        }
        remaining -= Int(count) * weight
        var result: [Fragment] = []
        var cursor = start
        let contentWidth = leader.fragments.reduce(Int64(0)) { $0 + $1.width }
        for index in 0..<count {
            if index.isMultiple(of: 256) { try JobDeadline.check() }
            if next != cursor { result.append(Fragment(text: "", source: point, link: nil, size: size, width: next - cursor)) }
            // TeX suppresses stream writes in leader boxes, but each physical
            // copy still executes save-position nodes and finite page
            // declarations. Anchors remain unsupported.
            for var fragment in leader.fragments {
                if let mark = fragment.mark {
                    switch mark {
                    case .write: continue
                    case .savePosition, .dviPaper, .documentView: break
                    default:
                        throw EngineDiagnostic(point: point, reason: "A mark or anchor inside horizontal leaders is unsupported")
                    }
                }
                if fragment.formula?.box.rules.contains(where: { $0.rotationAnchorID != nil || $0.pdfLink != nil }) == true {
                    throw EngineDiagnostic(point: point, reason: "A mark or anchor inside horizontal leaders is unsupported")
                }
                if fragment.formula?.box.rules.contains(where: { $0.dviHyperref != nil }) == true {
                    throw EngineDiagnostic(point: point, reason: "A hyperref position inside horizontal leaders is unsupported")
                }
                if fragment.formula?.box.rules.contains(where: { $0.dviEmptySpecial != nil }) == true {
                    throw EngineDiagnostic(point: point, reason: "An empty special inside horizontal leaders is unsupported")
                }
                fragment.suppressDeferredMathWrites()
                result.append(fragment)
            }
            cursor = next + contentWidth
            next += plan.stride
        }
        if cursor != start + width { result.append(Fragment(text: "", source: point, link: nil, size: size, width: start + width - cursor)) }
        return result
    }

    mutating func expandBox(_ items: [Fragment], size: Int64) throws -> (fragments: [Fragment], originalIndices: [Int: Int]) {
        var result: [Fragment] = []
        var originalIndices: [Int: Int] = [:]
        var x: Int64 = 0
        for (index, item) in items.enumerated() {
            originalIndices[index] = result.count
            if let leader = item.leader {
                let parts = try expand(leader, from: x, width: item.width, origin: 0, point: item.source, size: size)
                if parts.isEmpty { var gap = item; gap.leader = nil; result.append(gap) }
                else { result += parts }
            } else { result.append(item) }
            x += item.width
        }
        return (result, originalIndices)
    }
}
