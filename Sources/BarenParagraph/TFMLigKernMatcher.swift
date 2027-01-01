// Experimental horizontal TFM shaping. Font lookup owns table decoding
// and scaling. The matcher owns the ligature cursor and output nodes.

/// A failed operation produces no partial result.
package enum LigKernError: Error, Equatable {
    case invalidLimits, inputLimit, workLimit, nodeLimit, numericOverflow
    case invalidProgram, invalidFontSize, nonProgressingLigature
    case missingSlot(UInt8)
}

enum LigKernAction: Equatable {
    case ligature(opcode: UInt8, replacement: UInt8)
    case kern(Int64)
}

enum LigKernLeft {
    case glyph(UInt8)
    case boundary
}

protocol LigKernMetrics {
    var rightBoundarySlot: UInt8? { get }
    var hasLeftBoundaryProgram: Bool { get }
    func advance(of slot: UInt8) throws -> Int64?
    func action(after left: LigKernLeft, before right: UInt8, work: inout LigKernWork) throws -> LigKernAction?
}

/// Input slots, work steps and emitted nodes are independent limits.
/// An input within the slot limit may exhaust its work budget while
/// scanning long programs, even if none of the pairs is replaced.
package struct LigKernLimits: Sendable {
    let input: Int
    let work: Int
    let nodes: Int

    package init(input: Int = 8_192, work: Int = 100_000, nodes: Int = 16_384) {
        self.input = input
        self.work = work
        self.nodes = nodes
    }
}

struct LigKernWork {
    private let limit: Int
    private let checkpoint: () throws -> Void
    private(set) var used = 0

    init(limit: Int, checkpoint: @escaping () throws -> Void) {
        self.limit = limit
        self.checkpoint = checkpoint
    }

    mutating func step() throws {
        guard used < limit else { throw LigKernError.workLimit }
        used += 1
        if used.isMultiple(of: 64) { try checkpoint() }
    }
}

/// A zero-based input position and the original font slot at that position.
package struct LigKernSource: Equatable, Sendable {
    package let index: Int
    package let slot: UInt8
}

/// TeX's boundary marks on the emitted ligature. If several operations
/// retain an implicit boundary, its mark belongs to the outer ligature
/// only. Printed slots with the same number do not count as boundaries.
package struct LigKernBoundaryHits: OptionSet, Sendable {
    package let rawValue: UInt8
    package static let left = Self(rawValue: 1)
    package static let right = Self(rawValue: 2)

    package init(rawValue: UInt8) { self.rawValue = rawValue }
}

/// Positions are relative to the start of the run. A ligature inserted
/// between two retained operands can have an empty source sequence.
package struct LigKernGlyph: Equatable, Sendable {
    package let slot: UInt8
    package let xSP: Int64
    package let advanceSP: Int64
    package let ligature: Bool
    package let boundaryHits: LigKernBoundaryHits
    package let source: [LigKernSource]
}

/// Kerns are signed distances in scaled points. A zero kern is still a node.
package enum LigKernNode: Equatable, Sendable {
    case glyph(LigKernGlyph)
    case kern(Int64)
}

package struct LigKernResult: Equatable, Sendable {
    package let nodes: [LigKernNode]
    package let widthSP: Int64
    package let work: Int
}

enum LigKernMatcher {
    static func shape<M: LigKernMetrics>(
        _ slots: [UInt8], in metrics: M, leftBoundary: Bool = true,
        rightBoundary: Bool = true, limits: LigKernLimits = LigKernLimits(),
        checkpoint: @escaping () throws -> Void = {}
    ) throws -> LigKernResult {
        guard limits.input >= 0, limits.work > 0, limits.nodes >= 0 else { throw LigKernError.invalidLimits }
        guard slots.count <= limits.input else { throw LigKernError.inputLimit }
        try checkpoint()
        var state = ShapeState(work: LigKernWork(limit: limits.work, checkpoint: checkpoint), nodeLimit: limits.nodes)
        if !slots.isEmpty {
            try state.load(slots, in: metrics, rightBoundary: rightBoundary)
            let left = leftBoundary && metrics.hasLeftBoundaryProgram ? Item.leftBoundary : state.pending.popLast()
            try state.run(from: left, in: metrics)
        }
        try checkpoint()
        return LigKernResult(nodes: state.nodes, widthSP: state.position, work: state.work.used)
    }

    private enum Origin {
        case source(LigKernSource)
        case pair(Int, Int)
    }

    private struct Glyph {
        let slot: UInt8
        let advance: Int64
        let origin: Int?
        let ligature: Bool
    }

    private enum Item {
        case glyph(Glyph)
        case leftBoundary
        case rightBoundary(UInt8)

        var rightSlot: UInt8? {
            switch self {
            case .glyph(let glyph): return glyph.slot
            case .rightBoundary(let slot): return slot
            case .leftBoundary: return nil
            }
        }

