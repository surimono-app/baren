import BarenParagraph

extension EngineJob {
    // TeX compares expanded character commands. All remaining unexpandable
    // controls share the non-character sentinel, including a chardef.
    func conditionalCharacter() throws -> (code: UInt32?, category: Int?) {
        guard let token = try nextExpanded(deferBranchAt: conditions.count, singleToken: true) else {
            throw fail("Expected a character conditional operand")
        }
        if token.symbol == .loaderBoundary { throw fail("Incomplete character conditional") }
        if token.protected, case .active(let scalar) = token.symbol {
            if case .macro? = getMeaning(token) { return (scalar.value, 13) }
            if !isDefined(token.symbol) { return (scalar.value, 13) }
        }
        if !token.protected, !isDefined(token.symbol) { throw fail("Undefined control sequence " + token.symbol.notation) }
        let symbol: TeXSymbol
        if case .alias(let original)? = getMeaning(token) { symbol = original } else { symbol = token.symbol }
        if case .character(let scalar, let category) = symbol.formatCharacterMeaning { return (scalar.value, category) }
        return (nil, nil)
    }

    // e-TeX's currentiftype numbers. The same dispatch table identifies
    // unexpanded conditionals when skipping text, including their let aliases.
    static let conditionalCodes = [
        "if": 1, "ifcat": 2, "ifnum": 3, "ifdim": 4, "ifodd": 5,
        "ifvmode": 6, "ifhmode": 7, "ifmmode": 8, "ifinner": 9,
        "ifvoid": 10, "ifhbox": 11, "ifvbox": 12, "ifx": 13,
        "ifeof": 14, "iftrue": 15, "iffalse": 16, "ifcase": 17,
        "ifdefined": 18, "ifcsname": 19, "iffontchar": 20, "ifincsname": 21,
        "ifpdfprimitive": 22
    ]

    // pdfTeX and upTeX assign different meaning to conditional codes 23 and 24.
    static let pdfAbsoluteConditionCodes = ["ifpdfabsnum": 23, "ifpdfabsdim": 24]

    func conditionalCode(_ name: String) -> Int? {
        // Every conditional name, including engine extensions, starts with "if".
        guard name.utf8.first == 0x69 else { return nil }
        if usesXeTokens {
            if name == "ifprimitive" { return 22 }
            if name == "ifpdfprimitive" || Self.pdfAbsoluteConditionCodes[name] != nil { return nil }
        }
        if engineProfile.usesPDFTeXPrimitives, let code = Self.pdfAbsoluteConditionCodes[name] { return code }
        if engineProfile.isJapanese {
            switch name {
            case "iftdir": return 23
            case "ifydir": return 24
            case "ifddir": return 25
            case "ifmdir": return 26
            case "iftbox": return 27
            case "ifybox": return 28
            case "ifdbox": return 29
            case "ifmbox": return 30
            case "ifjfont": return 31
            case "iftfont": return 32
            default: break
            }
        }
        return Self.conditionalCodes[name]
    }

    private enum ConditionalFont {
        case latin(TeXFontMetrics?)
        case txSymbols
        case japanese(JapaneseFontSelection)
    }

    private func conditionalFont() throws -> ConditionalFont {
        let token = try expandedOperand("font identifier", deferBranchAt: conditions.count)
        if case .textFont(let font)? = getMeaning(token) {
            if font.name == TXTextRing.font { return .txSymbols }
            // A frozen family register can name a math-only TFM. Inspect
            // it without attempting to select that font for ordinary text.
            return try .latin(inspectedMetrics(font))
        }
        if engineProfile.isJapanese {
            if case .japaneseFont(let font)? = getMeaning(token) { return .japanese(font) }
            switch primitiveName(token) {
            case "jfont": return state.japaneseHorizontalFont.map(ConditionalFont.japanese) ?? .latin(nil)
            case "tfont": return state.japaneseVerticalFont.map(ConditionalFont.japanese) ?? .latin(nil)
            default: break
            }
        }
        switch primitiveName(token) {
        case "font":
            let current = try selectedTextFont()
            return current.name == TXTextRing.font ? .txSymbols : .latin(current.metrics)
        case "nullfont": return .latin(nil)
        case "textfont", "scriptfont", "scriptscriptfont":
            return try .latin(selectedMathFamily(primitiveName(token)!, depth: conditions.count)?.metrics)
        default: throw fail("Expected a supported font identifier")
        }
    }

    private func comparison(_ left: Int64, _ op: String?, _ right: Int64, absolute: Bool) -> Bool {
        // TeX scanned and range-checked both quantities before comparing.
        let lhs = absolute ? abs(left) : left
        let rhs = absolute ? abs(right) : right
        switch op {
        case "<": return lhs < rhs
        case ">": return lhs > rhs
        default: return lhs == rhs
        }
    }

    func inHorizontalList() throws -> Bool {
        if inWriteExpansion { return false }
        if inRestrictedHorizontalBox || verticalBoxLevels.last?.paragraph == true { return true }
        if scanningInternalVerticalList { return false }
        if isApplyingPageCounterActions { return false }
        try advanceLayoutProbe()
        return pageProbe?.currentSpaceFactor != nil
    }

