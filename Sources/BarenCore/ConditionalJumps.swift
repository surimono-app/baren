// Both literal ends of a validated replacement can be reused unconditionally.
// A span crossing a marker also needs a per-call proof that each substituted
// token is inert and every parameter occupies the same number of slots.
// Each control in a substituted list also needs the same live branch roles.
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
final class BranchMeanings {
    static func role(of name: String?, conditionalCode: (String) -> Int?) -> String? {
        guard let name else { return nil }
        if name == "fi" || name == "else" || name == "or" { return name }
        // A skipped alias of either continuation can still fail checkOuter
        // inside an acquisition. Rebinding one invalidates the proof.
        if EngineJob.isBodyContinuationName(name) { return name }
        return conditionalCode(name) == nil ? nil : "if"
    }
}

extension TeXState {
    mutating func defineSymbol(_ target: TeXDefinitions.Destination, as value: TeXMeaning,
                               conditionalCode: (String) -> Int?) {
        // Match primitiveName and skipBranch. Skipped tests are never
        // evaluated, so any two opening conditionals have the same role.
        func role(_ meaning: TeXMeaning?) -> String? {
            let name: String?
            switch meaning {
            case nil: name = target.symbol.name
            case .alias(let original)?: name = original.name
            default: return nil
            }
            return BranchMeanings.role(of: name, conditionalCode: conditionalCode)
        }
        let previous = branchMeanings
        let old = definitions.replace(target, with: value, observingPrevious: previous != nil)
        if let previous, role(old) == role(value) { branchMeanings = previous }
    }
}

struct BranchAddress: Hashable {
    let identifier: ObjectIdentifier
    // Nonnegative from the beginning or strictly negative from the end.
    let offset: Int
    let stopAtElse: Bool
    // Zero for the original, substitution-independent prefix/suffix.
    var argumentWidths: UInt64 = 0
    var acquiringFont = false
}

struct BranchJump {
    // Retain the source so the address cannot be reused by a new definition.
    let source: ConditionalEdges
    let meanings: BranchMeanings
    let count: Int
}

enum BranchScan {
    case scan(BranchProbe?)
    case end
    case otherwise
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
    private func currentBranchMeanings() -> BranchMeanings {
        if let stamp = state.branchMeanings { return stamp }
        let stamp = BranchMeanings()
        state.branchMeanings = stamp
        return stamp
    }

    // The skipped input is never expanded. A single control can occupy a
    // literal slot only while it is neither a test nor an else/or/fi. Check
    // the stamp again at the scan, since the replacement may execute a
    // definition before the branch. Never certify active or flagged tokens.
    func skippedControlProof(_ token: TeXToken) -> BranchMeanings? {
        guard case .control(let name) = token.symbol, !token.protected, !token.frozenRelax,
              !Self.isBodyContinuationName(name),
              !token.alignmentEnd, token.alignmentRead == 0,
              BranchMeanings.role(of: primitiveName(token), conditionalCode: conditionalCode) == nil else { return nil }
        return currentBranchMeanings()
    }

    // Only an ordinary scan can establish the interior length. On a hit
    // the terminator still needs its own live meaning and input checks.
    func startBranchScan(stopAtElse: Bool) throws -> BranchScan {
        guard !hasDefinedOuterMacro, alignmentAllowsBatchRead,
              let frame = frames.last, frame.reader == nil, frame.optionExecution == nil,
              let source = frame.conditionalEdges else { return .scan(nil) }
        let start = frame.cursor
        let offset: Int, limit: Int
        var widths: UInt64 = 0
        if frame.conditionalArgumentWidths != 0, start < frame.tokenCount - source.suffix,
           frame.conditionalMeanings == nil || frame.conditionalMeanings === state.branchMeanings {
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
            return .scan(nil)
        }
        // Inside an already indexed definition two interior tokens are
        // enough to replace repeated raw reads by a single cursor move.
        // The terminator must be in the same verified range.
        guard start + 2 < limit else { return .scan(nil) }
        let key = BranchAddress(identifier: ObjectIdentifier(source), offset: offset,
                                stopAtElse: stopAtElse, argumentWidths: widths,
                                acquiringFont: nfssBodyAcquisition != nil)
        // A terminator before the first marker is independent of every
        // argument. A fully certified call can reuse that entry too.
        var cached = branchJumps[key]
        if widths != 0, start + 2 < source.prefix, cached?.meanings !== state.branchMeanings {
            var prefixKey = key
            prefixKey.argumentWidths = 0
            if let prefix = branchJumps[prefixKey], prefix.meanings === state.branchMeanings,
               start + prefix.count < source.prefix { cached = prefix }
        }
        if let jump = cached, jump.meanings === state.branchMeanings,
           jump.source === source, start + jump.count < limit {
            try JobDeadline.check()
            try spend()
            if let probe = state.definitions.pickupProbe {
                for i in start..<(start + jump.count) { probe.read(frame.token(at: i).symbol, skipped: true) }
            }
            frame.cursor += jump.count
            point = frame.token(at: frame.cursor - 1).point
            if jump.count < Self.cancellationInterval, nfssBodyAcquisition == nil,
               execution.available(before: inputBudget.stepLimit) > 0 {
                let last = frame.token(at: frame.cursor)
                if !last.protected, !last.frozenRelax, !last.alignmentEnd, last.alignmentRead == 0,
                   let name = primitiveName(last, skipped: true), name == "fi" || (name == "else" && stopAtElse) {
                    try consumeBatchTerminator(last, in: frame, after: jump.count)
                    return name == "fi" ? .end : .otherwise
                }
            }
            execution.preservePollDistance(afterReading: jump.count)
            return .scan(nil)
        }
        // Stay bounded even for one-shot definitions. Do not flush a large
        // table during a scan. Existing keys can still refresh their stamp.
        guard branchJumps.count < 8192 || branchJumps[key] != nil else { return .scan(nil) }
        let meanings = currentBranchMeanings()
        return .scan(BranchProbe(frame: frame, source: source, meanings: meanings, key: key, start: start, limit: limit))
    }

    func rememberBranch(_ probe: BranchProbe?) {
        guard let probe, probe.frame === frames.last, probe.frame.cursor <= probe.limit,
              probe.meanings === state.branchMeanings, probe.source === probe.frame.conditionalEdges else { return }
        let count = probe.frame.cursor - probe.start - 1
        guard count >= 2, count <= Self.cancellationInterval else { return }
        var key = probe.key
        if probe.frame.cursor <= probe.source.prefix { key.argumentWidths = 0 }
        guard branchJumps.count < 8192 || branchJumps[key] != nil else { return }
        branchJumps[key] = BranchJump(source: probe.source, meanings: probe.meanings, count: count)
    }
}
