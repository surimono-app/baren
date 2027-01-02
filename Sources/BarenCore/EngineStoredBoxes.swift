// A unique id identifies the packed list. Copies and group snapshots share
// those fragments. The width, height and depth of a register remain mutable.
enum BoxDimension: String { case width = "wd", height = "ht", depth = "dp" }

struct StoredHorizontalBox: Sendable {
    // Separate from the strut material: a detached box must keep vbox type.
    static let emptyVerticalMaterial = -2

    static func emptyVerticalBox(id: Int) -> StoredHorizontalBox {
        StoredHorizontalBox(id: id, material: emptyVerticalMaterial, writes: [],
            verticalList: [], packedHeight: 0, width: 0, height: 0, depth: 0)
    }

    // Compact struts have no painted fragments, but their original rule
    // dimensions must survive copies, mutable register dimensions and lastbox.
    // Reserve the values below -2 for job-local strut identities; -1 and -2
    // retain their existing empty horizontal/vertical material meanings.
    static func compactStrutMaterial(boxID: Int) -> Int { -boxID - 3 }
    static func isCompactStrutMaterial(_ material: Int) -> Bool { material <= -3 }

    var id: Int
    var mathDirection = false
    // The enclosing display places unset rows and bare rules at its
    // indent. An already packed box between rows keeps its own origin.
    var isBetweenAlignmentRows = false
    let material: Int
    let writes: [Int]
    // Unboxing can realign a leader that produced no tile in the packed box.
    // Keep its original nodes available without scheduling them at shipout.
    var rawWrites: [Int] = []
    // Only a broken paragraph carries these nodes. A plain hbox, even
    // around the same ink, has no margin kern of its own.
    var marginKerns: ParagraphMarginKerns?
    var precedingPenalty: Int64 = 0
    var trailingAdjustments: [Int] = []
    var verticalList: [PackedVerticalNode]? = nil
    var strutRule: (height: Int64, depth: Int64)? = nil
    // A flattened outer rule uses packed ink for rendering, but is still a
    // rule node when e-TeX observes the enclosing vertical list.
    var representedVerticalNodeType: Int? = nil
    // Only a flattened outer rule can inherit the width of its enclosing
    // vertical list. Its provisional zero width is not an explicit width.
    var hasRunningRuleWidth = false
    var packedHeight: Int64? = nil
    var contentOffset: Int64 { packedHeight.map { $0 - height } ?? 0 }
    // TeX's shift_amount on a box node in a vertical list. It changes the
    // horizontal origin, not the box's own dimensions or child material.
    // Removing the node with lastbox clears this placement information.
    enum HorizontalPlacement: Sendable {
        case offset(Int64)
        case paragraph(indent: Int64)
    }
    var placement: HorizontalPlacement = .offset(0)
    var horizontalShift: Int64 {
        get {
            switch placement {
            case .offset(let shift), .paragraph(let shift): return shift
            }
        }
        set { placement = .offset(newValue) }
    }

    // The outer paragraph path supports its own line indents. Explicit
    // moveright/moveleft boxes still require a separate placement handoff.
    var canSpliceOnOuterList: Bool {
        switch placement {
        case .paragraph: return true
        case .offset(let shift): return shift == 0
        }
    }
    var width: Int64
    var height: Int64
    var depth: Int64

    subscript(_ dimension: BoxDimension) -> Int64 {
        get {
            switch dimension {
            case .width: return width
            case .height: return height
            case .depth: return depth
            }
        }
        set {
            switch dimension {
            case .width: width = newValue
            case .height: height = newValue
            case .depth: depth = newValue
            }
        }
    }
}

// The builder can own a physical box before the TeX header has run.
// Keep its observable dimensions and type without retaining a node list.
struct RunningOutputBox {
    let width, height, depth: Int64
    let vertical: Bool

    init(width: Int64, height: Int64) {
        self.width = width
        self.height = height
        depth = 0
        vertical = true
    }

    init(_ box: StoredHorizontalBox) {
        width = box.width
        height = box.height
        depth = box.depth
        vertical = box.verticalList != nil
    }

    subscript(_ part: BoxDimension) -> Int64 {
        switch part {
        case .width: return width
        case .height: return height
        case .depth: return depth
        }
    }
}

