// Reset patterns derived from amsclass.dtx, amsmath.dtx and wrapfig.sty retain
// LPPL-1.3c-or-later. See Notices/LaTeX-command-format.md.
// Line-number reset patterns adapted from lineno under LPPL-1.3c-or-later.
// See Notices/Line-number-output.md.
import BarenParagraph

struct LocalParagraphReset: Sendable, Equatable {
    enum Numbering: Sendable { case none, beforeWrapping, afterWrapping }
    let wrappedRegister: Int?
    let numbering: Numbering
    let equations: Bool
}

struct StandardOutputPersistentLayout: Equatable {
    let dimensions: [String: Int64]
    let glues: [GlueRegister: TeXGlue]
    let paragraph: ParagraphParameters

    init(_ state: TeXState, zeroSkipIndex: Int) {
        dimensions = state.dimensions.filter { EngineJob.layoutDefaults[$0.key] != nil || ["z@", "p@"].contains($0.key) }
        glues = state.glues.filter { register, _ in
            if case .parameter = register { return true }
            return register == .numbered(zeroSkipIndex)
        }
        paragraph = state.paragraph
    }
}

extension EngineJob {
    // A direct local reset expands even under protect=noexpand. The reset
    // interpreter executes these assignments; the robust kernel wrapper
    // keeps its original protection behavior.
    func runningSloppyReset() throws -> RunningSloppyReset? {
        let token = controlToken("sloppy")
        if try hasKernelMeaning(token, named: "sloppy") { return .standard }
        guard state.globalDefinitions == 0, !assignmentPrefixes.contains(.global), afterAssignmentToken == nil,
              let symbols = standardOutputMacroSymbols(getMeaning(token)) else { return nil }
        if symbols == (try Self.standardOutputFontSymbols(#"\tolerance9999 \emergencystretch 3em\relax"#)),
           ["tolerance", "emergencystretch", "relax"].allSatisfy({ isOriginalPrimitive(controlToken($0)) }) {
            return .stretch
        }
        if engineProfile.isJapanese,
           symbols == (try Self.standardOutputFontSymbols(#"\tolerance9999\hbadness9999\hfuzz.5\p@ \vfuzz.5\p@"#)),
           ["tolerance", "hbadness", "hfuzz", "vfuzz"].allSatisfy({ isOriginalPrimitive(controlToken($0)) }),
           case .dimensionRegister(11)? = getMeaning(controlToken("p@")), state.dimensions["p@"] == 65536 {
            return .fuzz
        }
        return nil
    }

    func hasStandardOutputResetMeaning(_ name: String) throws -> Bool {
        if name == "sloppy" { return try runningSloppyReset() != nil }
        return try hasKernelMeaning(controlToken(name), named: name)
    }

    private func hasLocalLineNumberReset() throws -> Bool {
        guard ["iftrue", "iffalse"].contains(primitiveName(controlToken("ifLineNumbers")) ?? ""),
              primitiveName(controlToken("@@@par")) == "par",
              ["ifx", "fi"].allSatisfy({ isOriginalPrimitive(controlToken($0)) }),
              standardOutputMacroSymbols(getMeaning(controlToken("LineNumbersfalse"))) ==
                [.control("let"), .control("ifLineNumbers"), .control("iffalse")],
              let reset = standardOutputMacroSymbols(getMeaning(controlToken("nolinenumbers"))) else { return false }
        return reset == (try Self.standardOutputFontSymbols(
            #"\LineNumbersfalse\let\@@par\@@@par"#
            + #"\ifx\@par\linenumberpar\let\@par\@@@par\fi"#
            + #"\ifx\par\linenumberpar\let\par\@@@par\fi"#))
    }

    // The local paragraph reset is live code: the token recognizer
    // only establishes which controls it can change. All assignments still
    // run inside the standard output group.
    func localParagraphReset() throws -> LocalParagraphReset? {
        guard let stock = standardOutputMacroSymbols(try Self.kernelControlMeaning("@arrayparboxrestore")),
              var actual = standardOutputMacroSymbols(getMeaning(controlToken("@arrayparboxrestore"))),
              state.globalDefinitions == 0, !assignmentPrefixes.contains(.global), afterAssignmentToken == nil,
              isOriginalPrimitive(controlToken("let")), isOriginalPrimitive(controlToken("def")),
              isOriginalPrimitive(controlToken("iffalse")) else { return nil }
        // Each package prepends its own action. Keep the order in the
        // snapshot so a later redefinition cannot swap the two programs.
        let numbers: [TeXSymbol] = [.control("ifLineNumbers"), .control("nolinenumbers"), .control("fi")]
        let outerNumbers = actual.starts(with: numbers)
        if outerNumbers {
            guard state.lineNumberOutputAt != nil, try hasLocalLineNumberReset() else { return nil }
            actual.removeFirst(numbers.count)
        }
        // Only recognize idle wrapfig with unchanged saved commands.
        // The interpreter still executes both prefixes in their live order.
        var wrapped: Int?
        if actual.starts(with: [.control("let"), .control("everypar"), .control("WF@@everypar")]) {
            let prefix = try Self.standardOutputFontSymbols(
                #"\let\everypar\WF@@everypar\everypar\expandafter{\the\WF@everypar}"#
                + #"\let\parshape\@@parshape\let\@setpar\@@setpar"#)
            guard actual.starts(with: prefix),
                  case .tokenRegister(12)? = getMeaning(controlToken("everypar")),
                  case .tokenRegister(12)? = getMeaning(controlToken("WF@@everypar")),
                  case .tokenRegister(let id)? = getMeaning(controlToken("WF@everypar")), id != 12,
                  state.tokenLists[id]?.isEmpty != false,
                  isOriginalPrimitive(controlToken("parshape")),
                  sameMeaning(controlToken("parshape"), controlToken("@@parshape")),
                  try hasKernelMeaning(controlToken("@setpar"), named: "@setpar"),
                  sameMeaning(controlToken("@setpar"), controlToken("@@setpar")),
                  case .characterConstant(let box)? = getMeaning(controlToken("WF@box")),
                  state.boxes[Int(box)] == nil,
                  case .countRegister(let lines)? = getMeaning(controlToken("c@WF@wrappedlines")),
                  state.counts[lines, default: 0] == 0,
                  ["expandafter", "the"].allSatisfy({ isOriginalPrimitive(controlToken($0)) }) else { return nil }
            wrapped = id
            actual.removeFirst(prefix.count)
        }
        let suffix = try Self.standardOutputFontSymbols(
            #"\ingather@false\inalign@false\default@tag"#
            + #"\let\spread@equation\@spread@equation\let\reset@equation\@empty"#
            + #"\def\print@eqnum{\tagform@\theequation}\def\incr@eqnum{\refstepcounter{equation}\let\incr@eqnum\@empty}"#)
        let innerNumbers = wrapped != nil && !outerNumbers && actual.starts(with: numbers)
        if innerNumbers {
            guard state.lineNumberOutputAt != nil, try hasLocalLineNumberReset() else { return nil }
            actual.removeFirst(numbers.count)
        }
        let numbering: LocalParagraphReset.Numbering = outerNumbers ? .beforeWrapping
            : (innerNumbers ? .afterWrapping : .none)
        if actual == stock {
            guard numbering != .none || wrapped != nil else { return nil }
            return LocalParagraphReset(wrappedRegister: wrapped, numbering: numbering, equations: false)
        }
        guard actual == stock + suffix else { return nil }
        for (name, lhs, rhs) in [("ingather@false", "ifingather@", "iffalse"),
                                 ("inalign@false", "ifinalign@", "iffalse"),
                                 ("default@tag", "tag", "dft@tag")] {
            let expected: [TeXSymbol] = [.control("let"), .control(lhs), .control(rhs)]
            guard standardOutputMacroSymbols(getMeaning(controlToken(name))) == expected else { return nil }
        }
        return LocalParagraphReset(wrappedRegister: wrapped, numbering: numbering, equations: true)
    }

    // Running text has already been packed. A local equation or tolerance
    // assignment may change the text produced by an arbitrary head or foot.
    // For a one-page override inspect the command chosen for *that* page,
    // including aliases, instead of the class's ordinary running fields.
    private func checkResetRunningMaterial(changed: Bool, localReset: LocalParagraphReset?) throws {
        guard let context = standardOutputPageContext else {
            throw fail("Missing physical page during paragraph reset")
        }
        let directSloppy = try !hasKernelMeaning(controlToken("sloppy"), named: "sloppy")
        let transition = context.transition
        // Only the matching live fields ran this reset while being packed.
        // A late change to the style name alone cannot supply that evidence.
        if let packed = transition.runningFieldReset {
            guard transition.styleOverride == nil,
                  packed.indexed == (try hasIndexedRunningHeads()),
                  packed.indexed || engineProfile.isJapanese || packed.localReset != nil,
                  packed.classHeadID == state.classHeadID,
                  (packed.localReset != nil) == changed, packed.localReset == localReset,
                  packed.sloppy == (try runningSloppyReset()) else {
                throw fail("Running material changed after page packaging")
            }
            return
        }
        guard changed || directSloppy || context.usesIndexedSize else { return }
        if let request = transition.styleOverride {
            guard !changed || localReset != nil else {
                throw fail("A live array paragraph reset with nonstandard running material is unsupported")
            }
            if request.resetsTopSkip {
                try checkClassStyleOverride(transition)
                return
            }
            if transition.standardParagraphResetStyle == request.style,
               standardOutputMacroSymbols(getMeaning(controlToken("@empty"))) == [],
               isOriginalPrimitive(controlToken("let")) {
                if request.style == .empty {
                    try checkEmptyRunningFields(transition)
                    return
                }
                if request.style == .plain, try hasKernelMeaning(controlToken(request.command), named: "ps@plain"),
                   isOriginalPrimitive(controlToken("def")), isOriginalPrimitive(controlToken("hfil")),
                   hasStandardOutputDecimalFolio() {
                    return
                }
            }
        } else if let style = transition.standardParagraphResetStyle, hasStandardOutputStockRunningMaterial(style) {
            return
        }
        throw fail("A live array paragraph reset with nonstandard running material is unsupported")
    }

    func executeStandardOutputParagraphReset(selector: String?) throws -> String? {
        var finalSelector = selector
        let changed = try !hasKernelMeaning(controlToken("@arrayparboxrestore"), named: "@arrayparboxrestore")
        let localReset = try changed ? localParagraphReset() : nil
        try checkResetRunningMaterial(changed: changed, localReset: localReset)
        // Only local paragraph settings can be discarded with the output
        // group. A global update must not leave the engine and the suspended
        // page builder with different settings for subsequent paragraphs.
        let depth = saved.count
        guard let outer = saved.last else { throw fail("Missing standard output paragraph reset group") }
        guard case .skipRegister(let zeroSkipIndex)? = getMeaning(controlToken("z@skip")) else {
            throw fail("A nonregister zero skip in the standard output paragraph reset is unsupported")
        }
        let zeroSkip = glue(.numbered(zeroSkipIndex))
        if changed, zeroSkip != TeXGlue() {
            throw fail("Changed zero skip in the standard output paragraph reset is unsupported")
        }
        let persistent = StandardOutputPersistentLayout(outer, zeroSkipIndex: zeroSkipIndex)
        let geometryNames = ["paperwidth", "paperheight", "textwidth", "textheight", "leftmargin", "topmargin",
                             "oddsidemargin", "evensidemargin", "headheight", "headsep", "footskip", "columnsep",
                             "columnseprule", "hsize", "vsize", "hoffset", "voffset", "maxdepth", "topskip", "fontsize", "z@", "p@"]
        let geometry = geometryNames.map { state.dimensions[$0] }
        let page = state.counts[0]
        // The already-packed page cannot be rebuilt after a callback changes
        // one of the commands or color values used by its omitted wrapper.
        // Register identity matters as well as its current value. Rebinding
        // headheight to another register changes the omitted vbox operation
        // without changing the old register's entry in the dimensions table.
        let drawingNames = geometryNames + ["shipout", "vbox", "hbox", "setbox", "box", "unvbox", "moveright", "vskip",
                            "normalcolor", "default@color", "color@hbox", "color@endbox", "hb@xt@", "@begindvi",
                            "@thehead", "@thefoot", "@themargin", "if@specialpage", "@specialstyle",
                            "@outputbox", "@tempboxa", "@height", "@depth", "@width", "@typeset@protect",
                            "z@skip", "@colht", "baselineskip", "lineskip", "lineskiplimit", "normalsfcodes",
                            "let", "global", "begingroup", "endgroup", "aftergroup", "relax", "ifodd", "if@twoside",
                            "dp", "ht", "hfil", "vfil", "set@typeset@protect"]
        let drawing = drawingNames.map { getMeaning(controlToken($0)) }
        let eventStart = events.count
        // Baren's guarded @parboxrestore has a float-specific implementation.
        // Here its original expansion calls the current array helper once,
        // then restores the line-break alias; do not bypass package wrappers.
        try scanArgument([controlToken("baren@standardoutputreset")]) {
            try drainStandardOutputActions(allowParagraphReset: true)
        }
        guard saved.count == depth, let restored = saved.last else {
            throw fail("Unbalanced standard output paragraph reset group")
        }
        guard persistent == StandardOutputPersistentLayout(restored, zeroSkipIndex: zeroSkipIndex) else {
            throw fail("Persistent layout changes in the standard output paragraph reset are unsupported")
        }
        guard glue(.numbered(zeroSkipIndex)) == zeroSkip else {
            throw fail("Changed zero skip in the standard output paragraph reset is unsupported")
        }
        guard geometry == geometryNames.map({ state.dimensions[$0] }), state.counts[0] == page else {
            throw fail("Page geometry or folio changes in the standard output paragraph reset are unsupported")
        }
        for (name, meaning) in zip(drawingNames, drawing) {
            let token = controlToken(name)
            guard sameMeaning(meaning, getMeaning(token), leftSymbol: token.symbol, rightSymbol: token.symbol) else {
                throw fail("Changed drawing commands in the standard output paragraph reset are unsupported")
            }
        }
        if changed {
            if let localReset {
                guard try localParagraphReset() == localReset else {
                    throw fail("The paragraph reset changed while preparing the standard page")
                }
            }
            guard (state.tokenLists[Self.everyHBoxRegister]?.isEmpty ?? true),
                  (state.tokenLists[Self.everyVBoxRegister]?.isEmpty ?? true) else {
                throw fail("Box callbacks in the standard output paragraph reset are unsupported")
            }
            if pageProfileActive, !usesBuiltinDocumentClass { finalSelector = try validateStandardOutputFonts(.pageReset) }
            for name in ["reset@font", "sloppy"] {
                guard try hasStandardOutputResetMeaning(name) else {
                    throw fail("A redefined " + name + " during standard page output is unsupported")
                }
            }
        }
        try checkResetRunningMaterial(changed: changed, localReset: localReset)
        events.removeSubrange(eventStart..<events.count)
        return finalSelector
    }
}
