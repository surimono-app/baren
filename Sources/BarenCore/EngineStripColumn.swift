enum StripColumnPhase {
    case inactive, collecting, held, awaitingHeading, placed
    var tracksNodes: Bool { self != .inactive }
}

// A strip between paragraphs holds the column at its first penalty and
// takes the empty box at the second. Inside a paragraph or at the top of a
// column only the second one runs output, and transfers the column itself.
enum StripStep {
    case hold, place, holdAndPlace
    var penalty: Int64 { self == .hold ? -10_004 : -10_005 }
}

// How the package left the strip. Little room below it yields an empty
// column, and a strip that does not fit continues on the next page.
enum StripEnding { case placed, crowded, split }

struct StripInput {
    let nodes: [NativeColumnNode]
    let goal, maximumDepth: Int64
    let writes: [Int]
    let destinations: [String]
    let left: StripLeftColumn?
}

struct StripLeftColumn {
    let nodes: [NativeColumnNode]
    let tail: [TeXGlue]
    let ragged: Bool
    let height, maximumDepth, discarded: Int64
    let writes: [Int]
    let destinations: [String]
}

// Keep the actual register live: TeX may inspect the box between the
// strip and the end of the physical sheet. Do not ship an edited copy.
struct StripHandoff {
    struct Box {
        let register, id: Int
        let width, height, depth: Int64

        init(_ register: Int, _ box: StoredHorizontalBox) {
            self.register = register
            id = box.id
            width = box.width
            height = box.height
            depth = box.depth
        }

        func matches(_ box: StoredHorizontalBox?) -> Bool {
            guard let box else { return false }
            return id == box.id && width == box.width && height == box.height && depth == box.depth
        }
    }

    let fullWidth: Box
    let firstColumn: Box?
    var remainder: Box?
}

extension EngineJob {
    func stripRegistersMatch(held: Int, next: Int, transferring: Bool) -> Bool {
        if transferring {
            guard state.boxes[held] == nil, state.boxes[next]?.verticalList != nil else { return false }
            guard let transfer = stripHandoff else { return true }
            return transfer.firstColumn != nil && transfer.fullWidth.register == next &&
                transfer.fullWidth.matches(state.boxes[next])
        }
        if let rest = stripHandoff?.remainder {
            guard rest.register == next, rest.matches(state.boxes[next]) else { return false }
        } else if state.boxes[next] != nil {
            // The first column can break while a strip waits for its
            // penalty. A second one would print the strip out of order.
            guard environmentStack.last?.name == "strip", stripHandoff == nil,
                  state.boxes[held] == nil, state.boxes[next]?.verticalList != nil,
                  case .alias(.control("iftrue"))? = getMeaning(controlToken("if@firstcolumn")) else { return false }
        }
        guard let transfer = stripHandoff else { return state.boxes[held] == nil }
        return transfer.firstColumn == nil && held == transfer.fullWidth.register &&
            transfer.fullWidth.matches(state.boxes[held])
    }

    func finishStripShipout() throws {
        guard usesStripOutput, let transfer = stripHandoff, transfer.firstColumn == nil else {
            throw fail("Unfinished strip or changed output routine at shipout")
        }
        try validateStripOutput()
        takeBox(transfer.fullWidth.register)
        stripHandoff = nil
    }

    // The first penalty of a strip runs no output if it only breaks the
    // surrounding paragraph or is discarded at the top of a column.
    func stripPenaltyRunsNoOutput(_ penalty: Int64) throws -> Bool {
        guard penalty == -10_004 else { return false }
        return try inHorizontalList() || pageProbe?.hasColumnBoxes == false
    }

