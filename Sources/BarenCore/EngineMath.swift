// LaTeX-derived parts of this file are adapted for Baren and remain under LPPL-1.3c-or-later.
// See Notices/LaTeX-command-format.md for original sources, changes, and maintenance.

extension EngineJob {
    // These expl3 operations set definitions or put tokens back on the input.
    // Process their output with the current math scanner and group stack.
    private static let mathTokenOperations: Set<String> = [
        "baren@locrescan", "baren@globrescan", "baren@mapprop", "baren@mapseq", "baren@tablecolumns", "baren@mapclist",
        "baren@csnew", "baren@csset", "baren@csgset", "baren@csnewprotected",
        "baren@cssetprotected", "baren@csgsetprotected",
    ]

    /// Convert dimension operands while the caller's TeX registers and the
    /// input token stream are still available. `primitiveName` preserves the
    /// meaning of a command saved with \let even after the name is redefined.
    func mathCommandFragment(_ command: String, scannedGlues: inout [ScannedMathGlue],
                             extendedFamily: inout Int?) throws -> String? {
        func capture(_ value: TeXGlue, mu: Bool) -> String {
            let captured = ScannedMathGlue(value: value, mu: mu)
            scannedGlues.append(captured)
            mathLastSkip = captured
            return ScannedMathGlue.marker
        }
        if MathSymbol.named[command] != nil || MathAccent.named[command] != nil || LargeMathOperator.named[command] != nil || LimitPlacement(rawValue: command) != nil { return "\\" + command + " " }
        if let space = NamedMathSpace(command) {
            return capture(space.read(glue(.muParameter(space.register))), mu: true)
        }
        switch command {
        case "char": return try mathCharacterFragment(eightBitCharacterCode(), extendedFamily: &extendedFamily)
        case "$": return "\\mathchar 36 " // LaTeX's mathdollar is fixed to the operators family.
        case "leavevmode": return ""  // Already in horizontal math mode.
        case "unhbox", "unhcopy":
            // LaTeX's \leavevmode expands even in math. TeX returns from
            // unpackage on a void register before checking list types.
            let index = try boxIndex()
            guard state.boxes[index] == nil else {
                throw fail("Cannot unbox a nonvoid box in math mode")
            }
            return ""
        case "baren@mathalphabet":
            try selectMathAlphabet()
            return ""
        case "left", "right":
            return "\\" + command + " " + (try scanDelimiterFragment())
        case "mathord", "mathop", "mathbin", "mathrel", "mathopen", "mathclose", "mathpunct", "mathinner", "smash",
             "sqrt", "root", "of", "sqrtsign", "lbrace", "rbrace", "lfloor", "rfloor", "lceil", "rceil",
             "langle", "rangle", "vert", "Vert", "|", "backslash", "{", "}", "mathchoice", "over", "atop", "overline", "underline",
             "displaystyle", "textstyle", "scriptstyle", "scriptscriptstyle":
            return "\\" + command + " "
        case "tmspace":
            let sign = try argument()
            let amount = try argument()
            _ = try argument() // Text-mode dimension in LaTeX's three-argument helper.
            guard sign.count == 1, let symbol = sign[0].symbol.literal, symbol == "+" || symbol == "-" else {
                throw fail("Expected a sign in tmspace")
            }
            let value = try scanArgument(sign + amount) { try readGlue(mu: true) }
            return capture(value, mu: true)
        case " ":
            let specified = glue(.parameter("spaceskip"))
            if specified != TeXGlue() { return capture(specified, mu: false) }
            let font = try selectedTextFont()
            let changes = fontParameters[FontInstance(name: font.name, size: font.size)]
            return capture(font.metrics.controlSpace(at: font.size, overrides: changes), mu: false)
        case "quad", "qquad":
            let font = try selectedTextFont()
            guard let quad = font.metrics.quad(at: font.size) else { throw fail("Cannot measure the current math quad") }
            return "\\kern " + String(quad * (command == "quad" ? 1 : 2)) + "sp "
        case "penalty": return "\\penalty " + String(try integer()) + " "
        case "/":
            // In a math list the italic-correction primitive inserts a
            // zero kern. Its presence still separates adjacent noads.
            return "\\kern 0sp "
        case "kern":
            mathLastKernSP = try readDimension()
            return "\\kern " + String(mathLastKernSP) + "sp "
        case "mkern":
            mathLastKernSP = try readDimension(mu: true)
            return muKern(mathLastKernSP)
        case "hskip", "mskip":
            let mu = command == "mskip"
            return try capture(readGlue(mu: mu), mu: mu)
        case "radical", "delimiter":
            return "\\" + command + " " + String(try integer()) + " "
        case "mathaccent", "mathchar":
            let code = effectiveMathCode(try integer(), extendedFamily: &extendedFamily)
            return "\\" + command + " " + String(code) + " "
        case "vrule":
            var result = "\\vrule "
            while true {
                var matched = false
                for key in ["width", "height", "depth"] where try glueKeyword(key) {
                    result += key + String(try readDimension()) + "sp "
                    matched = true
                    break
                }
                if !matched { return result }
            }
        case "above":
            return "\\above " + String(try readDimension()) + "sp "
        case "overwithdelims", "atopwithdelims", "abovewithdelims":
            let delimiters = try scanDelimiterFragment() + scanDelimiterFragment()
            let thickness = command == "abovewithdelims" ? String(try readDimension()) + "sp " : ""
            return "\\" + command + " " + delimiters + thickness
        default:
            guard let fill = FixedGlue(command, along: .horizontal) else { return nil }
            return capture(fill.value, mu: false)
        }
    }
    private func effectiveMathCode(_ code: Int, extendedFamily: inout Int?) -> Int {
        guard code >> 12 == 7 else { return code }
        if (0...15).contains(state.mathFamily) { return state.mathFamily * 256 + (code & 255) }
        if engineProfile.isJapanese, (16...255).contains(state.mathFamily) {
            extendedFamily = state.mathFamily
        }
        return code
    }

