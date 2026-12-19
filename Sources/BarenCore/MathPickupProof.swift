// A grouped math font pickup often discovers that every property has already
// been installed. Only remember a completed, local lookup. Arbitrary package
// code keeps using the interpreter, including its first state-changing call.
final class MathPickupProbe {
    let depth: Int
    let conditionDepth: Int
    private(set) var started = false
    private(set) var closed = false
    private(set) var rejected = false
    private(set) var controls = Set<TeXSymbol>()
    private(set) var ordinaryReads = Set<TeXSymbol>()
    private var approvedWrite: TeXSymbol?

    init(depth: Int, conditions: Int) {
        self.depth = depth
        conditionDepth = conditions
    }

    func reject() { rejected = true }

    func read(_ symbol: TeXSymbol, skipped: Bool = false) {
        guard !rejected else { return }
        if case .character = symbol { return }
        guard case .control(let name) = symbol, name.utf8.count <= 96, !symbol.observesLastPage,
              name != "section" else { return reject() }
        controls.insert(symbol)
        if !skipped { ordinaryReads.insert(symbol) }
        if controls.count > 128 { reject() }
    }

    func approve(_ symbol: TeXSymbol, global: Bool, depth: Int) {
        guard !global, depth == self.depth + 1, !closed,
              case .control(let name) = symbol, name.utf8.count <= 96,
              name.hasPrefix("MT@") || name.hasPrefix("ifMT@") || name == "%" || name == "#" else {
            return reject()
        }
        approvedWrite = symbol
    }

    func write(_ symbol: TeXSymbol) {
        if symbol != approvedWrite { reject() }
        approvedWrite = nil
    }

    func primitive(_ name: String, conditions: Int) {
        switch name {
        case "begingroup", "endgroup", "chardef", "csname", "def", "edef", "escapechar",
             "expandafter", "fontdimen", "ifcsname", "iffalse", "ifnum", "iftrue",
             "ifx", "let", "number", "relax", "string": break
        case "else", "fi": if conditions <= conditionDepth { reject() }
        default: reject()
        }
    }

    func execute(_ name: String?, at depth: Int) {
        guard !closed else { return reject() }
        if !started {
            guard name == "begingroup", depth == self.depth else { return reject() }
            started = true
            return
        }
        guard depth == self.depth + 1 else { return reject() }
        switch name {
        case "endgroup": closed = true
        case "chardef", "def", "edef", "escapechar", "let", "relax": break
        default: reject()
        }
    }

    func register(_ register: NumericRegister) {
        // Only LaTeX's m@ne and z@. Check both values before reuse.
        switch register {
        case .count(22), .dimension(.numbered(12)): break
        default: reject()
        }
    }

    func fontParameter(_ number: Int, meaning: TeXMeaning?) {
        // The quad is immutable. In particular \font and family registers
        // must not turn into untracked inputs through a fontdimen read.
        guard number == 6, case .textFont? = meaning else { return reject() }
    }
}

// Consecutive selectors usually inspect the same definitions. Share the
// checked meanings only when the exact and skipped-only keys match.
// The table invalidates the check on any change to one of those keys.
final class MathPickupInputs {
    let symbols: Set<TeXSymbol>
    let values: [(TeXSymbol, TeXMeaning?)]
    let skippedMacros: Set<TeXSymbol>

    init(_ values: [(TeXSymbol, TeXMeaning?)], skippedMacros: Set<TeXSymbol> = []) {
        self.values = values
        self.skippedMacros = skippedMacros
        symbols = Set(values.map { $0.0 }).union(skippedMacros)
    }

    func matches(_ definitions: TeXDefinitions) -> Bool {
        if definitions.checkedPickupInputs === self { return true }
        for key in skippedMacros {
            guard case .macro(let macro)? = definitions[key], !macro.isOuter else { return false }
        }
        return values.allSatisfy { MathPickupProof.same($1, definitions[$0], for: $0) }
    }
}

struct MathPickupProof {
    static let maximumBoundaries = 32
    let inMath: Bool
    private(set) var observedBothModes = false
    let outer: Bool
    let expansionDepth: Int
    let conditionDepth: Int
    // A learned callback emitted only text boundaries. Keep an exact,
    // bounded block so replay can preserve every event index in one copy.
    let boundaryEvents: [EngineEvent]
    let common: MathPickupInputs
    private let other: [(TeXSymbol, TeXMeaning?)]