    func transferStripColumn(at penalty: Int64, point: SourcePoint) throws {
        if stripHandoff == nil { emit(.outputParameter(.settleStripColumn, global: true)) }
        try advanceLayoutProbe()
        let step: StripStep = penalty == -10_004 ? .hold : stripHandoff == nil ? .holdAndPlace : .place
        try validateStripOutput(transferring: true)
        guard try standardOutputMacroSymbols(getMeaning(controlToken("strip"))) == StripColumnOutput.stripStart.get(),
              try standardOutputMacroSymbols(getMeaning(controlToken("endstrip"))) == StripColumnOutput.stripEnd.get(),
              try standardOutputMacroSymbols(getMeaning(controlToken("@viperoutput"))) == StripColumnOutput.stripOutput.get(),
              case .alias(.control(let column))? = getMeaning(controlToken("if@firstcolumn")),
              case .characterConstant(let firstSlot)? = getMeaning(controlToken("@holdpg")),
              try hasKernelMeaning(controlToken("@holdpg"), named: "@holdpg"),
              try hasKernelMeaning(controlToken("@cclv"), named: "@cclv"),
              case .characterConstant(let next)? = getMeaning(controlToken("@viper")),
              case .characterConstant(let held)? = getMeaning(controlToken("hold@viper")),
              let fullWidth = state.boxes[next], state.boxes[255] == nil,
              environmentStack.last?.depth == saved.count,
              !inMathMode, verticalBoxLevels.isEmpty, pending.isEmpty,
              standardOutputDimensions == nil, !isApplyingPageCounterActions, !isMeasuringNativeColumn,
              saved.count < 512, explicitOutput.deadCycles < state.maxDeadCycles,
              let probe = pageProbe, column == (probe.isFirstColumn ? "iftrue" : "iffalse") else {
            throw fail("Unsupported strip column handoff", at: point)
        }
        if step == .place {
            guard let saved = stripHandoff?.firstColumn, saved.register == firstSlot, saved.matches(state.boxes[firstSlot]) else {
                throw fail("Missing or changed first column at the end of a strip", at: point)
            }
        } else {
            guard stripHandoff == nil, state.boxes[firstSlot] == nil else {
                throw fail("A second strip on the same physical page is unsupported", at: point)
            }
        }
        let input = try probe.stripInput(step)
        guard input.left == nil || heldColumnAccess != probe.heldColumnSheet else {
            throw fail("Access to the first column before a full-width strip beside it is unsupported", at: point)
        }
        let room = probe.outputColumnDimensions.height
        // \pagediscards holds the spacing dropped since the last output. The
        // package restores its height where the two columns are joined.
        var discards: TeXGlue?
        if input.left != nil, step != .hold { discards = try stripDiscards(input, step: step, at: point) }
        let left = try installStripInput(input, step: step, at: point)
        if let discards { pageDiscardList = [.glue(discards)] }
        let ending = try runStripAction(step, at: point)
        pageDiscardList.removeAll(keepingCapacity: true)
        if let left {
            guard state.boxes[left.register] == nil || left.matches(state.boxes[left.register]) else {
                throw fail("Changed first column during a strip transfer", at: point)
            }
            // After a fill at its end the package keeps this box and prints
            // it again below a split strip.
            guard ending != .split || state.boxes[left.register] == nil else {
                throw fail("Repeated first column below a split full-width strip is unsupported", at: point)
            }
            // The handler copied this list into the strip. Its originals
            // must not remain available for another shipout.
            takeBox(left.register)
        }
        if step == .hold {
            guard let first = state.boxes[firstSlot], first.verticalList != nil,
                  state.boxes[held] == nil, state.boxes[next]?.id == fullWidth.id else {
                throw fail("Strip action failed to hold the current column", at: point)
            }
            stripHandoff = StripHandoff(fullWidth: .init(next, fullWidth), firstColumn: .init(firstSlot, first))
            return
        }
        guard state.boxes[firstSlot] == nil else {
            throw fail("Strip action failed to use the held column", at: point)
        }
        try placeStrip(held: held, next: next, room: room, ending: ending, at: point)
    }

