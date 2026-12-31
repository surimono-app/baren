// LaTeX-derived parts of this file are adapted for Baren and remain under LPPL-1.3c-or-later.
// See Notices/LaTeX-command-format.md for original sources, changes, and maintenance.

#if os(WASI)
import FoundationEssentials
#else
import Foundation
#endif

// NFSS size selection for the fixed roman TFM bundled with this profile.
// Requested values are visible to class macros before the selected font and
// baseline change. Group snapshots retain both states.
package enum TextFace: Hashable, Codable, RawRepresentable, Sendable {
    case regular, bold, slanted, smallCaps, italic, sans
    case computerModern(String)
    case latinModern(String)
    case psnfss(PSNFSSTimesFace)
    case psnfssPalatino(PSNFSSPalatinoFace)
    case psnfssCourier(PSNFSSCourierFace)
    case psnfssHelvetica(PSNFSSHelveticaFace)
    case dvips(DvipsTextFace)
    /// Read from a saved page of a later version. It has no metrics or outline
    /// here, and the engine never selects it.
    case unknown(String)

    package var rawValue: String {
        switch self {
        case .regular: return "regular"
        case .bold: return "bold"
        case .slanted: return "slanted"
        case .smallCaps: return "smallCaps"
        case .italic: return "italic"
        case .sans: return "sans"
        case .computerModern(let physical), .latinModern(let physical): return physical
        case .psnfss(let face): return face.rawValue
        case .psnfssPalatino(let face): return face.rawValue
        case .psnfssCourier(let face): return face.rawValue
        case .psnfssHelvetica(let face): return face.rawValue
        case .dvips(let face): return face.name
        case .unknown(let name): return name
        }
    }

    package init?(rawValue: String) {
        switch rawValue {
        case "regular": self = .regular
        case "bold": self = .bold
        case "slanted": self = .slanted
        case "smallCaps": self = .smallCaps
        case "italic": self = .italic
        case "sans": self = .sans
        default:
            if let face = DvipsTextFace(name: rawValue) { self = .dvips(face); return }
            if NewTXFonts.names.contains(rawValue) || PSNFSSMath(rawValue: rawValue) != nil {
                self = .computerModern(rawValue)
                return
            }
            if rawValue == TXTextRing.font || FontAwesomeFree.names.contains(rawValue) || rawValue.hasPrefix("cm") || ECTextFonts.names.contains(rawValue) ||
                EulerRomanText.names.contains(rawValue) || StockTextFace.amsTextNames.contains(rawValue),
               (try? StockTextFace.catalog.get()[rawValue]) != nil {
                self = .computerModern(rawValue)
                return
            }
            if let face = PSNFSSTimesFace(rawValue: rawValue) { self = .psnfss(face); return }
            if let face = PSNFSSCourierFace(rawValue: rawValue) { self = .psnfssCourier(face); return }
            if let face = PSNFSSHelveticaFace(rawValue: rawValue) { self = .psnfssHelvetica(face); return }
            if let face = PSNFSSPalatinoFace(rawValue: rawValue) { self = .psnfssPalatino(face); return }
            guard rawValue.hasPrefix("rm-lm"), rawValue.utf8.count < 40,
                  rawValue.utf8.allSatisfy({ (97...122).contains($0) || (48...57).contains($0) || $0 == 45 }) else { return nil }
            self = .latinModern(rawValue)
        }
    }

    package init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let name = try container.decode(String.self)
        switch Self(rawValue: name) {
        // A TeX request accepts the form of a Latin Modern name and checks
        // its metrics later. Nothing checks a saved name later, so look it up
        // here. Math fonts such as lmmi10 do not have that form.
        case nil, .latinModern?:
            self = try LatinModernMetrics.bundledMetric(named: name) == nil ? .unknown(name) : .latinModern(name)
        case let face?:
            self = face
        }
    }

    package func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }

    /// A saved page can name a face of a later version. It opens and exports
    /// as JSON with that name, but nothing here can draw it.
    static func requireKnown(_ faces: Set<TextFace>) throws {
        let names = faces.compactMap { face -> String? in
            guard case .unknown(let name) = face else { return nil }
            return name
        }
        if let name = names.min() { throw BarenError("This version of Baren cannot draw the text face: " + name) }
    }

    var hasDeclaredSize: Bool {
        switch self {
        case .computerModern, .latinModern, .psnfss, .psnfssPalatino, .psnfssCourier, .psnfssHelvetica: return true
        case .dvips(let face): return face.metrics != nil
        default: return false
        }
    }

    var shape: String {
        switch self {
        case .italic: return "it"
        case .slanted: return "sl"
        case .smallCaps: return "sc"
        default: return "n"
        }
    }
}

