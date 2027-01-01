// Integer registers in the TeX/e-TeX range. Arithmetic is widened before
// checking the TeX limits so wasm32 and native hosts produce the same result.
enum NumericRegister {
    case magnification
    case parameter(String)
    case count(Int)
    case dimension(DimensionRegister)
}

extension EngineJob {
    func isScannedSpace(_ token: TeXToken) -> Bool {
        if token.symbol.category == 10 { return true }
        if case .alias(let original)? = getMeaning(token) { return original.category == 10 }
        return false
    }

    func expandedOperand(_ description: String, deferBranchAt depth: Int? = nil, ordinaryExecution: Bool = false) throws -> TeXToken {
        while let t = try nextExpanded(deferBranchAt: depth, ordinaryExecution: ordinaryExecution) {
            if !isScannedSpace(t) { return t }
        }
        throw fail("Expected " + description)
    }

    func scanOptionalEquals() throws {
        let next = try expandedOperand("assignment value")
        if next.symbol != .character("=", 12) { try putBackExpanded(next) }
    }

    func countIndex(deferBranchAt depth: Int? = nil) throws -> Int {
        let index = try integer(deferBranchAt: depth)
        guard (0...32_767).contains(index) else { throw fail("Count register index outside 0...32767") }
        return index
    }

    // The native output adapter owns the already packed physical box.
    // It cannot be inspected as if it were an empty user register.
    func boxIndex(deferBranchAt depth: Int? = nil, inspecting: Bool = false, testingType: Bool = false) throws -> Int {
        if checkingInsertionPlacement {
            throw fail("Box access during a paired insertion placement test is unsupported")
        }
        let index = try countIndex(deferBranchAt: depth)
        try noteHeldColumnAccess(index)
        if !inspecting, index == observedOutputBox?.register {
            throw fail("Copying, moving or replacing a pending output box is unsupported")
        }
        if !inspecting, index == packedFloatRegister {
            throw fail("Copying, moving or replacing a pending float box is unsupported")
        }
        if index == 255, standardOutputPageContext?.holdsLegacyPage == true, !testingType {
            throw fail("Direct access to the legacy shipout box is unsupported")
        }
        if index == 44, standardOutputPageContext?.phase == .shipping {
            throw fail("Direct access to the physical shipout box is unsupported")
        }
        return index
    }

    func primitiveName(_ token: TeXToken, skipped: Bool = false) -> String? {
        primitiveName(token, meaning: getMeaning(token, skipped: skipped))
    }

    func primitiveName(_ token: TeXToken, meaning: TeXMeaning?) -> String? {
        switch meaning {
        case .alias(let original)?: return original.primitiveSpelling
        case .noexpandRelax?: return "relax"
        case nil: return token.symbol.primitiveSpelling
        default: return nil
        }
    }

    func numericRegister(_ token: TeXToken, deferBranchAt depth: Int? = nil) throws -> NumericRegister? {
        let meaning = getMeaning(token)
        if case .dimensionRegister(let index)? = meaning { return .dimension(.numbered(index)) }
        if case .countRegister(let index)? = meaning { return .count(index) }
        guard let name = primitiveName(token, meaning: meaning) else { return nil }
        if let part = BoxDimension(rawValue: name) { return try .dimension(.box(boxIndex(deferBranchAt: depth, inspecting: true), part)) }
        if name == "mag" { return .magnification }
        if isIntegerParameter(name) { return .parameter(name) }
        if name == "count" { return .count(try countIndex(deferBranchAt: depth)) }
        if name == "dimen" { return try .dimension(.numbered(countIndex(deferBranchAt: depth))) }
        if state.dimensions[name] != nil { return .dimension(.named(name)) }
        return nil
    }

