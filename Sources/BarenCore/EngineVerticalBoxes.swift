// LaTeX-derived definitions are adapted for Baren and remain under LPPL-1.3c-or-later.
// See Notices/LaTeX-command-format.md for original sources, changes, and maintenance.
import BarenParagraph

// A positioned box keeps its packed material identity. A downward shift
// changes the painted baseline and the enclosing dimensions independently.
public struct PositionedRegisterBox: Sendable {
    let material: Int
    let width, height, depth, shift: Int64
    let writes: [Int: Int]
    var takesEnclosingWidth = false
    var insertionNode: Int?
    var suppressLeaderWrites = false
    var boxNode = false
    var lastboxShift: Int64 = 0
    var snapshot: StoredBoxSnapshot? = nil
    var horizontalShift: Int64 = 0
}

// Vertical leaders stay attached to their glue until the surrounding
// vbox is packed. Splitting, unboxing and repacking can all change the
// actual span or its distance from the top of that box.
public final class VerticalLeader: Sendable {
    enum Tile: Sendable {
        case box(StoredHorizontalBox, LeaderAlignment, weight: Int)
        case rule(width: Int64?)
    }
    let tile: Tile
    let source: SourcePoint

    init(_ tile: Tile, at source: SourcePoint) {
        self.tile = tile
        self.source = source
    }

    var width: Int64 {
        switch tile {
        case .box(let box, _, _): return box.width
        case .rule(let width): return width ?? 0
        }
    }
}

extension EngineEvent {
    static func verticalSkip(_ glue: TeXGlue, leader: VerticalLeader?) -> EngineEvent {
        if let leader { return .verticalLeaders(glue, leader) }
        return .addVerticalGlue(glue)
    }

    var verticalSkipGlue: TeXGlue? {
        switch self {
        case .addVerticalGlue(let glue), .verticalLeaders(let glue, _): return glue
        default: return nil
        }
    }
}

// A vbox retains its original list, independently of later wd/ht/dp edits.
struct InternalVerticalMode {
    let group: Int
    var previousParagraphLines = 0
    var paragraph = false
    var lastSkip = TeXGlue()
    var previousDepth: Int64 = -1000 * 65536
    var packingNodes = false
    // Scoped to the interpreter frame, not the TeX group saved by the
    // loader. A finished child box must not mark its parent or siblings.
    var usedPackedTimesLoader = false
    // The TeX save stack can clear the pending field while leaving an
    // observed result (such as a global definition) in this evaluation.
    var earlierEagerFontRequest: SourcePoint?
    var nodes: [PackedVerticalNode] = []
}

enum PackedVerticalNode: Sendable {
    case box(StoredHorizontalBox)
    case rule(width: Int64?, height: Int64, depth: Int64, point: SourcePoint)
    case glue(TeXGlue, leader: VerticalLeader? = nil)
    case kern(Int64)
    case penalty(Int64)
    case previousDepth(Int64)
    case mark(TeXPageMark, SourcePoint)
    case deferredIO(Int, savesPosition: Bool, SourcePoint)
    case color(DVIColorSpecial, SourcePoint)
    case positionedSpecial(PositionedDVISpecial, SourcePoint)
    case destination(String, SourcePoint, sourcePDFBox: Bool = false)
    case pageSpecial(VerticalPageSpecial)
    case pgfDeclaration(PGFSpecial)
}

extension EngineJob {
    func updateStrut(baseline: Int64) {
        // TeX first rounds each decimal coefficient to 16.16, and then
        // multiplies by the current baselineskip. Width-zero rules paint no ink.
        let id = allocateBoxID()
        let height = 45875 * baseline / 65536
        let depth = 19661 * baseline / 65536
        let box = StoredHorizontalBox(id: id, mathDirection: innerMathList != nil,
                                      material: StoredHorizontalBox.compactStrutMaterial(boxID: id), writes: [],
                                      strutRule: (height, depth), width: 0, height: height, depth: depth)
        storeBox(box, in: 11, global: false)
    }

    private func positioned(_ box: StoredHorizontalBox, shift: Int64, stored: Bool) throws -> PositionedRegisterBox {
        let writes = try copyStoredOperations(box.writes, stored: stored)
        var part = PositionedRegisterBox(material: box.material, width: box.width, height: box.height,
                                         depth: box.depth, shift: shift + box.contentOffset, writes: writes)
        part.horizontalShift = box.horizontalShift
        return part
    }

    func boxOperand(_ token: TeXToken, hboxGroup: GroupKind = .hbox) throws -> StoredHorizontalBox? {
        try checkRunningHeadToken(token)
        switch primitiveName(token) {
        case "box", "copy":
            let index = try boxIndex()
            let box = state.boxes[index]
            if primitiveName(token) == "box" { takeBox(index) }
            return box
        case "vsplit": return try splitVerticalRegister(at: token.point)
        case "lastbox": return try takeLastBox(at: token.point)
        case "vbox", "vtop": return try packVerticalBox(primitiveName(token) == "vtop" ? .vtop : .vbox)
        case "hbox": return try captureHorizontalBox(kind: hboxGroup, at: token.point)
        default: throw fail("Expected a stored box, copy, or vbox")
        }
    }

    func appendShiftedBox(downward: Bool, at source: SourcePoint) throws {
        let amount = try readDimension()
        let token = try expandedNonRelaxOperand("shifted box")
        if let box = try boxOperand(token) {
            let shift = downward ? amount : -amount
            knownBoxMaterials[box.material] = box
            var part = try positioned(box, shift: shift, stored: storesBoxWrites)
            part.boxNode = true
            part.lastboxShift = shift
            emit(.positionedRegisterBoxes([part], box.width,
                        max(0, box.height - shift), max(0, box.depth + shift), source))
        }
    }

