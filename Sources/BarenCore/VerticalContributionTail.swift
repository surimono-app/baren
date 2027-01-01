import BarenParagraph

/// The source queue and the last node examined by the page builder are
/// distinct in TeX. In particular, \lastskip may see discarded page-top
/// glue, but \unskip can remove only a still pending source contribution.
struct VerticalContributionTail {
    struct Node {
        let type: Int?
        let material: Int?
        // A node can carry either a kern or a penalty. A missing value
        // on that particular node is unknown, not necessarily zero.
        private let value: Int64?
        var penalty: Int64? { type == 13 ? value : nil }
        var kern: Int64? { type == 12 ? value : nil }

        init(_ type: Int?, material: Int? = nil, penalty: Int64? = nil, kern: Int64? = nil) {
            self.type = type
            self.material = material
            switch type {
            case 12: value = kern
            case 13: value = penalty
            default: value = nil
            }
        }

        var standardKern: Int64? {
            guard let type else { return nil }
            return type == 12 ? kern : 0
        }

        var standardPenalty: Int64? {
            guard let type, type != -1 else { return nil }
            return type == 13 ? penalty : 0
        }
    }

    // -1 is the known empty list; nil means the tail cannot be modeled.
    // ParagraphLayout updates this via observeVerticalNode so the float
    // depth boundary and pending kern lookahead change with the node.
    var observed = Node(-1)
    private var sourceSkips: [TeXGlue] = []
    var hasSourceSkips: Bool { !sourceSkips.isEmpty }

    mutating func enqueue(_ glue: TeXGlue) {
        sourceSkips.append(glue)
    }

    /// Detach the queue before processing it. A page break during the
    /// first skip may itself append material or inspect the new tail.
    mutating func takeSourceSkips() -> [TeXGlue] {
        let skips = sourceSkips
        sourceSkips.removeAll()
        return skips
    }

    enum SourceAction: Equatable {
        case consumed
        case proceed
        case drainFirst
    }

    /// Inner measurements have their own horizontal list. The caller
    /// consults this queue only for events on the surrounding list.
    mutating func before(_ event: EngineEvent) -> SourceAction {
        guard hasSourceSkips else { return .proceed }
        switch event {
        case .removeLastGlue:
            sourceSkips.removeLast()
            return .consumed
        case .removeLastPenalty, .removeLastKern:
            return .consumed
        case .text(let text, _) where text.utf8.allSatisfy({ $0 == 32 }):
            return .proceed
        // These change parameters or start a measurement. None adds
        // material to the current vertical list or runs build_page.
        case .beginBoxMeasurement, .completedNaturalBoxPack, .nullSpace(false, _),
             .changeFollowingIndent, .addVerticalGlue, .textBoundary,
             .afterHeading, .fontSelection, .fontFace,
             .paragraphParameters, .dimension, .verticalGlue, .setPreviousParagraphLines, .setPreviousDepth, .fontHyphenation,
             .hyphenationExceptions, .languageHyphenationExceptions,
             .normalRunningFont, .textFontParameter, .fontProtrusionCode, .fontExpansion, .fontExpansionCode:
            return .proceed
        default:
            return .drainFirst
        }
    }

    private(set) var observedGlue: TeXGlue?
    private var retainsGlue = false
    var retainedGlue: TeXGlue? { retainsGlue ? observedGlue : nil }
    private var hasParagraphGlue = false

    /// Starting a paragraph contributes parskip before entering horizontal
    /// mode. Even an empty paragraph leaves unremovable glue of width zero.
    mutating func startParagraph() {
        hasParagraphGlue = true
    }

    var hasProcessedGlue: Bool { observedGlue != nil || hasParagraphGlue }

    mutating func setGlue(_ glue: TeXGlue?, retained: Bool) {
        observedGlue = glue
        retainsGlue = retained
        hasParagraphGlue = false
    }

    mutating func clearGlue() {
        setGlue(nil, retained: false)
    }

    // A pending skip hides any native contribution, which in turn takes
    // precedence over the last node already examined by the page builder.
    func lastSkip(native: EngineEvent?) -> TeXGlue {
        if let glue = sourceSkips.last { return glue }
        if let native { return native.verticalSkipGlue ?? TeXGlue() }
        return observedGlue ?? TeXGlue()
    }

    func lastNodeType(native: EngineEvent?) -> Int? {
        if hasSourceSkips { return 11 }
        guard let native else { return observed.type }
        switch native {
        case .addVerticalGlue, .verticalLeaders: return 11
        case .verticalKern: return 12
        case .primitiveMark, .runningMark, .formattedRunningMark: return 5
        case .penalty: return 13
        case .appendStoredBox(_, _, _, _, _, let snapshot, _):
            guard let box = snapshot?.box else { return nil }
            return box.representedVerticalNodeType ?? (box.verticalList == nil ? 1 : 2)
        default: return 9
        }
    }

    func lastBoxMaterial(native: EngineEvent?) -> Int? {
        hasSourceSkips || native != nil ? nil : observed.material
    }

    /// With no pending node, let the caller consult the page builder.
    func pendingPenalty(native: EngineEvent?) -> Int64? {
        if hasSourceSkips { return 0 }
        guard let native else { return nil }
        if case .penalty(let value, _) = native { return value }
        return 0
    }

    func pendingKern(native: EngineEvent?) -> Int64? {
        if hasSourceSkips { return 0 }
        guard let native else { return nil }
        if case .verticalKern(let amount) = native { return amount }
        return 0
    }
}
