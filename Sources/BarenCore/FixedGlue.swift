// These eight primitives supply their own glue. Resolve the primitive
// first, so a name saved with \let keeps its axis and stretch order.
enum FixedGlue: String, CaseIterable {
    case hfil, hfill, hfilneg, hss
    case vfil, vfill, vfilneg, vss

    static let names = Set(allCases.map(\.rawValue))

    enum Axis { case horizontal, vertical }

    var axis: Axis {
        switch self {
        case .hfil, .hfill, .hfilneg, .hss: return .horizontal
        case .vfil, .vfill, .vfilneg, .vss: return .vertical
        }
    }

    var value: TeXGlue {
        switch self {
        case .hfil, .vfil: return TeXGlue(stretch: .init(amountSP: 65_536, order: 1))
        case .hfill, .vfill: return TeXGlue(stretch: .init(amountSP: 65_536, order: 2))
        case .hfilneg, .vfilneg: return TeXGlue(stretch: .init(amountSP: -65_536, order: 1))
        case .hss, .vss:
            let fil = TeXGluePart(amountSP: 65_536, order: 1)
            return TeXGlue(stretch: fil, shrink: fil)
        }
    }

    init?(_ name: String?, along axis: Axis) {
        guard let name, let command = Self(rawValue: name), command.axis == axis else { return nil }
        self = command
    }
}

extension EngineJob {
    func appendVerticalSkip(_ glue: TeXGlue, leader: VerticalLeader? = nil, at point: SourcePoint) throws {
        if try !queueExplicitOutputNode(.glue(glue, leader: leader), at: point) {
            emit(.verticalSkip(glue, leader: leader))
        }
    }

    func scanLeaderGlue(_ axis: FixedGlue.Axis) throws -> TeXGlue {
        let token = try expandedNonRelaxOperand(axis == .horizontal ? "horizontal leader glue" : "vertical leader glue")
        let name = primitiveName(token)
        if name == (axis == .horizontal ? "hskip" : "vskip") { return try readGlue() }
        if let command = FixedGlue(name, along: axis) { return command.value }
        switch axis {
        case .horizontal: throw EngineDiagnostic(point: token.point, reason: "Expected horizontal glue after a leader box")
        case .vertical: throw fail("Vertical leaders require vertical glue", at: token.point)
        }
    }
}