struct FontInstance: Hashable {
    let name: String
    let size: Int64
}

struct FontRequest {
    var isNull = false
    var face: TextFace = .regular
    var explicitFields = false
    var sizeSP: Int64 = 10 * 65536
    var baselineSP: Int64 = 13 * 65536
    var spreadSP: Int64 = 65536
    var selectedRequestSP: Int64?
    var declaredSizeSP: Int64?
    var pending = false
    var selections = 0
    var acquisitionAdjustmentPending = false
    // A checked n/sc -> sc declaration belongs to one family and series.
    // A size-only selection can reuse that proof; a different series cannot.
    var verifiedSmallCapsFace: NFSSBodyFontRequest.SmallCapsFace?
    var deferredBodySeries: NFSSDeferredBodySeries?

    // These fields affect persistent layout across native output routines.
    // Deferred NFSS body callbacks are checked at their own execution boundary.
    func hasSameNativeOutputState(as other: FontRequest) -> Bool {
        isNull == other.isNull &&
            face == other.face &&
            explicitFields == other.explicitFields &&
            sizeSP == other.sizeSP &&
            baselineSP == other.baselineSP &&
            spreadSP == other.spreadSP &&
            selectedRequestSP == other.selectedRequestSP &&
            declaredSizeSP == other.declaredSizeSP &&
            pending == other.pending &&
            selections == other.selections &&
            acquisitionAdjustmentPending == other.acquisitionAdjustmentPending &&
            verifiedSmallCapsFace == other.verifiedSmallCapsFace
    }
}

extension EngineJob {
    static let fixedFontMetrics = Result { try TeXFontMetrics(data: Data(PackageResources.barenroman_tfm)) }

    static let boldFontMetrics = Result { try TeXFontMetrics(data: Data(PackageResources.barenbold_tfm)) }

    static let slantedFontMetrics = Result { try TeXFontMetrics(data: Data(PackageResources.barenslanted_tfm)) }

    static let italicFontMetrics = Result { try TeXFontMetrics(data: Data(PackageResources.cmti10_tfm)) }
    static let smallCapsFontMetrics = Result { try TeXFontMetrics(data: Data(PackageResources.cmcsc10_tfm)) }

    static func metrics(for font: TextFace, regular: TeXFontMetrics) throws -> TeXFontMetrics {
        switch font {
        case .computerModern: throw BarenError("Declared Computer Modern text requires the stock font profile")
        case .sans: throw BarenError("Sans serif requires the computer-modern font profile")
        case .psnfss, .psnfssPalatino, .psnfssCourier, .psnfssHelvetica, .dvips: throw BarenError("PSNFSS text requires the stock font profile")
        case .latinModern: throw BarenError("Latin Modern requires the stock font profile")
        case .unknown(let name): throw BarenError("Unknown text face: " + name)
        case .regular: return regular
        case .bold: return try boldFontMetrics.get()
        case .italic: return try italicFontMetrics.get()
        case .slanted: return try slantedFontMetrics.get()
        case .smallCaps: return try smallCapsFontMetrics.get()
        }
    }

    func selectedTextFont() throws -> TextFont {
        if state.font.isNull { return ("nullfont", .null, 0) }
        let size = state.dimensions["fontsize"] ?? 655360
        if fontProfile == .computerModern {
            let selected = try StockTextFace.select(state.font.face, at: size)
            return (selected.name, selected.metrics, size)
        }
        let name: String
        switch state.font.face {
        case .computerModern: throw BarenError("Declared Computer Modern text requires the stock font profile")
        case .sans: throw fail("Sans serif requires the computer-modern font profile")
        case .psnfss, .psnfssPalatino, .psnfssCourier, .psnfssHelvetica, .dvips: throw BarenError("PSNFSS text requires the stock font profile")
        case .latinModern: throw fail("Latin Modern requires the stock font profile")
        case .unknown(let name): throw fail("Unknown text face: " + name)
        case .regular: name = "barenroman"
        case .bold: name = "barenbold"
        case .slanted: name = "barenslanted"
        case .italic: name = "cmti10"
        case .smallCaps: name = "cmcsc10"
        }
        return (name, try Self.metrics(for: state.font.face, regular: Self.fixedFontMetrics.get()), size)
    }

