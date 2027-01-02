// Opening a file and returning to its caller must agree on the reader's
// lifetime. Token-list, option and file frames share the same read loop.
extension EngineJob {
    // Fast paths must leave room for the frames and nested expansions
    // that the ordinary scanner could require. If close to a limit, use
    // that scanner so it determines where to stop and which error to give.
    private static let inputFrameLimit = 512
    private static let expansionDepthLimit = 64

    func canPushInputFrame(reserving extra: Int = 0) -> Bool {
        frames.count < Self.inputFrameLimit - extra
    }

    func canNestExpansion(reserving extra: Int = 0) -> Bool {
        expansionDepth < Self.expansionDepthLimit - extra
    }

    // Report the source actually opened. A previous existence probe can
    // have seen a distribution file since shadowed by a virtual write.
    @discardableResult
    func readFile(_ name: String, makeAtLetter: Bool = false, conditional: Bool = false, isEntry: Bool = false) throws -> Bool {
        let input: ResolvedInput
        do {
            let preferred = conditional ? preferredConditionalInputPath(name) : nil
            guard let file = try preferred.flatMap({ try virtualSource($0, conditional: true) })
                ?? virtualSource(name, conditional: conditional) else {
                // Only a nil lookup proves absence. Access errors, invalid
                // paths and exhausted budgets have already thrown above.
                var diagnostic = fail("Cannot read input: " + name)
                if !isEntry {
                    diagnostic.missingInput = MissingTeXInput(path: try ProjectInputs.relativePath(name),
                                                              projectOnly: name.hasPrefix("./"))
                }
                throw diagnostic
            }
            input = file
        }
        catch let error as BarenError { throw fail(error) }
        try checkInputSession()
        let path = input.path
        guard !frames.contains(where: { $0.reader?.file == path }) else { throw fail("Recursive input: " + path) }
        guard canPushInputFrame() else { throw fail("Input stack limit exceeded") }
        let cursor: XeTeXInputSession.File?
        if let xeInput {
            cursor = try openXeSource(input, in: xeInput)
        } else {
            try chargeInput(input.file.byteCount, for: .source(path))
            cursor = nil
        }
        io.recordInput(path)
        let previous = makeAtLetter ? state.categories["@"] : nil
        let frame: TeXFrame
        if let cursor {
            // TeX starts an empty file on a single blank line. This
            // synthetic first line consumes no bytes from the file.
            let first = try nextXeLine(cursor) ?? TeXReader(file: path, text: "\n", xeTokens: true)
            frame = TeXFrame(first, restoreAt: previous, xeFile: cursor)
        } else if let filter = experimentalLuaFilter {
            let file = try ExperimentalLuaInput(input)
            // Opening an empty file still creates one synthetic blank line.
            // The Lua callback observes only successful physical reads.
            let first = try nextLuaLine(file, filter) ?? TeXReader(file: path, text: "\n")
            frame = TeXFrame(first, restoreAt: previous, luaFile: file)
        } else {
            frame = TeXFrame(input.makeReader(), restoreAt: previous)
        }
        frame.reader?.inheritEndInput(from: inputContext.currentFile(in: frames)?.reader)
        if makeAtLetter { state.categories["@"] = 11 }
        frames.append(frame)
        return input.isDistribution
    }

    enum NextFrameScan { case any, literal, group }

    // Expose a caller's metadata before any bulk read. When the caller
    // starts with a nonliteral that needs an ordinary read anyway, let
    // raw() return and read that token in a single checked operation.
    func returnEmptyTokenFrames(for scan: NextFrameScan = .any) throws {
        while frames.last?.canFinishBeforeExpansion == true {
            if scan != .any, frames.count > 1 {
                let caller = frames[frames.count - 2]
                if caller.hasReadyToken, caller.token(at: caller.cursor).indexableASCII == nil,
                   scan != .group || (caller.balancedArguments[caller.cursor] == nil &&
                                     (caller.cursor != 0 || caller.verifiedGroups == nil)) { return }
            }
            try spend()
            frames.removeLast()
        }
    }