    init?(_ probe: MathPickupProbe, job: EngineJob, boundaries: Int) {
        guard probe.started, probe.closed, !probe.rejected, (0...Self.maximumBoundaries).contains(boundaries) else { return nil }
        var values: [(TeXSymbol, TeXMeaning?)] = []
        var remaining = 2048
        var skipped = Set<TeXSymbol>()
        for key in probe.controls {
            let value = job.state.definitions[key]
            if case .macro(let m)? = value {
                // A non-outer macro seen only by the branch scanner
                // cannot open or close a conditional. Never inspect its
                // body on replay, but keep the slot in the invalidation set.
                if !probe.ordinaryReads.contains(key), !m.isOuter {
                    skipped.insert(key)
                    continue
                }
                remaining -= m.body.count + m.prefix.count + m.delimiters.count
                for delimiter in m.delimiters { remaining -= delimiter.count }
                guard remaining >= 0 else { return nil }
            }
            values.append((key, value))
        }
        // A partition for reuse, never an exemption. Font selectors,
        // family aliases and the live font name vary between calls.
        let split = values.partition { symbol, _ in
            guard case .control(let name) = symbol else { return true }
            return name == "font@name" || name.contains("/") || name.hasSuffix("@alias")
        }
        let keys = values[..<split]
        if let recent = job.lastPickupInputs, recent.values.count == keys.count,
           recent.skippedMacros == skipped,
           keys.allSatisfy({ recent.symbols.contains($0.0) }), recent.matches(job.state.definitions) {
            common = recent
        } else {
            common = MathPickupInputs(Array(keys), skippedMacros: skipped)
        }
        other = Array(values[split...])
        self.inMath = job.inMathMode
        self.outer = job.hasDefinedOuterMacro
        self.expansionDepth = job.expansionDepth
        self.conditionDepth = probe.conditionDepth
        boundaryEvents = Array(repeating: .textBoundary, count: boundaries)
        guard checksNeeded(job) != nil else { return nil }
    }

    // A new macro body or parameter layout invalidates the proof. Compare
    // shared immutable arrays without materializing a replacement or relying
    // on a hash. The one-token font@name is freshly defined at every call.
    fileprivate static func same(_ old: TeXMeaning?, _ current: TeXMeaning?, for key: TeXSymbol) -> Bool {
        switch (old, current) {
        case (nil, nil), (.undefined?, .undefined?): return true
        case let (.alias(a)?, .alias(b)?): return a == b
        case let (.textFont(a)?, .textFont(b)?): return a == b
        case let (.countRegister(a)?, .countRegister(b)?),
             let (.dimensionRegister(a)?, .dimensionRegister(b)?),
             let (.characterConstant(a)?, .characterConstant(b)?): return a == b
        case let (.macro(a)?, .macro(b)?):
            guard a.isLong == b.isLong, a.isProtected == b.isProtected, !b.isOuter,
                  b.optionalFirst == nil, b.documentArguments == nil, !b.readsReferenceRecord,
                  !b.isDocumentCommandWrapper, b.mathVersionProgram == nil,
                  a.parameterMarkers == b.parameterMarkers,
                  Self.shared(a.prefix, b.prefix), Self.shared(a.delimiters, b.delimiters) else { return false }
            if key == .control("font@name") {
                guard a.body.count == 1, b.body.count == 1 else { return false }
                let t = b.body[0]
                return a.body[0].symbol == t.symbol && !t.frozenRelax && !t.protected &&
                    !t.storedAfterNoexpand && !t.alignmentEnd && t.alignmentRead == 0
            }
            if let segments = a.body.segments { return segments === b.body.segments }
            guard let x = a.body.plain, let y = b.body.plain else { return false }
            return Self.shared(x, y)
        default: return false
        }
    }

    private static func shared<T>(_ a: [T], _ b: [T]) -> Bool {
        a.count == b.count && (a.isEmpty || a.withUnsafeBufferPointer { x in
            b.withUnsafeBufferPointer { y in x.baseAddress == y.baseAddress }
        })
    }

    // A selector can run in text and in math. Keep one record only
    // after observing both executions and checking the previous inputs
    // against the current definitions. Replay uses the new depth bounds,
    // which cannot be looser than either observation.
    mutating func includeObservedMode(of prior: Self, after job: EngineJob) {
        guard inMath != prior.inMath || prior.observedBothModes,
              boundaryEvents.count == prior.boundaryEvents.count,
              expansionDepth <= prior.expansionDepth, conditionDepth <= prior.conditionDepth,
              common.symbols == prior.common.symbols, common.skippedMacros == prior.common.skippedMacros,
              Set(other.map { $0.0 }) == Set(prior.other.map { $0.0 }),
              prior.inputsMatch(job) != nil else { return }
        observedBothModes = true
    }