    func assignMathTextFontZero(at point: SourcePoint) throws {
        guard try integer() == 0 else { throw fail("Only textfont family zero is supported", at: point) }
        try scanOptionalEquals()
        let operand = try expandedOperand("current text font")
        guard primitiveName(operand) == "font", fontProfile == .computerModern else {
            throw fail("Expected the current Computer Modern text font", at: operand.point)
        }
        let selected = try selectedTextFont()
        guard MathFont.localTextDescriptors[selected.name] != nil else {
            throw fail("Textfont assignment requires a stock upright typewriter font", at: operand.point)
        }
        state.localMathTextFontZero = FontInstance(name: selected.name, size: selected.size)
        try finishAssignment()
    }

    func selectedMathFamily(_ register: String, depth: Int?) throws -> MathFont? {
        try mathFamilySelection(register, depth: depth)?.font
    }

    func mathFamilySelection(_ register: String, depth: Int?, installedOnly: Bool = false) throws -> (font: MathFont, name: String)? {
        let index = try integer(deferBranchAt: depth)
        guard (0...15).contains(index) else { throw fail("Invalid math family register") }
        if register == "textfont", index == 0, let assigned = state.localMathTextFontZero {
            let font = try MathFont.localText(assigned)
            guard let descriptor = MathFont.localTextDescriptors[font.name] else {
                throw fail("Unknown local textfont mapping")
            }
            return (font, descriptor + "/" + nfssSizeString(assigned.size))
        }
        let active = try (inMathMode && !installedOnly && !mathFonts.executingPickup)
            ? (size: state.dimensions["fontsize", default: 655360], parameters: currentMathFontParameters())
            : mathFonts.lastSettings
        guard let selection = active,
              let face = selection.parameters.familyFaces[index] ?? Self.defaultSymbolFaces[index] else { return nil }
        let style: MathStyle = register == "textfont" ? .text : register == "scriptfont" ? .script : .scriptscript
        let layout = MathLayout(baseSize: selection.size, metrics: try Self.fixedFontMetrics.get(), parameters: selection.parameters)
        return try (inspectedMathFont(layout, family: index, face: face, style: style),
                    face + "/" + nfssSizeString(layout.requestedSize(style)))
    }

    func selectedFontName() throws -> String {
        let font = try selectedTextFont()
        return font.size == font.metrics.designSizeSP ? font.name : font.name + " at " + printScaled(font.size)
    }

    // A font's hyphen character belongs to the loaded physical instance,
    // not to the current NFSS request or the group which selected it.
    func fontHyphenCharacter(deferBranchAt depth: Int?) throws -> Int {
        let token = try expandedOperand("font for hyphenchar", deferBranchAt: depth)
        if primitiveName(token) == "nullfont" { return 45 }
        let font: FontInstance
        if case .textFont(let selected)? = getMeaning(token) {
            font = selected
        } else if let register = primitiveName(token), ["textfont", "scriptfont", "scriptscriptfont"].contains(register) {
            guard let selected = try selectedMathFamily(register, depth: depth) else { return 45 }
            font = FontInstance(name: selected.name, size: selected.size)
        } else if primitiveName(token) == "font" {
            let selected = try selectedTextFont()
            font = FontInstance(name: selected.name, size: selected.size)
        } else {
            throw fail("Hyphenchar inspection requires a selected text or math font")
        }
        return fontHyphenCharacters[font, default: 45]
    }

