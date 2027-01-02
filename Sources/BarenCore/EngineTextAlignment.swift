import BarenParagraph

private struct AlignmentColumn {
    var before: [TeXToken] = []
    var after: [TeXToken] = []
    var followingGlue = TeXGlue()
}

private struct AlignmentPreamble {
    var columns: [AlignmentColumn] = []
    var repeatFrom: Int?
    let leadingGlue: TeXGlue

    func column(_ index: Int) -> AlignmentColumn? {
        if index < columns.count { return columns[index] }
        guard let repeatFrom else { return nil }
        return columns[repeatFrom + (index - repeatFrom) % (columns.count - repeatFrom)]
    }
}

private struct AlignmentCell {
    let box: StoredHorizontalBox
    let column: Int
    let span: Int
}

private enum AlignmentMaterial {
    case row([AlignmentCell])
    case vertical(PackedVerticalNode)
}

// The input stack reaches the entry only after the template prefix has been
// read. A math scanner or an hbox argument can still be open at this point.
// Its following template must enter that same scanner at the row/column mark.
final class PrimitiveAlignmentEntry {
    var after: [TeXToken]
    var continuesSpan = false
    let replaysTerminator: Bool
    var identifier: UInt32 = 0
    var cellGroupDepth: Int?
    var arrayMathShiftFinished = false
    var group = 0, scan = 0, stream = 0, braces = 0
    var active = false
    var moreColumns: Bool?
    init(after: [TeXToken], replaysTerminator: Bool = false) {
        self.after = after
        self.replaysTerminator = replaysTerminator
    }

    func begin(group: Int, scan: Int, stream: Int) {
        self.group = group
        self.scan = scan
        self.stream = stream
        braces = 0
        moreColumns = nil
        arrayMathShiftFinished = false
        active = true
    }
}

extension EngineJob {
    // Alignment tabs depend on brace nesting, not on math shifts. multline
    // closes the last row's math shift before its template supplies the tag.
    var alignmentGroupDepth: Int {
        groups.reduce(0) { $0 + ([.mathShift, .mathLeft, .semiSimple].contains($1.kind) ? 0 : 1) }
    }

    // A nested input stream cannot switch a template on the suspended
    // stream or change its brace depth. Recheck at each frame boundary.
    var alignmentAllowsBatchRead: Bool {
        guard let entry = primitiveAlignmentEntry else { return true }
        return !entry.active || inputContext.streamDepth != entry.stream
    }

    func switchAlignmentTemplate(_ token: inout TeXToken, entry: PrimitiveAlignmentEntry, startingArgument: Bool = false) throws -> Bool {
        guard !token.alignmentEnd, entry.active, inputContext.streamDepth == entry.stream else { return false }
        if !entry.replaysTerminator {
            // TeX's alignment state follows explicit input braces, including
            // braces consumed by scanners. Implicit bgroup/egroup meanings
            // open groups without changing that state. A template may peek
            // into its entry before it finishes opening its implicit boxes.
            token.alignmentRead = entry.identifier
            if token.symbol.category == 1 { entry.braces += 1; return false }
            if token.symbol.category == 2 {
                // A row-ending macro may peek at the closing brace before
                // backing it up and supplying cr. Reject an unmatched brace
                // if executed, not while it is scanner lookahead.
                entry.braces -= 1
                return false
            }
            let name = primitiveName(token)
            let nextColumn = mathSymbol(token).category == 4
            guard nextColumn || name == "cr" || name == "crcr" || name == "span" else { return false }
            guard entry.braces == 0 else { return false }
            entry.continuesSpan = name == "span"
            entry.moreColumns = nextColumn
            entry.active = false
            var end = controlToken("egroup")
            end.alignmentEnd = true
            end.alignmentRead = entry.identifier
            try push(entry.after + [end])
            return true
        }
        let scanningCell = restrictedScanDepth == entry.scan
        // An undelimited argument can read the first token of the template.
        // Grouped argument bodies still use their own brace scanner.
        guard scanningCell || (entry.replaysTerminator && startingArgument) else { return false }
        // Inside a macro argument braces are collected, not executed. In
        // normal execution brace-created groups distinguish the entry from
        // nested boxes and braced math. A math shift is a separate boundary.
        if scanningCell, entry.scan > 0 {
            if token.symbol.category == 1 { entry.braces += 1; return false }
            if token.symbol.category == 2 {
                guard entry.braces > 0 else { throw fail("Missing row terminator in halign") }
                entry.braces -= 1
                return false
            }
        }
        let name = primitiveName(token)
        let nextColumn = (entry.replaysTerminator ? mathSymbol(token) : token.symbol).category == 4
        // The compact array scanner supplies the same closing math shift as
        // the kernel template, then consumes its own row/column marker. In
        // particular a macro's futurelet must see "$", not the input "&".
        let rowEnd = name == "cr" || (!entry.replaysTerminator && (name == "span" || name == "crcr"))
        guard nextColumn || rowEnd else { return false }
        guard alignmentGroupDepth == entry.group, entry.braces == 0 else { return false }
        if name == "span" { throw fail("Spanning entries in primitive halign are unsupported") }
        entry.moreColumns = nextColumn
        entry.active = false
        try push(entry.after + (entry.replaysTerminator ? [token] : [controlToken("egroup")]))
        return true
    }
}