    // Both a chardef and \char consult the current mathcode. A mathchardef
    // instead stores the class/family/slot directly and bypasses this lookup.
    // LaTeX's rule is a natural hbox (ltboxes.dtx), including in math.
    // Keep the original dimension tokens until that box is entered: its
    // everyhbox hook and local register values can affect the dimensions.
    private func queueMathRule(at source: SourcePoint) throws {
        func control(_ name: String) -> TeXToken { TeXToken(symbol: .control(name), point: source) }
        let open = TeXToken(symbol: .character("{", 1), point: source)
        let close = TeXToken(symbol: .character("}", 2), point: source)
        let lift = try option() ?? [control("z@")]
        let width = try argument()
        let height = try argument()
        var tokens = [control("hbox"), open]
        for (register, operand) in [("@tempdima", lift), ("@tempdimb", width), ("@tempdimc", height)] {
            tokens.append(contentsOf: [control("setlength"), control(register), open])
            tokens.append(contentsOf: operand)
            tokens.append(close)
        }
        tokens.append(contentsOf: [control("advance"), control("@tempdimc"), control("@tempdima"),
                                   control("vrule"), control("@width"), control("@tempdimb"),
                                   control("@height"), control("@tempdimc"), control("@depth"),
                                   TeXToken(symbol: .character("-", 12), point: source), control("@tempdima"), close])
        try push(tokens)
    }

    private func mathCharacterFragment(_ character: Int, extendedFamily: inout Int?) throws -> String {
        // A wide \chardef is a character number, never a packed mathcode.
        guard (0...255).contains(character) else {
            throw fail("Unicode math character outside the eight-bit font is unavailable")
        }
        let code = state.mathCodes[character] ?? Self.formatMathCode(character)
        if code == 0x8000 {
            guard let scalar = Unicode.Scalar(character) else { throw fail("Invalid math character code") }
            let active = TeXToken(symbol: .active(scalar), point: point)
            guard isDefined(active.symbol) else { throw fail("Undefined active math character: " + String(scalar)) }
            try push([active])
            return ""
        }
        return "\\mathchar " + String(effectiveMathCode(code, extendedFamily: &extendedFamily)) + " "
    }

    private func muKern(_ scaled: Int64) -> String {
        "\\mkern " + printScaled(scaled).dropLast(2) + "mu "
    }

    // TeX consults delcode only when a delimiter is being scanned. Its
    // ordinary mathcode still applies to the same character elsewhere.
    private func scanDelimiterFragment() throws -> String {
        // A control sequence rebound to \relax behaves like the primitive,
        // including when it used to denote the requested delimiter.
        var token = try expandedOperand("delimiter")
        while primitiveName(token) == "relax" { token = try expandedOperand("delimiter") }
        if let name = primitiveName(token) {
            if name == "delimiter" { return "\\delimiter " + String(try integer()) + " " }
            if MathDelimiterCode.named[name] != nil || name == "|" { return "\\" + name + " " }
        }
        if let character = mathSymbol(token).literal?.unicodeScalars.first {
            let index = Int(character.value)
            let value = state.delCodes[index] ?? Self.formatDelCodes[index] ?? -1
            if value >= 0 { return "\\delimiter " + String(value) + " " }
        }
        throw fail("Missing delimiter: " + token.symbol.notation)
    }

}

enum MathDelimiter {
    case dollar, doubleDollar, bracket, latexBracket, parenthesis, tabular
    var inline: Bool { self == .dollar || self == .parenthesis || self == .tabular }
    var doubleShift: Bool { self == .doubleDollar || self == .latexBracket }
}

extension EngineJob {
    private func isMathTextSelection(_ token: TeXToken, name: String?) -> Bool {
        switch name {
        case "baren@fontrequest", "selectfont", "baren@selectfontafterrequest", "baren@updatesize":
            return true
        default: break
        }
        // A fresh text font can require the full shape loader and a
        // package callback. Only admit these operations during acquisition.
        guard nfssBodyAcquisition != nil else { return false }
        switch name {
        case "baren@nfssbodyloaded", "baren@nfssbodyselected", "try@load@fontshape", "uppercase", "lowercase":
            return true
        case "pdffontexpand": return engineProfile.usesPDFTeXPrimitives
        default:
            if case .textFont? = getMeaning(token) { return true }
            return false
        }
    }

    func mathSymbol(_ token: TeXToken) -> TeXSymbol {
        if case .alias(let original)? = getMeaning(token) { return original }
        return token.symbol
    }

