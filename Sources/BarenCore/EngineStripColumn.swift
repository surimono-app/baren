enum StripColumnPhase {
    case inactive, collecting, held, awaitingHeading, placed
    var tracksNodes: Bool { self != .inactive }
}

struct StripInput {
    let nodes: [NativeColumnNode]
    let goal, maximumDepth: Int64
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
}

extension EngineJob {
    func stripRegistersMatch(held: Int, next: Int, transferring: Bool) -> Bool {
        if transferring {
            guard state.boxes[held] == nil, state.boxes[next]?.verticalList != nil else { return false }
            guard let transfer = stripHandoff else { return true }
            return transfer.firstColumn != nil && transfer.fullWidth.register == next &&
                transfer.fullWidth.matches(state.boxes[next])
        }
        guard state.boxes[next] == nil else { return false }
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

    func transferStripColumn(placeholder: Bool, at point: SourcePoint) throws {
        try advanceLayoutProbe()
        try validateStripOutput(transferring: true)
        guard try standardOutputMacroSymbols(getMeaning(controlToken("strip"))) == StripColumnOutput.stripStart.get(),
              try standardOutputMacroSymbols(getMeaning(controlToken("endstrip"))) == StripColumnOutput.stripEnd.get(),
              try standardOutputMacroSymbols(getMeaning(controlToken("@viperoutput"))) == StripColumnOutput.stripOutput.get(),
              case .alias(.control("iftrue"))? = getMeaning(controlToken("if@firstcolumn")),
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
              let probe = pageProbe else { throw fail("Unsupported strip column handoff", at: point) }
        if placeholder {
            guard let saved = stripHandoff?.firstColumn, saved.register == firstSlot, saved.matches(state.boxes[firstSlot]) else {
                throw fail("Missing or changed first column at the end of a strip", at: point)
            }
        } else {
            guard stripHandoff == nil, state.boxes[firstSlot] == nil else {
                throw fail("A second strip on the same physical page is unsupported", at: point)
            }
        }
        let input = try probe.stripInput(placeholder: placeholder)
        let room = probe.outputColumnDimensions.height
        try installStripInput(input, placeholder: placeholder, at: point)
        try runStripAction(placeholder: placeholder, at: point)
        if !placeholder {
            guard let first = state.boxes[firstSlot], first.verticalList != nil,
                  state.boxes[held] == nil, state.boxes[next]?.id == fullWidth.id else {
                throw fail("Strip action failed to hold the current column", at: point)
            }
            stripHandoff = StripHandoff(fullWidth: .init(next, fullWidth), firstColumn: .init(firstSlot, first))
            return
        }
        guard state.boxes[firstSlot] == nil, state.boxes[next] == nil, let result = state.boxes[held],
              result.verticalList != nil, result.depth == 0, result.height > 0, result.height < room,
              state.dimensions["@colht"] == room - result.height,
              state.dimensions["@colroom"] == room - result.height,
              state.dimensions["vsize"] == room - result.height,
              pageProbe?.readyForStripHeading == true else {
            throw fail("A split or deferred full-width strip is unsupported", at: point)
        }
        stripHandoff = StripHandoff(fullWidth: .init(held, result), firstColumn: nil)
        try validateStripOutput()
        emit(.beginColumnHeading(point))
        try appendStoredBox(result, at: point, captureOutput: false)
        emit(.endColumnHeading)
        try advanceLayoutProbe()
        guard pageProbe?.hasPlacedStrip == true, pageProbe?.outputColumnDimensions.height == room - result.height else {
            throw fail("Inconsistent full-width strip placement", at: point)
        }
        updateOutputColumnDimensions()
    }

    private func installStripInput(_ input: StripInput, placeholder: Bool, at point: SourcePoint) throws {
        guard var probe = pageProbe else { throw fail("Missing strip layout", at: point) }
        for id in Set(input.writes) {
            if let operation = io.takePending(id) { io.storedWrites[id] = operation }
            guard io.storedWrites[id] != nil else { throw fail("Missing strip write", at: point) }
        }
        let nodes = try NativeColumnMaterial.installNodes(input.nodes, in: &probe, allocateID: allocateBoxID,
                                                          packFloat: packNativeFloatBox) {
            let id = try self.queueOperation(.init(operation: .write(-1, []), point: point), stored: true)
            return .deferredIO(id, savesPosition: false, point)
        }
        let ids = zip(input.nodes, nodes).compactMap { node, packed -> Int? in
            guard case .line = node, case .box(let box) = packed else { return nil }
            return box.id
        }
        emit(.outputParameter(.detachStripColumn(lines: ids, placeholder: placeholder), global: true))
        try advanceLayoutProbe()
        let column = try packVerticalNodes(nodes, to: .to(input.goal), maxDepth: input.maximumDepth, at: point)
        try advanceLayoutProbe()
        guard let active = pageProbe, try active.nativeColumnDestinations(in: column) == input.destinations else {
            throw fail("Strip column destinations do not match the packed box", at: point)
        }
        storeBox(column, in: 255, global: true)
    }

    // Run the actual special-output handler including its live vsplit,
    // badness loop, strip hooks and global column-size assignments.
    private func runStripAction(placeholder: Bool, at point: SourcePoint) throws {
        let penalty: Int64 = placeholder ? -10_005 : -10_004
        state.outputPenalty = penalty
        for index in saved.indices { saved[index].outputPenalty = penalty }
        explicitOutput.deadCycles += 1
        let depth = saved.count
        beginGroup(.output, semi: false)
        guard let routine = state.tokenLists[Self.outputRegister], StripColumnOutput.matches(routine) else {
            throw fail("Changed output routine during a strip transfer", at: point)
        }
        // The output group already supplies the two outer braces. Keep the
        // full dispatch, including the final global vertical-size assignment.
        try scanArgument(Array(routine.dropFirst().dropLast())) {
            while let token = try nextExpanded(ordinaryExecution: true) {
                if token.symbol.category == 10 { continue }
                try execute(token)
            }
        }
        guard saved.count == depth + 1, groups.last?.kind == .output, state.boxes[255] == nil,
              state.globalDefinitions == 0, afterAssignmentToken == nil, (afterGroupTokens[depth + 1] ?? []).isEmpty else {
            throw fail("Incomplete full-width strip output action", at: point)
        }
        try endGroup(semi: false)
        try advanceLayoutProbe()
    }
}
