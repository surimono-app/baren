// Preserve the original vertical nodes independently of the already-painted
// page. In particular, an unset glue specification must survive page packing
// so @makecol, lastbox and vsplit can inspect and repack the original list.
enum NativeColumnNode: Sendable {
    case line(NativeParagraphLineMaterial)
    // Most entries are lines, spacing or penalties. Only an actual box
    // needs room for a register snapshot and its pending write mapping.
    indirect case box(NativeStoredBoxMaterial)
    case inTextFloat(NativeFloatBox)
    // A paired column may own the complete painted float without the
    // original box register. Only an indivisible move can use this node.
    case paintedFloat(height: Int64)
    case glue(TeXGlue, leader: VerticalLeader? = nil)
    case kern(Int64)
    case penalty(Int64)
    case mark(LayoutMark, SourcePoint)
    case emptyWrite
    case emptyVBox
    case unsupported(String)

    var discardableAtPageTop: Bool {
        switch self {
        case .glue, .kern, .penalty: return true
        default: return false
        }
    }
}

struct NativeFloatRegister: Sendable {
    let number: Int
    let placement: Int64
    let tokens: [TeXToken]
    // @resethfps promotes an unsuccessful h-only placement to ht.
    var deferredPlacement: Int64 { placement & 15 == 1 ? placement + 2 : placement }
}

struct NativeFloatBox: Sendable {
    let children: [NativeColumnNode]
    let height: Int64
    let source: SourcePoint
    let operations: [Int]
    let register: NativeFloatRegister
}

struct NativeFloatQueues {
    let top, bottom, deferred: [NativeFloatBox]
    var inPlacementOrder: [NativeFloatBox] {
        top + bottom + deferred
    }
}

// The rendered occurrence owns pending copies, while the original box owns
// its stored operations and its complete list. Only a real shipout executes
// new copies of those stored operations; the provisional paint is discarded.
struct NativeStoredBoxMaterial {
    let box: StoredHorizontalBox
    let pendingOperations: [Int]
    let source: SourcePoint
    var shift: Int64 = 0
    var shiftError: String? {
        guard shift != 0, box.representedVerticalNodeType == 3 || box.horizontalShift != 0 else { return nil }
        return "A shifted rule or doubly shifted outer box has no native column handoff"
    }
    // Keep the occurrence's mapping as well as the register snapshot. A
    // carried box must retain its pending copies, not allocate them again.
    var writeMapping: [Int: Int] = [:]

    // Dictionary order is unrelated to node order. The snapshot decides
    // which operations ship and how often each one is encountered.
    static func remap(_ box: StoredHorizontalBox, using writes: [Int: Int], at source: SourcePoint,
                      shift: Int64 = 0) throws -> Self {
        let operations = try box.writes.map { id -> Int in
            guard let replacement = writes[id] else {
                throw EngineDiagnostic(point: source, reason: "Missing stored box operation")
            }
            return replacement
        }
        return Self(box: box, pendingOperations: operations, source: source, shift: shift, writeMapping: writes)
    }
}

// A layout is a large value. Keep each handoff snapshot immutable and
// out of line so even a plain page does not reserve multiple layouts for
// the optional custom-output paths on a Swift concurrency worker stack.
@propertyWrapper
final class ColumnSnapshot<Value> {
    let wrappedValue: Value
    init(wrappedValue: Value) { self.wrappedValue = wrappedValue }
}

struct NativeColumnMaterial {
    var inTextFloatRegisters: [NativeFloatRegister] {
        nodes.compactMap { node in
            if case .inTextFloat(let box) = node { return box.register }
            return nil
        }
    }

    let nodes: [NativeColumnNode]
    let destinations: [String]
    let goal: Int64
    let maximumDepth: Int64
    let outputPenalty: Int64
    let selectedBoxCount: Int
    let hasFloatingMaterial: Bool
    let entry: StandardOutputEntry
    let hasLivePageOverride: Bool
    /// Both snapshots omit the suspended contribution list and output
    /// callbacks. Only an explicit output routine needs a physical frame.
    /// Avoid reserving a whole optional layout when the frame is absent.
    struct Layouts {
        @ColumnSnapshot var measurement: ParagraphLayout
        var standardFrame: ColumnSnapshot<ParagraphLayout>?
    }
    let layouts: Layouts
    var contributionSuffix: [NativeColumnNode] = []
    var suffixBoxCount: Int = 0
    var suffixDeferredOperations: [Int] = []
    // Detached from the placement queue, not children of box 255. The
    // column or clear-page program sees them through the register lists.
    var floatQueues: NativeFloatQueues?
    var marginDestinations: [String] = []
    // footins is separate from box 255. Its writes are still pending copies
    // until the original insertion lists have been packed and checked.
    var footnotes: [ColumnFootnote] = []
    var wrapsClearedInsertions = false
    // The following boxes remain in the placement queue. In particular
    // deferredOperations must not transfer their pending writes to box 255.
    var waitingFloats: [NativeFloatBox] = []
    var waitingDestinations: [String] = []
    // For a non-shipping pass the selected prefix stays in the builder.
    var heldLineDepth: Int64? = nil