    private func packedParagraph(_ first: TeXToken, boxDepth: Int,
                                 trailingSpace: inout [(starred: Bool, glue: TeXGlue, point: SourcePoint)]) throws -> [StoredHorizontalBox] {
        let outerHBoxes = horizontalBoxGroups.count
        let level = verticalBoxLevels.count - 1
        verticalBoxLevels[level].previousParagraphLines = 0
        verticalBoxLevels[level].paragraph = true
        defer { verticalBoxLevels[level].paragraph = false }
        emit(.beginPackedParagraph(first.point))
        try push([first])
        while true {
            let token = try take("paragraph in a vertical box", ordinaryExecution: true)
            if try expandOne(token) { continue }
            let name = primitiveName(token)
            if saved.count == boxDepth, token.symbol.category == 2 || name == "egroup" {
                try push([token])
                break
            }
            if horizontalBoxGroups.count == outerHBoxes {
                if let name, name == "center" || name == "endcenter" {
                    try expandCenterList(name)
                    continue
                }
                if name == "par" { break }
                if name == "vspace" {
                    let starred = try takeStar()
                    if starred, !usesBuiltinDocumentClass {
                        try push([controlToken("baren@starredadjust")] + braceKeyArgument(try argument()))
                        continue
                    }
                    let spacing = try scanArgument(argument()) { try readGlue() }
                    trailingSpace.append((starred, spacing, token.point))
                    continue
                }
                if ["hrule", "vskip", "vfil", "vfill", "vss", "vfilneg", "unvbox", "unvcopy", "pagediscards", "splitdiscards", "addpenalty"].contains(name) {
                    try push([token])
                    break
                }
            }
            if !trailingSpace.isEmpty && name != "relax" {
                // For in-paragraph material keep the existing vspace path.
                // A final adjustment instead belongs on the enclosing vlist.
                for space in trailingSpace {
                    emit(space.starred ? .nonDiscardableSpace(space.glue) : .addVerticalGlue(space.glue))
                    emit(.addVerticalGlue(TeXGlue()))
                }
                trailingSpace.removeAll(keepingCapacity: true)
            }
            if afterAssignmentToken != nil || state.tokenLists[12]?.isEmpty == false,
               try startEveryPar(before: token, hook: state.tokenLists[12] ?? []) { continue }
            try execute(token)
        }
        let firstID = nextStoredBoxID
        emit(.storePackedParagraph(firstID: firstID))
        try advanceLayoutProbe()
        guard let lines = pageProbe?.measuredParagraphLines else { throw fail("Missing packed paragraph") }
        verticalBoxLevels[level].previousParagraphLines = lines.count
        nextStoredBoxID += lines.count
        try resetParagraphShape()
        guard innerMathList != nil else { return lines }
        return lines.map { original in
            var line = original
            line.mathDirection = true
            return line
        }
    }

    func readVerticalLeader(_ name: String, at source: SourcePoint) throws -> (TeXGlue, VerticalLeader)? {
        let operand = try expandedNonRelaxOperand("vertical leader box or rule")
        let tile: VerticalLeader.Tile
        switch primitiveName(operand) {
        case "hrule", "vrule":
            // Only width survives: TeX replaces both vertical dimensions
            // of a rule leader when it sees the adjusted glue at shipout.
            var width: Int64? = primitiveName(operand) == "vrule" ? 26_214 : nil
            while true {
                if try glueKeyword("width") { width = try readDimension() }
                else if try glueKeyword("height") || glueKeyword("depth") { _ = try readDimension() }
                else { break }
            }
            tile = .rule(width: width)
        default:
            // A void \box is not followed by a leader scan. In particular
            // the next skip will be processed as an ordinary glue node.
            guard let box = try boxOperand(operand) else { return nil }
            try advanceLayoutProbe()
            guard let layout = pageProbe else { throw fail("Missing vertical leader material", at: source) }
            tile = .box(box, LeaderAlignment(name), weight: try layout.verticalLeaderWeight(box, at: source))
        }
        let token = try expandedNonRelaxOperand("vertical leader glue")
        let skip: TeXGlue
        switch primitiveName(token) {
        case "vskip": skip = try readGlue()
        case "vfil", "vfill", "vfilneg", "vss":
            let keyword = primitiveName(token)
            let part = TeXGluePart(amountSP: keyword == "vfilneg" ? -65_536 : 65_536,
                                   order: keyword == "vfill" ? 2 : 1)
            skip = TeXGlue(stretch: part, shrink: keyword == "vss" ? part : .init())
        default: throw fail("Vertical leaders require vertical glue", at: token.point)
        }
        return (skip, VerticalLeader(tile, at: source))
    }

    private func appendVerticalLeader(_ leader: VerticalLeader, start: Int64, span: Int64,
                                      top: Int64, width: Int64, to parts: inout [PositionedRegisterBox]) throws {
        guard span > 0 else { return }
        switch leader.tile {
        case .rule(let requested):
            let rule = horizontalRuleBox(width: requested ?? width, height: span, depth: 0, at: leader.source)
            var part = try positioned(rule, shift: start + span, stored: true)
            part.takesEnclosingWidth = requested == nil
            parts.append(part)
        case .box(let box, let alignment, let weight):
            guard let plan = LeaderPlacement(alignment, origin: top, start: start, span: span,
                                             extent: box.height + box.depth) else { return }
            let count = plan.count
            var next = plan.first
            guard count <= 32_768, count <= remainingVerticalLeaderCost / weight else {
                throw fail("Vertical leader replication limit exceeded", at: leader.source)
            }
            remainingVerticalLeaderCost -= Int(count) * weight
            // A stream write in a tile never executes. A saved position
            // does, at each copy, retaining the original operation identity.
            let positions = try box.writes.filter { id in
                guard let operation = io.storedWrites[id]?.operation else {
                    throw fail("Missing operation in vertical leader box", at: leader.source)
                }
                if case .savePosition = operation { return true }
                return false
            }
            let writes = try copyStoredOperations(positions, stored: true)
            for _ in 0..<count {
                try spend()
                var tile = PositionedRegisterBox(material: box.material, width: box.width,
                    height: box.height, depth: box.depth,
                    shift: next + box.height + box.contentOffset, writes: writes)
                tile.horizontalShift = box.horizontalShift
                tile.suppressLeaderWrites = !box.writes.isEmpty
                parts.append(tile)
                next += plan.stride
            }
        }
    }

