extension MathFormula {
    /// What a child contributes to its parent. An atom belongs to a list.
    /// A component such as a numerator can itself contain a list of atoms.
    public enum Role: String, Sendable {
        case formula, atom, numerator, denominator, fraction
        case openingDelimiter, closingDelimiter, content, piece
        case radical, rootIndex, radicalSign, radicand
        case nucleus, superscript, `subscript`, upperLimit, lowerLimit
        case operatorGlyph, accent, rule
    }

    /// One box in the actual placement tree. All origins and paint ranges
    /// refer to the whole formula, including those of deeply nested boxes.
    /// Positive y points down. The reference point of a rule is its lower
    /// left corner. Width is the logical advance, not a bound on the ink.
    public struct Box: Sendable, Equatable {
        public let role: Role
        public let xSP: Int64
        public let ySP: Int64
        public let widthSP: Int64
        public let ascentSP: Int64
        public let descentSP: Int64
        public let paintRange: Range<Int>
        /// For an atom, the contributing indices of the containing input
        /// list. A ligature can cover several items. Atoms from a choice
        /// share the index of that choice. Other boxes have no item range.
        public let itemRange: Range<Int>?
        public let children: [Box]
    }
}

// During layout, store only relative placements. Translate each node
// once when the root is complete, without retaining an extra copy of
// the descendants' ink or doing a second layout.
struct MathPlacement: Sendable, Equatable {
    let role: MathFormula.Role
    let xSP: Int64
    let ySP: Int64
    let widthSP: Int64
    let ascentSP: Int64
    let descentSP: Int64
    let paintRange: Range<Int>
    let itemRange: Range<Int>?
    let children: [MathPlacement]

    fileprivate func translated(x: Int64, y: Int64, start: Int) throws -> MathFormula.Box {
        try JobDeadline.check()
        let left = x + xSP, baseline = y + ySP
        let lower = start + paintRange.lowerBound
        return MathFormula.Box(role: role, xSP: left, ySP: baseline, widthSP: widthSP,
                               ascentSP: ascentSP, descentSP: descentSP,
                               paintRange: lower..<(start + paintRange.upperBound), itemRange: itemRange,
                               children: try children.map { try $0.translated(x: left, y: baseline, start: lower) })
    }
}

extension MathBox {
    fileprivate func snapshot(_ role: MathFormula.Role, x: Int64 = 0, y: Int64 = 0,
                              start: Int = 0, items: Range<Int>? = nil) -> MathPlacement {
        MathPlacement(role: role, xSP: x, ySP: y, widthSP: widthSP,
                      ascentSP: ascentSP, descentSP: descentSP,
                      paintRange: start..<(start + paintOrder.count), itemRange: items, children: placements)
    }

    func formulaTree() throws -> MathFormula.Box {
        try snapshot(.formula).translated(x: 0, y: 0, start: 0)
    }
}

extension MathLayout {
    // A regular document needs only the flat ink. Record the same placement
    // when an external client also requested the tree.
    func place(_ child: MathBox, in parent: inout MathBox, as role: MathFormula.Role,
               x: Int64, y: Int64, items: Range<Int>? = nil) {
        if recordsTree {
            parent.placements.append(child.snapshot(role, x: x, y: y, start: parent.paintOrder.count, items: items))
        }
        parent.place(child, x: x, y: y)
    }

    // Side scripts and bars extend the nucleus box in place. Keep its
    // original dimensions and give it a new parent before adding ink.
    func wrapNucleus(_ box: inout MathBox, afterRule: Bool = false) {
        if recordsTree { box.placements = [box.snapshot(.nucleus, start: afterRule ? 1 : 0)] }
    }

    func placeRule(_ rule: MathRule, in parent: inout MathBox, first: Bool = false) {
        if recordsTree {
            let start = first ? 0 : parent.paintOrder.count
            let node = MathPlacement(role: .rule, xSP: rule.xSP, ySP: rule.ySP + rule.heightSP,
                                     widthSP: rule.widthSP, ascentSP: rule.heightSP, descentSP: 0,
                                     paintRange: start..<(start + 1), itemRange: nil, children: [])
            if first { parent.placements.insert(node, at: 0) }
            else { parent.placements.append(node) }
        }
        parent.addRule(rule, first: first)
    }
}

// The entry numbers follow the same stack as MathLayout.row. An expanded
// choice contributes its style marker followed by the selected branch.
// Keep these arrays off the normal document path.
final class MathRowOrigins {
    private var pending: [Int]
    private var indices: [Int] = []

    init(count: Int) {
        pending = Array((0..<count).reversed())
    }

    func consume() {
        indices.append(pending.removeLast())
    }

    func expand(count: Int) {
        if let source = indices.last { pending.append(contentsOf: repeatElement(source, count: count)) }
    }

    func range(from first: Int, through last: Int) -> Range<Int> {
        indices[first]..<(indices[last] + 1)
    }
}