// Events retain the box at its contribution point. Looking it up later by
// material or register would incorrectly observe subsequent dimension edits.
package struct StoredBoxSnapshot: Sendable {
    let box: StoredHorizontalBox
}

extension EngineJob {
    func allocateBoxID() -> Int {
        defer { nextStoredBoxID += 1 }
        return nextStoredBoxID
    }

    func appendStoredBox(_ box: StoredHorizontalBox, at source: SourcePoint, captureOutput: Bool = true) throws {
        knownBoxMaterials[box.material] = box
        if captureOutput, try captureExplicitOutputBox(box, at: source) { return }
        try prepareExplicitOutputText(at: source)
        // Each occurrence has its own shipout. The unexpanded write tokens
        // belong to the stored box until it enters the page (possibly twice).
        let copies = try copyStoredOperations(box.writes, stored: storesBoxWrites)
        if box.contentOffset != 0 {
            var part = PositionedRegisterBox(material: box.material, width: box.width, height: box.height, depth: box.depth,
                                             shift: box.contentOffset, writes: copies)
            part.boxNode = true
            part.snapshot = StoredBoxSnapshot(box: box)
            emit(.positionedRegisterBoxes([part], box.width, box.height, box.depth, source))
        } else {
            emit(.appendStoredBox(id: box.material, width: box.width, height: box.height, depth: box.depth,
                                  writes: copies, snapshot: StoredBoxSnapshot(box: box), source))
        }
    }

    func unpackHorizontalBox(remove: Bool, at point: SourcePoint) throws {
        // Unboxing starts a paragraph before scanning its register, even
        // when that register is void. Preserve a zero-width indent box too.
        if state.dimensions["parindent"] == 0 {
            try advanceLayoutProbe()
            if pageProbe?.currentSpaceFactor == nil { emit(.indent(true, point)) }
        } else {
            emit(.leaveVerticalMode(point))
        }
        let index = try boxIndex()
        guard let box = state.boxes[index] else { return }
        guard box.verticalList == nil else { throw fail("Cannot unbox a vertical box into a horizontal list") }
        let copies = try copyStoredOperations(box.writes + box.rawWrites, stored: storesBoxWrites)
        if remove { takeBox(index) }
        if let rule = box.strutRule {
            emit(.verticalRule(width: 0, height: rule.height, depth: rule.depth, point))
        } else {
            emit(.unpackHorizontalBox(box.material, writes: copies, point))
        }
    }

    func storeBox(_ box: StoredHorizontalBox?, in register: Int, global: Bool) {
        state.boxes[register] = box
        if global { for i in saved.indices { saved[i].boxes[register] = box } }
    }

    func takeBox(_ index: Int) {
        guard let box = state.boxes.removeValue(forKey: index) else { return }
        // TeX removes the current list without creating a new save level.
        for i in saved.indices.reversed() {
            guard saved[i].boxes[index]?.id == box.id else { break }
            saved[i].boxes[index] = nil
        }
    }

    // A horizontal box is filled by ordinary execution. An enclosing math
    // or vertical list resumes only after its assignment group has closed.
    func executeNestedBoxAssignment(_ token: TeXToken) throws {
        let depth = saved.count
        try execute(token)
        while saved.count > depth {
            let next = try take("material in a nested box assignment", ordinaryExecution: true)
            if try !expandOne(next) { try execute(next) }
        }
    }

    func startStoredBox(global: Bool, at source: SourcePoint) throws {
        let dest = try boxIndex()
        try scanOptionalEquals()
        let kind = try expandedNonRelaxOperand("box assignment")
        try checkRunningHeadToken(kind)
        switch primitiveName(kind) {
        case "box", "copy":
            let index = try boxIndex()
            var box = state.boxes[index]
            if primitiveName(kind) == "box" { takeBox(index) }
            else if box != nil { box!.id = allocateBoxID() }
            storeBox(box, in: dest, global: global)
            try finishAssignment()
        case "vsplit":
            let parts = try splitVerticalRegister(at: kind.point)
            storeBox(parts, in: dest, global: global)
            try finishAssignment()
        case "lastbox":
            storeBox(try takeLastBox(at: kind.point), in: dest, global: global)
            try finishAssignment()
        case "vbox", "vtop":
            let box = try packVerticalBox(primitiveName(kind) == "vtop" ? .vtop : .vbox, completingAssignment: true)
            storeBox(box, in: dest, global: global)
        case "hbox":
            emit(.beginBoxMeasurement(source))
            try openHorizontalBox(at: source)
            storedBoxGroups[saved.count] = (dest, global)
            try finishAssignment()
        default: throw EngineDiagnostic(point: kind.point, reason: "Expected a horizontal box, box or copy in box assignment")
        }
    }