    func currentMathFontParameters(settingFamilies: Bool = false) throws -> MathParameters {
        var geometry = MathParameters(nullDelimiterSpaceSP: state.dimensions["nulldelimiterspace"]!,
                                      scriptSpaceSP: state.dimensions["scriptspace"]!,
                                      surroundSP: state.dimensions["mathsurround"]!,
                                      usesComputerModern: fontProfile == .computerModern,
                                      delimiterFactor: state.delimiterFactor,
                                      delimiterShortfallSP: state.dimensions["delimitershortfall"]!,
                                      familyFaces: try versionFaces())
        // NFSS can release a local selector at the end of a nested
        // formula. TeX keeps its physical registers until another selector
        // reuses the slot. The outer list may still reference that number.
        if !settingFamilies, let installed = mathFonts.lastSettings {
            for (family, face) in installed.parameters.familyFaces where geometry.familyFaces[family] == nil {
                geometry.familyFaces[family] = face
            }
        }
        if fontProfile == .computerModern, let request = state.font.selectedRequestSP,
           let selected = state.dimensions["fontsize"] {
            // A scaled or fixed text face does not change the NFSS sizes
            // requested for the three independent math registers.
            let scaled = state.font.face.hasDeclaredSize && state.font.declaredSizeSP == selected && selected != request
            let optical = MathLayout.stockSizes[request] == nil &&
                (selected == request || selected == StockTextFace.canonicalSize(request))
            if scaled || optical { geometry.requestedFontSizeSP = request }
        }
        let requested = state.font.selectedRequestSP ?? state.dimensions["fontsize", default: 655360]
        geometry.declaredSizes = declaredMathSizes[requested]
        // A restoration hook can typeset a box while the surrounding text
        // still has a different size. Its math uses the installed registers.
        if !settingFamilies, let installed = mathFonts.lastSettings,
           installed.size != state.dimensions["fontsize"], let sizes = mathFonts.lastSizes {
            geometry.declaredSizes = sizes
        }
        try addDeclaredMathFonts(to: &geometry)
        return geometry
    }

    // TeX checks installed family-2 and family-3 metrics before converting
    // even an empty formula, with a missing symbol parameter taking priority.
    private func checkDeclaredStockMathParameters(_ parameters: MathParameters) throws {
        let stockSymbols = "OMS/cmsy/m/n"
        // An alternate symbol face has not passed this finite gate, so do
        // not issue a lower-priority extension error for this formula.
        guard parameters.usesComputerModern, engineProfile.usesPDFTeXPrimitives,
              (parameters.familyFaces[2] ?? Self.defaultSymbolFaces[2]) == stockSymbols else { return }
        for (family, descriptor, lastParameter, role) in [
            (2, stockSymbols, 22, "symbol"),
            (3, FontIdentifiers.stockExtensionFace, 13, "extension"),
        ] {
            guard (parameters.familyFaces[family] ?? Self.defaultSymbolFaces[family]) == descriptor,
                  let selected = parameters.declaredFonts[descriptor] else { continue }
            var catalog = try MathFont.catalog.get()
            let styles = [selected.text, selected.script, selected.scriptscript]
            if !styles.allSatisfy({ catalog[$0.name] != nil }) {
                // Admit a mixed stock-symbol check only with an existing
                // compact style and exact bundled metrics for every declared
                // selector. An unavailable font may stop before after_math,
                // even if its family is not used in the formula's body.
                guard family == 2, styles.contains(where: { catalog[$0.name] != nil }) else { return }
                for faces in parameters.declaredFonts.values {
                    for font in [faces.text, faces.script, faces.scriptscript] where catalog[font.name] == nil {
                        guard (font.name.hasPrefix("lm") || font.name.hasPrefix("rm-lm")),
                              let packed = try LatinModernMetrics.bundledMetric(named: font.name) else { return }
                        catalog[font.name] = packed
                    }
                }
            }
            // Zero is a valid present word. Check the actual resolved scale.
            guard styles.allSatisfy({ catalog[$0.name]?.mathParameter(lastParameter, at: $0.sizeSP) != nil }) else {
                throw fail("Math formula deleted: Insufficient " + role + " fonts")
            }
        }
    }