    func readHorizontalRule(at point: SourcePoint) throws -> PackedVerticalNode {
        var width: Int64?, height: Int64 = 26_214, depth: Int64 = 0
        while true {
            if try glueKeyword("width") { width = try readDimension() }
            else if try glueKeyword("height") { height = try readDimension() }
            else if try glueKeyword("depth") { depth = try readDimension() }
            else { break }
        }
        return .rule(width: width, height: height, depth: depth, point: point)
    }

    func appendHorizontalRule(at point: SourcePoint) throws {
        guard !inRestrictedHorizontalBox else {
            throw EngineDiagnostic(point: point, reason: "A horizontal rule is not allowed in restricted horizontal mode")
        }
        try advanceLayoutProbe()
        if pageProbe?.hasPendingNativeSplice == true, pageProbe?.hasPendingNativeSourceContributions == true {
            // As for unboxing, an outer rule is appended without build_page.
            let node = try readHorizontalRule(at: point)
            guard case let .rule(width, height, depth, _) = node else { return }
            let box = horizontalRuleBox(width: width, height: height, depth: depth, at: point)
            emit(.setPreviousDepth(-1000 * 65536, point))
            try advanceLayoutProbe()
            try appendStoredBox(box, at: point, captureOutput: false)
            try queueNativeSpliceEvents(at: point)
            return
        }
        guard pageProbe?.hasPendingNativeSourceContributions != true else {
            throw EngineDiagnostic(point: point, reason: "An outer rule with pending native source contributions is unsupported")
        }
        // An outer \hrule ends a paragraph before scanning its dimensions.
        // It suppresses interline glue on both sides, including a zero-height
        // rule such as caption's vertical-list separator.
        emit(.paragraph)
        try advanceLayoutProbe()
        let node = try readHorizontalRule(at: point)
        if try captureExplicitOutput([node], at: point) {
            emit(.setPreviousDepth(-1000 * 65536, point))
            _ = try buildExplicitOutput(at: point)
            return
        }
        guard case let .rule(width, height, depth, _) = node else { return }
        emit(.setPreviousDepth(-1000 * 65536, point))
        try appendStoredBox(horizontalRuleBox(width: width, height: height, depth: depth, at: point), at: point)
        emit(.setPreviousDepth(-1000 * 65536, point))
    }

    private func horizontalRuleBox(width: Int64?, height: Int64, depth: Int64, at point: SourcePoint) -> StoredHorizontalBox {
        let id = allocateBoxID()
        emit(.beginBoxMeasurement(point))
        emit(.inlineRule(width: width, height: height + depth, raise: -depth, point))
        emit(.storeMeasuredBox(id))
        return StoredHorizontalBox(id: id, mathDirection: innerMathList != nil, material: id, writes: [],
                                   representedVerticalNodeType: 3, hasRunningRuleWidth: width == nil,
                                   width: width ?? 0, height: height, depth: depth)
    }

    private func verticalContents(remove: Bool, at point: SourcePoint) throws -> [PackedVerticalNode] {
        let index = try boxIndex(inspecting: true)
        if index == packedFloatRegister {
            if !remove, !verticalBoxLevels.isEmpty {
                return try copyPendingFloatContents(register: index, at: point)
            }
            let operation = remove ? "\\unvbox" : "\\unvcopy"
            throw fail("Cannot \(operation) a pending float register before submission", at: point)
        }
        guard let box = state.boxes[index] else { return [] }
        guard let contents = box.verticalList else { throw fail("Cannot unbox a horizontal box in a vertical list") }
        if remove {
            try recordClassFloatUnbox(register: index, boxID: box.id)
            takeBox(index)
        }
        return contents
    }

    func expandVerticalBox(remove: Bool, at point: SourcePoint) throws {
        guard !inRestrictedHorizontalBox else { throw fail("Cannot unbox a vertical box in restricted horizontal mode") }
        try advanceLayoutProbe()
        if pageProbe?.hasPendingNativeSourceContributions == true {
            // After a splice, an adjacent unbox is more of that same list.
            // Never force a callback just to make room for it.
            if pageProbe?.hasPendingNativeSplice == true {
                let contents = try verticalContents(remove: remove, at: point)
                if try queueNativeBreakList(contents, at: point) { return }
            }
            throw EngineDiagnostic(point: point, reason: "Outer vertical unboxing with pending native source contributions is unsupported")
        }
        let contents = try verticalContents(remove: remove, at: point)
        emit(.paragraph)
        try advanceLayoutProbe()
        if try captureExplicitOutput(contents, at: point) { return }
        if try queueNativeBreakList(contents, at: point) { return }
        let outerDepth = pageProbe?.currentPreviousDepth ?? (-1000 * 65536)
        try appendUnboxedVerticalNodes(contents, restoringPreviousDepth: outerDepth, at: point)
    }