    // NFSS configures skew characters while loading math families. Querying
    // these loaded fonts is independent of assigning an arbitrary skewchar.
    func mathFamilySkewCharacter(deferBranchAt depth: Int?) throws -> Int {
        let token = try expandedOperand("math font for skewchar", deferBranchAt: depth)
        if primitiveName(token) == "nullfont" { return -1 }
        guard let register = primitiveName(token), ["textfont", "scriptfont", "scriptscriptfont"].contains(register) else {
            throw fail("Skewchar inspection requires a selected math family or nullfont")
        }
        guard let font = try selectedMathFamily(register, depth: depth) else { return -1 }
        let parameters = try inMathMode ? currentMathFontParameters() : mathFonts.lastSettings?.parameters
        if let parameters {
            for faces in parameters.declaredFonts.values {
                for face in [faces.text, faces.script, faces.scriptscript] where face.name == font.name && face.sizeSP == font.size {
                    return face.skew.map(Int.init) ?? -1
                }
            }
            if let declared = parameters.declaredSkewSlots[font.name] { return Int(declared) }
        }
        if NFSSFontInventory.lasyNames.contains(font.name) { return -1 }
        if font.name == "txmi" || NFSSFontInventory.rsfsNames.contains(font.name) { return 127 }
        guard try MathFont.catalog.get()[font.name] != nil || font.name == "barenroman" else {
            throw fail("Skewchar inspection of this physical math font is unsupported")
        }
        if font.name.hasPrefix("cmmi") { return 127 }
        if font.name.hasPrefix("cmsy") || font.name.hasPrefix("cmbsy") { return 48 }
        return -1
    }

    typealias TextFont = (name: String, metrics: TeXFontMetrics, size: Int64)

    // Font dimensions belong to a physical instance, not a family number.
    // Read only an existing CMSY parameter. Do not install a pending NFSS
    // request, extend an underspecified TFM, or use a fallback math axis.
    private func installedSymbolAxisFont(_ token: TeXToken, depth: Int?) throws -> TextFont {
        let font: FontInstance
        if case .textFont(let captured)? = getMeaning(token) {
            font = captured
        } else if let register = primitiveName(token),
                  ["textfont", "scriptfont", "scriptscriptfont"].contains(register),
                  let selected = try mathFamilySelection(register, depth: depth, installedOnly: true)?.font {
            font = FontInstance(name: selected.name, size: selected.size)
        } else {
            throw fail("Fontdimen 22 requires an installed symbol font", at: token.point)
        }
        guard engineProfile.usesPDFTeXPrimitives, fontProfile == .computerModern,
              font.name.hasPrefix("cmsy"), let metrics = try MathFont.catalog.get()[font.name] else {
            throw fail("Fontdimen 22 requires stock CMSY metrics", at: token.point)
        }
        return (font.name, metrics, font.size)
    }

    func textFontParameter(deferBranchAt depth: Int?, reading: Bool = false) throws -> (Int, TextFont) {
        let number = try integer(deferBranchAt: depth)
        let token = try expandedOperand("selected font", deferBranchAt: depth)
        state.definitions.pickupProbe?.fontParameter(number, meaning: getMeaning(token))
        if reading, number == 22 { return (number, try installedSymbolAxisFont(token, depth: depth)) }
        if primitiveName(token) == "nullfont" { return (number, ("nullfont", .null, 0)) }
        if case .textFont(let font)? = getMeaning(token) {
            // A saved font identifier can name a math-only TFM. Inspect it
            // just like the corresponding live family register, without
            // widening the set of fonts accepted for text or assignment.
            if reading, engineProfile.usesPDFTeXPrimitives, nfssFonts.externalMetrics[font.name] == nil {
                return try (number, (font.name, inspectedMetrics(font), font.size))
            }
            return try (number, (font.name, physicalMetrics(font.name), font.size))
        }
        if let register = primitiveName(token), ["textfont", "scriptfont", "scriptscriptfont"].contains(register) {
            guard let font = try selectedMathFamily(register, depth: depth) else { return (number, ("nullfont", .null, 0)) }
            return (number, (font.name, font.metrics, font.size))
        }
        guard primitiveName(token) == "font" else { throw fail("Fontdimen requires a text font") }
        return try (number, selectedTextFont())
    }

    func assignInterwordParameter(_ number: Int, for font: FontInstance) throws {
        guard [2, 3, 4, 7].contains(number) else { throw fail("Only interword space font parameters can be assigned") }
        let value = try scanDimension()
        guard fontParameters.count < 4096 || fontParameters[font] != nil else { throw fail("Too many modified font instances") }
        fontParameters[font, default: [:]][number] = value
        emit(.textFontParameter(font.name, font.size, number, value))
    }