    func value(of register: NumericRegister) throws -> Int64 {
        state.definitions.pickupProbe?.register(register)
        switch register {
        case .magnification: return state.magnification
        case .parameter(let name):
            if usesXeTokens, name == "XeTeXinputnormalization" { return state.xeInputNormalization }
            if usesXeTokens, name == "XeTeXinterchartokenstate" { return state.xeInterTokenState }
            if name == "pdfprotrudechars" { return state.paragraph.protrusionLevel }
            if name == "pdfadjustspacing" { return state.paragraph.expansionLevel }
            if name == "pdfoutput" { return engineProfile == .pdfTeX ? 1 : 0 }
            if let key = PDFTeXIntegerParameters.parameters[name] { return state.pdfIntegerParameters[keyPath: key] }
            if name == "globaldefs" { return state.globalDefinitions }
            if let key = EngineClock.keys[name] {
                if case let .recording(_, dependencies) = project { dependencies.clockFields.insert(key.field) }
                return state.clock[keyPath: key.path]
            }
            if name == "holdinginserts" { return state.holdingInserts }
            if name == "savingvdiscards" { return state.savingVDiscards }
            if name == "outputpenalty" { try synchronizeOutputParameters(); return state.outputPenalty }
            if name == "maxdeadcycles" { return state.maxDeadCycles }
            if name == "deadcycles" { try synchronizeOutputParameters(); return explicitOutput.deadCycles }
            if name == "insertpenalties" {
                if let active = standardOutputDimensions ?? explicitOutput.activeDimensions { return active.insertPenalties }
                try synchronizeOutputParameters()
                return pageProbe?.currentInsertionPenalties ?? 0
            }
            if name == "tracinglostchars" { return state.tracingLostChars }
            if name == "delimiterfactor" { return state.delimiterFactor }
            if let key = PagePenalties.parameters[name] { return state.pagePenalties[keyPath: key] }
            guard let key = ParagraphParameters.integers[name] else { throw fail("Unknown integer parameter " + name) }
            return state.paragraph[keyPath: key]
        case .count(let index):
            if pageProfileActive && index == 0 { return try currentPage() }
            if index == shipoutRegister || index == shipoutRegister + 1 { try synchronizeOutputParameters() }
            if liveFloatQuota(index) != nil { try synchronizeFloatQuotas() }
            if pageChildRegisters.contains(index) { try synchronizePageChildren() }
            return state.counts[index] ?? 0
        case .dimension(.box(let index, let part)):
            if let page = observedOutputBox, page.register == index { return page.box[part] }
            if index == packedFloatRegister {
                try advanceLayoutProbe()
                guard let pageProbe else { throw fail("Float dimensions require a live layout") }
                return try pageProbe.floatDimension(part, register: index)
            }
            return state.boxes[index]?[part] ?? 0
        case .dimension(.named(let name)):
            if name == "vsize" { try synchronizeOutputParameters() }
            if name == "maxdepth" { try synchronizeFloatQuotas() }
            return state.dimensions[name] ?? 0
        case .dimension(.numbered(let index)):
            if let name = Self.formatDimensions[index] {
                if name == "vsize" { try synchronizeOutputParameters() }
                return state.dimensions[name] ?? 0
            }
            return state.numberedDimensions[index] ?? 0
        }
    }

    func categoryOperand(deferBranchAt depth: Int? = nil) throws -> Unicode.Scalar {
        let code = try integer(deferBranchAt: depth)
        guard let scalar = Unicode.Scalar(code) else { throw fail("Invalid character code") }
        return scalar
    }