    // unpackage appends a whole list. It does not call build_page between
    // adjacent nodes, or even after the last one. A custom page which already
    // owns ordinary lines cannot switch to the explicit-box builder halfway
    // through the list when the first penalty ships those lines.
    private func queueNativeBreakList(_ contents: [PackedVerticalNode], at point: SourcePoint) throws -> Bool {
        guard document, pageProfileActive, !inTwoColumns, !usesBuiltinDocumentClass,
              state.customOutputAt != nil, explicitOutput.activeDimensions == nil,
              !explicitOutput.tracksListTail, !explicitOutput.hasPending, !scanningInternalVerticalList,
              pageProbe?.canQueueNativeBreakList == true, pageProbeIndex == events.count else { return false }
        // A forced break followed by another box must stay on this
        // builder, even when there is only one break in the list.
        var sawBreak = false
        var eligible = pageProbe?.hasPendingNativeSplice == true
        // An adjacent list after a box extends an existing column. Keep
        // its actual glue, leaders, rules and stream nodes on that column
        // without building the preceding page early. A pending cut alone
        // cannot establish this context for the following list.
        let followsBox = pageProbe?.nativeSpliceEndsInBox == true
        // Keep material needing a separate placement or write handoff on
        // the existing path. Never change only a prefix of the source list.
        var afterBox = false
        var needsFollowingBox = false
        for (index, node) in contents.enumerated() {
            switch node {
            case .box(let box):
                guard box.canSpliceOnOuterList, box.contentOffset == 0 else { return false }
                if !box.writes.isEmpty || !box.rawWrites.isEmpty {
                    // The first list and every continuation own their
                    // writes identically. appendStoredBox remaps each copy
                    // before the page builder reaches any of its breaks.
                    guard box.rawWrites.allSatisfy(Set(box.writes).contains),
                          box.writes.allSatisfy({ id in
                              switch io.storedWrites[id]?.operation {
                              case .write: return true
                              case .open, .close: return followsBox
                              default: return false
                              }
                          }) else { return false }
                }
                afterBox = true
                needsFollowingBox = false
                if sawBreak { eligible = true }
            case .penalty(let value) where value <= -10_000:
                sawBreak = true
            case .glue where followsBox, .kern where followsBox, .rule where followsBox:
                break
            case .deferredIO(let id, false, _) where followsBox:
                switch io.storedWrites[id]?.operation {
                case .write, .open, .close: break
                default: return false
                }
            case .glue(let glue, nil):
                // Keep every individual break opportunity. For example,
                // paragraph glue and baseline glue can be adjacent, and
                // a line penalty may precede the next baseline glue.
                guard afterBox, glue.stretch.order == 0,
                      glue.shrink.order == 0 else { return false }
                needsFollowingBox = true
            case .kern:
                // An inner hbox can insert baseline glue after a kern.
                // The kern then becomes a break opportunity. A trailing
                // kern still needs a successor outside this list.
                guard index > 0, index + 1 < contents.count,
                      case .box = contents[index - 1] else { return false }
                switch contents[index + 1] {
                case .box, .glue: needsFollowingBox = true
                default: return false
                }
            case .penalty: break
            case .mark, .previousDepth:
                guard !needsFollowingBox else { return false }
                afterBox = false
            default: return false
            }
        }
        guard eligible, !needsFollowingBox else { return false }
        guard contents.count <= NativeSourceContributions.limit else {
            throw EngineDiagnostic(point: point, reason: "Native source contribution limit exceeded")
        }
        for node in contents {
            switch node {
            case .box(let box): try appendStoredBox(box, at: point, captureOutput: false)
            case .mark(let mark, let whereFrom): emit(.primitiveMark(mark, whereFrom))
            case .penalty(let value): emit(.penalty(value, point))
            case .glue(let glue, let leader): emit(.verticalSkip(glue, leader: leader))
            case .kern(let width): emit(.verticalKern(width))
            case let .rule(width, height, depth, source):
                let rule = horizontalRuleBox(width: width, height: height, depth: depth, at: source)
                try appendStoredBox(rule, at: point, captureOutput: false)
            case let .deferredIO(id, savesPosition, source):
                try appendStoredVerticalOperation(id, savesPosition: savesPosition, at: source)
            case .previousDepth: break // Inner assignments are not nodes.
            default: throw fail("Unexpected native unbox contribution")
            }
        }
        try queueNativeSpliceEvents(at: point)
        return true
    }

    private func queueNativeSpliceEvents(at point: SourcePoint) throws {
        guard pageProbe != nil else { throw EngineDiagnostic(point: point, reason: "Missing native page builder") }
        // The live builder now owns the pending nodes, not yet the page.
        // Keep the event trace but do not dispatch these nodes a second time.
        try pageProbe?.queueNativeSplice(events[pageProbeIndex...])
        pageProbeIndex = events.count
    }

    func zeroHeightAdjustmentRule(at point: SourcePoint) -> OuterAdjustmentNode {
        let rule = horizontalRuleBox(width: nil, height: 0, depth: 0, at: point)
        knownBoxMaterials[rule.material] = rule
        return .zeroHeightRule(rule.id)
    }

    // The vertical form of \@vspacer contributes an actual rule and
    // a no-break penalty. A later \unvbox must still see both, even
    // though the zero-height rule itself has no ink.
    func appendStarredVerticalSpace(_ space: TeXGlue, restoring depth: Int64, at source: SourcePoint) throws {
        // A rule at the start of an ordinary paragraph page must not
        // switch to the standalone explicit-box builder. An existing
        // explicit page, however, already owns the contribution list.
        if explicitOutput.hasPending || explicitOutput.tracksListTail {
            let nodes: [PackedVerticalNode] = [.rule(width: nil, height: 0, depth: 0, point: source),
                                              .penalty(10_000), .glue(space), .glue(TeXGlue())]
            if try captureExplicitOutput(nodes, at: source) {
                // Unlike unboxing a whole list, the final vskip invokes
                // the page builder before the next source operation.
                _ = try buildExplicitOutput(at: source)
                return
            }
        }
        let rule = horizontalRuleBox(width: nil, height: 0, depth: 0, at: source)
        emit(.setPreviousDepth(-1000 * 65536, source))
        try appendStoredBox(rule, at: source, captureOutput: false)
        emit(.penalty(10_000, source))
        emit(.addVerticalGlue(space))
        emit(.addVerticalGlue(TeXGlue()))
        emit(.setPreviousDepth(depth, source))
    }

