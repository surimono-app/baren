enum NativeColumnRoute {
    /// Standard placement can be observed without moving any registers.
    case stock
    /// A live @makecol takes notes and margin boxes and borrows waiting boxes.
    case helper
    /// An output routine receives box 255 and the contribution suffix.
    /// It may borrow waiting boxes just before \clearpage.
    case custom

    func exposesFloats(_ pending: PendingColumnFloats, bottomFill: Bool) -> Bool {
        guard !pending.isEmpty else { return false }
        switch self {
        case .stock: return false
        case .helper: return true
        case .custom: return bottomFill && !pending.hasMargins
        }
    }
}

// Immutable view of a native column at a chosen page break. Body
// ownership ends at the cut. Only custom output sees the contributions
// that must be returned after the output routine finishes.
struct NativeColumnSplit {
    let body: [NativeColumnNode]
    let destinations: [String]
    let suffix: [NativeColumnNode]
    let suffixOperations: [Int]

    init(at selection: FootnoteSelection, nodes: [NativeColumnNode], writes: [Int],
         anchors: [PageAnchor], frameAnchors: Int, inTextRegisters: [NativeFloatRegister],
         transferredNotes: [ColumnFootnote]?, route: NativeColumnRoute) throws {
        let point = selection.point
        let cut = point.cut
        let prefix = nodes.prefix(cut.nativeNodes)
        var selected: [NativeColumnNode]
        if let transferredNotes {
            selected = try Self.extractNotes(transferredNotes, at: selection, from: prefix)
        } else {
            selected = Array(prefix)
        }
        Self.appendFill(at: point, to: &selected)
        Self.validate(&selected, at: point, writes: writes, registers: inTextRegisters)
        destinations = anchors.prefix(cut.anchors).dropFirst(frameAnchors).map(\.id)
        if route == .custom, frameAnchors != 0 {
            selected.append(.unsupported("A destination in the custom page frame is unsupported"))
        }
        body = selected
        suffix = route == .custom ? Self.returnedNodes(from: nodes, at: point) : []
        suffixOperations = route == .custom ? Array(writes.dropFirst(cut.writes)) : []
    }

    // TeX has already moved these insertions out of box 255. Direct
    // vertical insertions have no mark. Remove a held insertion's mark
    // from this prefix, keeping the material for the next page.
    private static func extractNotes(_ notes: [ColumnFootnote], at selection: FootnoteSelection,
                                     from nodes: ArraySlice<NativeColumnNode>) throws -> [NativeColumnNode] {
        let count = selection.point.cut.footnotes
        let ids = notes.compactMap { $0.material?.box.id }
        guard Set(ids).count == count, count == notes.count else {
            throw BarenError("The selected footnotes require distinct original insertion boxes")
        }
        let migrated = notes.filter(\.migratedFromLine).compactMap { $0.material?.box.id }
        var cursor = (migrated + selection.heldMarkIDs).makeIterator()
        var body: [NativeColumnNode] = []
        body.reserveCapacity(nodes.count)
        for node in nodes {
            guard case .mark(.footnote(let note), _) = node else {
                body.append(node)
                continue
            }
            guard let original = note.material, cursor.next() == original.box.id else {
                throw EngineDiagnostic(point: note.source, reason: "A migrated footnote has no selected insertion")
            }
        }
        guard cursor.next() == nil else {
            throw BarenError("The selected column lost a migrated footnote mark")
        }
        return body
    }

    private static func appendFill(at point: PageBreakPoint, to nodes: inout [NativeColumnNode]) {
        if let skip = point.insertionTopSkip {
            nodes.append(.emptyWrite)
            nodes.append(.glue(skip))
            nodes.append(.emptyVBox)
        } else if let fill = point.fill {
            if let skip = fill.depthSkip { nodes.append(.glue(TeXGlue(widthSP: skip))) }
            nodes.append(.glue(TeXGlue(stretch: .init(amountSP: scaledPointsPerPoint, order: 1))))
        }
    }

    private static func validate(_ nodes: inout [NativeColumnNode], at point: PageBreakPoint,
                                 writes: [Int], registers: [NativeFloatRegister]) {
        let representedBoxes = nodes.reduce(0) { count, node in
            switch node {
            case .line, .box, .inTextFloat, .emptyVBox: return count + 1
            default: return count
            }
        }
        if representedBoxes != point.selectedBoxCount {
            nodes.append(.unsupported("The selected native column contains an unrepresented outer box"))
        }
        if nodes.contains(where: { if case .inTextFloat = $0 { return true }; return false }),
           NativeColumnMaterial.operations(in: nodes) != Array(writes.prefix(point.cut.writes)) {
            nodes.append(.unsupported("The selected column's in-text float writes do not match the page"))
        }
        if !registers.isEmpty {
            let selected = nodes.compactMap { node -> Int? in
                if case .inTextFloat(let box) = node { return box.register.number }
                return nil
            }
            if selected != registers.map(\.number) {
                nodes.append(.unsupported("An in-text float outside the selected column is unsupported"))
            }
        }
    }

    private static func returnedNodes(from nodes: [NativeColumnNode], at point: PageBreakPoint) -> [NativeColumnNode] {
        var suffix = Array(nodes.dropFirst(point.cut.nativeNodes))
        if point.bottomFill {
            // A synthetic \newpage still ends with a selected forced
            // penalty. After fire_up it follows any returned material
            // and prevents a second break at the next paragraph's glue.
            suffix.append(.penalty(PageBreakCost.forbidden))
        }
        if point.hasNativePenaltyNode, !point.atGlue,
           case .penalty(let value)? = suffix.first, value == point.penalty {
            // An earlier remembered penalty may be selected only after
            // later material overflows. It rejoins the contribution list
            // with inf_penalty, just like a currently selected penalty.
            suffix[0] = .penalty(PageBreakCost.forbidden)
        }
        return suffix
    }
}