    func internalInteger(_ token: TeXToken, deferBranchAt depth: Int?) throws -> Int? {
        if columnColorContext != nil, let name = primitiveName(token),
           ["currentgrouplevel", "currentgrouptype", "currentiflevel", "currentiftype",
            "currentifbranch", "inputlineno", "prevgraf", "badness", "pdflastlink", "pdflastobj",
            "pdflastximage", "pdflastximagepages", "pdflastxform"].contains(name) {
            // The selector is expanded locally, outside the real output
            // stack, input frames, page builder and PDF object allocator.
            throw fail("Observing " + name + " in an implicit column color reset is unsupported")
        }
        if nfssBodyAcquisition != nil, let name = primitiveName(token),
           ["currentiflevel", "currentiftype", "currentifbranch"].contains(name) {
            // pickup@font's internal conditional is not interpreted by this
            // finite adapter. Do not expose a different stack to callbacks.
            throw fail("Inspecting conditional state during NFSS body acquisition is unsupported")
        }
        if case .mathCharacterConstant(let code)? = getMeaning(token) { return code }
        if case .characterConstant(let code)? = getMeaning(token) { return code }
        if case .japaneseCharacterConstant(let code)? = getMeaning(token) { return code }
        switch primitiveName(token) {
        case "pdflastlink" where engineProfile == .pdfTeX:
            guard let number = pdfResources.lastLink else {
                throw fail("PDF link object number is unavailable after shipout or a catalog open action", at: token.point)
            }
            return number
        case "pdflastobj" where engineProfile == .pdfTeX: return pdfResources.lastObject
        case "pdflastximage" where engineProfile == .pdfTeX: return pdfImages.lastImage
        case "pdflastximagepages" where engineProfile == .pdfTeX: return pdfImages.lastImage == 0 ? 0 : 1
        case "pdflastxform" where engineProfile == .pdfTeX: return pdfImages.lastForm
        case "pdflastxpos", "pdflastypos":
            try synchronizeFileIO()
            return Int(primitiveName(token) == "pdflastxpos" ? savedPosition.xSP : savedPosition.ySP)
        case "badness": return try observedBoxPackingBadness()
        case "interactionmode": return state.interactionMode
        case "lastnodetype":
            // A fresh entry has no nodes until the first unexpandable
            // token has been examined and its template can start.
            if alignmentEntryLookahead == .fresh { return -1 }
            return try lastNodeType()
        case "lastpenalty":
            if inWriteExpansion { return 0 }
            if scanningInternalVerticalList, let list = verticalBoxLevels.last?.nodes {
                try requireAccessibleVerticalTail()
                if case .penalty(let value)? = list.last { return Int(value) }
                return 0
            }
            if isApplyingPageCounterActions, !inRestrictedHorizontalBox { return 0 }
            try advanceLayoutProbe()
            if let tail = explicitOutputListTail { return Int(tail.penalty) }
            if let penalty = pageProbe?.currentLastPenalty { return Int(penalty) }
            if let penalty = standardOutputListTail?.standardPenalty { return Int(penalty) }
            throw fail("Last penalty in the outer vertical page builder is unsupported")
        case "prevgraf":
            if inWriteExpansion { return 0 }
            let pending = pendingLineCountIndex
            if let pending, let lines = pendingLineCounts[pending].lines { return lines }
            if let inner = verticalBoxLevels.last, !inner.paragraph { return inner.previousParagraphLines }
            if isApplyingPageCounterActions { return 0 }
            try advanceLayoutProbe()
            if pending != nil { return pageProbe?.inlineParagraphLines ?? 0 }
            return pageProbe?.previousParagraphLines ?? 0
        case "inputlineno": return inputLineNumber
        case "eTeXversion": return 2
        case "XeTeXversion" where usesXeTokens: return 0
        // pdfTeX 1.40.26 exposes an internal integer and a separate expandable revision.
        case "pdftexversion" where engineProfile.usesPDFTeXPrimitives: return 140
        case "ptexversion" where engineProfile.isJapanese: return 4
        case "ptexminorversion" where engineProfile.isJapanese, "uptexversion" where engineProfile.isJapanese: return 1
        case "epTeXversion" where engineProfile.isJapanese: return 230214
        case "currentiflevel": return conditions.count + inlineReferenceLevel
        case "currentiftype": return inlineReferenceBranch?.type ?? conditions.last?.type ?? 0
        case "currentifbranch":
            if inlineReferenceBranch != nil { return -1 }
            switch conditions.last?.branch {
            case .thenBranch, .caseBranch: return 1
            case .elseBranch: return -1
            case .scanning, nil: return 0
            }
        case "currentgrouplevel":
            guard !isPackingRunningPageMaterial else { throw fail("Physical frame group observation in live running material is unsupported") }
            return groups.count
        case "currentgrouptype":
            // The fixed-width field is a real nested hbox. The surrounding
            // page groups and their absolute nesting level remain synthetic.
            if let packing = runningPagePacking {
                guard let field = packing.field,
                      groups.count == field.boxDepth, groups.last?.kind == .hbox else {
                    throw fail("Physical frame group observation in live running material is unsupported")
                }
            }
            return groups.last?.kind.rawValue ?? 0
        case "parshape": return state.paragraph.lineSettings.shape.count
        case "gluestretchorder", "glueshrinkorder":
            return try inspectedGluePart(stretch: primitiveName(token) == "gluestretchorder", deferBranchAt: depth).order
        case "numexpr": return try integerExpression(deferBranchAt: depth)
        case "jfam" where engineProfile.isJapanese: return state.japaneseMathFamily
        case "fam": return state.mathFamily
        case "uccode", "lccode":
            return try characterCaseCode(caseCodeOperand(deferBranchAt: depth), upper: primitiveName(token) == "uccode")
        case "mathcode":
            let index = try eightBitCharacterCode(deferBranchAt: depth)
            return state.mathCodes[index] ?? Self.formatMathCode(index)
        case "delcode":
            let index = try eightBitCharacterCode(deferBranchAt: depth)
            return state.delCodes[index] ?? Self.formatDelCodes[index] ?? -1
        case "XeTeXcharclass" where usesXeTokens:
            let code = try categoryOperand(deferBranchAt: depth).value
            return xeCharacterClass(code)
        case "sfcode":
            let code = try categoryOperand(deferBranchAt: depth).value
            return state.spaceFactorCodes[code]
        case "efcode":
            let key = try expansionCharacter(depth: depth)
            return expansionCodes[key, default: 1000]
        case "lpcode", "rpcode":
            let key = try protrusionCodeOperand(primitiveName(token)!, depth: depth)
            return Int(fontProtrusionCodes[key, default: 0])
        case "hyphenchar": return try fontHyphenCharacter(deferBranchAt: depth)
        case "skewchar": return try mathFamilySkewCharacter(deferBranchAt: depth)
        case "spacefactor":
            guard !inWriteExpansion else { throw fail("Space factor is undefined during write expansion") }
            // The probe can still point to an enclosing hbox. Only a
            // rejected cell keeps the old lookup for its diagnostic.
            guard !scanningInternalVerticalList || alignmentEntryLookahead == .rejected else {
                throw fail("Space factor is defined only in horizontal mode")
            }
            try advanceLayoutProbe()
            guard let factor = pageProbe?.currentSpaceFactor else { throw fail("Space factor is defined only in horizontal mode") }
            return factor
        case "jcharwidowpenalty" where engineProfile.isJapanese: return state.japaneseWidowPenalty
        case "prebreakpenalty", "postbreakpenalty":
            guard engineProfile.isJapanese, let name = primitiveName(token) else { return nil }
            let index = try spacingIndex(name, depth: depth)
            return state.japaneseBreakCodes[index]?.value(before: name == "prebreakpenalty") ?? 0
        case "xspcode", "inhibitxspcode":
            guard engineProfile.isJapanese, let name = primitiveName(token) else { return nil }
            let code = try spacingIndex(name, depth: depth)
            return name == "xspcode" ? state.japaneseLatinSpacingCodes[code] ?? JapaneseSpacing.defaultLatinCode(code) : state.japaneseSpacingCodes[code] ?? 3
        case "kcatcode", "kansujichar":
            guard engineProfile.isJapanese, let name = primitiveName(token) else { return nil }
            let index = try japaneseRegisterIndex(name, depth: depth)
            if name == "kcatcode" {
                return engineProfile == .pTeX ? state.categories.pTeXCategory(index) : state.categories.japaneseCategory(index)
            }
            let digit = state.japaneseDigits[index]
            return engineProfile == .pTeX ? PTeXCharacters.internalCode(digit) : digit
        case "catcode":
            let scalar = try categoryOperand(deferBranchAt: depth)
            return state.categories[scalar]
        case "endlinechar": return state.endLineCharacter
        case "newlinechar": return state.newLineCharacter
        case "escapechar": return state.escapeCharacter
        default: return nil
        }
    }