    func appendUnboxedVerticalNodes(_ contents: [PackedVerticalNode], restoringPreviousDepth outerDepth: Int64,
                                   at point: SourcePoint, captureOutput: Bool = true) throws {
        for node in contents {
            switch node {
            case .box(let box):
                guard box.canSpliceOnOuterList else {
                    throw EngineDiagnostic(point: point, reason: "A horizontally shifted box on the outer vertical list is unsupported")
                }
                // TeX splices the nodes, without synthesizing another baselineskip.
                emit(.setPreviousDepth(-1000 * 65536, point))
                try appendStoredBox(box, at: point, captureOutput: captureOutput)
            case let .rule(width, height, depth, source):
                emit(.setPreviousDepth(-1000 * 65536, point))
                try appendStoredBox(horizontalRuleBox(width: width, height: height, depth: depth, at: source),
                                    at: point, captureOutput: captureOutput)
            case .glue(let glue, let leader): emit(.verticalSkip(glue, leader: leader))
            case .kern(let amount): emit(.verticalKern(amount))
            case let .mark(mark, source): emit(.primitiveMark(mark, source))
            case let .deferredIO(id, savesPosition, source):
                try appendStoredVerticalOperation(id, savesPosition: savesPosition, at: source)
            case let .color(instruction, source): emit(.colorSpecial(instruction, source))
            case let .destination(id, source, sourcePDFBox):
                // Marks rebuilt from a saved output column have label/write
                // ownership that this ordinary source splice does not track.
                guard sourcePDFBox else {
                    throw fail("Unboxing a packed destination onto the outer vertical list is unsupported", at: source)
                }
                // The box's own placement no longer applies. Let the
                // outer page builder place this zero-size vertical node
                // with its surrounding glue, cut, and column.
                emit(.anchor(id, source))
            case .positionedSpecial(let value, let source): emit(.positionedSpecial(value, source))
            case .pageSpecial(let value): emit(value.event)
            case .pgfDeclaration(let special): emit(.pgfSpecial(special, special.source))
            case .penalty(let penalty): emit(.penalty(penalty, point))
            case .previousDepth(let depth): emit(.setPreviousDepth(depth, point))
            }
        }
        emit(.setPreviousDepth(outerDepth, point))
    }

    // TeX's prev_depth belongs to the vertical list. A global prefix
    // is accepted and consumed, but never changes the next assignment.
    func assignInnerPreviousDepth() throws -> Int64 {
        guard !assignmentPrefixes.hasMacroOnlyPrefix else {
            throw fail("Expected a macro definition after prefix")
        }
        assignmentPrefixes = []
        let depth = try scanDimension()
        if let level = verticalBoxLevels.indices.last { verticalBoxLevels[level].previousDepth = depth }
        try finishAssignment()
        return depth
    }