    private func placeStrip(held: Int, next: Int, room: Int64, ending: StripEnding, at point: SourcePoint) throws {
        var room = room, ending = ending
        // Every further round ships one page. Its split must consume material.
        for _ in 0..<1_024 {
            guard let result = state.boxes[held], result.verticalList != nil, result.depth == 0, result.height > 0,
                  let columnHeight = state.dimensions["@colht"], let leading = state.dimensions["baselineskip"],
                  pageProbe?.readyForStripHeading == true else {
                throw fail("Incomplete full-width strip", at: point)
            }
            let remainder = state.boxes[next]
            switch ending {
            case .placed:
                guard remainder == nil, result.height < room, columnHeight == room - result.height,
                      state.dimensions["@colroom"] == columnHeight, state.dimensions["vsize"] == columnHeight else {
                    throw fail("Inconsistent column size below a full-width strip", at: point)
                }
            case .crowded:
                guard remainder == nil, columnHeight == room - result.height, pageProbe?.hasWaitingFloats == false else {
                    throw fail("Floats beside a crowded full-width strip are unsupported", at: point)
                }
                // The next output resets the switch if it adds another
                // empty column. Otherwise the package leaves it set.
                stripKeepsEmptyColumn = columnHeight >= leading * 3 / 2
                if !stripKeepsEmptyColumn {
                    assign(.control("if@lastviper"), .alias(.control("iffalse")), global: true)
                }
            case .split:
                // The upper part fills the page. Its depth can extend below.
                guard result.height >= room else {
                    throw fail("Inconsistent height of a split full-width strip", at: point)
                }
                guard pageProbe?.hasWaitingFloats == false else {
                    throw fail("Floats beside a split full-width strip are unsupported", at: point)
                }
                assign(.control("if@firstcolumn"), .alias(.control("iftrue")), global: true)
            }
            if ending == .split {
                emit(.outputParameter(.splitStrip(columnHeight: columnHeight), global: true))
            }
            stripHandoff = StripHandoff(fullWidth: .init(held, result), firstColumn: nil,
                                        remainder: remainder.map { .init(next, $0) })
            try validateStripOutput()
            emit(.beginColumnHeading(point))
            try appendStoredBox(result, at: point, captureOutput: false)
            emit(.endColumnHeading)
            try advanceLayoutProbe()
            if ending == .placed {
                guard pageProbe?.hasPlacedStrip == true,
                      pageProbe?.outputColumnDimensions.height == room - result.height else {
                    throw fail("Inconsistent full-width strip placement", at: point)
                }
            } else {
                // The page has shipped, or its first column is held empty.
                guard stripHandoff == nil || (pageProbe?.hasPlacedStrip == true && pageProbe?.isFirstColumn == false),
                      remainder == nil || stripHandoff == nil else {
                    throw fail("Inconsistent page below a full-width strip", at: point)
                }
            }
            updateOutputColumnDimensions()
            guard let remainder else { return }
            guard state.boxes[next]?.id == remainder.id else {
                throw fail("Changed remainder of a full-width strip", at: point)
            }
            emit(.outputParameter(.detachStripColumn(lines: [], placeholder: true), global: true))
            try advanceLayoutProbe()
            guard let height = pageProbe?.outputColumnDimensions.height else { throw fail("Missing strip layout", at: point) }
            room = height
            // This belongs to the output that shipped the page above it, so
            // it is not another dead cycle.
            let tokens = try StripColumnOutput.remainder.get().map { TeXToken(symbol: $0, point: point) }
            ending = try runStripAction(tokens, penalty: -10_000, at: point)
            // The package counts the empty columns differently here.
            if ending != .placed, state.dimensions["@colht", default: 0] < state.dimensions["baselineskip", default: 0] * 3 / 2 {
                throw fail("A full-width strip leaves too little room on its last page", at: point)
            }
        }
        throw fail("Full-width strip page limit exceeded", at: point)
    }