    func raw(stopAtLoaderEnd: Bool = false, ordinaryExecution: Bool = false,
             documentPeek: Bool = false) throws -> TeXToken? {
        while var top = frames.last {
            try spend()
            let next: TeXToken?
            if let token = top.takeReadyToken() {
                next = token
            } else if top.canFinishBeforeExpansion, frames.count > 1,
                      frames[frames.count - 2].hasReadyToken, execution.available(before: inputBudget.stepLimit) > 0 {
                // Return from one exhausted list directly into its caller.
                // Never fuse a hook, an empty caller, a file or option read.
                // Reserve both original steps near the limit, and still
                // check cancellation before consuming the caller's token.
                frames.removeLast()
                top = frames[frames.count - 1]
                if execution.untilPoll > 1 {
                    execution.preservePollDistance(afterReading: 2)
                } else {
                    try spend()
                    execution.combineOperandReads()
                }
                guard let token = top.takeReadyToken() else {
                    throw fail("Expected a token in the calling input frame")
                }
                next = token
            } else if let reader = top.reader {
                next = try reader.next(categories: state.categories, endLineCharacter: state.endLineCharacter)
                if next == nil {
                    switch try endOfFile(reader, frame: top, stopAtLoaderEnd: stopAtLoaderEnd) {
                    case .readAgain: continue
                    case .stop: return nil
                    case .boundary: return TeXToken(symbol: .loaderBoundary, point: point)
                    case .close: assert(frames.last === top)
                    }
                }
            } else if let options = top.optionExecution {
                if try advanceOption(options) { continue }
                next = nil
            } else if top.endsLoader {
                // This file returned through a final lookahead. Only
                // its tokens remain, so inputlineno and endinput already
                // see the calling reader.
                if stopAtLoaderEnd { return nil }
                if loader.stack.last?.startedEndHook == false {
                    try startFileHooksAfterLookahead()
                    continue
                }
                try closeLoadedInput()
                if let old = top.restoreAt { state.categories["@"] = old }
                next = nil
            } else {
                next = nil
            }

            if var token = next {
                point = token.point
                if let entry = primitiveAlignmentEntry, try switchAlignmentTemplate(&token, entry: entry) { continue }
                if documentPeek {
                    return try checkRestrictedToken(token, ordinaryExecution: false, documentPeek: true)
                }
                return try checkOuter(token, ordinaryExecution: ordinaryExecution)
            }
            if top.endsOptionBody {
                top.endsOptionBody = false
                return TeXToken(symbol: .loaderBoundary, point: point)
            }
            // Return once per read step. A new hook can observe each
            // remaining level and change the next trailer.
            if top.referenceTails.count > 1 {
                let tail = top.referenceTails.removeLast()
                try finishInlineReference(tail)
                continue
            }
            frames.removeLast()
            if top.startsAlignmentEntry, let entry = primitiveAlignmentEntry {
                entry.begin(group: alignmentGroupDepth, scan: restrictedScanDepth, stream: inputContext.streamDepth)
            }
            if let tail = top.referenceTails.last { try finishInlineReference(tail) }
            if let kind = top.completesDocumentHook {
                try finishDocumentHook(kind)
                if done { return nil }
            }
        }
        return nil
    }

    private func closeLoadedInput() throws {
        // A pending callback must not escape to a different assignment
        // in the caller when the loader performs its final assignments.
        guard afterAssignmentToken == nil else {
            throw fail("Pending afterassignment at a file completion boundary is unsupported")
        }
        try finishLoadedFile()
    }

    private enum FileEnd { case readAgain, stop, boundary, close }

    // Neither a loader probe nor a boundary token pops the reader. A hook
    // can put work above it, in which case the next read starts there.
    private func endOfFile(_ reader: TeXReader, frame: TeXFrame, stopAtLoaderEnd: Bool) throws -> FileEnd {
        // The refill has consumed \endinput, even if a loader probe
        // leaves this frame in place while a hook opens another file.
        reader.consumeEndInput()
        if !reader.terminalLine && !frame.emittedEOF && !reader.forceEOF {
            if let cursor = frame.xeFile, let line = try nextXeLine(cursor) {
                frame.replacePhysicalLine(line)
                return .readAgain
            }
            if let file = frame.luaFile, let filter = experimentalLuaFilter,
               let line = try nextLuaLine(file, filter) {
                frame.replacePhysicalLine(line)
                return .readAgain
            }
            frame.emittedEOF = true
            if let tokens = state.tokenLists[Self.everyEOFRegister], !tokens.isEmpty {
                try push(tokens)
                return .readAgain
            }
        }
        if frame.requiresInputReturnAssignments, afterAssignmentToken != nil {
            throw fail("Pending afterassignment at a LaTeX input return boundary is unsupported")
        }
        if frame.endsLoader {
            if stopAtLoaderEnd { return .stop }
            if !frame.emittedLoaderBoundary {
                frame.emittedLoaderBoundary = true
                return .boundary
            }
            if let file = loader.stack.last, !file.startedEndHook {
                file.startedEndHook = true
                try push([controlToken("baren@fileafter"), controlToken("baren@finishloadedfile")])
                frames.last?.endsOptionBody = true
                return .readAgain
            }
            try closeLoadedInput()
        }
        inputContext.finishedReading(frame)
        if let old = frame.restoreAt { state.categories["@"] = old }
        return .close
    }

