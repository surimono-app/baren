// The three lists are read in restricted horizontal mode, even when the
// command occurs between math shifts. A nil reference denotes a truly empty
// list. A zero-width kern or an empty hbox is still a node.
package final class DiscretionaryLists: Equatable, Sendable {
    static let empty = DiscretionaryLists(before: nil, after: nil, replacement: nil)
    let before, after, replacement: Int?
    let appendsDisplacement: Bool
    init(before: Int?, after: Int?, replacement: Int?, appendsDisplacement: Bool = false) {
        self.appendsDisplacement = appendsDisplacement
        self.before = before
        self.after = after
        self.replacement = replacement
    }

    package static func == (lhs: DiscretionaryLists, rhs: DiscretionaryLists) -> Bool {
        lhs.before == rhs.before && lhs.after == rhs.after && lhs.replacement == rhs.replacement && lhs.appendsDisplacement == rhs.appendsDisplacement
    }
}

extension EngineJob {
    // The primitive escape \- takes its pre-break glyph from the current
    // text font, including inside a formula. The supported NFSS profiles
    // use slot 45 or disable the hyphen character for this font.
    func implicitDiscretionary(at source: SourcePoint) -> DiscretionaryLists {
        guard emittedFontHyphenation[state.font.face, default: true] else {
            return .empty
        }
        let id = allocateBoxID()
        emit(.beginDiscretionaryList(upTeX: engineProfile.isJapanese, source))
        emit(.text("-", source))
        emit(.storeMeasuredBox(id))
        return DiscretionaryLists(before: id, after: nil, replacement: nil)
    }

    func readDiscretionary(at source: SourcePoint) throws -> DiscretionaryLists {
        let math = inMathMode
        inMathMode = false
        defer { inMathMode = math }
        let before = try readDiscretionaryPart(at: source)
        let after = try readDiscretionaryPart(at: source)
        let replacement = try readDiscretionaryPart(at: source, replacement: true)
        if math, replacement != nil {
            throw EngineDiagnostic(point: source, reason: "Illegal math \\discretionary: replacement list must be empty")
        }
        return DiscretionaryLists(before: before, after: after, replacement: replacement, appendsDisplacement: engineProfile.isJapanese)
    }

    private func readDiscretionaryPart(at source: SourcePoint, replacement: Bool = false) throws -> Int? {
        var first = try expandedOperand("opening brace for discretionary list")
        while primitiveName(first) == "relax" { first = try expandedOperand("opening brace for discretionary list") }
        guard first.symbol.category == 1 || primitiveName(first) == "bgroup" else {
            throw EngineDiagnostic(point: first.point, reason: "Expected an opening brace for discretionary list")
        }
        let level = saved.count
        guard level < 512 else { throw fail("Group nesting limit exceeded") }
        beginGroup(.discretionary, semi: false)
        emit(.beginDiscretionaryList(upTeX: engineProfile.isJapanese, source))
        while saved.count > level {
            let token = try take("end of discretionary list")
            if try !expandOne(token) { try execute(token) }
        }
        let id = allocateBoxID()
        emit(.storeMeasuredBox(id))
        try advanceLayoutProbe()
        guard let count = pageProbe?.measuredDiscretionaryNodes else { throw fail("Missing discretionary list") }
        let limit = engineProfile.isJapanese ? 65_535 : 255
        guard !replacement || count <= limit else {
            throw EngineDiagnostic(point: source, reason: "Discretionary replacement list is too long")
        }
        return count == 0 ? nil : id
    }
}