    func textFontDimension(deferBranchAt depth: Int?) throws -> Int64 {
        let (number, font) = try textFontParameter(deferBranchAt: depth, reading: true)
        let key = FontInstance(name: font.name, size: font.size)
        if let value = fontParameters[key]?[number] { return value }
        let value: Int64?
        switch number {
        case 1: value = font.metrics.slantSP
        case 2: value = font.metrics.interwordGlue(at: font.size)?.space
        case 3: value = font.metrics.interwordGlue(at: font.size)?.stretch
        case 4: value = font.metrics.interwordGlue(at: font.size)?.shrink
        case 5: value = font.metrics.xHeight(at: font.size)
        case 6: value = font.metrics.quad(at: font.size)
        case 7: value = font.metrics.extraSpace(at: font.size)
        case 22: value = font.metrics.mathParameter(22, at: font.size)
        default: throw fail("Only text font dimensions 1 through 7 are supported")
        }
        guard let value else { throw fail("Cannot scale the current text font parameter") }
        return value
    }

    func chooseFontFace(_ face: TextFace) {
        state.font.isNull = false
        guard state.font.face != face else { return }
        state.font.face = face
        // The selected physical face does not replace the NFSS request.
        // In particular, reconstructing f@family as a string loses category
        // codes that packages compare with ifx after a font selection.
        emit(.fontFace(face))
    }

    func controlToken(_ name: String) -> TeXToken {
        TeXToken(symbol: generatedControl(name), point: point)
    }

    func sizeDimension(_ tokens: [TeXToken]) throws -> Int64 {
        let expanded = try expandList(tokens)
        let nonspaces = expanded.filter { $0.symbol.category != 10 }
        if nonspaces.count == 1, case .dimensionRegister(let index)? = getMeaning(nonspaces[0]) {
            return try value(of: .dimension(.numbered(index)))
        }
        if nonspaces.count == 1, let n = primitiveName(nonspaces[0]), let dimension = state.dimensions[n] {
            return dimension
        }
        guard expanded.allSatisfy({ $0.symbol.literal != nil }) else {
            return try plainDimension(expanded)
        }
        let value = trimTeXWhitespace(expanded.compactMap { $0.symbol.literal }.joined()[...], includeNewlines: true)
        guard let result = texDimension(value, japaneseUnits: engineProfile.isJapanese) ?? texDimension(value + "pt"), abs(result) <= 1_073_741_823 else {
            throw EngineDiagnostic(point: tokens.first?.point ?? point,
                                   reason: "Expected an NFSS size or rigid baseline with an optional physical unit: " + value)
        }
        return result
    }

    func requestFont(spread: [TeXToken], size: [TeXToken], baseline: [TeXToken]) throws {
        let sizeSP = try sizeDimension(size)
        // \set@fontsize scans the size into this scratch register and sets
        // \f@size before it reads the other arguments. The column balancing
        // of cuted reads the value left in the register.
        switch getMeaning(controlToken("@tempdimb")) {
        case .dimensionRegister(let index)?: try setDimension(.numbered(index), sizeSP, global: false)
        case .alias(let original)?:
            if let name = original.name, state.dimensions[name] != nil {
                try setDimension(.named(name), sizeSP, global: false)
            }
        default: break
        }
        var sizeText = String(printScaled(sizeSP).dropLast(2))
        if sizeText.hasSuffix(".0") { sizeText.removeLast(2) }
        setTokenMacro("f@size", symbolList(sizeText,point))
        let baselineSP = try sizeDimension(baseline)
        setTokenMacro("f@baselineskip", symbolList(printScaled(baselineSP),point))
        let spreadTokens = try expandList(spread)
        let spreadText = try textValue(spreadTokens)
        // An empty \baselinestretch is the unscaled NFSS convention.
        let factorText = spreadText.isEmpty ? "1" : spreadText
        guard let factor = texDimension(factorText + "pt"), factor >= 0, sizeSP > 0 else {
            let location = sizeSP <= 0 ? size.first?.point : spread.first?.point
            throw EngineDiagnostic(point: location ?? point, reason: "Unsupported NFSS font size, baseline or line spread")
        }
        setTokenMacro("f@linespread", spreadTokens)
        setTokenMacro("baselinestretch", spreadTokens)
        state.font.sizeSP = sizeSP
        state.font.baselineSP = baselineSP
        state.font.spreadSP = factor
        state.font.pending = true
    }