    func allocateRegister(_ target: TeXSymbol, counter: Int, meaning: (Int) -> TeXMeaning) throws {
        var index = (state.counts[counter] ?? 9) + 1
        // The format keeps the insertion registers and count256...265 reserved.
        if (10...12).contains(counter), index == state.counts[20] {
            index = counter == 10 ? 266 : 256
        }
        var upperBound: Int64 = 32767
        if [10, 11, 12, 14].contains(counter),
           case .mathCharacterConstant(let firstFloat)? = state.definitions[.control("float@count")] {
            upperBound = Int64(firstFloat)
        }
        guard (0..<upperBound).contains(index) else { throw fail("Register allocation limit exceeded") }
        try writeCount(counter, value: index, global: assignmentIsGlobal(true))
        try writeCount(21, value: index, global: assignmentIsGlobal(false))
        assign(target, meaning(Int(index)), global: true)
    }

    func writeCount(_ index: Int, value: Int64, global: Bool) throws {
        guard value >= -2_147_483_647 && value <= 2_147_483_647 else { throw fail("Integer arithmetic overflow") }
        if pageProfileActive && index == 0 {
            if let depth = localShipoutPageDepth {
                guard !global, saved.count > depth else {
                    throw fail("Persistent page counter change in hdvips shipout is unsupported")
                }
                state.counts[0] = value
                return
            }
            let localDepth = global || saved.isEmpty ? nil : saved.count
            if let localDepth { localPageUpdates.insert(localDepth) }
            emit(.pageNumber(value, localDepth: localDepth))
            return
        }
        // Resolve any older page break before a direct register write
        // replaces the value. Arithmetic has already synchronized on read.
        if index == shipoutRegister || index == shipoutRegister + 1 { try synchronizeOutputParameters() }
        if let quota = liveFloatQuota(index), canUpdateFloatQuotas {
            try synchronizeFloatQuotas()
            if !global && !saved.isEmpty { localFloatQuotaWrites[saved.count, default: []].insert(quota) }
            emit(.outputParameter(.remainingFloatCount(quota, value), global: true))
        }
        let changesDefaults = tracksColumnQuotas
            && (firstFloatCountRegister ... firstFloatCountRegister + 2).contains(index)
        // Resolve the reservations belonging to a preceding break before
        // changing the defaults for the column after it.
        if changesDefaults { try synchronizeFloatQuotas() }
        if pageChildRegisters.contains(index) { try synchronizePageChildren() }
        state.counts[index] = value
        if changesDefaults {
            if !global && !saved.isEmpty { localFloatDefaults.insert(saved.count) }
            emitFloatDefaults()
        }
        if tracksColumnShipouts, index == firstFloatCountRegister + 3 { markSpanningSettingsChanged(global: global) }
        if global {
            for frame in saved.indices { saved[frame].counts[index] = value }
        }
    }