    static func isBodyContinuationName(_ name: String?) -> Bool {
        name == "baren@nfssbodyloaded" || name == "baren@nfssbodyselected"
    }

    func isBodyContinuation(_ token: TeXToken) -> Bool {
        Self.isBodyContinuationName(token.symbol.name) || Self.isBodyContinuationName(primitiveName(token))
    }

    // Keep operandPair's fast-path exclusions in sync with these checks.
    @inline(__always) func checkOuter(_ token: TeXToken, ordinaryExecution: Bool = false) throws -> TeXToken {
        // Ordinary execution has no restricted scan. A private NFSS
        // continuation must still be checked in either context.
        if restrictedScanDepth == 0 && nfssBodyAcquisition == nil { return token }
        return try checkRestrictedToken(token, ordinaryExecution: ordinaryExecution)
    }

    private func checkRestrictedToken(_ token: TeXToken, ordinaryExecution: Bool,
                                      documentPeek: Bool = false) throws -> TeXToken {
        // Native acquisition has no TeX-level extraction tail. A callback may
        // execute up to this boundary, but observing its private token would
        // expose different input from define@newfont. Reject before any
        // scanner, peek, expansion operand, or macro argument can inspect it.
        if nfssBodyAcquisition != nil, isBodyContinuation(token) {
            guard ordinaryExecution, restrictedScanDepth == 0 else {
                throw fail("Inspecting an NFSS body acquisition continuation is unsupported")
            }
            if let name = token.symbol.name, Self.isBodyContinuationName(name) {
                guard !token.protected, primitiveName(token) == name else {
                    throw fail("A redefined NFSS body acquisition continuation is unsupported")
                }
            }
        }
        if token.alignmentEnd, restrictedScanDepth > 0 {
            throw fail("Forbidden alignment template end while scanning")
        }
        // Only the document command's own outer restriction can be
        // deferred. Enclosing scans and private boundaries still apply.
        if hasDefinedOuterMacro, restrictedScanDepth > (documentPeek ? 1 : 0),
           !token.protected, case .macro(let macro)? = getMeaning(token), macro.isOuter {
            throw fail("Forbidden outer control sequence while scanning: " + token.symbol.notation)
        }
        return token
    }

    func take(_ what: String, ordinaryExecution: Bool = false) throws -> TeXToken {
        try take(describing: { what }, ordinaryExecution: ordinaryExecution)
    }

    func take(describing what: () -> String, ordinaryExecution: Bool = false) throws -> TeXToken {
        guard let token = try raw(ordinaryExecution: ordinaryExecution) else { throw fail("Unexpected end of input while reading " + what()) }
        if token.symbol == .loaderBoundary { throw fail("Incomplete " + what() + " at loader boundary") }
        return token
    }

    // A class or package can end with \futurelet. LaTeX closes its
    // reader before the lookahead, but retains its file context until
    // the restore assignments and after-hooks have run.
    func futureletLookahead() throws -> TeXToken {
        guard let next = try raw() else {
            throw fail("Unexpected end of input while reading futurelet lookahead")
        }
        guard next.symbol == .loaderBoundary else { return next }
        guard let frame = frames.last, frame.reader != nil, frame.endsLoader,
              frame.emittedLoaderBoundary, loader.stack.last?.startedEndHook == false,
              let fields = loader.physicalInputs.popLast() else {
            throw fail("Incomplete futurelet lookahead at loader boundary")
        }
        // Expose the actual token and all four arguments. The continuation
        // can consume that token, inspect its spelling or open another file.
        let restore = controlToken("@expl@@@filehook@file@pop@assign@@nnnn")
        inputContext.finishedReading(frame)
        frames.removeLast()
        try push([restore] + fields.flatMap(braceKeyArgument), separateReturn: true)
        frames.last?.endsLoader = true
        frames.last?.restoreAt = frame.restoreAt
        return try take("futurelet lookahead")
    }