    func selectFont(checkSpread: Bool = true) throws {
        // The remaining NFSS selection adapter has not lowered every
        // assignment before physical font selection (for example
        // @forced@seriesfalse and font@name). Letting this token survive to
        // size@update would run it too late and expose the wrong font/baseline.
        guard afterAssignmentToken == nil else {
            throw fail("Pending afterassignment during NFSS font selection is unsupported")
        }
        if checkSpread {
            // The format calls set@fontsize here; its replacement installs
            // size@update and may itself be redefined by the document. Keep
            // the real conditional: a replacement which reads one further
            // argument observes the original fi, not our private continuation.
            try push([controlToken("ifx"), controlToken("f@linespread"), controlToken("baselinestretch"),
                      controlToken("else"), controlToken("set@fontsize"), controlToken("baselinestretch"),
                      controlToken("f@size"), controlToken("f@baselineskip"),
                      controlToken("fi"),
                      controlToken("baren@selectfontafterrequest")])
            if engineProfile.isJapanese, pageProfileActive { try scheduleJapaneseSeries() }
            return
        }
        if try beginBodyFontAcquisition() { return }
        try finishFontSelection()
    }

    func finishFontSelection(acquired: FontInstance? = nil) throws {
        state.font.isNull = false
        // NFSS clients such as amstext set f@size with let before selectfont;
        // they need not call fontsize. The next selection must honor the
        // current macro value while keeping the surrounding baseline skip.
        let requested = try sizeDimension([controlToken("f@size")])
        guard requested > 0 else { throw fail("Selected NFSS font size must be positive") }
        if requested != state.font.sizeSP {
            state.font.sizeSP = requested
            state.font.pending = true
        }
        // Acquisition already published the global key before pickup. Never
        // publish it again after a callback: an equal local font@name can
        // mask a deliberately different global value at the next endgroup.
        if let acquired { try applyAcquiredBodyFont(acquired) }
        else { try selectRequestedFace() }
        if engineProfile.isJapanese, preamble || document { try selectJapaneseClassFonts() }
        guard state.font.pending else {
            try rememberSelectedNFSSPhysicalFont()
            if acquired == nil { try rememberBodyFontSelection() }
            try push([controlToken("enc@update")])
            try push([controlToken("baren@updatesize")])
            try push(hookInvocation("selectfont"))
            return
        }
        let request = state.font.sizeSP
        guard request < 1 << 27 else {
            throw fail("Selected font size exceeds the TFM scaling range (under 2048 pt)")
        }
        let size = state.font.face.hasDeclaredSize ? (state.font.declaredSizeSP ?? request)
            : (fontProfile == .computerModern ? StockTextFace.canonicalSize(request) : request)
        state.font.selectedRequestSP = request
        let changed = state.dimensions["fontsize"] != size
        state.dimensions["fontsize"] = size
        state.font.pending = false
        state.font.selections += 1
        if changed { emit(.fontSelection(sizeSP: size, baselineSP: state.dimensions["baselineskip", default: 0])) }
        try rememberSelectedNFSSPhysicalFont()
        if acquired == nil { try rememberBodyFontSelection() }
        // latex.ltx selects the physical font before the hook, and updates
        // baseline/strut afterwards. Queue both public update controls even
        // if they are currently relax: the hook can replace their meanings.
        try push([controlToken("enc@update")])
        try push([controlToken("baren@updatesize")])
        try push(hookInvocation("selectfont"))
    }
}

// An explicit control space uses the surrounding text font even in script
// math and ignores sentence-space adjustments. Fontdimen overrides belong to
// one physical font instance and are sampled when the token is executed.
extension TeXFontMetrics {
    func controlSpace(at size: Int64, overrides: [Int: Int64]? = nil) -> TeXGlue {
        let normal = interwordGlue(at: size)
        return TeXGlue(widthSP: overrides?[2] ?? normal?.space ?? 0,
                       stretch: .init(amountSP: overrides?[3] ?? normal?.stretch ?? 0),
                       shrink: .init(amountSP: overrides?[4] ?? normal?.shrink ?? 0))
    }
}