    func assignCount(_ index: Int, global: Bool) throws {
        try scanOptionalEquals()
        try writeCount(index, value: Int64(integer()), global: global)
    }

    func countdef(global: Bool) throws {
        let target = try definitionTarget(nonspace("countdef target"))
        assign(target, .alias(.control("relax")), global: global)
        try scanOptionalEquals()
        assign(target, .countRegister(try countIndex()), global: global)
    }

    func skipOptionalBy() throws {
        let b = try expandedOperand("arithmetic operand")
        guard b.symbol.literal?.lowercased() == "b" else { try push([b]); return }
        if let y = try nextExpanded() {
            if y.symbol.literal?.lowercased() != "y" { try push([b,y]) }
        } else {
            try push([b])
        }
    }

    func arithmetic(_ command: String, global: Bool) throws {
        let operand = try expandedOperand("register after " + command)
        try checkRunningHeadToken(operand)
        if let register = try glueRegister(operand) {
            try glueArithmetic(command, register: register, global: global)
            return
        }
        guard let register = try numericRegister(operand) else { throw fail("Expected a count or dimension register after " + command) }
        if case .dimension(.box) = register { throw fail("Box dimensions are not arithmetic registers") }
        try skipOptionalBy()
        // A directlua in the operand can write this same register. In
        // that profile TeX reads its live value after scanning the number.
        // Keep the established synchronization order for all other jobs.
        let before = experimentalLuaChunk == nil ? try value(of: register) : nil
        let result: Int64
        if command == "advance" {
            let increment: Int64
            switch register {
            case .dimension: increment = try scanDimension()
            case .count, .parameter, .magnification: increment = try Int64(integer())
            }
            let old = try before ?? value(of: register)
            let (sum, overflow) = old.addingReportingOverflow(increment)
            guard !overflow else { throw fail("Integer arithmetic overflow") }
            result = sum
        } else {
            let factor = Int64(try integer())
            let old = try before ?? value(of: register)
            if command == "multiply" {
                let (product, overflow) = old.multipliedReportingOverflow(by: factor)
                guard !overflow else { throw fail("Integer arithmetic overflow") }
                result = product
            }
            else {
                guard factor != 0 else { throw fail("Integer division by zero") }
                let (quotient, overflow) = old.dividedReportingOverflow(by: factor)
                guard !overflow else { throw fail("Integer arithmetic overflow") }
                result = quotient
            }
        }
        switch register {
        case .magnification: try setMagnification(result, global: global)
        case .parameter(let name): try writeIntegerParameter(name, result, global: global)
        case .count(let index): try writeCount(index, value: result, global: global)
        case .dimension(let name): try setDimension(name, result, global: global)
        }
    }

