// Recognition of the manyfoot 1.11 output protocol. See Notices/Footnote-series.md.
// The saved kernel helpers and the live token lists determine eligibility.
// A package name, a register number or a delegation suffix alone is insufficient.
struct PlainFootnoteSeries {
    struct Entry {
        let register: Int
        let priority: Int
        let rule: String
    }
    let entries: [Entry]

    private static func symbols(_ source: String) -> Result<[TeXSymbol], Error> {
        Result { try EngineJob.standardOutputFontSymbols(source) }
    }
    // Include both arms. In particular, an alternative that appends fresh
    // material in the void case must never pass the empty-page check.
    static let joinNotes = symbols(
        #"\ifMFL@joined#1\else\let\MFL@savedrule\footnoterule\let\MFL@currule\defaultfootnoterule"# +
        #"\ifvoid\footins\let\MFL@curpriority\footnoterulepriority\else\let\MFL@curpriority\m@ne\fi"# +
        #"\let\MFL@elt\@elt\let\@elt\MFL@join\MFL@list\let\@elt\MFL@elt"# +
        #"\MFL@joinedtrue#1\MFL@joinedfalse\let\footnoterule\MFL@savedrule\fi"#)
    static let dispatch = symbols(#"\csname MFL@join\number#2\endcsname{#1}{#2}"#)
    static let joinRule = symbols(
        #"\ifnum#1<\MFL@curpriority\else\let\MFL@currule#2\def\MFL@curpriority{#1}\fi"# +
        #"\ifvoid#5\else\@tempskipa\skip#5\MFL@ifmcol{\divide\@tempskipa\col@number}{}"# +
        #"\edef\MFL@skip{\vskip\the\@tempskipa\relax}\csname MFL@process#4\endcsname#5"# +
        #"\ifvoid\footins\let\footnoterule\MFL@currule\global\setbox\footins\vbox{#3\unvbox#5}"# +
        #"\else\global\setbox\footins\vbox{\unvbox\footins\MFL@skip\MFL@currule#3\unvbox#5}"# +
        #"\fi\let\MFL@curpriority\m@ne\fi"#)
    static let element = symbols(#"\@elt{plain}"#)
}

extension EngineJob {
    private func footnoteProgram(_ name: String, arguments: Int = 0) -> [TeXSymbol]? {
        guard case .macro(let macro)? = getMeaning(controlToken(name)),
              macro.prefix.isEmpty, macro.delimiters.count == arguments,
              macro.delimiters.allSatisfy(\.isEmpty), macro.optionalFirst == nil, macro.documentArguments == nil,
              !macro.isOuter, !macro.isProtected, macro.parameterMarkers.isEmpty, macro.body.count <= 512,
              macro.body.allSatisfy({ !$0.protected && !$0.frozenRelax && !$0.alignmentEnd }) else { return nil }
        return macro.body.map(\.symbol)
    }

    func delegatesFootnoteSeries(_ name: String, to kernel: String) throws -> Bool {
        let saved = "MFL" + kernel
        guard footnoteProgram(name) == [.control("MFL@joinnotes"), .control(saved)] else { return false }
        return try hasKernelMeaning(controlToken(saved), named: kernel)
    }

    // TeX counts conditional tokens by meaning even in skipped input.
    // Keep all conditional commands out of the data positions.
    private func safeInSkippedFootnoteBranch(_ name: String) -> Bool {
        let token = controlToken(name)
        if case .macro(let macro)? = getMeaning(token), macro.isOuter { return false }
        guard let primitive = primitiveName(token) else { return true }
        return conditionalCode(primitive) == nil && !["else", "or", "fi"].contains(primitive)
    }

    // After shipping a page the class runs @floatplacement again. The
    // native quota reset must not swallow an action added to its tail.
    private func plainSeriesWidthRegister() throws -> Int? {
        guard let base = standardOutputMacroSymbols(try Self.kernelControlMeaning("@floatplacement")),
              let placement = footnoteProgram("@floatplacement"),
              placement == base + [.control("MFL@ifmcol"), .character("{", 1), .character("}", 2),
                                   .character("{", 1), .control("MFL@floathook"), .character("}", 2)],
              try hasKernelMeaning(controlToken("MFL@ifmcol"), named: "@secondoftwo"),
              footnoteProgram("MFL@floathook") == [.control("MFL@columnwidth"), .control("columnwidth")],
              case .dimensionRegister(let width)? = getMeaning(controlToken("MFL@columnwidth")),
              try isAllocatedOutputDimension(width),
              case .dimensionRegister(let column)? = getMeaning(controlToken("columnwidth")),
              Self.formatDimensions[column] == "columnwidth" else { return nil }
        return width
    }

    // @floatplacement snapshots the new measure *after* the optional
    // full-width heading, even if an independent clear-page delegate has
    // been restored. The assignment to the live dimension register is local.
    func refreshPlainSeriesWidth() throws {
        guard document, !engineProfile.isJapanese, !usesBuiltinDocumentClass,
              let width = try plainSeriesWidthRegister(),
              let column = state.dimensions["columnwidth"] else { return }
        try setDimension(.numbered(width), column, global: state.globalDefinitions > 0)
    }

    /// Interpret the live list in declaration order. Only plain whole
    /// registers with a single rule selector and no extra hook are modeled.
    func plainFootnoteSeries() throws -> PlainFootnoteSeries? {
        guard !usesBuiltinDocumentClass, !engineProfile.isJapanese, state.customOutputAt == nil,
              state.globalDefinitions == 0, state.holdingInserts <= 0,
              let list = footnoteProgram("MFL@list"), try plainSeriesWidthRegister() != nil,
              primitiveName(controlToken("ifMFL@joined")) == "iffalse",
              footnoteProgram("MFL@joinedtrue") == [.control("let"), .control("ifMFL@joined"), .control("iftrue")],
              footnoteProgram("MFL@joinedfalse") == [.control("let"), .control("ifMFL@joined"), .control("iffalse")],
              footnoteProgram("MFL@joinnotes", arguments: 1) == (try PlainFootnoteSeries.joinNotes.get()),
              footnoteProgram("MFL@join", arguments: 2) == (try PlainFootnoteSeries.dispatch.get()),
              footnoteProgram("MFL@joinrule", arguments: 5) == (try PlainFootnoteSeries.joinRule.get()),
              footnoteProgram("footnoterulepriority") == [.character("1", 12)],
              ["iftrue", "iffalse", "let", "ifvoid", "ifnum", "else", "fi", "def", "csname", "number", "endcsname"]
                .allSatisfy({ isOriginalPrimitive(controlToken($0)) }),
              safeInSkippedFootnoteBranch("defaultfootnoterule"),
              try PlainFootnoteSeries.joinRule.get().compactMap(\.name).allSatisfy({
                  ["ifnum", "ifvoid", "else", "fi"].contains($0) || safeInSkippedFootnoteBranch($0)
              }),
              try hasKernelMeaning(controlToken("m@ne"), named: "m@ne"),
              try hasKernelMeaning(controlToken("footins"), named: "footins"),
              case .characterConstant(let primary)? = getMeaning(controlToken("footins")),
              state.boxes[primary] == nil else { return nil }
        var input = list[...]
        let prefix = try PlainFootnoteSeries.element.get()
        // Exclude the primary, enlargement, scratch and waiting column slots.
        var used = Set([primary, 200, 30, 51])
        var entries: [PlainFootnoteSeries.Entry] = []
        let open = TeXSymbol.character("{", 1), close = TeXSymbol.character("}", 2)
        while !input.isEmpty {
            guard input.starts(with: prefix) else { return nil }
            input = input.dropFirst(prefix.count)
            guard let key = input.popFirst()?.name,
                  case .characterConstant(let index)? = getMeaning(controlToken(key)),
                  (1...254).contains(index), used.insert(index).inserted, state.boxes[index] == nil,
                  let rule = footnoteProgram("MFL@join" + String(index)), rule.count == 9,
                  case .character(let digit, 12) = rule[2], (48...57).contains(digit.value),
                  let selector = rule[5].name, safeInSkippedFootnoteBranch(selector),
                  rule == [.control("MFL@joinrule"), open, rule[2], close, open, rule[5], close, open, close]
            else { return nil }
            entries.append(.init(register: index, priority: Int(digit.value) - 48, rule: selector))
        }
        return PlainFootnoteSeries(entries: entries)
    }

    func hasStandardClearPageHelper(_ name: String) throws -> Bool {
        if try hasKernelMeaning(controlToken(name), named: name) { return true }
        guard name == "@doclearpage", try delegatesFootnoteSeries(name, to: name) else { return false }
        // No additional insertion can enter the native page builder
        // unless the corresponding join has separately been admitted.
        return try plainFootnoteSeries() != nil
    }
}