    func packVerticalBox(_ kind: GroupKind, adjustment: Bool = false, completingAssignment: Bool = false,
                         insertionDepth: ((Int64) -> Void)? = nil) throws -> StoredHorizontalBox {
        let requested: HorizontalBoxWidth
        if adjustment { requested = .natural } else { requested = try scanBoxExtent() }
        let first = try expandedNonRelaxOperand("opening brace of vbox")
        guard first.symbol.category == 1 || primitiveName(first) == "bgroup" else { throw fail("Expected opening brace of vbox") }
        guard saved.count < 512 else { throw fail("Group nesting limit exceeded") }
        beginGroup(kind, semi: false)
        // TeX starts an internal vertical list with normal_paragraph;
        // an outer hanging indent or shape must not indent its first line.
        try resetParagraphShape()
        let boxDepth = saved.count
        let level = verticalBoxLevels.count
        verticalBoxLevels.append(InternalVerticalMode(group: boxDepth, packingNodes: true))
        defer { verticalBoxLevels.removeLast() }
        if kind != .insertion && kind != .output, let hook = state.tokenLists[Self.everyVBoxRegister] { try push(hook) }
        // For \setbox, TeX inserts the saved token inside the new group,
        // ahead of \everyvbox. Assignments in the body may install another.
        if completingAssignment { try finishAssignment() }
        func appendBox(_ child: StoredHorizontalBox) {
            let previousDepth = verticalBoxLevels[level].previousDepth
            if previousDepth > -1000 * 65536 {
                let baseline = glue(.parameter("baselineskip"))
                let gap = baseline.widthSP - previousDepth - child.height
                let normal = TeXGlue(widthSP: gap, stretch: baseline.stretch, shrink: baseline.shrink)
                verticalBoxLevels[level].nodes.append(.glue(gap < state.dimensions["lineskiplimit", default: 0] ? glue(.parameter("lineskip")) : normal))
            }
            verticalBoxLevels[level].nodes.append(.box(child))
            verticalBoxLevels[level].previousDepth = child.depth
        }
        while true {
            if case .glue(let last, _) = verticalBoxLevels[level].nodes.last { verticalBoxLevels[level].lastSkip = last }
            else { verticalBoxLevels[level].lastSkip = TeXGlue() }
            let token = try expandedOperand("end of vbox", ordinaryExecution: true)
            try checkStandardOutputLayerToken(token)
            let name = primitiveName(token) ?? ""
            if saved.count == boxDepth, token.symbol.category == 2 || name == "egroup" { break }
            try checkRunningHeadToken(token)
            switch name {
            case "center", "endcenter":
                try expandCenterList(name)
            case "null":
                // The LaTeX kernel defines \null as an ordinary empty hbox.
                try push([controlToken("hbox")] + braceKeyArgument([]))
            case "box", "copy", "hbox", "vbox", "vtop", "vsplit", "lastbox":
                if let child = try boxOperand(token, hboxGroup: .adjustedHBox) { appendBox(child) }
            case "moveright", "moveleft":
                let amount = try readDimension()
                let operand = try expandedNonRelaxOperand("horizontally shifted box")
                if var child = try boxOperand(operand, hboxGroup: .adjustedHBox) {
                    child.horizontalShift = name == "moveright" ? amount : -amount
                    appendBox(child)
                }
            case "setbox":
                try executeNestedBoxAssignment(token)
            case "try@load@fontshape":
                guard (kind == .vbox || kind == .vtop), !adjustment,
                      try isOriginalPackedTimesDefinitionLoader(token) else {
                    throw EngineDiagnostic(point: token.point,
                                           reason: "Unsupported material in a packed vbox: " + token.symbol.notation)
                }
                // A request in an enclosing box may have published an
                // observable effect consumed in this new box. Reject only
                // the cold loader, not unrelated warm or unobserved boxes.
                if let earlier = verticalBoxLevels.lazy.compactMap(\.earlierEagerFontRequest).first {
                    throw fail("An earlier eager font request in a packed Times box is unsupported", at: earlier)
                }
                // The same loader used by the ordinary dispatcher, without
                // that dispatcher's unrelated text and alignment bookkeeping.
                try loadFontShape()
                nfssBodyAcquisition?.hasRunPackedTimesLoader = true
                verticalBoxLevels[level].usedPackedTimesLoader = true
            case "shipout":
                try shipExplicitStoredBox(at: token.point)
            case "baren@standardoutputpage":
                try executeStandardOutputPageBody()
            case "baren@checkwaitingcolumn":
                guard kind == .output, level == 0 else { throw fail("Nested waiting float selection is unsupported") }
                try checkWaitingSelection(at: token.point)
            case "baren@floatpageentry":
                guard let output = nativeCustomStandardOutput, isRunningNativeCustomOutput,
                      kind == .output, level == 0, !inTwoColumns else {
                    throw EngineDiagnostic(point: token.point, reason: "Unsupported material in a packed vbox: \\@opcol")
                }
                if !output.acceptsFloatPages {
                    if let queue = customClearPageSelection, queue.active {
                        guard !output.enteredColumn else { throw fail("Multiple text columns before deferred float output") }
                        try validateCustomWaitingQueues(queue, beforeSelection: true, at: token.point)
                    } else {
                        try requireEmptyCustomTextQueues(at: token.point)
                    }
                }
                output.enteredColumn = true
            case "pdfdest" where engineProfile == .pdfTeX:
                let id = try scanPDFDestination(at: token.point)
                let sourcePDFBox = (kind == .vbox || kind == .vtop) && !adjustment
                    && !isRunningNativeCustomOutput && !isMeasuringNativeColumn
                verticalBoxLevels[level].nodes.append(.destination(id, token.point, sourcePDFBox: sourcePDFBox))
            case "label", "baren@recordlabel":
                try execute(token)
            case "immediate":
                // Immediate stream operations run while constructing the box;
                // they neither add a node nor wait for the box to be shipped.
                // Keep the packed-list filter in charge of image primitives.
                try execute(token, allowImmediateImages: false)
            case "pdfsavepos":
                let id = try appendSavedPosition(at: token.point, emitNode: false)
                verticalBoxLevels[level].nodes.append(.deferredIO(id, savesPosition: true, token.point))
            case "openout", "write", "closeout":
                if let id = try outputCommand(name, immediate: false, at: token.point, emitNode: false) {
                    verticalBoxLevels[level].nodes.append(.deferredIO(id, savesPosition: false, token.point))
                }
            case "pdfcolorstack" where engineProfile == .pdfTeX:
                let color = try pdfColorStackSpecial(at: token.point)
                verticalBoxLevels[level].nodes.append(.color(color, token.point))
            case "special":
                let payload = try specialPayload(at: token)
                if payload.isEmpty {
                    guard !isPackingRunningHead else {
                        throw fail("An empty special in a running head is unsupported", at: token.point)
                    }
                    verticalBoxLevels[level].nodes.append(.positionedSpecial(.empty, token.point))
                } else if acceptsHDvipsPositions, let value = try DVIHyperrefSpecial.parse(payload, at: token.point) {
                    guard !isPackingRunningHead else {
                        throw fail("A hyperref position in a running head is unsupported", at: token.point)
                    }
                    verticalBoxLevels[level].nodes.append(.positionedSpecial(.hyperref(value), token.point))
                } else if let value = try pageSpecial(payload, at: token.point) {
                    verticalBoxLevels[level].nodes.append(.pageSpecial(value))
                } else if let instruction = try driverColorSpecial(payload, at: token.point) {
                    verticalBoxLevels[level].nodes.append(.color(instruction, token.point))
                } else if let special = try PGFSpecial.parse(payload, at: token.point),
                          case .object = special.body {
                    verticalBoxLevels[level].nodes.append(.pgfDeclaration(special))
                } else {
                    throw EngineDiagnostic(point: token.point, reason: "Unsupported material in a packed vbox: " + token.symbol.notation + " (" + String(payload.prefix(160)) + ")")
                }
            case "halign":
                for node in try horizontalAlignment(at: token.point) {
                    if case .box(let row) = node { appendBox(row) }
                    else if case .previousDepth(let depth) = node { verticalBoxLevels[level].previousDepth = depth }
                    else {
                        verticalBoxLevels[level].nodes.append(node)
                        if case .rule = node { verticalBoxLevels[level].previousDepth = -1000 * 65536 }
                    }
                }
            case "unvbox", "unvcopy":
                verticalBoxLevels[level].nodes += try verticalContents(remove: name == "unvbox", at: token.point)
            case "pagediscards", "splitdiscards":
                verticalBoxLevels[level].nodes += try takeSavedVerticalDiscards(page: name == "pagediscards")
            case "hrule":
                verticalBoxLevels[level].nodes.append(try readHorizontalRule(at: token.point))
                verticalBoxLevels[level].previousDepth = -1000 * 65536
            case "kern": verticalBoxLevels[level].nodes.append(.kern(try readDimension()))
            case "vspace":
                let starred = try takeStar()
                let spacing = try scanArgument(argument()) { try readGlue() }
                // The starred form emits a zero-height rule and a no-break
                // penalty, then restores the previous depth. Both forms end in
                // zero glue, observable through the depth of a packed box.
                if starred {
                    verticalBoxLevels[level].nodes.append(.rule(width: nil, height: 0, depth: 0, point: token.point))
                    verticalBoxLevels[level].nodes.append(.penalty(10_000))
                }
                verticalBoxLevels[level].nodes.append(.glue(spacing))
                verticalBoxLevels[level].nodes.append(.glue(TeXGlue()))
            case "unpenalty":
                if case .penalty? = verticalBoxLevels[level].nodes.last { verticalBoxLevels[level].nodes.removeLast() }
            case "unkern":
                if case .kern? = verticalBoxLevels[level].nodes.last { verticalBoxLevels[level].nodes.removeLast() }
            case "unskip":
                if case .glue? = verticalBoxLevels[level].nodes.last { verticalBoxLevels[level].nodes.removeLast() }
            case "addpenalty":
                try push([controlToken("baren@inneraddpenalty")] + braceKeyArgument(try argument()))
            case "baren@coalescevspace":
                try push([controlToken("baren@inneraddvskip")] + braceKeyArgument(try argument()))
            case "leaders", "cleaders", "xleaders":
                if let (glue, leader) = try readVerticalLeader(name, at: token.point) {
                    verticalBoxLevels[level].nodes.append(.glue(glue, leader: leader))
                }
            case "vskip": verticalBoxLevels[level].nodes.append(.glue(try readGlue()))
            case "vfil", "vfill", "vss", "vfilneg":
                let part = TeXGluePart(amountSP: name == "vfilneg" ? -65536 : 65536, order: name == "vfill" ? 2 : 1)
                verticalBoxLevels[level].nodes.append(.glue(TeXGlue(stretch: part, shrink: name == "vss" ? part : .init())))
            case "mark", "marks": verticalBoxLevels[level].nodes.append(.mark(try readMark(name), token.point))
            case "penalty": verticalBoxLevels[level].nodes.append(.penalty(Int64(try integer())))
            case "prevdepth": _ = try assignInnerPreviousDepth()
            case "yoko" where engineProfile.isJapanese:
                guard try lastNodeType() == -1 else { throw fail("Use \\yoko at top of list") }
            case "relax", "par": break
            default:
                let isText = [3, 11, 12, 16, 17, 18, 19].contains(token.symbol.category)
                    || ["noindent", "indent", "leavevmode", "baren@textfont", "char", "hskip", "hfil", "hfill", "hss", "vrule", "rule", "unhbox", "unhcopy", "tabular", "baren@begintabular"].contains(name)
                if isText {
                    if !verticalBoxLevels[level].nodes.isEmpty { verticalBoxLevels[level].nodes.append(.glue(glue(.parameter("parskip")))) }
                    var trailing: [(starred: Bool, glue: TeXGlue, point: SourcePoint)] = []
                    for line in try packedParagraph(token, boxDepth: boxDepth, trailingSpace: &trailing) {
                        if line.precedingPenalty != 0 { verticalBoxLevels[level].nodes.append(.penalty(line.precedingPenalty)) }
                        appendBox(line)
                        // TeX appends adjustment lists without changing the
                        // previous depth of the paragraph line itself.
                        for id in line.trailingAdjustments {
                            guard let nodes = packedVerticalAdjustments.removeValue(forKey: id) else {
                                throw fail("Missing packed vertical adjustment")
                            }
                            verticalBoxLevels[level].nodes += nodes
                        }
                    }
                    for space in trailing {
                        if space.starred {
                            verticalBoxLevels[level].nodes.append(.rule(width: nil, height: 0, depth: 0, point: space.point))
                            verticalBoxLevels[level].nodes.append(.penalty(10_000))
                        }
                        verticalBoxLevels[level].nodes.append(.glue(space.glue))
                        verticalBoxLevels[level].nodes.append(.glue(TeXGlue()))
                    }
                } else if token.symbol.category == 1 || token.symbol.category == 2 || ["begingroup", "endgroup", "bgroup", "egroup"].contains(name) {
                    try execute(token)
                } else {
                    switch getMeaning(token) {
                    case .countRegister?, .dimensionRegister?, .skipRegister?, .muSkipRegister?, .tokenRegister?, .japaneseFont?, .textFont?:
                        try execute(token)
                    default:
                        if assignmentCommand(name).usesDispatcher(in: .verticalBox) ||
                            ["begin", "end", "baren@openenv", "baren@envignore", "UseHook", "baren@usenexthook", "AddToHookNext", "AddToHookNextWithArguments", "ClearHookNext", "UseOneTimeHook", "UseHookWithArguments", "UseOneTimeHookWithArguments", "baren@endenv", "afterassignment", "aftergroup", "message", "typeout", "centering", "ignorespaces",
                             "baren@afterindenttrue", "baren@afterindentfalse",
                             "setcounter", "addtocounter",
                             "normalfont", "rmfamily", "sffamily", "ttfamily", "mdseries", "bfseries", "mathversion",
                             "upshape", "itshape", "slshape", "scshape", "fontsize", "selectfont", "baren@fontrequest",
                             "fontencoding", "fontfamily", "fontseries", "fontshape",
                             "baren@selectfontafterrequest", "baren@nfssbodyloaded", "baren@nfssbodyselected", "baren@capturefixedtextfont", "baren@updatesize"].contains(name) {
                            try execute(token)
                        } else {
                            throw EngineDiagnostic(point: token.point, reason: "Unsupported material in a packed vbox: " + token.symbol.notation)
                        }
                    }
                }
            }
            guard verticalBoxLevels[level].nodes.count <= 65536 else { throw fail("Vertical box material limit exceeded") }
        }
        // These tokens would resume in the caller after the frame is
        // discarded. Do not publish a box whose own aftergroup program
        // can escape the deferred-request boundary at that transition.
        if verticalBoxLevels[level].usedPackedTimesLoader, !(afterGroupTokens[boxDepth] ?? []).isEmpty {
            throw fail("Aftergroup at the closing boundary of a packed Times box is unsupported")
        }
        let limit = state.dimensions[kind == .insertion ? "splitmaxdepth" : "boxmaxdepth", default: 1_073_741_823]
        if kind == .insertion { insertionDepth?(limit) }
        return try packVerticalNodes(verticalBoxLevels[level].nodes, to: requested, maxDepth: limit, at: first.point,
                                     topAligned: kind == .vtop, closingGroup: true, observesPacking: kind != .output,
                                     isAdjustment: adjustment, isInsertion: kind == .insertion)
    }

