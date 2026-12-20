extension EngineJob {
    // The default PDF colour stack is applied in paint order. Scanning a
    // box (including a box that is never shipped) must not change the ink.
    func pdfColorStackSpecial(at source: SourcePoint, deferredInMath: Bool = false) throws -> DVIColorSpecial {
        guard !isPackingRunningHead, !inMathMode || deferredInMath else {
            throw fail("PDF color stacks in this mode are unsupported", at: source)
        }
        guard try integer() == 0 else {
            throw fail("Only PDF color stack 0 is supported", at: source)
        }
        if try glueKeyword("pop") { return .pop }
        guard try glueKeyword("push") else {
            throw fail("Only PDF color stack push and pop are supported", at: source)
        }
        let payload = try spellTokens(expandList(generalText()))
        guard let ink = Self.pdfColorOperands(payload) else {
            throw fail("Unsupported PDF color stack payload", at: source)
        }
        return ink.unquantized == nil ? .push(ink.packed) : .pushRGB(ink)
    }

    // pdftex.def sets both fill and stroke. Do not interpret arbitrary PDF
    // programs, unmatched pairs, or exponent/hex syntax accepted by Double.
    static func pdfColorOperands(_ payload: String) -> RGBComponents? {
        guard payload.utf8.count <= 512 else { return nil }
        let tokens = payload.split { $0 == " " || $0 == "\t" || $0 == "\n" || $0 == "\r" || $0 == "\u{c}" }
        let count: Int
        switch tokens.count {
        case 4 where tokens[1] == "g" && tokens[3] == "G": count = 1
        case 8 where tokens[3] == "rg" && tokens[7] == "RG": count = 3
        case 10 where tokens[4] == "k" && tokens[9] == "K": count = 4
        default: return nil
        }
        func component(_ word: Substring) -> Double? {
            var decimal = false, digit = false, nonzero = false
            var unit = false, negative = false
            var fractionDigits = 0
            for (index, byte) in word.utf8.enumerated() {
                switch byte {
                case 43, 45:
                    guard index == 0 else { return nil }
                    negative = byte == 45
                case 46:
                    guard !decimal else { return nil }
                    decimal = true
                case 48...57:
                    digit = true
                    if !decimal {
                        guard !unit, byte <= 49 else { return nil }
                        unit = byte == 49
                    } else {
                        // Keep adjacent accepted decimals distinguishable even
                        // when comparing the fill and stroke near 1.0.
                        fractionDigits += 1
                        guard fractionDigits <= 15, !unit || byte == 48 else { return nil }
                    }
                    if byte != 48 { nonzero = true }
                default: return nil
                }
            }
            guard digit, !(nonzero && negative), let number = Double(word),
                  !nonzero || number > 0 else { return nil }
            return number
        }
        let fill = tokens.prefix(count).compactMap(component)
        guard fill.count == count, tokens.dropFirst(count + 1).prefix(count).compactMap(component) == fill else {
            return nil
        }
        return pdfInk(fill)
    }

    static func pdfInk(_ fill: [Double]) -> RGBComponents? {
        let count = fill.count
        guard count == 1 || count == 3 || count == 4,
              fill.allSatisfy({ (0...1).contains($0) }) else { return nil }
        if count == 1 { return try? RGBComponents(red: fill[0], green: fill[0], blue: fill[0]) }
        if count == 4 {
            // The preview has sRGB ink, not an ICC press profile. Use the
            // same subtractive projection as the DVI path, before packing.
            let rgb = fill.prefix(3).map { max(0, 1 - $0 - fill[3]) }
            return try? RGBComponents(red: rgb[0], green: rgb[1], blue: rgb[2])
        }
        return try? RGBComponents(red: fill[0], green: fill[1], blue: fill[2])
    }

    func driverColorSpecial(_ payload: String, at source: SourcePoint) throws -> DVIColorSpecial? {
        guard let instruction = DVIColorSpecial.parse(payload) else {
            return try prologueColor(payload, at: source)
        }
        let ignored: DVIColorSpecial
        let description: String
        switch instruction {
        case .postScriptBlack:
            ignored = .ignoredPostScriptBlack
            description = "black"
        case .postScriptRGB(let rgb):
            ignored = .ignoredPostScriptRGB(rgb)
            description = "RGB"
        case .postScriptComponents(let ink):
            ignored = .ignoredPostScriptComponents(ink)
            description = "RGB"
        default: return instruction
        }
        switch engineProfile {
        case .dvi: return instruction
        case .standard, .pdfTeX:
            // pdfTeX's direct PDF backend ignores this exact dvips special.
            // Keep that finite, observed behavior distinct from DVI painting.
            return ignored
        case .pTeX, .upTeX:
            throw EngineDiagnostic(point: source,
                reason: "Raw PostScript \(description) requires the latex or pdflatex profile")
        }
    }
}