    /// TeX accepts decimal, apostrophe-prefixed octal, double-quoted
    /// hexadecimal and backtick character constants, plus internal registers.
    func integer(deferBranchAt depth: Int? = nil) throws -> Int {
        try scannedInteger(deferBranchAt: depth).value
    }

    private func checkedScannedInteger(_ value: Int64, sign: Int) throws -> Int {
        guard (-2_147_483_647...2_147_483_647).contains(value), let native = Int(exactly: value) else {
            throw fail("Integer outside supported range")
        }
        return sign * native
    }

    // scan_dimen needs to distinguish a decimal integer's backed-up point
    // from an internal quantity or an octal/hexadecimal constant. Return that
    // observation with the value; nested scanners never share this state.
    func scannedInteger(deferBranchAt depth: Int? = nil) throws -> (value: Int, decimalTerminator: TeXToken?) {
        guard integerScanDepth < 64 else { throw fail("Integer scanning nesting limit exceeded") }
        integerScanDepth += 1
        defer { integerScanDepth -= 1 }
        var token = try expandedOperand("integer", deferBranchAt: depth)
        var sign = 1
        while token.symbol.otherCharacter == "+" || token.symbol.otherCharacter == "-" {
            if token.symbol.literal == "-" { sign = -sign }
            token = try expandedOperand("integer", deferBranchAt: depth)
        }
        if let expression = try internalExpression(token, deferBranchAt: depth) {
            guard expressionGlueUnit(token) != true else { throw fail("Incompatible glue units") }
            return (try checkedScannedInteger(expression.widthSP, sign: sign), nil)
        }
        if let value = try internalInteger(token, deferBranchAt: depth) { return (try checkedScannedInteger(Int64(value), sign: sign), nil) }
        if let register = try glueRegister(token, deferBranchAt: depth) {
            guard !register.isMu else { throw fail("Incompatible glue units") }
            return (try checkedScannedInteger(glue(register).widthSP, sign: sign), nil)
        }
        if let register = try numericRegister(token, deferBranchAt: depth) {
            return (try checkedScannedInteger(value(of: register), sign: sign), nil)
        }
        // Internal quantities such as skewchar are recognized by their own
        // scanner, not by the executable-command table used by isDefined.
        if !token.protected, !token.frozenRelax, !isDefined(token.symbol) {
            throw fail("Undefined control sequence " + token.symbol.notation, at: token.point)
        }
        if token.symbol.otherCharacter == "`" {
            let input = try take("character constant")
            // Restore align_state before optional-space lookahead can read
            // an alignment tab or the row-ending macro's continuation.
            undoAlignmentBraceRead(input)
            let character = try singleInputToken(input)
            let spelling: String
            guard character.spelling != .utf8ControlName else {
                throw fail("Improper alphabetic constant")
            }
            switch character.symbol {
            case .fontIdentifier: throw fail("Improper alphabetic constant")
            case .loaderBoundary: throw fail("Incomplete character constant at loader boundary")
            case .character(let c, _), .active(let c): spelling = String(c)
            case .xeControl(let key):
                // Only a direct single_base token can serve as a constant.
                // Supplementary symbols use the string pool in XeTeX.
                guard key.spelling.utf16.count == 1 else { throw fail("Improper alphabetic constant") }
                spelling = key.spelling
            case .control(let n):
                guard !engineProfile.isJapanese || n.unicodeScalars.allSatisfy({ $0.value <= 255 }) else {
                    throw fail("Improper alphabetic or KANJI constant")
                }
                spelling = n
            }
            guard spelling.unicodeScalars.count == 1, let scalar = spelling.unicodeScalars.first
                else { throw fail("Expected a single-character constant") }
            if let trailing = try nextExpanded(deferBranchAt: depth) {
                // TeX expands this lookahead before deciding whether to eat a
                // space. An undefined control sequence must fail here, even
                // if a surrounding f expansion later protects the remainder.
                // A token explicitly protected by noexpand remains untouched.
                if trailing.symbol != .loaderBoundary, !trailing.protected, !trailing.frozenRelax,
                   !isDefined(trailing.symbol) {
                    throw fail("Undefined control sequence " + trailing.symbol.notation, at: trailing.point)
                }
                if !isScannedSpace(trailing) { try putBackExpanded(trailing) }
            }
            if engineProfile == .pTeX, (character.symbol.category ?? 0) >= 16 {
                return (sign * PTeXCharacters.internalCode(Int(scalar.value)), nil)
            }
            return (sign * Int(scalar.value), nil)
        }
        let radix: Int
        switch token.symbol.otherCharacter {
        case "'": radix = 8
        case "\"": radix = 16
        default: radix = 10
        }
        var current = radix == 10 ? token : try nextExpanded(deferBranchAt: depth)
        var n = 0, found = false
        while let t = current, let literal = t.symbol.literal, literal.utf8.count == 1,
              let byte = literal.utf8.first {
            let digit: Int
            switch byte {
            case 48...57 where t.symbol.category == 12: digit = Int(byte - 48)
            case 65...70 where t.symbol.category == 11 || t.symbol.category == 12: digit = Int(byte - 65) + 10
            default: digit = radix
            }
            guard digit < radix else { break }
            guard n <= (Int(Int32.max) - digit) / radix else { throw fail("Integer outside supported range") }
            n = n * radix + digit
            found = true
            current = try nextExpanded(deferBranchAt: depth)
        }
        if let next = current, !isScannedSpace(next) { try putBackExpanded(next) }
        guard found else { throw fail("Expected integer") }
        return (sign * n, radix == 10 ? current : nil)
    }
}