    // TeX detaches only the terminal box node. It does not search past glue,
    // a rule, a mark, or a penalty, and it leaves the vertical list's prevdepth
    // unchanged. A surrounding simple group cannot restore the detached node.
    func takeLastBox(at source: SourcePoint) throws -> StoredHorizontalBox? {
        if scanningInternalVerticalList, let level = verticalBoxLevels.indices.last {
            try requireAccessibleVerticalTail()
            guard verticalBoxLevels[level].packingNodes,
                  !groups.dropFirst(verticalBoxLevels[level].group).contains(where: { $0.kind == .noAlign || $0.kind == .alignment }) else {
                throw EngineDiagnostic(point: source, reason: "Removing the last box in a pending alignment is unsupported")
            }
            guard case .box(var box)? = verticalBoxLevels[level].nodes.last else { return nil }
            verticalBoxLevels[level].nodes.removeLast()
            box.horizontalShift = 0
            return box
        }
        let id = allocateBoxID()
        emit(.takeLastHorizontalBox(id, source))
        try advanceLayoutProbe()
        guard let taken = pageProbe?.lastTakenHorizontalBox else { return nil }
        var box = taken.box
        // A box detached from the current paragraph is no longer scheduled
        // for this page. Retain its operations as stored box material so a
        // later copy, unbox or shifted insertion can create new shipout IDs.
        for id in box.writes + box.rawWrites {
            if let operation = io.takePending(id) { io.storedWrites[id] = operation }
            guard io.storedWrites[id] != nil else { throw fail("Missing detached box write operation") }
        }
        box.mathDirection = innerMathList != nil
        if let material = taken.originalMaterial, let original = knownBoxMaterials[material] {
            box.verticalList = original.verticalList
            box.strutRule = original.strutRule
            // The detached fragments already use this box's baseline. A vtop
            // must not apply its original baseline offset a second time.
            box.packedHeight = original.packedHeight == nil ? nil : box.height
        }
        return box
    }

    func captureHorizontalBox(kind: GroupKind = .hbox, at source: SourcePoint) throws -> StoredHorizontalBox {
        let group = saved.count
        emit(.beginBoxMeasurement(source))
        try openHorizontalBox(kind: kind, at: source)
        while saved.count > group {
            let next = try take("end of horizontal box", ordinaryExecution: true)
            if try !expandOne(next) { try execute(next) }
        }
        let id = allocateBoxID()
        emit(.storeMeasuredBox(id))
        try advanceLayoutProbe()
        guard let measured = pageProbe?.measuredBox else { throw fail("Cannot pack horizontal math material") }
        let writes = pageProbe?.measuredWrites ?? []
        let rawWrites = pageProbe?.measuredRawWrites ?? []
        for write in writes + rawWrites {
            if let operation = io.takePending(write) { io.storedWrites[write] = operation }
            guard io.storedWrites[write] != nil else { throw fail("Missing captured box write operation") }
        }
        return StoredHorizontalBox(id: id, mathDirection: innerMathList != nil, material: id, writes: writes, rawWrites: rawWrites,
                                   width: measured.width, height: measured.height, depth: measured.depth)
    }

    func finishStoredBox(register: Int, global: Bool) throws {
        let id = allocateBoxID()
        emit(.storeMeasuredBox(id))
        try advanceLayoutProbe()
        guard let box = pageProbe?.measuredBox else { throw fail("Missing stored horizontal box") }
        let writes = pageProbe?.measuredWrites ?? []
        storeBox(StoredHorizontalBox(id: id, mathDirection: innerMathList != nil, material: id, writes: writes,
                                     rawWrites: pageProbe?.measuredRawWrites ?? [], width: box.width, height: box.height,
                                     depth: box.depth), in: register, global: global)
    }
}
