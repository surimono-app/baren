// LaTeX-derived definitions are adapted for Baren and remain under LPPL-1.3c-or-later.
// See Notices/LaTeX-command-format.md for original sources, changes, and maintenance.
extension EngineJob {
    func centerParagraphs() throws {
        if let lineBreak = getMeaning(controlToken("@centercr")) {
            assign(.control("\\"), lineBreak, global: false)
        }
        try setDimension("parindent", 0, global: false)
        let flush = TeXGlue(stretch: TeXGluePart(amountSP: 65536, order: 1))
        storeGlue(.parameter("rightskip"), flush, global: false)
        storeGlue(.parameter("leftskip"), flush, global: false)
        storeGlue(.parameter("parfillskip"), .init(), global: false)
        try writeIntegerParameter("finalhyphendemerits", 0, global: false)
    }

    func beginCenter() throws {
        let atTop = sameMeaning(controlToken("if@minipage"), controlToken("iftrue"))
        emit(.beginCenter(top: glue(.numbered(31)), extra: glue(.numbered(32)),
                          penalty: try centerPenalty("@beginparpenalty"), atTop: atTop))
        try centerParagraphs()
    }

    // Read each end of the list at the time it runs. The class or the
    // contents of the environment may have changed the register locally.
    func centerPenalty(_ name: String) throws -> Int64? {
        guard pageProfileActive, !usesBuiltinDocumentClass else { return nil }
        guard case .countRegister(let index)? = getMeaning(controlToken(name)) else {
            throw fail("Expected a paragraph penalty register at center boundary: " + name)
        }
        return state.counts[index, default: 0]
    }

    enum TabularBoundary { case column, row(Int64?), table }

    func beginTabular(at point: SourcePoint) throws {
        guard tabularCellDepth == nil else { throw fail("Nested tabular is unsupported") }
        // The kernel's outer box scopes alignment settings even when users
        // call the paired commands directly, outside an environment.
        try openTabularGroup()
        let alignment = try readMathArrayFormat(columnSeparationParameter: "tabcolsep")
        let math = MathLayout(baseSize: state.dimensions["fontsize", default: 655360],
                              metrics: try selectedTextFont().metrics, parameters: .init(usesComputerModern: fontProfile == .computerModern))
        let axis = alignment.verticalAlignment == "c" ? math.symbolParameter(.axis, .text) : 0
        emit(.beginTextTabular(TextTabularFormat(alignment: alignment, axis: axis), point))
        for name in ["\\", "tabularnewline"] {
            assign(.control(name), .alias(.control("baren@tabularnewline")), global: false)
        }
        if let empty = getMeaning(controlToken("@empty")) { assign(.control("par"), empty, global: false) }
        state.tokenLists[Self.everyCRRegister] = [] // Kernel \ialign
        try openTabularCell()
    }

    private func openTabularGroup() throws {
        guard saved.count < 512 else { throw fail("Group nesting limit exceeded") }
        beginGroup(.semiSimple, semi: true)
    }

    private func openTabularCell() throws {
        try openTabularGroup()
        tabularCellDepth = saved.count
        tabularCellHasMaterial = false
    }

    func insertBetweenTabularRows(at point: SourcePoint) throws {
        guard tabularCellDepth == saved.count, !tabularCellHasMaterial else {
            throw fail("Misplaced noalign inside a tabular cell")
        }
        let nodes = try readBetweenAlignmentRows().map { node -> TabularInterrowNode in
            switch node {
            case let .rule(width, height, depth, source):
                return .rule(width: width, height: height, depth: depth, at: source)
            case .glue(let glue, nil): return .space(glue.widthSP)
            case .glue: throw fail("Vertical leaders between tabular rows are unsupported")
            case .kern(let amount): return .space(amount)
            case .penalty: return .space(0)
            case .previousDepth: throw fail("Changing previous depth between tabular rows is unsupported")
            case .mark: throw fail("Marks between tabular rows are unsupported")
            case .deferredIO: throw fail("Deferred stream operations between tabular rows are unsupported")
            case .color: throw fail("Color specials between tabular rows are unsupported")
            case .destination: throw fail("Destinations between tabular rows are unsupported")
            case .positionedSpecial(.empty, _): throw fail("Empty specials between tabular rows are unsupported")
            case .positionedSpecial: throw fail("Hyperref positions between tabular rows are unsupported")
            case .pageSpecial: throw fail("Page declarations between tabular rows are unsupported")
            case .pgfDeclaration: throw fail("PGF declarations between tabular rows are unsupported")
            case .box: throw fail("Boxes between tabular rows are unsupported")
            }
        }
        emit(.tabularInterrow(nodes, point))
        // Assignments in the noalign group are not part of the next cell.
        tabularCellHasMaterial = false
    }

    func finishTabularCell(at point: SourcePoint, ending: TabularBoundary) throws {
        guard let depth = tabularCellDepth, saved.count == depth else {
            throw fail("Unbalanced group at tabular cell boundary")
        }
        if engineProfile.isJapanese { synchronizeJapaneseParagraphSettings(force: true) }
        switch ending {
        case .column: emit(.tabularCellBreak(point))
        case .row(let extra): emit(.tabularRowBreak(extra, point))
        case .table:
            // An immediate \crcr at the start of a row creates no row. A
            // non-expandable token such as \relax starts even an empty entry.
            if tabularCellHasMaterial { emit(.tabularRowBreak(nil, point)) }
            emit(.endTabular(point))
        }
        tabularCellDepth = nil
        try endGroup(semi: true)
        switch ending {
        case .column: try openTabularCell()
        case .row: try checkArrayRowHook(); try openTabularCell()
        case .table:
            try checkArrayRowHook()
            try endGroup(semi: true)
        }
    }
}