extension EngineJob {
    // TeX measures entries at their natural width, then stretches each
    // template's glue inside the widest entry in the same column. Only the
    // inter-column tabskip glues adjust to the requested alignment width.
    func horizontalAlignment(at source: SourcePoint) throws -> [PackedVerticalNode] {
        // A nested alignment owns a separate align_state. Its preamble and
        // first entry must not change the suspended enclosing entry's count.
        let enclosingAlignment = primitiveAlignmentEntry
        primitiveAlignmentEntry = nil
        defer { primitiveAlignmentEntry = enclosingAlignment }
        // The scan records noalign changes for replay after column widths are
        // known. Do not leave its final depth installed before the caller
        // appends the first measured row to the real vertical list.
        let verticalLevel = verticalBoxLevels.indices.last
        let previousDepth = verticalLevel.map { verticalBoxLevels[$0].previousDepth }
        // The alignment inherits the enclosing depth, but starts a new
        // vertical list with no previous paragraph. All noalign groups
        // share its line count. The enclosing count survives fin_align.
        let previousLines = verticalLevel.map { verticalBoxLevels[$0].previousParagraphLines }
        if let verticalLevel { verticalBoxLevels[verticalLevel].previousParagraphLines = 0 }
        defer {
            if let verticalLevel, let previousDepth, let previousLines {
                verticalBoxLevels[verticalLevel].previousDepth = previousDepth
                verticalBoxLevels[verticalLevel].previousParagraphLines = previousLines
            }
        }
        let extent = try scanBoxExtent()
        let open = try expandedOperand("opening brace of halign")
        guard open.symbol.category == 1 || primitiveName(open) == "bgroup" else { throw fail("Expected opening brace of halign") }
        guard saved.count < 510 else { throw fail("Alignment group nesting limit exceeded") }
        beginGroup(.alignment, semi: false)
        let preamble = try readAlignmentPreamble()
        var measuredWidths: [Int64?] = [], material: [AlignmentMaterial] = []
        var spans: [(column: Int, count: Int, width: Int64)] = []
        var cellCount = 0, cellLimit = 65_536
        while true {
            // The first entry's group is active while TeX expands
            // everycr and looks for noalign. A name created by csname
            // here lives through this entry, including any spans.
            beginGroup(.alignment, semi: false)
            if let hook = state.tokenLists[Self.everyCRRegister] { try push(hook) }
            var first = try alignmentRowStart()
            while primitiveName(first) == "noalign" {
                let nodes = try readBetweenAlignmentRows(limit: 8192 - material.count, inEntry: true)
                material += nodes.map(AlignmentMaterial.vertical)
                first = try alignmentRowStart()
            }
            if first.symbol.category == 2 || primitiveName(first) == "egroup" {
                try endGroup(semi: false)
                break
            }
            var cells: [AlignmentCell] = []
            var column = 0
            while true {
                let reachedLimit = cellCount >= cellLimit || material.count >= 8192
                guard !reachedLimit, preamble.column(column) != nil else {
                    // Keep the diagnostic at the next entry, including
                    // an error from expanding its first token. A rejected
                    // cell never starts a new group or horizontal list.
                    if column > 0 { _ = try peekNextAlignmentEntry(.rejected) }
                    throw fail(reachedLimit ? "Alignment material limit exceeded" : "Extra alignment tab in halign")
                }
                let (box, nextCell, span) = try readAlignmentCell(rowStart: column == 0 ? first : nil, column: column, preamble: preamble, at: source)
                // A very wide row retains all its unset boxes and the
                // placeholders for spans at once. Count every slot. Keep
                // the original budget for tables supported before 1.1.
                if column + span > 256 { cellLimit = 8192 }
                guard span <= cellLimit - cellCount else { throw fail("Alignment material limit exceeded") }
                while measuredWidths.count < column + span { measuredWidths.append(nil) }
                if span == 1 { measuredWidths[column] = max(measuredWidths[column] ?? box.width, box.width) }
                else { spans.append((column, span, box.width)) }
                cells.append(AlignmentCell(box: box, column: column, span: span))
                column += span
                cellCount += span
                if !nextCell { break }
            }
            // The row's interline glue is fixed at fin_row, before later
            // noalign or global assignments can change baselineskip. Preserve
            // that glue instead of rebuilding every row with the last value.
            if let level = verticalBoxLevels.indices.last {
                let previous = verticalBoxLevels[level].previousDepth
                let height = max(0, cells.map { $0.box.height }.max() ?? 0)
                if let spacing = interlineGlue(after: previous, before: height) {
                    material.append(.vertical(.glue(spacing)))
                }
                material.append(.vertical(.previousDepth(InterlineGap.ignoredDepth)))
                verticalBoxLevels[level].previousDepth = max(0, cells.map { $0.box.depth }.max() ?? 0)
            }
            material.append(.row(cells))
        }
        try endGroup(semi: false)

        var skips = [preamble.leadingGlue] + measuredWidths.indices.compactMap { preamble.column($0)?.followingGlue }
        var widths: [Int64] = []
        // A spanning entry constrains its last column after the earlier
        // columns and their natural tabskips have acquired their widths.
        // A column with no entry or ending span has zero width and no
        // following tabskip, as in TeX's unset-preamble resolution.
        // A short row can share the preamble of a much wider row. Visit
        // each span only at its end. The sum of all span lengths is
        // bounded by the material limit, even with repeated templates.
        let ending = Dictionary(grouping: spans) { $0.column + $0.count - 1 }
        for column in measuredWidths.indices {
            var width = measuredWidths[column]
            for span in ending[column] ?? [] {
                let preceding = (span.column..<column).reduce(Int64(0)) { $0 + widths[$1] + skips[$1 + 1].widthSP }
                let required = span.width - preceding
                width = max(width ?? required, required)
            }
            if width == nil { skips[column + 1] = TeXGlue() }
            let resolved = width ?? 0
            guard abs(resolved) <= 1_073_741_823 else { throw fail("Alignment column exceeds the TeX dimension range") }
            widths.append(resolved)
        }
        let natural = widths.reduce(0,+) + skips.reduce(0) { $0 + $1.widthSP }
        let target: Int64
        switch extent {
        case .natural: target = natural
        case .to(let width): target = width
        case .spread(let extra): target = natural + extra
        }
        guard abs(natural) <= 1_073_741_823, abs(target) <= 1_073_741_823 else { throw fail("Alignment exceeds the TeX dimension range") }
        var elasticity = LineElasticity()
        for skip in skips { elasticity.add(skip) }
        // Every row starts with the same setting and fresh rounding state.
        let setting = LineGlueAdjustment(shortfallSP: target - natural, elasticity: elasticity)
        // When TeX sets an entry spanning several slots it rounds each
        // internal tabskip separately. The enclosing row accumulates
        // its own rounding across all skips, including the leading one.
        let spanSkips = try skips.map { try setting.widthInsideSpan(of: $0) }
        var rowSkips: [Int64] = []
        return try material.map { item in
            switch item {
            case let .vertical(.rule(width, height, depth, point)):
                // A running rule spans this alignment's packed measure, not
                // the surrounding display or the containing vertical box.
                return .rule(width: width ?? target, height: height, depth: depth, point: point)
            case .vertical(.box(var box)):
                box.isBetweenAlignmentRows = true
                return .box(box)
            case .vertical(let node): return node
            case .row(let cells):
                let rowHeight = max(0, cells.map { $0.box.height }.max() ?? 0)
                let rowDepth = max(0, cells.map { $0.box.depth }.max() ?? 0)
                emit(.beginBoxMeasurement(source))
                emit(.beginHorizontalBox(.to(target), leader: false, source))
                emit(.alignmentGlueSetting(setting))
                emit(.horizontalGlue(skips[0], source))
                for cell in cells {
                    let i = cell.column
                    let last = i + cell.span - 1
                    let entries = (i...last).reduce(Int64(0)) { $0 + widths[$1] }
                    var measure = (i..<last).reduce(entries) { $0 + spanSkips[$1 + 1] }
                    if abs(measure) > 1_073_741_823 {
                        // Independent rounding can put a previously valid
                        // span just outside the dimension range. Preserve
                        // the 1.x width only for that out-of-range span.
                        if rowSkips.isEmpty {
                            var row = setting
                            rowSkips = try skips.map { try row.width(of: $0) }
                        }
                        measure = (i..<last).reduce(entries) { $0 + rowSkips[$1 + 1] }
                    }
                    guard abs(measure) <= 1_073_741_823 else { throw fail("Alignment span exceeds the TeX dimension range") }
                    var packed = cell.box
                    if packed.width != measure {
                        emit(.beginBoxMeasurement(source))
                        emit(.beginHorizontalBox(.to(measure), leader: false, source))
                        emit(.unpackHorizontalBox(cell.box.material, writes: [:], source))
                        emit(.endHorizontalBox(nil))
                        packed = try finishAlignmentBox()
                    }
                    // TeX turns each unset entry into a box with the whole
                    // row's vertical dimensions. Running rules use those
                    // dimensions, even when this particular cell is shorter.
                    packed.width = widths[i]
                    packed.height = rowHeight
                    packed.depth = rowDepth
                    try appendStoredBox(packed, at: source)
                    emit(.horizontalGlue(skips[i + 1], source))
                    if cell.span > 1 {
                        // TeX retains the first column's box width while its
                        // material is set to the whole span. Empty following
                        // column boxes preserve the ordinary row node list.
                        for column in (i + 1)...last {
                            let empty = StoredHorizontalBox(id: allocateBoxID(), material: -1, writes: [],
                                                            width: widths[column], height: 0, depth: 0)
                            try appendStoredBox(empty, at: source)
                            emit(.horizontalGlue(skips[column + 1], source))
                        }
                    }
                }
                emit(.endHorizontalBox(nil))
                return .box(try finishAlignmentBox())
            }
        }
    }