    func scanMath(at start: SourcePoint, delimiter: MathDelimiter) throws {
        guard !isPackingRunningHead else {
            throw fail("Math font state inside a running head is unsupported", at: start)
        }
        guard !preamble || !measuredGroups.isEmpty || (storesBoxWrites && delimiter.inline) else {
            throw fail("Math before begin of document")
        }
        guard !inMathMode, saved.count < 512 else { throw fail("Nested math or group limit exceeded") }
        // Entering horizontal mode before scanning a formula can add
        // an empty line if a box operand changes a page dimension.
        // Keep only the count here. The inline event still opens the
        // paragraph, then applies any assignment made while scanning.
        let paragraphMath = delimiter.inline && delimiter != .tabular && !inRestrictedHorizontalBox &&
            (tabularCellDepth ?? 0) <= (verticalBoxLevels.last?.group ?? 0)
        if paragraphMath { pendingLineCounts.append((verticalBoxLevels.count, nil)) }
        defer { if paragraphMath { pendingLineCounts.removeLast() } }
        let depth = saved.count
        beginGroup(.mathShift, semi: true)
        var displayStart: (width: Int64, indent: Int64)?
        if !delimiter.inline {
            let skips = displaySkips
            let hasSkips = skips.above != nil || skips.below != nil || skips.aboveShort != nil || skips.belowShort != nil
            let bracketWidth: Int64?
            if (delimiter == .bracket || delimiter == .latexBracket), fontProfile == .computerModern,
               pageProfileActive, hasSkips, let width = state.dimensions["linewidth"] {
                bracketWidth = width * 39_322 / 65_536
            } else { bracketWidth = nil }
            // TeX ends the preceding paragraph before everydisplay and the
            // display body run. AMS's openup must only spread the display rows.
            emit(.beginDisplayMath(implicitParagraph: hasSkips, verticalBracketWidthSP: bracketWidth, start))
            try advanceLayoutProbe()
            let line = pageProbe?.currentDisplayLine
            let width = line?.widthSP ?? state.dimensions["textwidth", default: 0]
            let indent = line?.indentSP ?? 0
            displayStart = (width, indent)
            state.dimensions["displaywidth"] = width
            state.dimensions["displayindent"] = indent
        }
        state.mathFamily = -1
        inMathMode = true
        let outerPacking = mathPackingRevision
        mathPackingRevision = nil
        defer { mathPackingRevision = outerPacking }
        let surroundingLastKern = mathLastKernSP
        let surroundingLastSkip = mathLastSkip
        mathLastKernSP = 0
        mathLastSkip = nil
        let surroundingMathList = innerMathList
        innerMathList = delimiter.inline
        defer { inMathMode = false; innerMathList = surroundingMathList; mathLastKernSP = surroundingLastKern; mathLastSkip = surroundingLastSkip }
        if let every = state.tokenLists[delimiter.inline ? 13 : 14] { try push(every) }
        // NFSS surrounds the user hook with its size check. In particular,
        // nested math in amstext must restore the outer script sizes on exit.
        try push([controlToken("check@mathfonts")])
        var arrayFormats: [MathArrayFormat] = []
        var arrayGroups: [(depth: Int, format: Int)] = []
        var arrayTemplateContexts: [PrimitiveAlignmentEntry?] = []
        let surroundingAlignment = primitiveAlignmentEntry
        defer { primitiveAlignmentEntry = surroundingAlignment }
        var numberedBody: (source: String, left: Bool, glues: [ScannedMathGlue], families: [Int: Int])?
        var extendedFamilies: [Int: Int] = [:]
        var scannedGlues: [ScannedMathGlue] = []
        // The parser reads glue operands from a side table. Track the
        // contiguous tail of this list, independently of earlier groups
        // and the separate list opened for an equation number.
        var trailingGlues = 0
        var kernBeforeGlues: Int64 = 0
        var capturedBoxes: [MathBox] = []
        var verticalBoxSource: String?
        var onlyDigitBoxes = true
        var tabular: (box: StoredHorizontalBox, centered: Bool)?
        var deferredOperations: [DeferredMathOperation] = []
        var nestedLists = 0
        // A mathchoice opens four consecutive subsidiary lists at this depth.
        var remainingChoices: [Int: Int] = [:]
        var discretionaries: [DiscretionaryLists] = []
        var source = ""
        var alignedDisplay = false
        var hasLabelMaterial = false
        var alignedRows: [PackedVerticalNode] = []
        var alignedIndent: Int64 = 0
        var length = 0

        while let token = try raw(ordinaryExecution: true) {
            if let depth = arrayGroups.last?.depth, saved.count == depth,
               let entry = primitiveAlignmentEntry, entry.replaysTerminator,
               !entry.active, !entry.arrayMathShiftFinished, mathSymbol(token).category == 3 {
                invalidateMathAlignmentPacking()
                entry.arrayMathShiftFinished = true
                continue
            }
            innerMathList = delimiter.inline || nestedLists > 0 || numberedBody != nil || !arrayGroups.isEmpty
            if try expandOne(token) { continue }
            let name = primitiveName(token)
            let symbol = mathSymbol(token)
            // An alignment closes with assignments and the math shift. These
            // operations can have effects without adding a formula fragment,
            // so source.isEmpty alone cannot enforce the closing boundary.
            if alignedDisplay, let name {
                switch name {
                case "label", "baren@recordlabel", "immediate", "typeout",
                     "aftergroup", "afterassignment", "begin", "begingroup", "setbox",
                     "box", "copy", "vsplit", "raise", "lower", "leaders", "cleaders", "xleaders":
                    throw fail("Material after display alignment is unsupported", at: token.point)
                default: break
                }
            }
            // The label command can expand a hook before its record
            // appears, even with auxiliary writes disabled.
            if name == "label" || name == "baren@recordlabel" { hasLabelMaterial = true }
            if name == "begin" || name == "end" {
                let environmentTokens = try argument()
                let environment = try textValue(environmentTokens)
                guard environment != "document" else { throw fail("Unclosed math before the end of the document") }
                if name == "begin" { try beginEnvironment(environment, nameTokens: environmentTokens) } else { try endEnvironment(environment, nameTokens: environmentTokens) }
                continue
            }
            switch getMeaning(token) {
            case .countRegister?, .dimensionRegister?, .skipRegister?, .tokenRegister?, .muSkipRegister?:
                try execute(token)
                continue
            default: break
            }
            if name == "setbox" {
                try observeMathBox { try executeNestedBoxAssignment(token) }
                continue
            }
            if name == "textfont" {
                // Family fonts are read at list conversion. Limit assignments
                // to the surrounding shift, before material or an equation tag.
                guard saved.count == depth + 1, source.isEmpty, !alignedDisplay,
                      !hasLabelMaterial, numberedBody == nil, state.globalDefinitions == 0 else {
                    throw fail("Only a local textfont assignment at the start of math is supported", at: token.point)
                }
                try assignMathTextFontZero(at: token.point)
                continue
            }
            if name == "baren@textfont" {
                // The stock shape commands share a text-mode italic correction
                // helper. In math, give the current NFSS wrapper both the
                // declaration and its body, as \DeclareTextFontCommand does.
                // amstext replaces the wrapper to select the right script size.
                let face = try argument(), body = try argument()
                try pushExpansion([controlToken("nfss@text")] + braceKeyArgument(face + body))
                continue
            }
            if name == "halign" {
                guard !delimiter.inline, saved.count == depth + 1, source.isEmpty, !hasLabelMaterial,
                      numberedBody == nil, !alignedDisplay else {
                    throw fail("Display alignment must be the only material in its math list")
                }
                invalidateMathAlignmentPacking()
                alignedDisplay = true
                emit(.beginDisplayAlignment(displaySkips, indent: state.dimensions["displayindent", default: 0], start))
                try advanceLayoutProbe()
                let displayPreviousDepth = pageProbe?.currentPreviousDepth ?? InterlineGap.ignoredDepth
                let nodes: [PackedVerticalNode]
                inMathMode = false
                innerMathList = nil
                verticalBoxLevels.append(InternalVerticalMode(group: saved.count, previousDepth: displayPreviousDepth))
                do {
                    defer {
                        verticalBoxLevels.removeLast()
                        inMathMode = true
                        innerMathList = false
                    }
                    nodes = try horizontalAlignment(at: token.point)
                }
                alignedRows = nodes
                alignedIndent = state.dimensions["displayindent", default: 0]
                continue
            }
            if name == "eqno" || name == "leqno" {
                guard !alignedDisplay else { throw fail("An aligned display cannot have a separate equation tag") }
                guard !delimiter.inline, saved.count == depth + 1, numberedBody == nil else { throw fail("Misplaced equation number") }
                numberedBody = (source, name == "leqno", scannedGlues, extendedFamilies)
                extendedFamilies = [:]
                scannedGlues = []
                trailingGlues = 0
                source = ""
                mathLastKernSP = 0
                mathLastSkip = nil
                beginGroup(.mathShift, semi: true)
                state.mathFamily = -1
                continue
            }
            if try closesMath(symbol, name: name, delimiter: delimiter, at: start) {
                let number = numberedBody.map {
                    EquationNumber(source: source, left: $0.left, scannedGlues: scannedGlues,
                                   extendedFamilies: extendedFamilies, tracingLostChars: state.tracingLostChars)
                }
                if let body = numberedBody {
                    guard saved.count == depth + 2 else { throw fail("Unclosed group inside equation number") }
                    try endGroup(semi: true)
                    source = body.source
                    scannedGlues = body.glues
                    extendedFamilies = body.families
                }
                if groups.last?.kind == .mathLeft { throw fail("Missing right delimiter before end of math") }
                guard saved.count == depth + 1 else { throw fail("Unclosed assignment group in math") }
                var geometry = try currentMathFontParameters()
                if delimiter == .dollar {
                    try checkDeclaredStockMathParameters(geometry)
                }
                if delimiter.inline {
                    geometry.binaryOperatorPenalty = state.paragraph.binaryOperatorPenalty
                    geometry.relationPenalty = state.paragraph.relationPenalty
                }
                // A dynamically allocated alphabet remains available after the
                // shift. Only glb@settings installs sizes and clears invalidation.
                mathFonts.lastSettings?.parameters = geometry
                // Keep the shift-local override out of the installed NFSS settings.
                geometry.localTextFontZero = state.localMathTextFontZero
                geometry.thinMuGlue = glue(.muParameter("thinmuskip"))
                geometry.mediumMuGlue = glue(.muParameter("medmuskip"))
                geometry.thickMuGlue = glue(.muParameter("thickmuskip"))
                geometry.arrayFormats = arrayFormats
                geometry.capturedBoxes = capturedBoxes
                geometry.hasDigitChoices = onlyDigitBoxes && capturedBoxes.count == 4
                // The parser flattens captured boxes into math runs. Remember
                // a sole vertical node, never infer it from the flattened ink.
                geometry.isSoleVerticalBox = capturedBoxes.count == 1 && source == verticalBoxSource
                geometry.discretionaries = discretionaries
                geometry.scannedGlues = scannedGlues
                geometry.extendedFamilies = extendedFamilies
                geometry.tracingLostChars = state.tracingLostChars
                geometry.deferredOperations = deferredOperations
                geometry.equationNumber = number
                if alignedDisplay {
                    guard source.isEmpty else { throw fail("Material after display alignment is unsupported") }
                    // TeX appends the display's outer skips only after the
                    // alignment and following assignments have completed.
                    emit(.startDisplayAlignmentRows(displaySkips, indent: alignedIndent, start))
                    try appendDisplayAlignment(alignedRows, width: state.dimensions["displaywidth", default: 0], at: start)
                    emit(.endDisplayAlignment(displaySkips, start))
                } else if delimiter == .tabular {
                    // The kernel uses a math shift around exactly one vertical
                    // box. Keep its text roles, source points and deferred I/O
                    // instead of flattening its rows into formula glyphs.
                    guard let table = tabular, source.isEmpty, deferredOperations.isEmpty, !hasLabelMaterial,
                          scannedGlues.isEmpty, discretionaries.isEmpty, geometry.surroundSP == 0 else {
                        throw fail("Extra math material around a text tabular is unsupported", at: start)
                    }
                    var box = table.box
                    if table.centered {
                        let math = MathLayout(baseSize: state.dimensions["fontsize", default: 655360],
                            metrics: try selectedTextFont().metrics, parameters: geometry)
                        let extent = box.height + box.depth
                        box.height = try math.tabularAxis() + math.half(extent)
                        box.depth = extent - box.height
                    }
                    try appendStoredBox(box, at: start)
                } else if delimiter.inline {
                    emit(.inlineMath(source, start, geometry))
                    if paragraphMath, let lines = pendingLineCounts.last?.lines {
                        emit(.setPreviousParagraphLines(lines))
                    }
                } else {
                    let skips = displaySkips
                    let hasSkips = skips.above != nil || skips.below != nil || skips.aboveShort != nil || skips.belowShort != nil
                    if delimiter == .bracket || delimiter == .latexBracket, fontProfile == .computerModern, pageProfileActive, hasSkips, let width = state.dimensions["linewidth"] {
                        geometry.verticalBracketWidthSP = width * 39_322 / 65_536
                    }
                    if let displayStart {
                        if state.dimensions["displaywidth"] != displayStart.width {
                            geometry.displayWidthOverrideSP = state.dimensions["displaywidth"]
                        }
                        if state.dimensions["displayindent"] != displayStart.indent {
                            geometry.displayIndentOverrideSP = state.dimensions["displayindent"]
                        }
                    }
                    if geometry != .standard { emit(.configuredDisplayMath(source, start, hasSkips ? skips : nil, geometry)) }
                    else if hasSkips { emit(.spacedDisplayMath(source, start, skips)) }
                    else { emit(.displayMath(source, start)) }
                }
                try endGroup(semi: true)
                try releaseTemporaryAlphabets()
                if !delimiter.inline { try push([controlToken("ignorespaces")]) }
                return
            }

            var fragment: String
            var extendedFamily: Int?
            if name == "rule" {
                try queueMathRule(at: token.point)
                continue
            }
            if name == "baren@recordlabel" || (name == "label" && !hasLabelHook) {
                guard assignmentPrefixes.isEmpty else { throw fail("Invalid assignment before math label") }
                var nodes: [DeferredMathOperation] = []
                try defineLabel(at: token.point) { nodes.append($0) }
                fragment = ""
                for operation in nodes {
                    guard deferredOperations.count < 65_536 else { throw fail("Deferred math operation limit exceeded") }
                    fragment += "\\barenio " + String(deferredOperations.count) + " "
                    deferredOperations.append(operation)
                }
            } else if name == "special" || (name == "pdfcolorstack" && engineProfile == .pdfTeX) {
                guard deferredOperations.count < 65_536 else { throw fail("Deferred math operation limit exceeded") }
                let operation: DeferredMathOperation
                if name == "pdfcolorstack" {
                    operation = .color(try pdfColorStackSpecial(at: token.point, deferredInMath: true))
                } else {
                    operation = try readMathSpecial(token)
                }
                fragment = "\\barenio " + String(deferredOperations.count) + " "
                deferredOperations.append(operation)
            } else if name == "pdfsavepos" || name == "write" || name == "openout" || name == "closeout" {
                let id: Int
                if name == "pdfsavepos" { id = try appendSavedPosition(at: token.point, emitNode: false) }
                else {
                    guard let captured = try outputCommand(name!, immediate: false, at: token.point, emitNode: false) else {
                        throw fail("Missing deferred math operation")
                    }
                    id = captured
                }
                guard deferredOperations.count < 65_536 else { throw fail("Deferred math operation limit exceeded") }
                fragment = "\\barenio " + String(deferredOperations.count) + " "
                deferredOperations.append(.stream(id: id, savesPosition: name == "pdfsavepos"))
            } else if name == "discretionary" || name == "-" {
                guard discretionaries.count < 4096 else { throw fail("Too many discretionary lists in a formula") }
                fragment = "\\barendisc " + String(discretionaries.count) + " "
                let lists = name == "-" ? implicitDiscretionary(at: token.point) : try readDiscretionary(at: token.point)
                discretionaries.append(lists)
            } else if name == "array" {
                guard saved.count < 510, arrayFormats.count < 1024 else { throw fail("Array nesting or count limit exceeded") }
                invalidateMathAlignmentPacking()
                let format = try readMathArrayFormat()
                fragment = "\\barenarray " + String(arrayFormats.count) + " "
                arrayFormats.append(format)
                beginGroup(.alignment, semi: true)
                state.tokenLists[Self.everyCRRegister] = [] // Kernel \ialign
                assign(.control("\\"), .alias(.control("baren@arraycr")), global: false)
                beginGroup(.alignment, semi: true)
                // Each array cell starts its own inline formula. Ending
                // the alignment groups restores the surrounding family.
                state.mathFamily = -1
                arrayGroups.append((saved.count, arrayFormats.count - 1))
                pendingLineCounts.append((verticalBoxLevels.count, 0))
                arrayTemplateContexts.append(primitiveAlignmentEntry)
                let entry = PrimitiveAlignmentEntry(
                    after: [TeXToken(symbol: .character("$", 3), point: token.point)], replaysTerminator: true)
                primitiveAlignmentEntry = entry
                entry.begin(group: alignmentGroupDepth, scan: restrictedScanDepth, stream: inputContext.streamDepth)
            } else if let active = arrayGroups.last, symbol.category == 4 || name == "baren@arraycr" || name == "cr" || name == "endarray" {
                guard saved.count == active.depth else { throw fail("Unbalanced group at array cell boundary") }
                arrayFormats[active.format].cellTracingLostChars.append(state.tracingLostChars)
                invalidateMathAlignmentPacking()
                if let entry = primitiveAlignmentEntry {
                    if entry.moreColumns != nil && !entry.arrayMathShiftFinished {
                        throw fail("Array cell template's closing math shift was consumed")
                    }
                    entry.active = false
                }
                var extra: Int64 = 0
                if name == "baren@arraycr" {
                    _ = try takeStar()
                    if let optional = try option() { extra = try scanArgument(optional) { try readDimension() } }
                }
                try endGroup(semi: true)
                if symbol.category != 4 { try checkArrayRowHook() }
                if name == "endarray" {
                    arrayGroups.removeLast()
                    pendingLineCounts.removeLast()
                    try endGroup(semi: true)
                    primitiveAlignmentEntry = arrayTemplateContexts.removeLast()
                    fragment = "\\barenend "
                } else {
                    beginGroup(.alignment, semi: true)
                    state.mathFamily = -1
                    primitiveAlignmentEntry?.begin(group: alignmentGroupDepth, scan: restrictedScanDepth,
                                                   stream: inputContext.streamDepth)
                    fragment = symbol.category == 4 ? "\\barencell " : "\\barenrow " + String(extra) + "sp "
                }
            } else if symbol.category == 1 || name == "bgroup" || name == "begingroup" {
                guard saved.count < 512 else { throw fail("Group nesting limit exceeded") }
                let kind: GroupKind
                if name == "begingroup" { kind = .semiSimple }
                else if let remaining = remainingChoices[saved.count] {
                    kind = .mathChoice
                    remainingChoices[saved.count] = remaining > 1 ? remaining - 1 : nil
                } else { kind = .math }
                beginGroup(kind, semi: name == "begingroup")
                if name != "begingroup" { nestedLists += 1 }
                fragment = name == "begingroup" ? "" : "{"
            } else if symbol.category == 2 || name == "egroup" || name == "endgroup" {
                guard saved.count > depth + 1 else { throw fail("Unexpected end of group in math") }
                guard groups.last?.kind != .mathLeft else { throw fail("Missing right delimiter before end of group") }
                try endGroup(semi: name == "endgroup")
                if name != "endgroup" { nestedLists -= 1 }
                fragment = name == "endgroup" ? "" : "}"
            } else if let name, ["hbox", "vbox", "vtop", "vcenter", "box", "copy", "vsplit", "raise", "lower",
                                 "leaders", "cleaders", "xleaders"].contains(name) {
                let captured: StoredHorizontalBox?
                let isLeader = name == "leaders" || name == "cleaders" || name == "xleaders"
                let shifted = name == "raise" || name == "lower"
                let shift = shifted ? try readDimension() * (name == "lower" ? 1 : -1) : 0
                let operand: TeXToken
                if isLeader {
                    operand = try expandedNonRelaxOperand("math leader box")
                    guard let kind = primitiveName(operand), ["hbox", "vbox", "vtop", "box", "copy"].contains(kind) else {
                        throw fail("Expected a box for a math leader", at: operand.point)
                    }
                } else { operand = shifted ? try expandedNonRelaxOperand("shifted math box") : token }
                captured = try observeMathBox {
                    try name == "vcenter" ? packVerticalBox(.vcenter) : boxOperand(operand)
                }
                guard let captured else { continue }
                if delimiter == .tabular {
                    guard tabular == nil, saved.count == depth + 1,
                          name == "vbox" || name == "vtop" || name == "vcenter" else {
                        throw fail("Expected one vertical box in the text tabular wrapper")
                    }
                    tabular = (captured, name == "vcenter")
                    continue
                }
                guard let layout = pageProbe else { throw fail("Missing layout for boxed math material") }
                guard capturedBoxes.count < 4096 else { throw fail("Too many boxes in a formula") }
                var box = try layout.mathBox(captured)
                onlyDigitBoxes = onlyDigitBoxes && name == "hbox" && layout.isSingleDigitBox(captured, math: box)
                let replacements = try copyStoredOperations(captured.writes, stored: storesBoxWrites)
                box.remapDeferredOperations(replacements)
                if shift != 0 {
                    for i in box.runs.indices { box.runs[i].ySP += shift }
                    for i in box.rules.indices { box.rules[i].ySP += shift }
                    box.ascentSP = max(0, box.ascentSP - shift)
                    box.descentSP = max(0, box.descentSP + shift)
                }
                if isLeader {
                    let glue = try scanLeaderGlue(.horizontal)
                    let tile = MathLeader(alignment: LeaderAlignment(name), tile: box, glue: glue)
                    let node = ScannedMathGlue(value: glue, mu: false, leader: tile)
                    scannedGlues.append(node)
                    mathLastSkip = node
                    fragment = ScannedMathGlue.marker
                } else {
                    let kind = name == "vcenter" ? "\\barenvcenter " : "\\barenbox "
                    fragment = kind + String(capturedBoxes.count) + " "
                    if !shifted, capturedBoxes.isEmpty, captured.verticalList != nil {
                        verticalBoxSource = fragment
                    }
                    capturedBoxes.append(box)
                }
            } else if name == "unskip" {
                if trailingGlues > 0 {
                    // An ignored-space marker does not represent a node.
                    if source.hasSuffix(MathParser.ignoreSpaces) { source.removeLast(MathParser.ignoreSpaces.count) }
                    guard source.hasSuffix(ScannedMathGlue.marker), scannedGlues.popLast() != nil else {
                        throw fail("Inconsistent trailing math glue", at: token.point)
                    }
                    source.removeLast(ScannedMathGlue.marker.count)
                    trailingGlues -= 1
                    mathLastSkip = trailingGlues == 0 ? nil : scannedGlues.last
                    mathLastKernSP = trailingGlues == 0 ? kernBeforeGlues : 0
                }
                // Even an empty removal is a non-field token, e.g. x^\unskip.
                if source.isEmpty || source.hasSuffix(MathParser.ignoreSpaces) { continue }
                fragment = MathParser.ignoreSpaces
            } else if let name, Self.mathTokenOperations.contains(name) {
                try execute(token)
                // Like \ignorespaces, a protected operation is not an atom.
                // Keep the scan_math boundary in e.g. an unbraced superscript.
                if source.isEmpty || source.hasSuffix(MathParser.ignoreSpaces) { continue }
                fragment = MathParser.ignoreSpaces
            } else if groups.last?.kind == .semiSimple, isMathTextSelection(token, name: name) {
                // Keep the formula's installed math families. The ordinary
                // text selection, hooks and baseline update affect local boxes.
                try execute(token)
                continue
            } else if let name, assignmentCommand(name).usesDispatcher(in: .math) ||
                        (engineProfile.usesPDFTeXPrimitives && name == "pdfglyphtounicode") ||
                        ["relax", "mathversion", "glb@settings", "aftergroup", "afterassignment", "setcounter", "addtocounter", "ref", "pageref", "label", "typeout", "errmessage", "write", "immediate", "baren@openenv", "baren@envignore", "UseHook", "baren@usenexthook", "AddToHookNext", "AddToHookNextWithArguments", "ClearHookNext", "UseOneTimeHook", "UseHookWithArguments", "UseOneTimeHookWithArguments", "baren@endenv"].contains(name) {
                try execute(token)
                continue
            } else if symbol.category == 7 { fragment = "^" }
            else if symbol.category == 8 { fragment = "_" }
            else if case .mathCharacterConstant(let code)? = getMeaning(token) { fragment = "\\mathchar " + String(effectiveMathCode(code, extendedFamily: &extendedFamily)) + " " }
            else if case .characterConstant(let code)? = getMeaning(token) { fragment = try mathCharacterFragment(code, extendedFamily: &extendedFamily) }
            else if let name, let command = try mathCommandFragment(name, scannedGlues: &scannedGlues,
                                                                  extendedFamily: &extendedFamily) {
                if name == "mathchoice" {
                    remainingChoices[saved.count] = 4
                } else if name == "left" {
                    guard saved.count < 512 else { throw fail("Group nesting limit exceeded") }
                    beginGroup(.mathLeft, semi: false)
                    nestedLists += 1
                } else if name == "right" {
                    guard groups.last?.kind == .mathLeft else {
                        if groups.last?.kind == .math { throw fail("Unclosed group before right delimiter") }
                        throw fail("Extra right delimiter")
                    }
                    try endGroup(semi: false)
                    nestedLists -= 1
                }
                fragment = command
            } else if name == "frac" { fragment = "\\frac " }
            else if symbol.category == 10 { continue }
            else if name == "ignorespaces" {
                // This loop already expands tokens and discards category-10
                // spaces. Preserve the primitive for scan_math, which rejects
                // it where a single field is required (e.g. after a caret).
                // It emits no node and does not change lastkern or lastskip.
                if source.isEmpty || source.hasSuffix(MathParser.ignoreSpaces) { continue }
                fragment = MathParser.ignoreSpaces
            }
            else if let char = symbol.literal?.unicodeScalars.first, char.value < 256,
                    state.mathCodes[Int(char.value)] != nil || char == "'" ||
                    // The default quotes are class zero, independent of
                    // fam. Keep their literal encoding checks in MathParser.
                    ((0...15).contains(state.mathFamily) && char.value != 34 && char.value != 96) {
                let code = state.mathCodes[Int(char.value)] ?? Self.formatMathCode(Int(char.value))
                if code == 0x8000 {
                    let active = TeXToken(symbol: .active(char), point: token.point)
                    guard isDefined(active.symbol) else { throw fail("Undefined active math character: " + String(char)) }
                    try push([active]); continue
                }
                fragment = "\\mathchar " + String(effectiveMathCode(code, extendedFamily: &extendedFamily)) + " "
            }
            else if let char = symbol.literal {
                guard !["^", "_", "{", "}", "\\"].contains(char) else {
                    throw fail("Unsupported ordinary math character: " + char)
                }
                if (16...255).contains(state.mathFamily), engineProfile.isJapanese,
                   let byte = char.utf8.first, byte < 128, Self.formatMathCode(Int(byte)) >> 12 == 7 {
                    extendedFamily = state.mathFamily
                }
                fragment = char
            }
            else { throw fail("Unsupported math command: " + token.symbol.notation) }

            length += fragment.utf8.count
            guard length <= 4096 else { throw fail("Formula exceeds 4096 bytes") }
            // e-upTeX can select an eight-bit family for a class-7 atom.
            // Keep the original bytes, even in a long unused mathchoice
            // branch. Only variable atoms need the extra family.
            if let extendedFamily { extendedFamilies[source.utf8.count] = extendedFamily }
            source += fragment
            if fragment == MathParser.ignoreSpaces { continue }
            let tailKern = mathLastKernSP
            if !fragment.isEmpty, name != "kern", name != "mkern" { mathLastKernSP = 0 }
            if fragment == ScannedMathGlue.marker {
                if trailingGlues == 0 { kernBeforeGlues = tailKern }
                trailingGlues += 1
            } else if !fragment.isEmpty {
                trailingGlues = 0
                mathLastSkip = nil
            }
        }
        throw EngineDiagnostic(point: start, reason: delimiter.inline ? "Unclosed inline math" : "Unclosed display math")
    }

    private func closesMath(_ symbol: TeXSymbol, name: String?, delimiter: MathDelimiter, at start: SourcePoint) throws -> Bool {
        if symbol.category == 3 {
            guard delimiter == .dollar || delimiter == .tabular || delimiter.doubleShift else { throw EngineDiagnostic(point: start, reason: "Mismatched math delimiter") }
            if delimiter.doubleShift {
                guard try mathSymbol(take("second display math shift")).category == 3 else { throw fail("Expected a pair of math shifts") }
            }
            return true
        }
        if name == ")" || name == "]" {
            guard (name == ")" && delimiter == .parenthesis) || (name == "]" && delimiter == .bracket) else {
                throw EngineDiagnostic(point: start, reason: "Mismatched math delimiter")
            }
            return true
        }
        return false
    }
}