    var deferredOperations: [Int] {
        let ordinary = Self.operations(in: nodes)
        guard let floatQueues else { return ordinary }
        return ordinary + floatQueues.inPlacementOrder.flatMap(\.operations)
    }

    static func operations(in nodes: [NativeColumnNode]) -> [Int] {
        nodes.flatMap { node -> [Int] in
            switch node {
            case .line(let line): return line.deferredOperations
            case .box(let material): return material.pendingOperations
            case .inTextFloat(let box): return box.operations
            case .mark(let mark, _): return mark.deferredOperationID.map { [$0] } ?? []
            default: return []
            }
        }
    }

    var unsupportedReasons: [String] {
        var reasons = Self.unsupportedNodes(nodes)
        if let floatQueues {
            reasons += Self.unsupportedNodes(floatQueues.inPlacementOrder.map(NativeColumnNode.inTextFloat))
        }
        if !waitingFloats.isEmpty {
            reasons += Self.unsupportedNodes(waitingFloats.map(NativeColumnNode.inTextFloat))
        } else if hasFloatingMaterial, floatQueues == nil {
            reasons.append("Floating material requires a separate ownership handoff")
        }
        return reasons
    }

    static func unsupportedNodes(_ nodes: [NativeColumnNode]) -> [String] {
        nodes.compactMap { node -> String? in
            switch node {
            case .inTextFloat(let box):
                guard operations(in: box.children) == box.operations else {
                    return "Float stream operations do not match the original nodes"
                }
                return unsupportedNodes(box.children).first
            case .paintedFloat: return "Missing original in-text float material"
            case .unsupported(let reason): return reason
            case .mark(.footnote, _): return "A footnote insertion has no native column node handoff"
            case .mark(.float, _): return "A float has no native column node handoff"
            case .mark(.pageMark(.running), _): return "A legacy running mark has no TeX mark node"
            case .mark(.pgf(let special), _):
                if case .object = special.body { return nil }
                return "A non-declaration PGF special has no native column node handoff"
            case .box(let material): return material.shiftError
            default: return nil
            }
        }
    }

    func install(in layout: inout ParagraphLayout, allocateID: () -> Int,
                 packFloat: (NativeFloatBox, [PackedVerticalNode], inout ParagraphLayout) throws -> StoredHorizontalBox,
                 emptyWrite: () throws -> PackedVerticalNode) throws -> [PackedVerticalNode] {
        guard unsupportedReasons.isEmpty else {
            throw BarenError("Incomplete native column material: " + unsupportedReasons.joined(separator: "; "))
        }
        return try Self.installNodes(nodes, in: &layout, allocateID: allocateID, packFloat: packFloat, emptyWrite: emptyWrite)
    }

    func installFloats(_ boxes: [NativeFloatBox], in layout: inout ParagraphLayout, allocateID: () -> Int,
                               packFloat: (NativeFloatBox, [PackedVerticalNode], inout ParagraphLayout) throws -> StoredHorizontalBox,
                               emptyWrite: () throws -> PackedVerticalNode) throws -> [StoredHorizontalBox] {
        var result: [StoredHorizontalBox] = []
        for box in boxes {
            let children = try Self.installNodes(box.children, in: &layout, allocateID: allocateID,
                                           packFloat: packFloat, emptyWrite: emptyWrite)
            result.append(try packFloat(box, children, &layout))
        }
        return result
    }