    // e-TeX's get_x_or_protected peeks for omit/noalign before inserting
    // a template. A protected command such as array's row terminator must
    // expand inside the cell, with its brace scanner already active.
    private func alignmentPeek(_ description: String) throws -> TeXToken {
        while let token = try raw() {
            if case .macro(let macro)? = getMeaning(token), macro.isProtected { return token }
            if try expandOne(token, deferBranchAt: dimensionBranchDepth) { continue }
            if !isScannedSpace(token) { return token }
        }
        throw fail("Expected " + description)
    }

    private func peekNextAlignmentEntry(_ kind: AlignmentEntryLookahead) throws -> TeXToken {
        let previous = alignmentEntryLookahead
        alignmentEntryLookahead = kind
        defer { alignmentEntryLookahead = previous }
        return try alignmentPeek("next alignment entry")
    }

    private func alignmentRowStart() throws -> TeXToken {
        while true {
            let token = try alignmentPeek("alignment row or end")
            let name = primitiveName(token)
            if name == "crcr" { continue }
            // The original LaTeX end macro expands the environment's closing
            // tokens before TeX decides whether another alignment row starts.
            // Our environment dispatcher must expose that same token stream.
            if name == "end" { try execute(token); continue }
            return token
        }
    }

    private func readAlignmentPreamble() throws -> AlignmentPreamble {
        var preamble = AlignmentPreamble(leadingGlue: glue(.parameter("tabskip")))
        var column = AlignmentColumn(), parameter = false
        var length = 0
        while true {
            var token = try take("alignment preamble")
            while primitiveName(token) == "span" {
                token = try take("expanded alignment preamble")
                if try expandOne(token) { token = try take("expanded alignment preamble") }
            }
            let name = primitiveName(token)
            if name == "tabskip" {
                try scanOptionalEquals()
                let value = try readGlue()
                storePreambleTabSkip(value)
            } else if name == "cr" || name == "crcr" || token.symbol.category == 4 {
                if !parameter && column.before.isEmpty && token.symbol.category == 4 && preamble.repeatFrom == nil {
                    preamble.repeatFrom = preamble.columns.count
                    continue
                }
                guard parameter else { throw fail("Missing parameter in alignment template") }
                column.followingGlue = glue(.parameter("tabskip"))
                preamble.columns.append(column)
                if name == "cr" || name == "crcr" { return preamble }
                column = AlignmentColumn()
                parameter = false
            } else if mathSymbol(token).category == 6 {
                guard !parameter else { throw fail("Multiple parameters in an alignment template") }
                parameter = true
            } else if parameter { column.after.append(token) }
            else if !column.before.isEmpty || token.symbol.category != 10 { column.before.append(token) }
            length += 1
            guard length <= 16_384 else { throw fail("Alignment template is too long") }
        }
    }

