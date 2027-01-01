// LaTeX-derived definitions are adapted for Baren and remain under LPPL-1.3c-or-later.
// See Notices/LaTeX-command-format.md for original sources, changes, and maintenance.
extension EngineJob {
    func centerParagraphs() throws {
        // The class may give \@flushglue finite stretch just while
        // centering, then restore it before the paragraph is broken.
        // Use the live assignments, including the two independent scans.
        try push(["let", "\\", "@centercr", "rightskip", "@flushglue",
                  "leftskip", "@flushglue", "finalhyphendemerits", "z@",
                  "parindent", "z@", "parfillskip", "z@skip"].map(controlToken))
    }

    // Run the same LaTeX list code in the outer vertical list and a packed
    // box. In particular, \item installs its own everypar, and \endtrivlist
    // arranges for the next \par or paragraph start to end the continuation.
    func expandCenterList(_ name: String) throws {
        if name == "center" {
            try push([controlToken("trivlist"), controlToken("centering"),
                      controlToken("item"), controlToken("relax")])
        } else {
            try push([controlToken("endtrivlist")])
        }
    }

    func outerCenterBoundary(_ name: String) throws {
        if pageProfileActive, !usesBuiltinDocumentClass {
            guard !inRestrictedHorizontalBox, tabularCellDepth == nil else {
                throw fail("A center environment in restricted horizontal mode is unsupported")
            }
            // Verify this before the list inserts any penalty or skip. A
            // source suffix retained by a custom output cannot be reordered.
            try advanceLayoutProbe()
            guard pageProbe?.hasPendingNativeSourceContributions != true else {
                throw fail("This vertical operation with pending native source contributions is unsupported")
            }
            try expandCenterList(name)
        } else if name == "center" {
            let atTop = sameMeaning(controlToken("if@minipage"), controlToken("iftrue"))
            emit(.beginCenter(top: glue(.numbered(31)), extra: glue(.numbered(32)), atTop: atTop))
            try centerParagraphs()
        } else {
            emit(.endCenter)
        }
    }

    enum TabularBoundary { case column, row(Int64?), table }

    func beginTabular(at point: SourcePoint) throws {
        guard tabularCellDepth == nil else { throw fail("Nested tabular is unsupported") }
        // The kernel's outer box scopes alignment settings even when users
        // call the paired commands directly, outside an environment.
        try openTabularGroup()
        let alignment = try readMathArrayFormat(columnSeparationParameter: "tabcolsep")
        let axis: Int64
        if alignment.verticalAlignment == "c" {
            // The alignment adapter does not execute the family program.
            try checkOmittedBodyFontHelpers(["pickup@font", "define@newfont"])
            // The outer math shift selects family 2 at the requested math
            // size. Its axis can differ from one quarter of the text size.
            let math = MathLayout(baseSize: state.dimensions["fontsize", default: 655360],
                                  metrics: try selectedTextFont().metrics,
                                  parameters: try currentMathFontParameters(settingFamilies: true))
            axis = try math.tabularAxis()
        } else { axis = 0 }
        emit(.beginTextTabular(TextTabularFormat(alignment: alignment, axis: axis), point))
        pendingLineCounts.append((verticalBoxLevels.count, 0))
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
            pendingLineCounts.removeLast()
            try endGroup(semi: true)
        }
    }
}