    private func startFileHooksAfterLookahead() throws {
        let after = controlToken("baren@fileafter")
        let finish = controlToken("baren@finishloadedfile")
        guard try hasKernelMeaning(after, named: "baren@fileafter"),
              try hasKernelMeaning(finish, named: "baren@finishloadedfile"),
              case .macro(let hooks)? = getMeaning(after),
              case .macro(let trailer)? = getMeaning(finish),
              let file = loader.stack.last else {
            throw fail("Unsupported file hook after loader lookahead")
        }
        let tokens = try hooks.body.tokens(in: self)
        guard tokens.first?.symbol == .control("baren@restoreinput"),
              tokens.last?.symbol == .control("baren@endfound") else {
            throw fail("Missing LaTeX file return assignments")
        }
        // A continuation can inspect the file hooks and the package
        // trailer as well. Leave the sequence pop to the live macro.
        _ = try takeFileContext()
        var tail = Array(tokens.dropFirst().dropLast())
        tail.append(controlToken("@expl@@@filehook@file@pop@@"))
        tail += try trailer.body.tokens(in: self)
        file.returnedThroughLookahead = true
        file.startedEndHook = true
        try push(tail, separateReturn: true)
        frames.last?.endsOptionBody = true
    }

    enum OperandPairUse { case ordinary, letAssignment, definitionHead }

    // Validate both positions before trying a paired read. The cancellation
    // schedule can change how we read the pair, never its execution cost.
    private func operandPair(_ use: OperandPairUse) -> (TeXFrame, TeXToken, TeXToken)? {
        guard primitiveAlignmentEntry == nil, nfssBodyAcquisition == nil,
              !hasDefinedOuterMacro || restrictedScanDepth == 0,
              execution.available(before: inputBudget.stepLimit) >= 2,
              let frame = frames.last, frame.reader == nil, frame.optionExecution == nil,
              frame.cursor <= frame.tokenCount - 2 else { return nil }
        let first = frame.token(at: frame.cursor)
        guard !first.alignmentEnd, first.spelling == .single, first.symbol != .loaderBoundary else { return nil }
        let second = frame.token(at: frame.cursor + 1)
        guard !second.alignmentEnd, second.spelling == .single, second.symbol != .loaderBoundary else { return nil }
        // Check the assignment target before consuming its next token.
        // A definition's second token begins a restricted scan. Fuse only
        // a literal opening brace; this character cannot have an outer meaning.
        if use != .ordinary {
            switch first.symbol {
            case .control, .xeControl, .active: break
            default: return nil
            }
            guard second.symbol.category != 10 else { return nil }
            if use == .definitionHead, second.symbol.category != 1 { return nil }
        }
        return (frame, first, second)
    }

    /// The target of a definition without parameter text, if the next two
    /// tokens show it. This reads nothing and has no execution cost.
    var definitionHead: TeXSymbol? { operandPair(.definitionHead)?.1.symbol }

    // Fast path. A poll or a hard limit still requires individual reads.
    func takeOperandPair(_ use: OperandPairUse = .ordinary) throws -> (TeXToken, TeXToken)? {
        guard execution.untilPoll > 2,
              let (frame, first, second) = operandPair(use) else { return nil }
        try spend()
        frame.cursor += 2
        point = second.point
        execution.preservePollDistance(afterReading: 2)
        return (first, second)
    }

    func scanOperandPair(_ use: OperandPairUse = .ordinary) throws -> (TeXToken, TeXToken)? {
        if execution.untilPoll > 2 { return try takeOperandPair(use) }
        guard operandPair(use) != nil else { return nil }
        // The ordinary reader checks the deadline at the exact operand. Only
        // after both reads succeed, account for one scanner operation and
        // retain the distance to the next poll. A hard limit never enters here.
        let first = try take("first operand")
        let second = try take("second operand")
        execution.combineOperandReads()
        return (first, second)
    }

    func nonspace(_ what: String) throws -> TeXToken {
        var t = try take(what)
        while t.symbol.category == 10 { t = try take(what) }
        return t
    }
}