    private func readAlignmentCell(rowStart: TeXToken?, column: Int, preamble: AlignmentPreamble,
                                   at source: SourcePoint) throws -> (StoredHorizontalBox, Bool, Int) {
        guard let template = preamble.column(column) else { throw fail("Extra alignment tab in halign") }
        // The first token of a row was expanded in vertical mode.
        // After an ampersand TeX starts a fresh horizontal list before
        // expanding the next token for omit. A span keeps its own list.
        emit(.beginBoxMeasurement(source))
        if rowStart == nil {
            try beginHorizontalBox(width: .natural, leader: nil, kind: .alignment, at: source)
        } else {
            startHorizontalBoxList(width: .natural, leader: nil, at: source)
        }
        let first = try rowStart ?? peekNextAlignmentEntry(.fresh)
        // Preserve the fallback location of the implicit opening brace
        // until the cell or its template supplies another token.
        point = source
        let omitted = primitiveName(first) == "omit"
        if let hook = state.tokenLists[Self.everyHBoxRegister] { try push(hook) }
        let depth = saved.count
        let outer = primitiveAlignmentEntry
        let entry = PrimitiveAlignmentEntry(after: omitted ? [] : template.after)
        entry.cellGroupDepth = depth
        guard nextAlignmentIdentifier < UInt32.max else { throw fail("Alignment entry limit exceeded") }
        entry.identifier = nextAlignmentIdentifier
        nextAlignmentIdentifier += 1
        primitiveAlignmentEntry = entry
        defer { primitiveAlignmentEntry = outer }
        if !omitted { try push([first]) }
        let boundary = TeXFrame([])
        boundary.startsAlignmentEntry = true
        frames.append(boundary)
        if !omitted { try push(template.before) }
        var span = 1
        while saved.count >= depth {
            // This loop executes cell and template tokens. Argument reads and
            // lookahead still use the restricted scanner for private continuations.
            let token = try take("end of alignment cell", ordinaryExecution: true)
            if token.alignmentEnd, entry.continuesSpan {
                guard assignmentPrefixes.isEmpty else {
                    throw fail("Invalid assignment prefix at end of alignment entry")
                }
                guard token.alignmentRead == entry.identifier, !entry.active,
                      saved.count == depth, groups.last?.kind == .alignment else {
                    throw fail("Unclosed group at end of alignment entry")
                }
                guard span < 256 else { throw fail("Alignment span exceeds 256 columns") }
                guard let nextTemplate = preamble.column(column + span) else { throw fail("Extra alignment tab in halign") }
                let first = try alignmentPeek("next spanned alignment entry")
                let omitted = primitiveName(first) == "omit"
                span += 1
                entry.continuesSpan = false
                entry.after = omitted ? [] : nextTemplate.after
                if !omitted { try push([first]) }
                let boundary = TeXFrame([])
                boundary.startsAlignmentEntry = true
                frames.append(boundary)
                if !omitted { try push(nextTemplate.before) }
                continue
            }
            // As in the outer text scanner, a character definition starts
            // its own source range. In particular an escaped character
            // must not inherit the preceding number's source column.
            if !pending.isEmpty, case .characterConstant? = getMeaning(token) { flushText() }
            if try !expandOne(token) { try execute(token) }
        }
        guard let nextCell = entry.moreColumns else { throw fail("Missing row terminator in halign") }
        guard entry.cellGroupDepth == nil else { throw fail("Alignment template end was not executed") }
        return (try finishAlignmentBox(), nextCell, span)
    }