        var left: LigKernLeft? {
            switch self {
            case .glyph(let glyph): return .glyph(glyph.slot)
            case .leftBoundary: return .boundary
            case .rightBoundary: return nil
            }
        }

        var origin: Int? {
            if case .glyph(let glyph) = self { return glyph.origin }
            return nil
        }
    }

    private struct ShapeState {
        var work: LigKernWork
        let nodeLimit: Int
        var pending: [Item] = []
        var origins: [Origin] = []
        var nodes: [LigKernNode] = []
        var position: Int64 = 0
        var pendingHits: LigKernBoundaryHits = []

        mutating func load<M: LigKernMetrics>(_ slots: [UInt8], in metrics: M, rightBoundary: Bool) throws {
            if rightBoundary, let slot = metrics.rightBoundarySlot { pending.append(.rightBoundary(slot)) }
            for index in slots.indices.reversed() {
                try work.step()
                let slot = slots[index]
                guard let advance = try metrics.advance(of: slot) else { throw LigKernError.missingSlot(slot) }
                let origin = origins.count
                origins.append(.source(LigKernSource(index: index, slot: slot)))
                pending.append(.glyph(Glyph(slot: slot, advance: advance, origin: origin, ligature: false)))
            }
        }

        mutating func run<M: LigKernMetrics>(from first: Item?, in metrics: M) throws {
            var current = first
            while let left = current {
                try work.step()
                guard let lookupLeft = left.left, let right = pending.last, let slot = right.rightSlot,
                      let action = try metrics.action(after: lookupLeft, before: slot, work: &work) else {
                    try emit(left)
                    current = pending.popLast()
                    continue
                }
                switch action {
                case .kern(let amount):
                    try emit(left)
                    try append(.kern(amount), advance: amount)
                    current = pending.popLast()
                case .ligature(let raw, let replacement):
                    // TeX interprets every other ligature byte as a
                    // simple replacement. pairAction exposes the raw byte.
                    let opcode: UInt8
                    switch raw {
                    case 1, 2, 3, 5, 6, 7, 11: opcode = raw
                    default: opcode = 0
                    }
                    if case .leftBoundary = left { pendingHits.insert(.left) }
                    if case .rightBoundary = right { pendingHits.insert(.right) }
                    // The low bits retain operands, the high bits pass
                    // that many output items before the next lookup.
                    let keepLeft = opcode & 2 != 0
                    let keepRight = opcode & 1 != 0
                    let pass = Int(opcode >> 2)
                    if pass == 0, (keepLeft && replacement == slot) ||
                        (keepRight && !keepLeft && left.rightSlot == replacement) {
                        throw LigKernError.nonProgressingLigature
                    }
                    guard let advance = try metrics.advance(of: replacement) else { throw LigKernError.missingSlot(replacement) }
                    let origin = combine(keepLeft ? nil : left.origin, keepRight ? nil : right.origin)
                    let new = Item.glyph(Glyph(slot: replacement, advance: advance, origin: origin, ligature: true))
                    if !keepRight { pending.removeLast() }
                    if keepLeft { pending.append(new) } else { current = new }
                    for _ in 0..<pass {
                        if let item = current { try emit(item) }
                        current = pending.popLast()
                    }
                }
            }
        }

        private mutating func combine(_ left: Int?, _ right: Int?) -> Int? {
            guard let left, let right else { return left ?? right }
            let result = origins.count
            origins.append(.pair(left, right))
            return result
        }

        private mutating func emit(_ item: Item) throws {
            guard case .glyph(let glyph) = item else { return }
            var source: [LigKernSource] = []
            if let origin = glyph.origin {
                // Only consumed operands donate their source components.
                // References form a linear-size arena; no array is copied
                // at each step of a long chain, and this walk is iterative.
                var remaining = [origin]
                while let next = remaining.popLast() {
                    try work.step()
                    switch origins[next] {
                    case .source(let value): source.append(value)
                    case .pair(let left, let right): remaining.append(right); remaining.append(left)
                    }
                }
            }
            // A retained boundary may participate in several instructions.
            // The first ligature takes the left mark. On the right, wait
            // until no real slot (including an insertion) is pending.
            var hits: LigKernBoundaryHits = []
            if glyph.ligature {
                if pendingHits.remove(.left) != nil { hits.insert(.left) }
                if pending.last?.left == nil, pendingHits.remove(.right) != nil { hits.insert(.right) }
            }
            try append(.glyph(LigKernGlyph(slot: glyph.slot, xSP: position, advanceSP: glyph.advance,
                                           ligature: glyph.ligature, boundaryHits: hits,
                                           source: source)), advance: glyph.advance)
        }

        private mutating func append(_ node: LigKernNode, advance: Int64) throws {
            try work.step()
            guard nodes.count < nodeLimit else { throw LigKernError.nodeLimit }
            let (end, overflow) = position.addingReportingOverflow(advance)
            guard !overflow else { throw LigKernError.numericOverflow }
            nodes.append(node)
            position = end
        }
    }
}
