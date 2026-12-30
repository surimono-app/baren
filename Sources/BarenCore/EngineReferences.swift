// Labels keep their counter value at the label's input position. Their page is
// known only once the containing line ships. A later job reads the resulting
// TeX source with the same tokenizer and macro expander as any other input.
struct ReferenceState {
    struct PendingLabel {
        let value, title, target, extra: [TeXToken]
        enum Occurrence {
            case original
            case pendingDuplicate
            case alreadyReported
        }
        let occurrence: Occurrence
    }
    struct Fields {
        let value: [TeXToken]
        let page: [TeXToken]
    }
    var loaded: [String: Fields] = [:]
    var emitted: Set<String> = []
    // Only completed boxes can have been discarded. Keep two labels in
    // one open list under the ordinary first-destination rule.
    var labelsInOpenBoxes: [Int: [String]] = [:]
    var boxedLabels: Set<String> = []
    // An occurrence withheld from physical output may still live in a
    // saved box. Reusing it restores the ordinary duplicate-label rule.
    var withheld: Set<String> = []
    var writtenLabels: Set<String> = []
    // A re-ordered top float can be the first physical occurrence. Remember
    // it until the original is written, without counting early warnings twice.
    var pendingFirstWrites: Set<String> = []
    var repeatedWithoutWrite: Set<String> = []
    var unresolved: Set<String> = []
    var initialLists: [String: String] = [:]
    var replayingAuxiliary = false
    var used = false
    var openedDocumentAuxiliary = false
    var customAuxiliaryWrites = false
    var writeEnabled = true
    var handledLastPage: Int64?
    var missedLastPage = false
    var observedLastPage = false
    var pendingPhysicalPages: (count: Int64, mainStream: Bool)?
    var initialAux: String?
    var initialPartAux: [String: String] = [:]
}