    func readBetweenAlignmentRows(limit: Int = 8192, inEntry: Bool = false) throws -> [PackedVerticalNode] {
        var material: [PackedVerticalNode] = []
        let brace = try expandedOperand("opening brace of noalign")
        guard brace.symbol.category == 1 || primitiveName(brace) == "bgroup" else { throw fail("Expected a noalign group") }
        // The compact tabular reader does not own a primitive entry.
        if !inEntry { beginGroup(.alignment, semi: false) }
        beginGroup(.noAlign, semi: false)
        let groupDepth = saved.count
        while true {
            let token = try expandedOperand("end of noalign")
            let name = primitiveName(token) ?? ""
            if saved.count == groupDepth, token.symbol.category == 2 || name == "egroup" { break }
            if token.symbol.category == 1 || token.symbol.category == 2 || ["begingroup", "endgroup", "bgroup", "egroup"].contains(name) {
                try execute(token)
                continue
            }
            switch primitiveName(token) {
            case "prevdepth":
                material.append(.previousDepth(try assignInnerPreviousDepth()))
            case "vskip": material.append(.glue(try readGlue()))
            case "kern": material.append(.kern(try readDimension()))
            case "penalty": material.append(.penalty(Int64(try integer())))
            case "hbox", "vbox", "vtop", "box", "copy", "vsplit", "lastbox":
                if let box = try boxOperand(token) {
                    if let level = verticalBoxLevels.indices.last {
                        let previous = verticalBoxLevels[level].previousDepth
                        if let spacing = interlineGlue(after: previous, before: box.height) {
                            material.append(.glue(spacing))
                        }
                        material.append(.previousDepth(InterlineGap.ignoredDepth))
                        verticalBoxLevels[level].previousDepth = box.depth
                    }
                    material.append(.box(box))
                }
            case "hrule":
                material.append(try readHorizontalRule(at: token.point))
                if !verticalBoxLevels.isEmpty { verticalBoxLevels[verticalBoxLevels.count - 1].previousDepth = InterlineGap.ignoredDepth }
            case "relax": break
            case let name? where assignmentCommand(name).usesDispatcher(in: .betweenRows) ||
                ["afterassignment", "aftergroup", "typeout", "message", "immediate", "write"].contains(name):
                try execute(token)
            default:
                switch getMeaning(token) {
                case .countRegister?, .dimensionRegister?, .skipRegister?, .muSkipRegister?, .tokenRegister?:
                    try execute(token)
                default: throw EngineDiagnostic(point: token.point, reason: "Unsupported material between alignment rows: " + token.symbol.notation)
                }
            }
            guard material.count < limit else { throw fail("Alignment material limit exceeded") }
        }
        try endGroup(semi: false)
        if !inEntry { try endGroup(semi: false) }
        return material
    }

