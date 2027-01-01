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
    struct Tail {
        let level, type: Int
        let scanDepth: Int
        let caller: SourcePoint
        let mathBox: [TeXToken]
        let padding: Int
    }
    struct Fields {
        let padding: Int
        let value: [TeXToken]
        let page: [TeXToken]
    }
    struct LoadedRecord {
        let body: TeXMacroBody
        let fields: Fields?
    }
    // Argument lookahead can cross a field boundary without storing a
    // replacement or a token list. Do not conflate it with capture.
    var captureScanDepth: Int?
    var loaded: [String: LoadedRecord] = [:]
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
        try validatedReferenceKey(expandList(argument()), for: kind)
    }

    private func validatedReferenceKey(_ tokens: [TeXToken], for kind: ReferenceKeyKind) throws -> String {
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
        let (key, _) = try referenceRecordName(argument())
        let body = try argument()
        // LaTeX also uses this record to store raw class data such as the
        // measured AMS contents indent. Only grouped fields name a reference.
        setTokenMacro("r@" + key, body, global: true)
        let saved = TeXMacroBody(body)
        let incomplete = ReferenceState.LoadedRecord(body: saved, fields: nil)
        guard body.first(where: { $0.symbol.category != 10 })?.symbol.category == 1 else {
            refs.loaded[key] = incomplete
            return
        }
        let pair = try scanArgument(body) { () -> ReferenceState.LoadedRecord? in
            let value = try argument()
            var token = try raw()
            while token?.symbol.category == 10 { token = try raw() }
            guard token?.symbol.category == 1 else {
                while try raw() != nil {}
                return incomplete
            }
            let page = try groupBody()
            // The normal 1.x reader uses just the first two fields.
            // Count up to three further arguments to determine padding
            // if a hook changes the trailer. The full record, including
            // any suffix, remains available to a custom dispatcher.
            var depth = 0, extra = 0
            while let next = try raw() {
                if depth == 0 {
                    if next.symbol.category == 10 { continue }
                    if extra == 3 {
                        while try raw() != nil {}
                        break
                    }
                    // An unbraced UTF-8 scalar can occupy several
                    // argument slots in a byte-oriented profile.
                    extra = min(3, extra + 1 + (splitInputSpelling(next)?.tail.count ?? 0))
                }
                if next.symbol.category == 1 { depth += 1 }
                if next.symbol.category == 2 { depth -= 1 }
            }
            guard depth == 0 else { return nil }
            return ReferenceState.LoadedRecord(body: saved, fields: .init(padding: extra, value: value, page: page))
        }
        refs.loaded[key] = pair
    }

    // Installation and lookup both form the record name in csname
    // context. Do not change how label writes or contents levels expand.
    private func referenceRecordName(_ input: [TeXToken]) throws -> (String, TeXToken) {
        csNameDepth += 1
        defer { csNameDepth -= 1 }
        let tokens = try expandList(input)
        let key = try validatedReferenceKey(tokens, for: .label)
        var record = controlToken("r@" + key)
        if tokens.contains(where: { $0.spelling == .utf8Scalar }) { record.spelling = .utf8ControlName }
        return (key, record)
    }

    // Reuse literal text only when no intervening expansion could change
    // its reader or observe the dispatcher's conditional. The ordinary
    // dispatcher handles paragraph hooks and nonliteral values.
    private func canUseLiteralReference(_ tokens: [TeXToken]) throws -> Bool {
        guard !engineProfile.isJapanese, tokens.count <= Self.cancellationInterval,
              state.xeInterTokenState == 0, afterAssignmentToken == nil else { return false }
        if hookRegistry.startsParagraph || state.tokenLists[12]?.isEmpty == false {
            guard try inHorizontalList() else { return false }
        }
        return tokens.allSatisfy {
            guard case let .character(scalar, category) = $0.symbol,
                  (33...126).contains(scalar.value) else { return false }
            return category == 11 || category == 12
        }
    }

    // A selected field can read past its frame or open or close a
    // condition in the surrounding text. Keep the dispatcher's branch
    // visible to inspection but off the input's real conditional stack.
    var inlineReferenceLevel: Int {
        guard refs.used else { return 0 }
        return inputContext.referenceBranches(in: frames).count
    }

    var inlineReferenceBranch: ReferenceState.Tail? {
        guard refs.used, let top = inputContext.referenceBranches(in: frames).last,
              top.level == conditions.count else { return nil }
        return top
    }

    func finishInlineReference(_ tail: ReferenceState.Tail) throws {
        // Keep 1.x conditionals that span the end of a loaded field.
        // Inserting another branch above a running scanner could close
        // the wrong condition and leave it waiting for its terminator.
        if conditions.count != tail.level || conditions.last?.branch == .scanning {
            try pushExpansion(tail.mathBox)
            return
        }
        // Preserve the 1.x trailer even when a scanner is storing
        // it. Adding a box before a saved period can change a break.
        if isOriginalPrimitive(controlToken("fi")),
           try hasKernelReferenceBox(),
           try hasKernelMeaning(controlToken("@empty"), named: "@empty") {
            try pushExpansion(tail.mathBox)
            return
        }
        // A branch skip, macro argument or general text can read
        // through the field's end, even inside a definition. A synthetic
        // fi could end the skip or be lost in the argument.
        let storing = restrictedScanDepth == refs.captureScanDepth
        if restrictedScanDepth != tail.scanDepth && !storing {
            try pushExpansion(tail.mathBox)
            return
        }
        // Synthetic tokens belong to the call in the manuscript, not
        // the last token of a field read from an auxiliary file.
        func trailerToken(_ name: String) -> TeXToken {
            TeXToken(symbol: generatedControl(name), point: tail.caller)
        }
        let padding = Array(repeating: trailerToken("@empty"), count: tail.padding)
        let box = padding + [trailerToken("null")]
        // A stored list may run any number of times, or never. Save
        // the padding and box without leaving a condition to close.
        if storing {
            try pushExpansion(box)
            return
        }
        // A hook or replacement may inspect or change the tail.
        let level = try beginCondition(type: tail.type)
        conditions[level].branch = .elseBranch
        try pushExpansion(box + [trailerToken("fi")])
    }

    private func hasKernelReferenceBox() throws -> Bool {
        guard hasEmptyBoxHook(Self.everyHBoxRegister),
              isOriginalPrimitive(controlToken("hbox")) else { return false }
        return try hasKernelMeaning(controlToken("null"), named: "null")
    }

    func typesetReference(page: Bool) throws {
        let caller = point
        _ = try takeStar()   // The kernel's starred and unstarred readers share their label fields.
        let name = try argument()
        let (key, record) = try referenceRecordName(name)
        ensureControlName(record)
        let dispatcher = controlToken("@setref")
        refs.used = true

        let selection = page ? "@secondoffive" : "@firstoffive"
        let field = controlToken(selection)
        let kernel = try hasKernelMeaning(dispatcher, named: "@setref")
        var loaded: ReferenceState.LoadedRecord?
        var emptyRecord = false
        if case .macro(let binding)? = getMeaning(record),
           binding.prefix.isEmpty, binding.delimiters.isEmpty {
            if let saved = refs.loaded[key], binding.body.sharesTokens(with: saved.body) {
                loaded = saved
            } else if kernel, try hasKernelMeaning(field, named: selection) {
                // A local definition can be empty even if a nonempty
                // record was loaded. A pair of empty groups is valid.
                emptyRecord = try binding.body.allSatisfy { token in
                    guard token.symbol.category == 10 else { return false }
                    try spend()
                    return true
                }
            }
        }
        // Report missing keys independently of the dispatcher. A wrapper
        // can still delegate to the kernel or provide its own visible text.
        // Do not feed an empty or non-reference auxiliary record to the
        // five-argument selector: it can consume the dispatcher's final \fi.
        let incomplete = emptyRecord || (loaded != nil && loaded?.fields == nil)
        if incomplete || sameMeaning(record, controlToken("relax")) {
            if refs.unresolved.insert(key).inserted { messages.append("Undefined reference '" + key + "'") }
            if kernel || incomplete {
                try push([controlToken("baren@undefinedref")])
                return
            }
        }
        if kernel, let fields = loaded?.fields,
           try hasKernelMeaning(field, named: selection),
           try hasKernelMeaning(controlToken("@empty"), named: "@empty"),
           try hasKernelReferenceBox(),
           ["ifx", "relax", "else", "expandafter", "fi"].allSatisfy({ isOriginalPrimitive(controlToken($0)) }),
           let type = conditionalCode("ifx") {
            let value = page ? fields.page : fields.value
            // Keep the empty math atom at the reader's source location.
            // A scanner reading it as an operand must still report the
            // call in the manuscript, even if the field came from .aux.
            let mathBox = inMathMode ? [controlToken("hbox")] + braceKeyArgument([]) : []
            if value.isEmpty {
                try pushExpansion(mathBox)
                return
            }
            if !inMathMode, try canUseLiteralReference(value) {
                try pushExpansion(value)
                return
            }
            // A paragraph hook can observe the condition or replace
            // the padding and trailer. Keep their lifetime on the
            // field's frame, never on tokens that can be stored.
            try pushExpansion(value)
            guard let frame = frames.last else { throw fail("Missing reference field") }
            frame.referenceTails.append(.init(level: conditions.count, type: type,
                                              scanDepth: restrictedScanDepth, caller: caller,
                                              mathBox: mathBox, padding: fields.padding))
            return
        }

        // The dispatcher sees the resolved control sequence but also
        // receives the original, unexpanded key as its third argument.
        try pushExpansion([dispatcher, record, field] + braceKeyArgument(name))
    }
}