    // The layout holds the first column, so TeX code that looks at its box
    // register finds it empty, or finds an older box. Only a strip would print
    // that result as if it came from the original output. Whether one follows
    // is known later, and the output routine can differ for a moment in between.
    func noteHeldColumnAccess(_ index: Int) throws {
        guard case .characterConstant(index)? = try Self.kernelControlMeaning("@leftcolumn"),
              !groups.contains(where: { $0.kind == .output }) else { return }
        try advanceLayoutProbe()
        if let sheet = pageProbe?.heldColumnSheet { heldColumnAccess = sheet }
    }

    private func stripDiscards(_ input: StripInput, step: StripStep, at point: SourcePoint) throws -> TeXGlue {
        // The layout only keeps the width of what it dropped, not whether TeX
        // was saving it at that moment.
        guard !changedDiscardSaving, state.savingVDiscards > 0 else {
            throw fail("Disabled vertical discards beside a full-width strip are unsupported", at: point)
        }
        guard pageDiscardList.isEmpty else { throw fail("Pending vertical discards before a strip", at: point) }
        if step == .holdAndPlace { return TeXGlue(widthSP: input.left?.discarded ?? 0) }
        // \endstrip saves \prevdepth here just before its empty box. That
        // box's interline glue follows the first output and is discarded.
        guard case .dimensionRegister(let index)? = getMeaning(controlToken("@tempdima")),
              try hasKernelMeaning(controlToken("@tempdima"), named: "@tempdima") else {
            throw fail("Changed scratch dimension at the end of a strip", at: point)
        }
        return interlineGlue(after: try value(of: .dimension(.numbered(index))), before: 0) ?? TeXGlue()
    }

    private func installStripInput(_ input: StripInput, step: StripStep, at point: SourcePoint) throws -> StripHandoff.Box? {
        guard var probe = pageProbe else { throw fail("Missing strip layout", at: point) }
        let left = step == .hold ? nil : input.left
        for id in Set(input.writes + (left?.writes ?? [])) {
            if let operation = io.takePending(id) { io.storedWrites[id] = operation }
            guard io.storedWrites[id] != nil else { throw fail("Missing strip write", at: point) }
        }
        var lines: [Int] = []
        func install(_ nodes: [NativeColumnNode]) throws -> [PackedVerticalNode] {
            let result = try NativeColumnMaterial.installNodes(nodes, in: &probe, allocateID: allocateBoxID,
                                                               packFloat: packNativeFloatBox) {
                let id = try self.queueOperation(.init(operation: .write(-1, []), point: point), stored: true)
                return .deferredIO(id, savesPosition: false, point)
            }
            for case (.line, .box(let box)) in zip(nodes, result) { lines.append(box.id) }
            return result
        }
        let first = try left.map { try install($0.nodes) }
        let nodes = try install(input.nodes)
        emit(.outputParameter(.detachStripColumn(lines: lines, placeholder: step != .hold), global: true))
        try advanceLayoutProbe()
        var saved: StripHandoff.Box?
        if let left, let first { saved = try storeStripLeftColumn(left, nodes: first, at: point) }
        let column = try packStripColumn(nodes, to: input.goal, maxDepth: input.maximumDepth,
                                         destinations: input.destinations, at: point)
        storeBox(column, in: 255, global: true)
        return saved
    }

    private func packStripColumn(_ nodes: [PackedVerticalNode], to height: Int64, maxDepth: Int64,
                                 destinations: [String], at point: SourcePoint) throws -> StoredHorizontalBox {
        let column = try packVerticalNodes(nodes, to: .to(height), maxDepth: maxDepth, at: point)
        try advanceLayoutProbe()
        guard let active = pageProbe, try active.nativeColumnDestinations(in: column) == destinations else {
            throw fail("Strip column destinations do not match the packed box", at: point)
        }
        return column
    }