    func checksNeeded(_ job: EngineJob) -> Int? {
        guard job.inMathMode == inMath || observedBothModes else { return nil }
        return inputsMatch(job)
    }

    private func inputsMatch(_ job: EngineJob) -> Int? {
        let definitions = job.state.definitions
        guard job.hasDefinedOuterMacro == outer,
              job.expansionDepth <= expansionDepth, job.conditions.count <= conditionDepth,
              other.allSatisfy({ Self.same($1, definitions[$0], for: $0) }),
              common.matches(definitions) else { return nil }
        return other.count + (definitions.checkedPickupInputs === common ? 0 : common.symbols.count)
    }
}

extension EngineJob {
    func canObservePickup(_ pickup: [TeXSymbol], depth: Int) -> Bool {
        // scanArgument suspends the caller's input frames. An enclosing
        // alignment cannot consume tokens on this deeper stream.
        state.definitions.pickupProbe == nil && document && pending.isEmpty &&
            pickup.contains(.control("MT@setupfont")) && !beginningDocument &&
            state.counts[22] == -1 && (state.numberedDimensions[12] ?? 0) == 0 &&
            state.globalDefinitions == 0 && state.escapeCharacter == -1 &&
            conditions.last?.branch != .scanning && dimensionBranchDepth == nil &&
            depth < 510 && interaction == nil && loader.stack.isEmpty &&
            assignmentPrefixes.isEmpty && afterAssignmentToken == nil &&
            !isPackingRunningHead && !isPackingRunningPageMaterial && !isMeasuringNativeColumn &&
            !isRunningNativeCustomOutput && io.shippingPage == nil && !isPackingStandardOutputLayer &&
            nfssBodyAcquisition == nil && (tabularCellDepth == nil || tabularCellHasMaterial) &&
            (primitiveAlignmentEntry?.stream ?? 0) <= inputContext.streamDepth
    }

    func replayMathPickup(_ proof: MathPickupProof, checks: Int) throws -> Bool {
        let block = proof.boundaryEvents
        // A boundary never snapshots a font or emits text. The caller
        // has checked that nothing is pending. Fall back to interpretation
        // before repeated copies could grow the list past the live budget.
        guard pending.isEmpty, block.isEmpty || block.count <= inputBudget.stepLimit - events.count else { return false }
        try JobDeadline.check()
        try spend(max(1, checks + (block.isEmpty ? 0 : 1)))
        state.rememberCheckedPickup(proof.common)
        if !block.isEmpty {
            flushText()
            events.append(contentsOf: block)
            execution.preservePollDistance(afterReading: block.count)
        }
        return true
    }

    func learnPickup(_ probe: MathPickupProbe, start: Int, selector: TeXToken) {
        guard events.count - start <= MathPickupProof.maximumBoundaries,
              events[start...].allSatisfy({ if case .textBoundary = $0 { return true }; return false }),
              pickupProofs.count < 64 || pickupProofs[selector.symbol] != nil,
              var proof = MathPickupProof(probe, job: self, boundaries: events.count - start) else { return }
        if let previous = pickupProofs[selector.symbol] {
            proof.includeObservedMode(of: previous, after: self)
        }
        lastPickupInputs = proof.common
        pickupProofs[selector.symbol] = proof
    }

    func observePickup<T>(_ probe: MathPickupProbe?, _ body: () throws -> T) rethrows -> T {
        guard let probe else { return try body() }
        // Changing only the observer must not invalidate conditional jumps.
        state.setPickupProbe(probe)
        defer {
            state.setPickupProbe(nil)
            // A failed read can leave the callback's group open. Never
            // restore its observer if error recovery later closes it.
            if saved.count > probe.depth {
                for i in probe.depth..<saved.count where saved[i].definitions.pickupProbe === probe {
                    saved[i].setPickupProbe(nil)
                }
            }
        }
        return try body()
    }
}

extension TeXState {
    mutating func rememberCheckedPickup(_ inputs: MathPickupInputs) {
        guard definitions.checkedPickupInputs !== inputs else { return }
        let stamp = branchMeanings
        definitions.checkedPickupInputs = inputs
        branchMeanings = stamp
    }
}

private extension TeXState {
    mutating func setPickupProbe(_ probe: MathPickupProbe?) {
        let stamp = branchMeanings
        definitions.pickupProbe = probe
        branchMeanings = stamp
    }
}