    private func finishAlignmentBox() throws -> StoredHorizontalBox {
        let id = allocateBoxID()
        emit(.storeMeasuredBox(id))
        try advanceLayoutProbe()
        guard let box = pageProbe?.measuredBox else { throw fail("Missing alignment cell") }
        return StoredHorizontalBox(id: id, mathDirection: innerMathList != nil, material: id, writes: pageProbe?.measuredWrites ?? [],
                                   width: box.width, height: box.height, depth: box.depth)
    }
}

// Alignment rows retain their own vertical nodes. In particular, the penalty
// emitted by row-break macros and every delayed label write must
// travel with the row that ultimately ships, rather than a single tall vbox.
extension EngineJob {
    func appendDisplayAlignment(_ nodes: [PackedVerticalNode], width: Int64, at point: SourcePoint) throws {
        for node in nodes {
            switch node {
            case .box(let row): try appendStoredBox(row, at: point)
            case .glue(let glue, let leader): emit(.verticalSkip(glue, leader: leader))
            case .kern(let amount): emit(.verticalKern(amount))
            case .penalty(let value): emit(.penalty(value, point))
            case .previousDepth(let depth): emit(.setPreviousDepth(depth, point))
            case .mark(let mark, let source): emit(.primitiveMark(mark, source))
            case let .deferredIO(id, savesPosition, source):
                try appendStoredVerticalOperation(id, savesPosition: savesPosition, at: source)
            case let .color(instruction, source): emit(.colorSpecial(instruction, source))
            case .destination(_, let source, _): throw fail("A destination in a display alignment is unsupported", at: source)
            case .positionedSpecial(let value, let source): emit(.positionedSpecial(value, source))
            case .pageSpecial(let value): emit(value.event)
            case .pgfDeclaration(let special): emit(.pgfSpecial(special, special.source))
            case let .rule(ruleWidth, height, depth, source):
                let id = allocateBoxID()
                emit(.beginBoxMeasurement(source))
                emit(.inlineRule(width: ruleWidth ?? width, height: height + depth, raise: -depth, source))
                emit(.storeMeasuredBox(id))
                let rule = StoredHorizontalBox(id: id, material: id, writes: [], width: ruleWidth ?? width, height: height, depth: depth)
                emit(.setPreviousDepth(InterlineGap.ignoredDepth, source))
                try appendStoredBox(rule, at: source)
                emit(.setPreviousDepth(InterlineGap.ignoredDepth, source))
            }
        }
    }
}