    static func installNodes(_ nodes: [NativeColumnNode], in layout: inout ParagraphLayout, allocateID: () -> Int,
                              packFloat: (NativeFloatBox, [PackedVerticalNode], inout ParagraphLayout) throws -> StoredHorizontalBox,
                              emptyWrite: () throws -> PackedVerticalNode) throws -> [PackedVerticalNode] {
        var result: [PackedVerticalNode] = []
        for node in nodes {
            switch node {
            case .inTextFloat(let box):
                let children = try Self.installNodes(box.children, in: &layout, allocateID: allocateID,
                                                packFloat: packFloat, emptyWrite: emptyWrite)
                result.append(.box(try packFloat(box, children, &layout)))
            case .line(let line): result.append(.box(try line.install(as: allocateID(), in: &layout)))
            case .box(let material):
                var box = material.box
                if let reason = material.shiftError { throw BarenError(reason) }
                if material.shift != 0 { box.horizontalShift = material.shift }
                if box.representedVerticalNodeType == 3 {
                    result.append(.rule(width: box.hasRunningRuleWidth ? nil : box.width,
                                        height: box.height, depth: box.depth, point: material.source))
                } else {
                    result.append(.box(box))
                }
            case .glue(let glue, let leader): result.append(.glue(glue, leader: leader))
            case .kern(let amount): result.append(.kern(amount))
            case .penalty(let penalty): result.append(.penalty(penalty))
            case .emptyWrite: result.append(try emptyWrite())
            case .emptyVBox: result.append(.box(.emptyVerticalBox(id: allocateID())))
            case .mark(let mark, let source):
                switch mark {
                case .pageMark(.tex(let value)): result.append(.mark(value, source))
                case .write(let id): result.append(.deferredIO(id, savesPosition: false, source))
                case .savePosition(let id): result.append(.deferredIO(id, savesPosition: true, source))
                case .anchor(let name), .leadingDestination(let name, _): result.append(.destination(name, source))
                case .positionedSpecial(let value): result.append(.positionedSpecial(value, source))
                case .dviPaper(let paper): result.append(.pageSpecial(.paper(paper)))
                case .documentView(let view): result.append(.pageSpecial(.view(view)))
                case .color(let value): result.append(.color(value, source))
                case .pgf(let special):
                    guard case .object = special.body else {
                        throw BarenError("A non-declaration PGF special has no native column node handoff")
                    }
                    result.append(.pgfDeclaration(special))
                default: throw BarenError("Incomplete native column mark material")
                }
            case .paintedFloat, .unsupported: throw BarenError("Incomplete native column material")
            }
        }
        return result
    }
}

/// The painted box returned by @makecol and the dimensions observed by
/// the physical page builder. Deferred position markers in the paint
/// do not authorize writes outside the job that created them.
struct PackedNativeColumn: Sendable {
    let page: BarenPage
    let height: Int64
    let depth: Int64
    let maximumDepth: Int64
    let pageDimensions: StandardOutputDimensions
    let accentWarnings: MathAccentWarnings

    func forReplay() throws -> Self {
        Self(page: try page.withoutDeferredOperations(), height: height, depth: depth,
             maximumDepth: maximumDepth, pageDimensions: pageDimensions, accentWarnings: accentWarnings)
    }
}

// The physical-page continuation must consume job-local write IDs and
// adopt the helper's box caches while the output group is still open.
struct NativeColumnOutput {
    let packed: PackedNativeColumn
    let writes: [Int]
    let material: ColumnSnapshot<ParagraphLayout>?

    init(packed: PackedNativeColumn, writes: [Int], material: ParagraphLayout) {
        self.packed = packed
        self.writes = writes
        self.material = ColumnSnapshot(wrappedValue: material)
    }

    init(replaying packed: PackedNativeColumn) {
        self.packed = packed
        writes = []
        material = nil
    }
}

// Unlike @makecol, an output token list may ship zero or several pages. The
// already-painted native page is only a provisional source of original nodes.
struct NativeCustomOutput {
    let pages: [BarenPage]
    let returned: NativeOutputReturn
    @ColumnSnapshot var material: ParagraphLayout
    let pageNumber: Int64
    let maximumDepth: Int64
    let verticalPageSize: Int64
    // The chosen column already owns any selected insertions. Apply the
    // setting restored at output group exit only when the builder resumes.
    let holdingInserts: Int64
    let customOutputAt: SourcePoint?
    @ColumnSnapshot var standardFrameLayout: ParagraphLayout? = nil
}

// Output-group material rejoins the outer contribution list after the group
// closes. The list already contains its interline glue; replay must not add a
// second baselineskip or run stored writes before an actual physical shipout.
enum NativeOutputContribution {
    case box(StoredHorizontalBox, writes: [Int: Int], SourcePoint)
    case glue(TeXGlue, leader: VerticalLeader? = nil)
    case kern(Int64)
    case penalty(Int64)
    case mark(LayoutMark, SourcePoint)
}