    func evaluateCondition(_ name: String, type: Int, depth: Int?, from file: String? = nil) throws {
        let level = try beginCondition(type: type)
        if name == "ifcase" {
            let index = try integer(deferBranchAt: level + 1)
            conditions[level].branch = .caseBranch
            if index != 0 { try skipBranch(stopAtElse: true, branchesToSkip: Int64(index), owner: level) }
            return
        }
        let truth: Bool
        switch name {
        case "ifydir", "iftdir", "ifddir", "ifmdir":
            // All currently supported page and box lists run horizontally.
            truth = name == "ifydir" || (name == "ifmdir" && innerMathList != nil)
        case "if", "ifcat":
            let a = try conditionalCharacter(), b = try conditionalCharacter()
            truth = name == "if" ? a.code == b.code : a.category == b.category
        case "ifvoid", "ifhbox", "ifvbox":
            let index = try boxIndex(deferBranchAt: conditions.count, inspecting: true, testingType: true)
            let box = state.boxes[index]
            if let output = observedOutputBox, index == output.register {
                truth = name == (output.box.vertical ? "ifvbox" : "ifhbox")
            } else if index == packedFloatRegister || (index == 255 && standardOutputPageContext?.holdsLegacyPage == true) {
                truth = name == "ifvbox"
            } else if name == "ifvoid" { truth = box == nil }
            else { truth = box.map { ($0.verticalList != nil) == (name == "ifvbox") } ?? false }
        case "ifinner":
            truth = !inWriteExpansion && (inMathMode ? innerMathList == true : inRestrictedHorizontalBox || scanningInternalVerticalList || isApplyingPageCounterActions)
        case "ifincsname": truth = csNameDepth > 0
        case "ifybox", "iftbox", "ifdbox", "ifmbox":
            let index = try boxIndex(deferBranchAt: conditions.count, inspecting: true)
            let box = state.boxes[index]
            let occupied = index == packedFloatRegister || index == observedOutputBox?.register || box != nil
            truth = (name == "ifybox" && occupied) || (name == "ifmbox" && box?.mathDirection == true)
        case "iffontchar", "ifjfont", "iftfont":
            let font = try conditionalFont()
            if name == "iffontchar" {
                switch font {
                case .japanese(let selection):
                    let code = try integer(deferBranchAt: conditions.count)
                    // A JFM maps every 24-bit code through its default type;
                    // negative operands index character types starting at -1.
                    let types = try selection.metrics().typeCount
                    if engineProfile == .pTeX {
                        truth = (-types..<0).contains(code) || PTeXCharacters.convert(code, using: "tojis") >= 0
                    } else {
                        truth = (-types...0xFFFFFF).contains(code)
                    }
                case .txSymbols:
                    // The original font contains 0...127. Rendering remains
                    // a separate operation and diagnoses unsupported slots.
                    truth = try eightBitCharacterCode(deferBranchAt: conditions.count) < 128
                case .latin(let metrics):
                    let code = try eightBitCharacterCode(deferBranchAt: conditions.count)
                    truth = metrics?.width(of: UInt8(code), at: 65536) != nil
                }
            } else if case .japanese(let selection) = font {
                truth = selection.vertical == (name == "iftfont")
            } else { truth = false }
        case "ifpdfprimitive", "ifprimitive":
            let token = try singleInputToken(take("primitive identity"))
            truth = isOriginalPrimitive(token)
        case "ifeof":
            project.recordInputStream(type < 0 ? .other : .eof, from: file ?? "")
            let stream = try integer(deferBranchAt: conditions.count)
            if let probe = loader.graphicsSearch?.missingStream, probe.number != stream {
                loader.graphicsSearch?.missingStream = nil
            }
            if stream == 18 { truth = true } // Baren has no shell escape stream.
            else {
                guard (0...15).contains(stream) else { throw fail("File stream number outside 0...15") }
                truth = io.readers[stream] == nil
            }
        case "iftrue": truth = true
        case "ifhmode", "ifvmode":
            let horizontal = try inHorizontalList()
            truth = !inWriteExpansion && !inMathMode && (name == "ifhmode" ? horizontal : !horizontal)
        case "ifmmode": truth = !inWriteExpansion && inMathMode
        case "iffalse": truth = false
        case "ifdim", "ifpdfabsdim":
            let previous = dimensionBranchDepth
            dimensionBranchDepth = conditions.count
            defer { dimensionBranchDepth = previous }
            let a = try readDimension()
            let op = try expandedOperand("dimension comparison").symbol.otherCharacter
            guard ["<","=",">"].contains(op) else { throw fail("Invalid ifdim comparison") }
            let b = try readDimension()
            truth = comparison(a, op, b, absolute: name == "ifpdfabsdim")
        case "ifodd": truth = try !integer(deferBranchAt: conditions.count).isMultiple(of: 2)
        case "ifcsname": truth = isDefined(try scanControlName(deferBranchAt: depth).symbol)
        case "ifdefined":
            let operand = try singleInputToken(take("ifdefined operand"))
            truth = actsAsRelaxAfterNoexpand(operand) || isDefined(operand.symbol)
        case "ifnum", "ifpdfabsnum":
            let currentDepth = conditions.count
            let lhs = try integer(deferBranchAt: currentDepth)
            let op = try expandedOperand("ifnum comparison", deferBranchAt: currentDepth).symbol.otherCharacter
            guard ["<","=",">"].contains(op) else { throw fail("Invalid ifnum comparison") }
            let rhs = try integer(deferBranchAt: currentDepth)
            truth = comparison(Int64(lhs), op, Int64(rhs), absolute: name == "ifpdfabsnum")
        default:
            let (a, b) = try scanOperandPair() ??
                (singleInputToken(take("ifx operand")), singleInputToken(take("ifx operand")))
            truth = sameMeaning(a,b)
        }
        conditions[level].branch = .thenBranch
        if truth == (type < 0) { try skipBranch(stopAtElse: true, owner: level) }
    }
}
