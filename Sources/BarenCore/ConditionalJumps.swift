// Both literal ends of a validated replacement can be reused unconditionally.
// A span crossing a marker also needs a per-call proof that each substituted
// token is inert and every parameter occupies the same number of slots.
// The definition keeps its identity across copies, including \let aliases.
final class ConditionalEdges {
    let prefix: Int
    let suffix: Int

    let acceptsLiteralArguments: Bool
    init(prefix: Int, suffix: Int, acceptsLiteralArguments: Bool) {
        self.acceptsLiteralArguments = acceptsLiteralArguments
        self.prefix = prefix
        self.suffix = suffix
    }
}

// A copy of TeXState can share this stamp until a definition changes how
// unexpanded conditionals nest. Restoring a group restores its stamp too.
final class BranchMeanings {}

extension TeXState {
    mutating func defineSymbol(_ target: TeXSymbol, as value: TeXMeaning, conditionalCode: (String) -> Int?) {
        // Match primitiveName and skipBranch. Skipped tests are never
        // evaluated, so any two opening conditionals have the same role.
        func role(_ meaning: TeXMeaning?) -> String? {
            let name: String?
            switch meaning {
            case nil: name = target.name
            case .alias(let original)?: name = original.name
            default: return nil
            }
            guard let name else { return nil }
            if name == "fi" || name == "else" || name == "or" { return name }
            return conditionalCode(name) == nil ? nil : "if"
        }
        let previous = branchMeanings
        let unchanged = previous != nil && role(definitions[target]) == role(value)
        definitions[target] = value
        if unchanged { branchMeanings = previous }
    }
}

struct BranchAddress: Hashable {
    let identifier: ObjectIdentifier
    // Nonnegative from the beginning or strictly negative from the end.
    let offset: Int
    let stopAtElse: Bool
    // Zero for the original, substitution-independent prefix/suffix.
    var argumentWidths: UInt64 = 0
}

struct BranchJump {
    // Retain the source so the address cannot be reused by a new definition.
    let source: ConditionalEdges
    let meanings: BranchMeanings
    let count: Int
}

struct BranchProbe {
    let frame: TeXFrame
    let source: ConditionalEdges
    let meanings: BranchMeanings
    let key: BranchAddress
    let start: Int
    let limit: Int
}

extension EngineJob {
    // On a hit, advance over the previously inspected interior only. Leave
    // the terminating token, condition state and input boundaries to take().
    // On a miss, only an ordinary scan can establish the length.
    func startBranchProbe(stopAtElse: Bool) throws -> BranchProbe? {
        guard !hasDefinedOuterMacro, nfssBodyAcquisition == nil, primitiveAlignmentEntry == nil,
              let frame = frames.last, frame.reader == nil, frame.optionExecution == nil,
              let source = frame.conditionalEdges else { return nil }
        let start = frame.cursor
        let offset: Int, limit: Int
        var widths: UInt64 = 0
        if frame.conditionalArgumentWidths != 0, start < frame.tokenCount - source.suffix {
            widths = frame.conditionalArgumentWidths
            offset = start
            limit = frame.tokenCount
        } else if start < source.prefix {
            offset = start
            limit = source.prefix
        } else if start >= frame.tokenCount - source.suffix {
            offset = start - frame.tokenCount
            limit = frame.tokenCount
        } else {
            return nil
        }
        guard start + 4 < limit else { return nil }
        let key = BranchAddress(identifier: ObjectIdentifier(source), offset: offset,
                                stopAtElse: stopAtElse, argumentWidths: widths)
        // A terminator before the first marker is independent of every
        // argument. A fully certified call can reuse that entry too.
        var cached = branchJumps[key]
        if widths != 0, start + 4 < source.prefix, cached?.meanings !== state.branchMeanings {
            var prefixKey = key
            prefixKey.argumentWidths = 0
            if let prefix = branchJumps[prefixKey], prefix.meanings === state.branchMeanings,
               start + prefix.count < source.prefix { cached = prefix }
        }
        if let jump = cached, jump.meanings === state.branchMeanings,
           jump.source === source, start + jump.count < limit {
            try JobDeadline.check()
            try spend()
            frame.cursor += jump.count
            point = frame.token(at: frame.cursor - 1).point
            preservePollDistance(afterReading: jump.count)
            return nil
        }
        // Stay bounded even for one-shot definitions. Do not flush a large
        // table during a scan. Existing keys can still refresh their stamp.
        guard branchJumps.count < 8192 || branchJumps[key] != nil else { return nil }
        let meanings = state.branchMeanings ?? BranchMeanings()
        state.branchMeanings = meanings
        return BranchProbe(frame: frame, source: source, meanings: meanings, key: key, start: start, limit: limit)
    }

    func rememberBranch(_ probe: BranchProbe?) {
        guard let probe, probe.frame === frames.last, probe.frame.cursor <= probe.limit,
              probe.meanings === state.branchMeanings, probe.source === probe.frame.conditionalEdges else { return }
        let count = probe.frame.cursor - probe.start - 1
        guard count >= 4, count <= Self.cancellationInterval else { return }
        var key = probe.key
        if probe.frame.cursor <= probe.source.prefix { key.argumentWidths = 0 }
        guard branchJumps.count < 8192 || branchJumps[key] != nil else { return }
        branchJumps[key] = BranchJump(source: probe.source, meanings: probe.meanings, count: count)
    }
}