    // Rebuild the box that \@makecol gave to \@opcol for the first column.
    private func storeStripLeftColumn(_ left: StripLeftColumn, nodes: [PackedVerticalNode],
                                      at point: SourcePoint) throws -> StripHandoff.Box {
        guard case .characterConstant(let register)? = getMeaning(controlToken("@leftcolumn")),
              state.boxes[register] == nil else {
            throw fail("Occupied first column register before a strip", at: point)
        }
        var list = nodes + left.tail.map { .glue($0) }
        var depth: Int64 = 0
        measure: for node in list.reversed() {
            switch node {
            case .box(let box): depth = min(box.depth, left.maximumDepth); break measure
            case .rule(_, _, let ruleDepth, _): depth = min(ruleDepth, left.maximumDepth); break measure
            case .glue, .kern: break measure
            default: continue
            }
        }
        list.append(.glue(TeXGlue(widthSP: -depth)))
        if left.ragged { list.append(.glue(TeXGlue(stretch: .init(amountSP: 7, order: 1)))) }
        let box = try packStripColumn(list, to: left.height, maxDepth: 1_073_741_823,
                                      destinations: left.destinations, at: point)
        storeBox(box, in: register, global: true)
        return StripHandoff.Box(register, box)
    }

    // Run the actual special-output handler including its live vsplit,
    // badness loop, strip hooks and global column-size assignments.
    private func runStripAction(_ step: StripStep, at point: SourcePoint) throws -> StripEnding {
        guard let routine = state.tokenLists[Self.outputRegister], StripColumnOutput.matches(routine) else {
            throw fail("Changed output routine during a strip transfer", at: point)
        }
        // The output group already supplies the two outer braces. Keep the
        // full dispatch, including the final global vertical-size assignment.
        explicitOutput.deadCycles += 1
        return try runStripAction(Array(routine.dropFirst().dropLast()), penalty: step.penalty, at: point)
    }

    private func runStripAction(_ tokens: [TeXToken], penalty: Int64, at point: SourcePoint) throws -> StripEnding {
        state.outputPenalty = penalty
        for index in saved.indices { saved[index].outputPenalty = penalty }
        let depth = saved.count
        var ending = StripEnding.placed
        beginGroup(.output, semi: false)
        try scanArgument(tokens) {
            while let token = try nextExpanded(ordinaryExecution: true) {
                if token.symbol.category == 10 { continue }
                if try !contributesStripColumn(token, ending: &ending, at: point) { try execute(token) }
            }
        }
        guard saved.count == depth + 1, groups.last?.kind == .output, state.boxes[255] == nil,
              state.globalDefinitions == 0, afterAssignmentToken == nil, (afterGroupTokens[depth + 1] ?? []).isEmpty else {
            throw fail("Incomplete full-width strip output action", at: point)
        }
        try endGroup(semi: false)
        try advanceLayoutProbe()
        return ending
    }

    // The package returns an empty box and a forced break to the page
    // builder. Record them until the full-width box is in place.
    private func contributesStripColumn(_ token: TeXToken, ending: inout StripEnding, at point: SourcePoint) throws -> Bool {
        guard verticalBoxLevels.isEmpty, !inMathMode else { return false }
        switch token.symbol.name {
        case "@emptycol":
            guard ending == .placed, getMeaning(token) == nil else { throw fail("Changed empty column after a strip", at: point) }
            ending = .crowded
        case "vbox":
            guard primitiveName(token) == "vbox", try argument().isEmpty else {
                throw fail("Changed material below a split strip", at: point)
            }
        case "newpage":
            guard ending == .placed, primitiveName(token) == "newpage",
                  ["if@nobreak", "if@noskipsec", "if@inlabel"].allSatisfy({ primitiveName(controlToken($0)) == "iffalse" }) else {
                throw fail("A heading or list label before a split full-width strip is unsupported", at: point)
            }
            ending = .split
        default: return false
        }
        return true
    }
}
