// The TeX mouth keeps reading the box from its current input stream. In
// particular an opening brace does not tokenize the whole box in advance.
extension EngineJob {
    func scanBoxExtent() throws -> HorizontalBoxWidth {
        if try glueKeyword("to") { return .to(try readDimension()) }
        if try glueKeyword("spread") { return .spread(try readDimension()) }
        return .natural
    }

    func openHorizontalBox(leader: LeaderAlignment? = nil, kind: GroupKind = .hbox, at source: SourcePoint) throws {
        let width = try scanBoxExtent()
        let first = try expandedNonRelaxOperand("opening brace for hbox")
        guard first.symbol.category == 1 || primitiveName(first) == "bgroup" else {
            throw EngineDiagnostic(point: first.point, reason: "Expected an opening brace for hbox")
        }
        guard saved.count < 512 else { throw fail("Group nesting limit exceeded") }
        beginGroup(kind, semi: false)
        horizontalBoxGroups[saved.count] = HorizontalBoxContext(leader: leader)
        emit(.beginHorizontalBox(width, leader: leader != nil, source))
        if let hook = state.tokenLists[Self.everyHBoxRegister] { try push(hook) }
    }
    // TeX scans past both spaces and relax tokens before a leader's
    // box operand and again before the glue following a nonvoid tile.
    // TeX's scan_box and scan_left_brace skip both spaces and relax.
    // This includes the protection token of an ordinary robust command.
    func expandedNonRelaxOperand(_ description: String) throws -> TeXToken {
        var token = try expandedOperand(description)
        while primitiveName(token) == "relax" || actsAsRelaxAfterNoexpand(token) {
            token = try expandedOperand(description)
        }
        return token
    }

    func scanLeaderGlue() throws -> TeXGlue {
        let token = try expandedNonRelaxOperand("horizontal leader glue")
        switch primitiveName(token) {
        case "hskip": return try readGlue()
        case "hfil", "hfilneg":
            return .init(stretch: .init(amountSP: primitiveName(token) == "hfil" ? 65_536 : -65_536, order: 1))
        case "hfill": return .init(stretch: .init(amountSP: 65_536, order: 2))
        case "hss":
            let fil = TeXGluePart(amountSP: 65_536, order: 1)
            return .init(stretch: fil, shrink: fil)
        default: throw EngineDiagnostic(point: token.point, reason: "Expected horizontal glue after a leader box")
        }
    }

    func appendStoredLeader(_ operand: TeXToken, alignment: LeaderAlignment, at source: SourcePoint) throws {
        // A void box leaves the following glue for ordinary processing.
        guard let box = try boxOperand(operand) else { return }
        let glue = try scanLeaderGlue()
        emit(.beginHorizontalBox(.to(box.width), leader: true, source))
        try appendStoredBox(box, at: source)
        emit(.endHorizontalLeader(glue, alignment))
    }

    // The standard dotted contents macro takes its spacing from the math
    // symbol font (family 2), even though the dot itself is a text glyph.
    func contentsMathKern() throws -> Int64 {
        let coefficient = try textArg()
        guard let mu = texDimension(coefficient + "pt"), abs(mu) <= 32767 * 65536 else {
            throw fail("Invalid math spacing in dotted contents entry")
        }
        let size = state.dimensions["fontsize"]!
        // NFSS OML/OMS Computer Modern selects the following design fonts at
        // these sizes. Values are parameter 6 of the original cmsy TFM files.
        let quadrat: UInt32
        switch size {
        case 5 * 65536: quadrat = 0x178e4d
        case 6 * 65536: quadrat = 0x1471c0
        case 7 * 65536: quadrat = 0x12baf2
        case 8 * 65536: quadrat = 0x110010
        case 9 * 65536: quadrat = 0x1071c0
        case (10 * 65536)...: quadrat = 0x100003
        default: throw fail("Unsupported math font size for dotted contents entry")
        }
        guard let quad = TeXFontMetrics.scaleFixWord(quadrat, sizeSP: size) else { throw fail("Invalid contents math size") }
        return (quad / 18) * mu / 65_536
    }

}

public enum HorizontalBoxWidth: Sendable {
    case natural, to(Int64), spread(Int64)
}