extension EngineJob {
    // Expandable field access (ltxref.dtx) and the generic record reader
    // (ltlabels.dtx). Preserve the kernel's normal expansion and grouping.
    // See Notices/LaTeX-command-format.md (LPPL-1.3c-or-later).
    static let expandableReferenceDefinitions = #"""
    \def\@kernel@pageref@exp#1{\csname cs_if_exist:cTF\endcsname
       {r@#1}{\csname tl_item:cn\endcsname{r@#1}{2}}{0}}
    \def\@kernel@ref@exp#1{\csname cs_if_exist:cTF\endcsname
       {r@#1}{\csname tl_item:cn\endcsname{r@#1}{1}}{0}}
    """#

    static let referenceRecordKernel = #"""
    \def\@newl@bel#1#2#3{{%
      \@ifundefined{#1@#2}%
        \relax
        {\gdef\@multiplelabels{%
           \@latex@warning@no@line{There were multiply-defined labels}}%
         \@latex@warning@no@line{Label `#2' multiply defined}}%
      \global\@namedef{#1@#2}{#3}}}
    \@onlypreamble\@newl@bel
    \let\@multiplelabels\relax
    """#

    // End-of-document comparison in ltmiscen.dtx, kept separate from
    // record installation to preserve source locations in the format.
    static let finalReferenceComparison = #"""
    \def\@testdef#1#2#3{%
      \def\reserved@a{#3}\expandafter\ifx\csname #1@#2\endcsname
        \reserved@a\else\@tempswatrue\fi}
    """#

    static let savedSetRefDefinitions = #"""
    % Packages save this dispatcher before replacing it. Its two-field
    % compatibility padding also belongs to the saved (unlinked) path.
    \def\@setref#1#2#3{%
      \ifx#1\relax
        \protect\G@refundefinedtrue
        \nfss@text{\reset@font\bfseries ??}%
        \@latex@warning{Reference `#3' on page \thepage \space undefined}%
      \else
        \expandafter#2#1\@empty\@empty\@empty\null
      \fi}
    \long\def\@firstoffive#1#2#3#4#5{#1}
    \long\def\@secondoffive#1#2#3#4#5{#2}
    """#

    // The format initializes the target to maxdimen. The auxiliary
    // record replaces it with a decimal macro on subsequent runs.
    static let unknownLastPage: Int64 = 1_073_741_823

    func lastPhysicalPageTarget() throws -> Int64 {
        guard case .macro(let macro)? = state.definitions[.control("@abspage@last")],
              macro.prefix.isEmpty, macro.delimiters.isEmpty, !macro.body.isEmpty,
              macro.body.count <= 10 else { throw fail("Invalid last physical page record") }
        var value: Int64 = 0
        for token in macro.body {
            guard case .character(let digit, 12) = token.symbol, (48...57).contains(digit.value) else {
                throw fail("Invalid last physical page number")
            }
            value = value * 10 + Int64(digit.value - 48)
        }
        guard value <= Self.unknownLastPage else { throw fail("Last physical page number out of range") }
        return value
    }

    func loadPreviousTotalPages() throws {
        let target = try lastPhysicalPageTarget()
        if target != Self.unknownLastPage {
            setTokenMacro("PreviousTotalPages", symbolList(String(target), point), global: true)
        }
    }

    func predictLastPhysicalPage() throws {
        guard try lastPhysicalPageTarget() == Self.unknownLastPage else { return }
        try synchronizeOutputParameters()
        let next = state.counts[shipoutRegister, default: 0] + 1
        setTokenMacro("@abspage@last", symbolList(String(next), point), global: true)
    }

    func finishPhysicalPageRecord() throws {
        let count = state.counts[shipoutRegister, default: 0]
        if count != 0, refs.handledLastPage != nil || hasStandardOutputHookCode("shipout/lastpage") {
            refs.observedLastPage = true
            refs.missedLastPage = refs.handledLastPage != count
            if refs.missedLastPage && (!refs.writeEnabled || outputProduct == .events || interaction != nil) {
                throw fail("The final shipout layer requires another auxiliary pass")
            }
        }
        guard refs.writeEnabled, count != 0 else { return }
        let mainStream: Bool
        if case .characterConstant(1)? = state.definitions[.control("@auxout")] {
            mainStream = io.writers[1] == io.auxPath
        } else { mainStream = false }
        refs.pendingPhysicalPages = (count, mainStream)
        try writePhysicalPageRecordIfNeeded()
        // The kernel rereads the new global definition in the aux group,
        // before enddocument/afteraux. PreviousTotalPages stays unchanged.
        setTokenMacro("@abspage@last", symbolList(String(count), point), global: true)
    }

    func writePhysicalPageRecordIfNeeded() throws {
        // Like the other format boilerplate, leave this line out of the
        // public auxiliary output unless a document observes it. A first
        // use in an afteraux hook still participates in stabilization.
        guard refs.observedLastPage, let record = refs.pendingPhysicalPages else { return }
        guard record.mainStream else { throw fail("Redirected last-page auxiliary record is unsupported") }
        let count = record.count
        guard (1..<Self.unknownLastPage).contains(count) else { throw fail("Invalid physical page count") }
        try appendOutput("\\gdef \\@abspage@last{\(count)}\n", to: io.auxPath)
        refs.used = true
        refs.pendingPhysicalPages = nil
    }

    func beginReferences() throws {
        refs.openedDocumentAuxiliary = true
        if refs.writeEnabled { io.writers[1] = io.auxPath }
        if let input = try virtualInput(io.auxPath) {
            refs.initialAux = input.text
            try readFile(io.auxPath, makeAtLetter: true)
        }
    }

    enum ReferenceKeyKind { case label, contentsLevel }

    func referenceKey(for kind: ReferenceKeyKind = .label) throws -> String {
        let tokens = try expandList(argument())
        var key = ""
        for token in tokens {
            guard case let .character(scalar, category) = token.symbol else {
                throw fail("Unsupported character in reference key")
            }
            // The key travels through a literal \newlabel record. Accept
            // internal word spaces only when reading it back preserves the
            // same tokens. Contents levels also form command names.
            if kind == .label && scalar == " " && category == 10 {
                guard !key.isEmpty, !key.hasSuffix(" ") else { throw fail("Invalid label spacing") }
            } else if !(scalar.properties.isAlphabetic || scalar.properties.numericType != nil ||
                        ":._-/+@".unicodeScalars.contains(scalar) ||
                        (kind == .label && scalar == "?" && category == 12)) {
                throw fail("Unsupported character in reference key")
            }
            key.unicodeScalars.append(scalar)
        }
        guard !key.isEmpty, key.utf8.count <= 1024 else { throw fail("Invalid reference key length") }
        guard !key.hasSuffix(" ") else { throw fail("Invalid label spacing") }
        return key
    }

    var hasLabelHook: Bool { document && hookRegistry["label"]?.hasContributions == true }

    // Math is scanned before its box exists. Return its zero-width nodes
    // to that list so the selected style and actual shipout own them.
    func defineLabel(at source: SourcePoint, mathNode: ((DeferredMathOperation) -> Void)? = nil) throws {
        let key = try referenceKey()
        try observePDFDestinationFeature(document ? [.target, .logicalAnchor]
            : [.target, .logicalAnchor, .unclassifiedAnchor], at: source)
        if document, engineProfile == .pdfTeX { pdfResources.anchorOrigins.note(.label, key) }
        let level = scanningInternalVerticalList && verticalBoxLevels.last?.packingNodes == true
            ? verticalBoxLevels.indices.last : nil
        func placeLabel() {
            // Reclaiming a withheld name is provisional too. Its new box
            // may itself never appear on a page.
            if document {
                let vbox = verticalBoxLevels.last.flatMap { $0.packingNodes ? $0.group : nil }
                let math = innerMathList != nil ? horizontalBoxGroups.keys.max() : nil
                let choice = mathNode == nil ? nil : groups.lastIndex { $0.kind == .mathChoice }.map { $0 + 1 }
                if let depth = [vbox, math, choice, storedBoxGroups.keys.max(), measuredGroups.keys.max()]
                    .compactMap({ $0 }).max() {
                    refs.labelsInOpenBoxes[depth, default: []].append(key)
                }
            }
            if let mathNode {
                mathNode(.destination(key))
            } else if let level {
                verticalBoxLevels[level].nodes.append(.destination(key, source))
            } else {
                emit(document ? .inlineAnchor(key, source) : .anchor(key, source))
            }
        }
        // Raw TeX has a named destination without an auxiliary record.
        guard document else { placeLabel(); return }
        // A saved output box may have been reinserted by ordinary TeX
        // between the original discard and this label. Let the builder
        // see those nodes before offering their name to another anchor.
        if refs.withheld.contains(key), !isRunningNativeCustomOutput, !isMeasuringNativeColumn {
            try advanceLayoutProbe()
            if pageProbe?.ownsDestination(key) == true { refs.withheld.remove(key) }
        }
        // A discarded box (including an unselected mathchoice branch)
        // cannot own a later physical destination.
        if refs.boxedLabels.contains(key), !isRunningNativeCustomOutput, !isMeasuringNativeColumn {
            try advanceLayoutProbe()
            if pageProbe?.ownsDestination(key) == false, !refs.writtenLabels.contains(key),
               !refs.withheld.contains(key) {
                refs.emitted.remove(key)
            }
            refs.boxedLabels.remove(key)
        }
        var occurrence = ReferenceState.PendingLabel.Occurrence.original
        if refs.emitted.insert(key).inserted {
            placeLabel()
        } else if refs.writeEnabled, try state.customOutputAt != nil || needsLiveColumnStart() || needsLiveNativeColumnOutput()
                    || (floatConstruction.hasBox && !refs.withheld.contains(key)) {
            // A natural cut or a float queue can read several definitions ahead. Keep all
            // later occurrences pending, even after a discard, so the first
            // actual write in the returned column owns the destination.
            occurrence = .pendingDuplicate
        } else if refs.withheld.contains(key) {
            // A returned write can already precede us in the contribution
            // list. Built-in and two-column output cannot recover it from
            // a live column. Never silently attach its name to this label.
            guard !io.needsDestinationRecovery([key]) else {
                throw fail("Recovering an earlier label write requires live single-column output", at: source)
            }
            refs.withheld.remove(key)
            placeLabel()
        } else {
            occurrence = .alreadyReported
            if !refs.writeEnabled { refs.repeatedWithoutWrite.insert(key) }
            messages.append("Label '" + key + "' multiply defined")
        }
        // A vertical label inserts a write/anchor after the heading. The
        // kernel's closing space hook restores the no-break penalty even with
        // auxiliary-file writes disabled. Horizontal labels keep their glue.
        if sameMeaning(controlToken("if@nobreak"), controlToken("iftrue")) || hasPendingRunIn {
            try push([controlToken("ifvmode"), controlToken("nobreak"), controlToken("fi")])
        }
        guard refs.writeEnabled else { return }
        func capture(_ name: String) throws -> [TeXToken] {
            try expandList([controlToken(name)], use: .diagnostic)
        }
        let protect = TeXSymbol.control("protect")
        let oldProtect = state.definitions[protect]
        state.definitions[protect] = state.definitions[.control("@unexpandable@protect")]
        defer { state.definitions[protect] = oldProtect }
        let record = try ReferenceState.PendingLabel(value: capture("@currentlabel"), title: capture("@currentlabelname"),
                                                     target: capture("@currentHref"), extra: capture("@kernel@reserved@label@data"),
                                                     occurrence: occurrence)
        if let id = try fileOperation(.label(auxiliaryStream(), key, record), immediate: false, at: source,
                                      emitNode: level == nil && mathNode == nil) {
            if let mathNode {
                mathNode(.stream(id: id, savesPosition: false))
            } else if let level {
                verticalBoxLevels[level].nodes.append(.deferredIO(id, savesPosition: false, source))
            }
        }
    }

    func readLabel() throws {
        let key = try referenceKey()
        let body = try argument()
        // LaTeX also uses this record to store raw class data such as the
        // measured AMS contents indent. Only grouped fields name a reference.
        setTokenMacro("r@" + key, body, global: true)
        guard body.first(where: { $0.symbol.category != 10 })?.symbol.category == 1 else {
            refs.loaded.removeValue(forKey: key)
            return
        }
        let pair = try scanArgument(body) { () -> ReferenceState.Fields? in
            let value = try argument()
            var token = try raw()
            while token?.symbol.category == 10 { token = try raw() }
            let page = token?.symbol.category == 1 ? try groupBody() : nil
            // The complete payload remains available to class macros through
            // r@key. Reading a label never expands its extra fields.
            while try raw() != nil {}
            return page.map { ReferenceState.Fields(value: value, page: $0) }
        }
        refs.loaded[key] = pair
    }

    func typesetReference(page: Bool) throws {
        _ = try takeStar()   // The kernel's starred and unstarred readers share their label fields.
        let key = try referenceKey()
        refs.used = true
        if let fields = refs.loaded[key] {
            var tokens = page ? fields.page : fields.value
            // The kernel ends a resolved reference with an empty hbox. In
            // math it is an ordinary atom, including when followed by a script.
            if inMathMode { tokens += [controlToken("hbox")] + braceKeyArgument([]) }
            try push(tokens)
        } else {
            if refs.unresolved.insert(key).inserted { messages.append("Undefined reference '" + key + "'") }
            try push([controlToken("baren@undefinedref")])
        }
    }
}