    func packVerticalNodes(_ list: [PackedVerticalNode], to requested: HorizontalBoxWidth,
                           maxDepth: Int64, at source: SourcePoint,
                           topAligned: Bool = false, closingGroup: Bool = false,
                           observesPacking: Bool = true, isAdjustment: Bool = false,
                           isInsertion: Bool = false) throws -> StoredHorizontalBox {
        var total: Int64 = 0, width: Int64 = 0, depth: Int64 = 0
        var elasticity = LineElasticity()
        for node in list {
            switch node {
            case .box(let box):
                total += box.height + box.depth
                width = max(width, box.width + box.horizontalShift)
                depth = box.depth
            case let .rule(ruleWidth, height, ruleDepth, _):
                total += height + ruleDepth
                width = max(width, ruleWidth ?? 0)
                depth = ruleDepth
            case .glue(let glue, let leader):
                total += glue.widthSP
                if let leader { width = max(width, leader.width) }
                depth = 0
                elasticity.add(glue)
            case .kern(let amount): total += amount; depth = 0
            case .penalty, .mark, .previousDepth, .deferredIO, .color, .positionedSpecial, .destination, .pageSpecial, .pgfDeclaration: break
            }
        }
        depth = min(depth, maxDepth)
        let natural = total - depth
        let packedHeight: Int64
        switch requested {
        case .natural: packedHeight = natural
        case .to(let exact): packedHeight = exact
        case .spread(let delta): packedHeight = natural + delta
        }
        guard (-1_073_741_823...1_073_741_823).contains(packedHeight) else { throw fail("Packed vertical box exceeds the TeX dimension range") }
        let hasNodes = list.contains { node in
            if case .previousDepth = node { return false }
            return true
        }
        let observedBadness = try elasticity.packingBadness(shortfallSP: packedHeight - natural, hasNodes: hasNodes)
        let height: Int64
        if topAligned {
            // TeX's vtop reference point is the baseline of the first box
            // or rule. Leading glue, kern or penalty sets the height to zero.
            switch list.first {
            case .box(let box)?: height = box.height
            case .rule(_, let ruleHeight, _, _)?: height = ruleHeight
            default: height = 0
            }
            depth += packedHeight - height
        } else { height = packedHeight }
        var adjustment = LineGlueAdjustment(shortfallSP: packedHeight - natural, elasticity: elasticity)
        var y: Int64 = -height
        var parts: [PositionedRegisterBox] = []
        for (index, node) in list.enumerated() {
            let before = parts.count
            switch node {
            case .box(let child):
                y += child.height
                parts.append(try positioned(child, shift: y, stored: true))
                y += child.depth
            case let .rule(ruleWidth, height, depth, point):
                y += height
                let rule = horizontalRuleBox(width: ruleWidth ?? width, height: height, depth: depth, at: point)
                var part = try positioned(rule, shift: y, stored: true)
                part.takesEnclosingWidth = ruleWidth == nil
                parts.append(part)
                y += depth
            case .glue(let glue, let leader):
                let span = try adjustment.width(of: glue)
                if let leader {
                    try appendVerticalLeader(leader, start: y, span: span, top: -height, width: width, to: &parts)
                }
                y += span
            case .kern(let amount): y += amount
            case let .deferredIO(operation, savesPosition, point):
                let carrier = verticalOperationMaterial(operation, savesPosition: savesPosition, at: point)
                parts.append(try positioned(carrier, shift: y, stored: true))
            case let .color(instruction, point):
                let carrier = verticalColorMaterial(instruction, at: point)
                parts.append(try positioned(carrier, shift: y, stored: true))
            case let .destination(name, point, _):
                let carrier = verticalDestinationMaterial(name, at: point)
                parts.append(try positioned(carrier, shift: y, stored: true))
            case .positionedSpecial(let value, let point):
                let carrier = verticalSpecialMaterial(value, at: point)
                parts.append(try positioned(carrier, shift: y, stored: true))
            case .pageSpecial(let value):
                let carrier = verticalMarkerMaterial(value.event, at: value.source)
                parts.append(try positioned(carrier, shift: y, stored: true))
            case .pgfDeclaration(let special):
                let carrier = verticalPGFDeclarationMaterial(special)
                parts.append(try positioned(carrier, shift: y, stored: true))
            case .penalty, .mark, .previousDepth: break
            }
            if isInsertion, parts.count > before { parts[before].insertionNode = index }
        }
        if closingGroup { try endGroup(semi: false) }
        let id = allocateBoxID()
        if list.isEmpty || (isAdjustment && parts.isEmpty) {
            // An adjustment migrates its nodes, never its temporary vbox.
            // Retain the actual list and packing observation, but avoid a
            // permanent renderer entry per nonpainting line adjustment.
            // Empty vboxes also share only the renderer list, not identity.
            try advanceLayoutProbe()
            if observesPacking { lastBoxPacking = .known(observedBadness) }
            return StoredHorizontalBox(id: id, mathDirection: innerMathList != nil,
                                       material: StoredHorizontalBox.emptyVerticalMaterial, writes: [],
                                       verticalList: list, packedHeight: height,
                                       width: width, height: height, depth: depth)
        }
        emit(.beginBoxMeasurement(source))
        emit(.positionedRegisterBoxes(parts, width, height, depth, source))
        emit(.storeMeasuredBox(id))
        try advanceLayoutProbe()
        // Consume earlier real box endings before recording this vpack.
        // The material measurement above only reuses already packed nodes.
        if observesPacking { lastBoxPacking = .known(observedBadness) }
        return StoredHorizontalBox(id: id, mathDirection: innerMathList != nil, material: id, writes: pageProbe?.measuredWrites ?? [], verticalList: list, packedHeight: height,
                                   width: width, height: height, depth: depth)
    }
}
