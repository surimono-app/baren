import BarenParagraph
#if os(WASI)
import FoundationEssentials
#else
import Foundation
#endif

public struct SourcePoint: Codable, Equatable, Sendable {
    public var file: String
    public var line: Int
    public var column: Int

    public init(file: String, line: Int, column: Int) {
        self.file = file
        self.line = line
        self.column = column
    }
}

/// Text drawn by the built-in class. A relax between segments interrupts
/// ligatures and kerning without adding a space or a line break opportunity.
package struct DisplayText: Equatable, ExpressibleByStringLiteral, Sendable {
    let segments: [String]

    init(_ segments: [String]) { self.segments = segments }
    package init(stringLiteral value: String) { segments = [value] }
}

// Only the format command unskips. The saved primitive and an implicit
// end at a box delimiter leave the tail to TeX's line breaker.
package enum ParagraphEnd: Sendable {
    case command, primitive, delimiter
}

// A replay may retain hundreds of thousands of payload-free group boundaries.
// Box associated values so those boundaries do not each reserve space for the
// largest math/paragraph snapshot. Keep every event and its value semantics:
// coalescing boundaries would also change replay/deadline checkpoints.
package indirect enum EngineEvent: Sendable {
    case japaneseParagraphSettings(JapaneseSpacing)
    case japaneseSpacingParameters(JapaneseSpacingParameters)
    case japaneseCodeChange(JapaneseCodeChange)
    case packCurrentJapaneseBox
    case prepareJapaneseBox(JapaneseSpacing)
    case inhibitJapaneseGlue(SourcePoint)
    case japaneseGlyph(Unicode.Scalar, JapaneseFontSelection, SourcePoint)
    case categorizedJapaneseGlyph(Unicode.Scalar, JapaneseFontSelection, Int, SourcePoint)
    case text(String, SourcePoint)
    case literalSpace(SourcePoint)
    case nullSpace(control: Bool, SourcePoint)
    case missingCharacter(Unicode.Scalar, SourcePoint)
    case ot1Text(OT1TextAccent, SourcePoint)
    case encodedText(StockTextEncoding, slot: UInt8, text: String, SourcePoint)
    case paragraph
    case rawParagraph
    case textLineBreak(starred: Bool, extra: TeXGlue?, SourcePoint)
    // As above, after the kernel has already performed its own \unskip.
    case adjustedTextLineBreak(starred: Bool, extra: TeXGlue?, SourcePoint)
    case indent(Bool, SourcePoint)
    case classDocument
    case raggedBottom(Bool)
    case setSpaceFactor(Int, SourcePoint, adjust: Bool = false)
    case setPreviousParagraphLines(Int)
    case setPreviousDepth(Int64, SourcePoint)
    case verticalKern(Int64)
    case spaceFactorCodes(TeXSpaceFactorCodes)
    case controlSpace(SourcePoint)
    case italicCorrection(SourcePoint)
    case fontCommandItalicCorrection(SourcePoint)
    case unpackHorizontalBox(Int, writes: [Int: Int], SourcePoint)
    case removeParagraphIndent
    case takeLastHorizontalBox(Int, SourcePoint)
    case removeLastGlue(SourcePoint)
    case removeLastPenalty(SourcePoint)
    case removeLastKern(SourcePoint)
    case normalFontSize(Int64)
    case textFontParameter(String, Int64, Int, Int64)
    case fontProtrusionCode(String, Int64, UInt8, Bool, Int64)
    case fontExpansion(String, Int64, stretch: Int, shrink: Int, step: Int)
    case fontExpansionCode(String, Int64, UInt8, Int)
    case fontHyphenation(TextFace, allowed: Bool)
    case normalRunningFont(TextFace)
    case slantedRunningFont(TextFace)
    case sizedSlantedRunningFont(TextFace, sizeSP: Int64)
    case textAreaTopOffset(Int64)
    case columnMargins(odd: Int64, even: Int64)
    case columnWidth(Int64?)
    case beginColumnHeading(SourcePoint)
    case endColumnHeading
    case columnSeparatorRule(Int64)
    case hyphenationExceptions([String: [Int]])
    case languageHyphenationExceptions(Int, [String: [Int]])
    case discretionaryHyphen(SourcePoint)
    case beginDiscretionaryList(upTeX: Bool, SourcePoint)
    case discretionary(DiscretionaryLists, SourcePoint)
    case pagePenalties(PagePenalties)
    case paragraphParameters(ParagraphParameters)
    case penalty(Int64, SourcePoint)
    case floatGlue(Int, TeXGlue)
    case floatColumnLimits(FloatColumnLimits)
    case spanningFloatLimits(FloatColumnLimits)
    case beginFloat(FloatPlacement, SourcePoint)
    case endFloatBody
    case endFloatInner
    case packFloatBox
    case handoffFloat(Int)
    case endFloat(noBreak: Bool)
    case flushFloats
    case pageBreak
    case emptySpecial(SourcePoint)
    case hyperrefSpecial(DVIHyperrefSpecial)
    case pdfLink(PDFLinkBoundary)

    static func positionedSpecial(_ value: PositionedDVISpecial, _ source: SourcePoint) -> Self {
        switch value {
        case .empty: return .emptySpecial(source)
        case .hyperref(let special): return .hyperrefSpecial(special)
        }
    }
    case colorSpecial(DVIColorSpecial, SourcePoint)
    case pgfSpecial(PGFSpecial, SourcePoint)
    case dviPaperSpecial(DVIPaperSpecial, SourcePoint)
    case documentViewSpecial(DocumentViewSpecial, SourcePoint)
    case pageStyleInk(Int)
    case pageStyleRGBInk(RGBComponents)
    case deferredIO(Int, savesPosition: Bool = false)
    case inlineAnchor(String, SourcePoint)
    case pageNumber(Int64, localDepth: Int?)
    case pageNumberFormat(PageNumberFormat?)
    case pageStyle(PageStyle)
    case thisPageStyle(PageStyle)
    case namedPageStyleOverride(PageStyle, command: String, resetsTopSkip: Bool, liveHeadID: Int? = nil)
    case leadingFootnote(BarenPage, height: Int64, depth: Int64, TeXGlue, SourcePoint)
    case columnEnlargement(Int64, SourcePoint)
    case columnFootnote(ColumnFootnote)
    case classRunningHead(Int, once: Bool)
    case onceHeadError(String)
    case restorePageCounter(depth: Int)
    case addVerticalGlue(TeXGlue)
    case verticalLeaders(TeXGlue, VerticalLeader)
    case nonDiscardableSpace(TeXGlue)
    case clearToOddPage
    case clearToOddPageWithEmptyVerso
    case outputParameter(OutputParameterAssignment, global: Bool)
    case runningHeadError(String?)
    case outerFolioPrefix(String?, once: Bool)
    case plainFooterSize(Int64?, once: Bool)
    case plainRunningFont(TextFace?, once: Bool)
    case plainFolioError(String?, once: Bool)
    case runningHeadingGeometry(headSeparation: Int64, twoSided: Bool)
    case primitiveMark(TeXPageMark, SourcePoint)
    case runningMark(left: String?, right: String, SourcePoint)
    case formattedRunningMark(left: RunningHeadText?, right: RunningHeadText, SourcePoint)
    case afterHeading(indent: Bool)
    case changeFollowingIndent(Bool)
    case chapterHeading(Bool)
    case runInHeading(Bool)
    case emptyBox(SourcePoint)
    case centered(Bool)
    case beginCenter(top: TeXGlue, extra: TeXGlue, atTop: Bool)
    case endCenter
    case beginTabular(padding: Int64, height: Int64, depth: Int64, SourcePoint)
    case beginTextTabular(TextTabularFormat, SourcePoint)
    case tabularCellBreak(SourcePoint)
    case tabularRowBreak(Int64?, SourcePoint)
    case tabularInterrow([TabularInterrowNode], SourcePoint)
    case endTabular(SourcePoint)
    case verticalGlue(String, TeXGlue)
    case dimension(String, Int64)
    case pdfMedia(axis: PDFMediaAxis, value: Int64?, global: Bool)
    case fontFace(TextFace)
    case fontSelection(sizeSP: Int64, baselineSP: Int64)
    case header(DisplayText)
    case link(String, DisplayText, SourcePoint)
    case beginSection(SectionLayout)
    case endSection
    case horizontalGap(Int64, SourcePoint)
    case horizontalKern(Int64, SourcePoint)
    case horizontalGlue(TeXGlue, SourcePoint)
    case leaveVerticalMode(SourcePoint)
    case beginHorizontalBox(HorizontalBoxWidth, leader: Bool, SourcePoint)
    case alignmentGlueSetting(LineGlueAdjustment)
    case endHorizontalBox(TeXGlue?)
    case endHorizontalLeader(TeXGlue, LeaderAlignment)
    /// A real natural box pack performed by a guarded native adapter.
    /// This observes the operation without adding or measuring its material.
    case completedNaturalBoxPack
    case beginBoxMeasurement(SourcePoint)
    case endBoxMeasurement
    case storeMeasuredBox(Int)
    case beginPackedParagraph(SourcePoint)
    case storePackedParagraph(firstID: Int, end: ParagraphEnd)
    case packedVerticalAdjustment(Int, SourcePoint)
    case outerParagraphAdjustment(Int, penalties: [Int64], SourcePoint)
    case outerParagraphMaterial(Int, [OuterAdjustmentNode], SourcePoint)
    case positionedRegisterBoxes([PositionedRegisterBox], Int64, Int64, Int64, SourcePoint)
    case appendStoredBox(id: Int, width: Int64, height: Int64, depth: Int64, writes: [Int: Int], snapshot: StoredBoxSnapshot? = nil, SourcePoint)
    case directShipout(DirectShipoutBox)
    case coalescingVerticalGlue(TeXGlue)
    case addParagraphPenalty(Int64)
    case heading(DisplayText, SourcePoint)
    case anchor(String, SourcePoint)
    case textBoundary
    case verticalRule(width: Int64, height: Int64?, depth: Int64?, SourcePoint)
    case horizontalRuleLeader(height: Int64?, depth: Int64?, glue: TeXGlue, SourcePoint)
    case inlineRule(width: Int64?, height: Int64, raise: Int64, SourcePoint)
    case inlineMath(String, SourcePoint, MathParameters)
    case beginDisplayMath(implicitParagraph: Bool, verticalBracketWidthSP: Int64?, SourcePoint)
    case beginDisplayAlignment(DisplaySkips, indent: Int64, SourcePoint)
    case startDisplayAlignmentRows(DisplaySkips, indent: Int64, SourcePoint)
    case endDisplayAlignment(DisplaySkips, SourcePoint)
    case configuredDisplayMath(String, SourcePoint, DisplaySkips?, MathParameters)
    case displayMath(String, SourcePoint)
    case spacedDisplayMath(String, SourcePoint, DisplaySkips)
}

package struct EngineResult: Sendable {
    package var events: [EngineEvent] {
        didSet {
            // An edited stream can have the same dimensions and a different
            // text or box. Its previous painted columns are no longer valid.
            if !pageOutput.nativeColumns.isEmpty || !pageOutput.balances.isEmpty
                || !pageOutput.columnRuleColors.isEmpty
                || pageOutput.footnoteSeparators.contains(where: { $0.ruleColor != nil }) {
                pageOutput.nativeColumnSourceChanged = true
            }
        }
    }
    package var inputs: [String]
    package var messages: [String]
    /// Explicit glyph registrations executed by this job, including font keys
    /// such as "tfm:cmr10/A". This does not seed a format's implicit mappings.
    /// PageDocument and its embedded HTML JSON retain this table as metadata.
    /// Drawing leaves it unchanged; the supported WebKit bridge applies it to
    /// PDF text maps when original glyph identities can be verified.
    package var pdfGlyphToUnicodeMappings: [String: PDFGlyphUnicodeMapping] = [:]
    /// Final raw pdfgentounicode value. The format default (1) is omitted.
    package var pdfGenerateUnicode: Int64? = nil
    /// Supported PDF information keys without the leading slash and their decoded values.
    package var pdfInfo: [String: String]? = nil
    package var pdfMetadataXML: String? = nil
    // The event replay uses the expansions captured at each original shipout.
    var firstLaTeXCaseConversionForT1: EngineDiagnostic?
    var pageOutput = PageOutputRecords()
    var dviHeaderFiles: [String] = []
    var dviPGFPrologs: [Int] = []
}

// An embedding host may offer another profile or request access to a file.
// This is local to the actual operation that failed. Neither source text
// nor the wording of a diagnostic establishes a requirement.
enum TypesettingRequirement: Sendable, Equatable {
    case japaneseFontDefinition, directPDFImage, directPDFNavigation, encodedDVIGlyph
    case japaneseClass(LaTeXEngine)
    // A valid name was looked up and no candidate was present. Only the host
    // knows whether its project is available to search.
    case missingImageInput
    // The EPS reader stopped on the first byte of a PNG container.
    case pngInEPSReader
    // The host identified a non-EPS image during the implicit driver's
    // initial size probe. No text from that stream reached the document.
    case hostImageInEPSReader(generated: Set<String>)
    // The implicit distribution driver exhausted its extension list.
    // These are the actual stem spellings in search order, not file grants.
    case implicitGraphicSearch([String], generated: Set<String>)
    // A real, supported physical selector or declared NFSS encoding
    // requires stock metrics. Do not infer this from the diagnostic text.
    case stockTextFont
    // No explicit byte category applies. A host that knows the root's
    // encoding may restart with its verified Unicode representation.
    case unassignedInputByte
    // A confined host exhausted an input budget. Retrying with another
    // profile or treating the requested file as absent cannot fix this.
    case hostInputLimit
}

/// The effective path of a required TeX input that was absent from the
/// supplied project. This is a lookup result, not permission to fetch a file.
public struct MissingTeXInput: Encodable, Sendable {
    /// Normalized project-relative key, including the extension TeX selected.
    public let path: String
    /// A leading ./ restricted this lookup to the project.
    public let projectOnly: Bool
}

public struct EngineDiagnostic: Error, CustomStringConvertible, Encodable, Sendable {
    /// A failed required open, never an existence probe, an unreadable file
    /// or a diagnostic inferred from TeX's message text. Not part of the
    /// existing encoded EngineDiagnostic (including inspection transcripts).
    public internal(set) var missingInput: MissingTeXInput?
    var requirement: TypesettingRequirement?
    // A failed format check and an explicit TeX error can have identical
    // messages. Preserve the operation even when no retry is appropriate.
    enum Operation: Sendable { case formatRequest, japaneseFontDefinition, errorMessage, classEngineConflict }
    var operation: Operation?
    // Record a format request made directly by the outer distribution
    // class without options or a requested release. The host must verify
    // the provider. This observation never selects a different engine.
    var unqualifiedClassFormat: String?
    // Hints are for in-process clients of this build. Keep the wire form unchanged.
    private enum CodingKeys: String, CodingKey { case point, reason, inputStack }

    public let point: SourcePoint
    public let reason: String
    /// File token being read when expansion failed. The primary point still
    /// identifies the offending token, which can originate in a macro body.
    public var inputPoint: SourcePoint? { inputStack.first }
    /// Active file and pseudo-file positions, from the innermost reader out.
    public let inputStack: [SourcePoint]

    init(point: SourcePoint, reason: String, inputStack: [SourcePoint] = []) {
        self.point = point
        self.reason = reason
        self.inputStack = inputStack
    }

    public var description: String {
        var message = "\(point.file):\(point.line):\(point.column): \(reason)"
        var previous = point
        for input in inputStack {
            if previous.file != input.file || previous.line != input.line {
                message += "\n  while reading \(input.file):\(input.line):\(input.column)"
            }
            previous = input
        }
        return message
    }
}

// Swift String equality allows canonical equivalence. XeTeX compares
// the actual character sequence after any requested input normalization.
// Keep a single string for diagnostics, printing and exact comparisons.
struct XeControlName: Hashable, Sendable {
    let spelling: String

    init?(spelling: String) {
        guard spelling.utf8.contains(where: { $0 >= 128 }) else { return nil }
        self.spelling = spelling
    }

    func escaped(by code: Int) -> String {
        guard let escape = Unicode.Scalar(code) else { return printed }
        return String(escape) + printed
    }

    // xetex.web uses the string pool for non-BMP control symbols.
    // slow_print's direct character range ends just before U+FFFF.
    var printed: String { spelling == "\u{FFFF}" ? "" : spelling }

    func needsSeparator(in categories: TeXCategories) -> Bool {
        spelling.utf16.count > 1 || spelling.unicodeScalars.first.map { categories.isControlLetter($0) } == true
    }

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.spelling.utf8.elementsEqual(rhs.spelling.utf8)
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(spelling.utf8.count)
        for byte in spelling.utf8 { hasher.combine(byte) }
    }
}

// A control name has the same identity whether it came from the lexer,
// a constructed name, or a registry maintained on behalf of the format.
enum TeXControlNames: Sendable {
    case ordinary, xeTeX

    func symbol(_ name: String) -> TeXSymbol {
        self == .xeTeX ? .xeControlSequence(name) : .control(name)
    }
}

enum TeXSymbol: Equatable, Hashable, Sendable {
    case loaderBoundary
    // TeX's font_id_base token retains the selected physical instance. A
    // later redefinition of its printable control sequence cannot replace it.
    indirect case fontIdentifier(String, FontInstance?)
    case control(String)
    case xeControl(XeControlName)
    case active(Unicode.Scalar)
    case character(Unicode.Scalar, Int)

    // An ASCII primitive must still find its existing definition.
    static func xeControlSequence(_ spelling: String) -> Self {
        guard let key = XeControlName(spelling: spelling) else { return .control(spelling) }
        return .xeControl(key)
    }

    var name: String? {
        if case .xeControl(let key) = self { return key.spelling }
        return primitiveSpelling
    }

    // Commands in the implicit format use ordinary control symbols.
    // A raw Unicode name (e.g. a Kelvin sign instead of ASCII K) may
    // compare equal as a Swift String yet have no such definition.
    var primitiveSpelling: String? {
        if case .control(let name) = self { return name }
        return nil
    }

    var observesLastPage: Bool {
        guard case .control(let name) = self else { return false }
        return TeXDefinitions.lastPageNames.contains(name)
    }

    // The format's implicit braces have character meanings even though an
    // argument scanner still sees a control sequence token.
    var formatCharacterMeaning: TeXSymbol {
        switch self {
        case .control("bgroup"): return .character("{", 1)
        case .control("egroup"): return .character("}", 2)
        default: return self
        }
    }
    var category: Int? {
        if case .character(_, let category) = self { return category }
        return nil
    }

    var literal: String? {
        if case .character(let c, _) = self { return String(c) }
        return nil
    }

    var otherCharacter: String? { category == 12 ? literal : nil }

    var notation: String {
        switch self {
        case .loaderBoundary: return "<loader boundary>"
        case .xeControl(let key): return "\\" + key.spelling
        case .control(let name), .fontIdentifier(let name, _): return "\\" + name
        case .active(let c), .character(let c, _): return String(c)
        }
    }
}

struct TeXToken: Sendable {
    var symbol: TeXSymbol {
        didSet { lookupCode = TeXDefinitions.lookupCode(symbol) }
    }
    // Keep the flags beside the symbol tag. Preserve
    // the exact symbol and source location across copies and mutations.
    private var flags: UInt8
    private static let protection: UInt8 = 1
    private static let frozen: UInt8 = 2
    private static let stored: UInt8 = 4
    private static let endOfAlignment: UInt8 = 8
    private static let numericSlot: UInt8 = 16
    private static let constantSlot: UInt8 = 32
    private(set) var lookupCode: UInt16
    // Nonzero only after a primitive alignment reads this token. Unreading
    // that token must undo its explicit-brace contribution in the same entry.
    var alignmentRead: UInt32 = 0
    #if arch(arm64) || arch(x86_64)
    // Keep the filename outside the coordinate enum. A copy of an ordinary
    // token can share the string without decoding the source position.
    private var sourceFile: String
    private enum Coordinates: Sendable {
        // Store the usual 24-bit line and column alongside the source spelling.
        // Synthesized locations outside this range round-trip at full precision.
        case inline(UInt32, UInt16, Spelling)
        indirect case wide(Int, Int, Spelling)

        init(_ point: SourcePoint, _ spelling: Spelling) {
            if let line = UInt32(exactly: point.line), let column = UInt32(exactly: point.column),
               (line | column) <= 0x00ff_ffff {
                self = .inline((line << 8) | (column >> 16), UInt16(truncatingIfNeeded: column), spelling)
            } else {
                self = .wide(point.line, point.column, spelling)
            }
        }

        var spelling: Spelling {
            switch self {
            case .inline(_, _, let value), .wide(_, _, let value): return value
            }
        }
    }
    private var coordinates: Coordinates
    var point: SourcePoint {
        get {
            switch coordinates {
            case .inline(let upper, let lower, _):
                let column = (Int(upper & 0xff) << 16) | Int(lower)
                return SourcePoint(file: sourceFile, line: Int(upper >> 8), column: column)
            case .wide(let line, let column, _):
                return SourcePoint(file: sourceFile, line: line, column: column)
            }
        }
        set {
            sourceFile = newValue.file
            coordinates = Coordinates(newValue, coordinates.spelling)
        }
    }
    var spelling: Spelling {
        get { coordinates.spelling }
        set { coordinates = Coordinates(point, newValue) }
    }
    #else
    var point: SourcePoint
    var spelling: Spelling
    #endif
    // Numeric character slots have a different rendering path from
    // literal input. This information, unlike the backed-up frame,
    // follows a character through macro arguments and token registers.
    var xeSlotOrigin: XeCharacterRun.Origin {
        get {
            if flags & Self.numericSlot != 0 { return .number }
            if flags & Self.constantSlot != 0 { return .constant }
            return .literal
        }
        set {
            flags &= ~(Self.numericSlot | Self.constantSlot)
            switch newValue {
            case .number: flags |= Self.numericSlot
            case .constant: flags |= Self.constantSlot
            case .literal: break
            }
        }
    }

    var protected: Bool {
        @inline(__always) get { flags & Self.protection != 0 }
        set { flags = newValue ? flags | Self.protection : flags & ~Self.protection }
    }
    var frozenRelax: Bool {
        @inline(__always) get { flags & Self.frozen != 0 }
        set { flags = newValue ? flags | Self.frozen : flags & ~Self.frozen }
    }
    // Storage removes the expansion effect. It does not certify an operand
    // as an untouched terminator for the literal control-name reader.
    private(set) var storedAfterNoexpand: Bool {
        @inline(__always) get { flags & Self.stored != 0 }
        set { flags = newValue ? flags | Self.stored : flags & ~Self.stored }
    }

    // A noexpand marker changes the command for one read. TeX stores only
    // the token identity in an argument, a replacement or backed-up input.
    var storedToken: TeXToken {
        // Only control sequences (including active characters) can carry
        // this transient command. Leave inert and frozen input untouched.
        guard protected, !frozenRelax else { return self }
        switch symbol {
        case .control, .xeControl, .active:
            var token = self
            token.protected = false
            token.storedAfterNoexpand = true
            return token
        default: return self
        }
    }

    // In standard text a raw UTF-8 scalar can stand for several ordinary
    // input bytes. A ^^ reduction or a byte already separated by the lexer
    // is a single byte, even when it has the same Unicode.Scalar value.
    enum Spelling: Sendable { case single, utf8Scalar, utf8ControlName }
    // The template's private end marker closes the alignment entry itself,
    // never an extra group left open by the entry's text.
    var alignmentEnd: Bool {
        @inline(__always) get { flags & Self.endOfAlignment != 0 }
        set { flags = newValue ? flags | Self.endOfAlignment : flags & ~Self.endOfAlignment }
    }
    var commandID: UInt16 { TeXDefinitions.directID(lookupCode) }
    var observesLastPage: Bool {
        lookupCode != 0 && Int(lookupCode) <= TeXDefinitions.lastPageNames.count
    }

    init(symbol: TeXSymbol, point: SourcePoint, protected: Bool = false, frozenRelax: Bool = false,
         spelling: Spelling = .single, alignmentEnd: Bool = false, alignmentRead: UInt32 = 0) {
        self.symbol = symbol
        #if arch(arm64) || arch(x86_64)
        self.sourceFile = point.file
        self.coordinates = Coordinates(point, spelling)
        #else
        self.point = point
        self.spelling = spelling
        #endif
        self.flags = (protected ? Self.protection : 0) | (frozenRelax ? Self.frozen : 0) |
            (alignmentEnd ? Self.endOfAlignment : 0)
        self.alignmentRead = alignmentRead
        self.lookupCode = TeXDefinitions.lookupCode(symbol)
    }

    // Expanded lists copy character tokens verbatim. Unlike a control name
    // this also permits non-ASCII spelling and e.g. a subscript token whose
    // character was changed to a space by lowercase. Keep parameter markers,
    // grouping, active characters and all special input on the ordinary path.
    var isExpansionLiteral: Bool {
        guard case .character(_, let category) = symbol else { return false }
        return (3...12).contains(category) && category != 6 &&
            !protected && !frozenRelax && !alignmentEnd && alignmentRead == 0
    }

    // Only these literal tokens are inert in both a skipped branch and
    // a scanned name. In either case one token corresponds to one byte.
    var indexableASCII: UInt8? {
        guard case .character(let scalar, let category) = symbol,
              (10...12).contains(category), scalar.value < 128,
              !protected, !frozenRelax, !alignmentEnd,
              alignmentRead == 0, spelling == .single else { return nil }
        return UInt8(scalar.value)
    }
}

/// Trim only the edges, retaining a single substring and avoiding a dependency
/// on the full Foundation / ICU framework in the browser compiler.
func trimTeXWhitespace(_ text: Substring, includeNewlines: Bool) -> String {
    func matches(_ char: Character) -> Bool {
        char.unicodeScalars.allSatisfy { scalar in
            includeNewlines ? scalar.properties.isWhitespace
                : scalar == "\t" || scalar.properties.generalCategory == .spaceSeparator
        }
    }
    var slice = text
    while let first = slice.first, matches(first) { slice.removeFirst() }
    while let last = slice.last, matches(last) { slice.removeLast() }
    return String(slice)
}

func baseCategory(_ c: Unicode.Scalar) -> Int {
    switch c {
    case "\\": return 0
    case "{": return 1
    case "}": return 2
    case "$": return 3
    case "&": return 4
    case "\r": return 5
    case "#": return 6
    case "^": return 7
    case "_": return 8
    case "\0": return 9
    case " ", "\t": return 10
    case "~": return 13
    case "%": return 14
    case "\u{7f}": return 15
    case "A"..."Z", "a"..."z": return 11
    default: return 12
    }
}

/// The current category is read for every input character. Common scalar
/// values use a copy-on-write table shared by group snapshots. Other Unicode
/// characters use the selected format's categories until explicitly assigned.
struct TeXCategories {
    private static let defaults: [UInt8] = (0..<256).map { UInt8(baseCategory(Unicode.Scalar($0)!)) }
    private static let xeDefaults: [UInt8] = (0..<256).map { UInt8(XeCharacterFormat.plain.category(Unicode.Scalar($0)!)) }
    private static let xeLaTeXDefaults: [UInt8] = (0..<256).map { UInt8(XeCharacterFormat.latex.category(Unicode.Scalar($0)!)) }
    private var bytes = Self.defaults
    private var unicodeDefaults = false
    // The experimental Lua job receives in-memory Unicode strings.
    // Individual high bytes never have their own category codes there.
    var readsLuaScalars = false
    private var others: [Unicode.Scalar: UInt8] = [:]
    private var changedHighBytes = 0
    private var assignedHighBytes = Set<Unicode.Scalar>()
    private var assignedControlBytes = Set<Int>()

    // An external LaTeX class uses the format's UTF-8 byte regime. Keep
    // defaults separate from explicit user assignments: malformed physical
    // octets must still report their original source position.
    private(set) var latexUTF8Input = false

    // Called only on a fresh format, before the first line of user input.
    mutating func useXeDefaults(_ format: XeCharacterFormat) {
        unicodeDefaults = true
        bytes = format == .latex ? Self.xeLaTeXDefaults : Self.xeDefaults
        changedHighBytes = bytes[128...].filter { $0 != 12 }.count
    }

    mutating func enableLaTeXUTF8Input() {
        guard !readsLuaScalars else { return }
        latexUTF8Input = true
        // latex.ltx installs active control bytes for UTF-8 input, retaining
        // the null, tab, line-feed, form-feed and end-line exceptions. An
        // explicit assignment before class selection still takes precedence.
        let exceptions: [Int: UInt8] = [0: 15, 9: 10, 10: 12, 12: 13, 13: 5]
        for value in 0..<32 where !assignedControlBytes.contains(value) {
            bytes[value] = exceptions[value] ?? 13
        }
        for value in 128..<256 where !assignedHighBytes.contains(Unicode.Scalar(value)!) {
            if bytes[value] == 12 { changedHighBytes += 1 }
            bytes[value] = 13
        }
    }

    var hasAssignedHighBytes: Bool { !assignedHighBytes.isEmpty }

    func acceptsPhysicalOctet(_ scalar: Unicode.Scalar) -> Bool {
        !profile.isJapanese && assignedHighBytes.contains(scalar)
    }

    func needsSeparateBytes(_ scalar: Unicode.Scalar) -> Bool {
        !unicodeDefaults && !readsLuaScalars && changedHighBytes > 0 && scalar.utf8.contains { bytes[Int($0)] != 12 }
    }

    var profile: BarenEngineProfile = .standard
    var japaneseGroups: [Int: Int] = [:]

    func japaneseCategory(_ value: Int) -> Int {
        if profile == .pTeX {
            return pTeXCategory(PTeXCharacters.internalCode(value))
        }
        let block = UpTeXCharacters.block(value)
        return japaneseGroups[block.group] ?? block.initial
    }

    func pTeXCategory(_ internalCode: Int) -> Int {
        let row = internalCode >> 8
        return japaneseGroups[row] ?? PTeXCharacters.initialCategory(row)
    }

    static func isControlLetter(category: Int) -> Bool {
        category == 11 || category == 16 || category == 17 || category == 19
    }

    func isControlLetter(_ scalar: Unicode.Scalar) -> Bool {
        let japanese = profile.isJapanese && scalar.value >= 128 ? japaneseCategory(Int(scalar.value)) : 15
        return Self.isControlLetter(category: japanese >= 16 ? japanese : self[scalar])
    }

    subscript(_ scalar: Unicode.Scalar) -> Int {
        get {
            if scalar.value < 256 { return Int(bytes[Int(scalar.value)]) }
            if let value = others[scalar] { return Int(value) }
            return unicodeDefaults ? XeCharacterFormat.wideCategory(scalar.value) : 12
        }
        set {
            if scalar.value < 256 {
                let index = Int(scalar.value)
                if index < 32 { assignedControlBytes.insert(index) }
                if index >= 128 {
                    assignedHighBytes.insert(scalar)
                    if bytes[index] != 12 { changedHighBytes -= 1 }
                    if newValue != 12 { changedHighBytes += 1 }
                }
                bytes[index] = UInt8(newValue)
            }
            else { others[scalar] = UInt8(newValue) }
        }
    }
}

// Reads one token at a time. Class and macro code may change the category of
// an unread character. Stored token lists retain their original categories.
final class TeXReader {
    let file: String
    private let input: [Unicode.Scalar]
    private let literalLineFeeds: Set<Int>
    private let octetPositions: Set<Int>
    private let physicalOctets: Bool
    private let verifiedTextForUpTeX: Bool
    private let xeLine: Bool
    private let isPseudoFile: Bool
    private var consumedPhysicalOctet = false
    let terminalLine: Bool
    private var index = 0
    private var line: Int
    private var column = 1
    // A package rollback ends this reader only. A pending \endinput
    // belongs to the next refill and follows a nested input instead.
    private var localEndLine: Int?
    private var pendingEndLine: Int?
    private var endLine: Int? { localEndLine ?? pendingEndLine }
    var forceEOF: Bool { endLine != nil }

    // At a failed read, TeX has already advanced to the next line. Tokens
    // installed by everyeof see that line until the file is popped.
    var nextPhysicalLine: Int { line }
    private var lastTokenLine = 1
    private var lastTokenColumn = 1
    var lastInputPoint: SourcePoint { SourcePoint(file: file, line: lastTokenLine, column: lastTokenColumn) }
    func endAfterCurrentLine() { localEndLine = lastTokenLine }
    func requestEndInput() {
        // Opening a real file reads the first line. A pseudo-file
        // requests its first line only when scanning starts.
        pendingEndLine = isPseudoFile && configuredLine == 0 ? 0 : lastTokenLine
    }

    func inheritEndInput(from parent: TeXReader?) {
        guard let parent, parent.pendingEndLine != nil else { return }
        parent.pendingEndLine = nil
        requestEndInput()
    }

    func consumeEndInput() {
        guard let pendingEndLine else { return }
        localEndLine = localEndLine ?? pendingEndLine
        self.pendingEndLine = nil
    }

    private enum State { case newLine, midLine, afterJapanese, skipBlanks }
    private var state = State.newLine

    // A real file has CR, LF or CRLF line endings. In a pseudo-file only
    // newlinechar separates lines. A CR or LF inside such a line keeps its
    // own character code and is tokenized under the current catcodes.
    init(file: String, text: String, firstLine: Int = 1, pseudoSeparator: Int? = nil, octets: Set<Int> = [],
         physicalOctets: Bool = false, terminalLine: Bool = false, verifiedTextForUpTeX: Bool = false,
         xeTokens: Bool = false) {
        xeLine = xeTokens
        isPseudoFile = pseudoSeparator != nil
        self.line = firstLine
        self.lastTokenLine = firstLine
        self.file = file
        var chars: [Unicode.Scalar] = []
        var literalLF = Set<Int>()
        var bytePositions = Set<Int>()
        var afterCR = false
        var unterminated = false
        for (offset, scalar) in text.unicodeScalars.enumerated() {
            let boundary: Bool
            if let pseudoSeparator {
                // A high Unicode scalar that was not spelled as one byte
                // cannot match an eight-bit separator by its code point.
                boundary = Int(scalar.value) == pseudoSeparator && (xeTokens || scalar.value < 128 || octets.contains(offset))
            } else {
                if scalar == "\n", afterCR { afterCR = false; continue }
                afterCR = scalar == "\r"
                boundary = afterCR || scalar == "\n"
            }
            unterminated = !boundary
            if boundary {
                while chars.last == " " { chars.removeLast() }
                chars.append("\n")
            } else {
                if scalar == "\n" { literalLF.insert(chars.count) }
                if scalar.value >= 128, octets.contains(offset) { bytePositions.insert(chars.count) }
                chars.append(scalar)
            }
        }
        if unterminated {
            while chars.last == " " { chars.removeLast() }
            if !terminalLine { chars.append("\n") }
        }
        self.terminalLine = terminalLine
        self.physicalOctets = physicalOctets
        self.verifiedTextForUpTeX = verifiedTextForUpTeX
        self.input = chars
        self.literalLineFeeds = literalLF
        self.octetPositions = bytePositions
    }

    // XeTeXInput has already recognized the physical line, trimmed it
    // and applied any requested normalization. Preserve empty lines and
    // leave the endline character to next(), just like a regular file.
    init(file: String, xeLine line: XeTeXInput.Line) {
        self.file = file
        self.line = line.number
        lastTokenLine = line.number
        var scalars = Array(line.text.unicodeScalars)
        scalars.append("\n")
        input = scalars
        literalLineFeeds = []
        octetPositions = []
        physicalOctets = false
        verifiedTextForUpTeX = false
        terminalLine = false
        xeLine = true
        isPseudoFile = false
    }

    // Share the immutable scalar and octet buffers. The cursor, any
    // pending ^^ reduction and the bytes of the current scalar belong
    // to one pass, including when the boundary falls mid-line.
    init(copying source: TeXReader) {
        xeLine = source.xeLine
        isPseudoFile = source.isPseudoFile
        file = source.file
        input = source.input
        literalLineFeeds = source.literalLineFeeds
        octetPositions = source.octetPositions
        physicalOctets = source.physicalOctets
        verifiedTextForUpTeX = source.verifiedTextForUpTeX
        consumedPhysicalOctet = source.consumedPhysicalOctet
        terminalLine = source.terminalLine
        line = source.line
        copyPosition(from: source)
    }

    // Compare scalars through the complete line containing the cursor
    // and any pending ^^ lookahead. Never reuse an observed EOF.
    func resumePrefix(from source: TeXReader) -> Bool {
        guard !xeLine, !source.xeLine,
              !source.terminalLine, !source.physicalOctets, source.literalLineFeeds.isEmpty,
              source.octetPositions.isEmpty, !source.forceEOF, !terminalLine, !physicalOctets,
              literalLineFeeds.isEmpty, octetPositions.isEmpty else { return false }
        let peek = source.reduced?.end ?? source.index
        guard peek < source.input.count,
              let end = source.input[peek...].firstIndex(of: "\n"), end < input.count,
              source.input[...end].elementsEqual(input[...end]) else { return false }
        copyPosition(from: source)
        return true
    }

    private func copyPosition(from source: TeXReader) {
        index = source.index
        line = source.line
        column = source.column
        localEndLine = source.localEndLine
        pendingEndLine = source.pendingEndLine
        lastTokenLine = source.lastTokenLine
        lastTokenColumn = source.lastTokenColumn
        state = source.state
        encodedBytes = source.encodedBytes
        byteIndex = source.byteIndex
        reduced = source.reduced
        xeNameShift = source.xeNameShift
        endLineScalar = source.endLineScalar
        configuredLine = source.configuredLine
    }

    private func isLineBoundary(_ i: Int) -> Bool {
        input[i] == "\n" && !literalLineFeeds.contains(i)
    }

    // A reduced spelling can be discovered while scanning the previous control
    // word. Keep that reduction until its own token is consumed, retaining its
    // physical span for diagnostics and subsequent category changes.
    // A category-15 non-ASCII input character re-enters the eight-bit scanner
    // as its original UTF-8 bytes. All bytes share the physical source column.
    private var encodedBytes: [UInt8] = []
    private var byteIndex = 0
    private var reduced: (scalar: Unicode.Scalar, end: Int)?

    private var endLineScalar: Unicode.Scalar? = "\r"
    private var configuredLine = 0
    private func physical(_ i: Int) -> Unicode.Scalar {
        isLineBoundary(i) ? (endLineScalar ?? "\0") : input[i]
    }

    private func hexDigit(_ value: UInt32) -> UInt32? {
        switch value {
        case 48...57: return value - 48
        case 97...102: return value - 87
        default: return nil
        }
    }

    // While scanning a control name XeTeX shifts the unread suffix
    // left, leaving the end of the old buffer in place. The suffix is
    // still unmodified in our immutable input. Only the most recent
    // shift matters: it leaves at least two old scalars and at most
    // two hex digits can be missing after the marker count check.
    private var xeNameShift = 0

    private func xeAmbiguousSuffix(missing: Int, limit: Int) -> Bool {
        // The original sentinel is a space unless endlinechar replaced it.
        guard xeNameShift > 0 else { return endLineScalar != nil }
        let start = limit - xeNameShift
        guard start >= 0, missing <= xeNameShift else { return true }
        // A non-hex digit guarantees the short form. Never fold discarded
        // digits into a character, or read anything outside this line.
        for i in start..<(start + missing) {
            if hexDigit(physical(i).value) == nil { return false }
        }
        return true
    }

    // xetex.web, the expanded-character cases of get_next, including
    // control-word lookahead. Never inspect a digit on the next line.
    // The second marker can follow a scalar just reduced by this scanner.
    private func xeReduction(marker: Unicode.Scalar, second: Int) throws -> (Unicode.Scalar, Int)? {
        // At most six markers and six digits, including the first marker
        // already read. This also bounds lookahead in long pseudo-files.
        let stop = min(second + 11, input.count)
        var limit = second
        while limit < stop && !isLineBoundary(limit) { limit += 1 }
        if limit < stop, endLineScalar != nil { limit += 1 }
        guard second + 1 < limit else { return nil }
        var count = 2
        while count < 6, second + 2 * count - 2 < limit,
              physical(second + count - 1) == marker {
            count += 1
        }
        var value: UInt32 = 0
        let start = second + count - 1
        for i in start..<(start + count) {
            guard i < limit, let digit = hexDigit(physical(i).value) else {
                if i == limit, xeAmbiguousSuffix(missing: start + count - i, limit: limit) {
                    throw EngineDiagnostic(point: SourcePoint(file: file, line: line, column: column),
                                           reason: "Incomplete XeTeX hexadecimal escape at end of line")
                }
                let first = physical(second + 1).value
                guard first < 128 else { return nil }
                return (Unicode.Scalar(first ^ 64)!, second + 2)
            }
            value = 16 * value + digit
        }
        guard value <= 0x10FFFF else { return nil }
        guard let scalar = Unicode.Scalar(value) else {
            throw EngineDiagnostic(point: SourcePoint(file: file, line: line, column: column),
                                   reason: "XeTeX expanded character is not a Unicode scalar")
        }
        return (scalar, start + count)
    }

    private func peek(_ categories: TeXCategories, scanningName: Bool = false) throws -> (Unicode.Scalar, Int) {
        if !encodedBytes.isEmpty {
            let scalar = Unicode.Scalar(encodedBytes[byteIndex])
            return (scalar, categories[scalar])
        }
        if !xeLine, reduced == nil, input[index].value >= 128, !octetPositions.contains(index) {
            let scalar = input[index]
            if categories.profile == .pTeX {
                let internalCode = PTeXCharacters.internalCode(Int(scalar.value))
                let canonical = PTeXCharacters.convert(internalCode, using: "toucs")
                guard let unicode = Unicode.Scalar(canonical) else {
                    throw EngineDiagnostic(point: SourcePoint(file: file, line: line, column: column),
                                          reason: "pTeX input is outside the supported JIS X 0208 repertoire: U+" + String(scalar.value, radix: 16, uppercase: true))
                }
                let category = categories.pTeXCategory(internalCode)
                if category >= 16 { return (unicode, category) }
                encodedBytes = [UInt8(internalCode >> 8), UInt8(internalCode & 255)]
                byteIndex = 0
                let first = Unicode.Scalar(encodedBytes[0])
                return (first, categories[first])
            }
            if categories.profile == .upTeX {
                let category = categories.japaneseCategory(Int(scalar.value))
                if category >= 16 { return (scalar, category) }
            }
            if categories.profile.isJapanese || categories.needsSeparateBytes(scalar) {
                encodedBytes = Array(scalar.utf8)
                byteIndex = 0
                let first = Unicode.Scalar(encodedBytes[0])
                return (first, categories[first])
            }
        }
        if isLineBoundary(index), endLineScalar == nil, reduced == nil { return ("\0", 9) }
        var scalar = reduced?.scalar ?? physical(index)
        var category = categories[scalar]
        guard category == 7 else { return (scalar, category) }
        var end = reduced?.end ?? index + 1
        while end + 1 < input.count, !isLineBoundary(end - 1),
              input[end] == scalar, category == 7 {
            if xeLine {
                guard let step = try xeReduction(marker: scalar, second: end) else { break }
                if scanningName { xeNameShift = step.1 - end }
                (scalar, end) = step
                reduced = step
                category = categories[scalar]
                continue
            }
            if categories.readsLuaScalars, end + 2 < input.count,
               input[end + 1] == scalar, input[end + 2] == scalar {
                // Four or six markers followed by just as many lowercase
                // hexadecimal digits. Never read past the physical line.
                let digits = end + 4 < input.count && input[end + 3] == scalar && input[end + 4] == scalar ? 6 : 4
                let start = end + digits - 1
                var value: UInt32 = 0
                for i in start..<(start + digits) {
                    guard i < input.count, !isLineBoundary(i), let digit = hexDigit(input[i].value) else {
                        throw EngineDiagnostic(point: SourcePoint(file: file, line: line, column: column),
                                               reason: "Incomplete LuaTeX hexadecimal escape")
                    }
                    value = 16 * value + digit
                }
                guard let result = Unicode.Scalar(value) else {
                    throw EngineDiagnostic(point: SourcePoint(file: file, line: line, column: column),
                                           reason: "Expected a Unicode scalar in LuaTeX hexadecimal escape")
                }
                scalar = result
                end = start + digits
                reduced = (scalar, end)
                category = categories[scalar]
                continue
            }
            let value = physical(end + 1).value
            guard value < 128 else { break }
            if let high = hexDigit(value), end + 2 < input.count,
               let low = hexDigit(physical(end + 2).value) {
                scalar = Unicode.Scalar(high * 16 + low)!
                end += 3
            } else {
                scalar = Unicode.Scalar(value ^ 64)!
                end += 2
            }
            reduced = (scalar, end)
            category = categories[scalar]
        }
        return (scalar, category)
    }

    // Only check an octet when a token actually consumes it. A control-word
    // lookahead or discarded comment may encounter a byte before it has a meaning.
    private func checkPhysicalOctet(_ categories: TeXCategories) throws {
        guard physicalOctets, octetPositions.contains(index) else { return }
        if categories.acceptsPhysicalOctet(input[index]) {
            consumedPhysicalOctet = true
            return
        }
        let byte = String(input[index].value, radix: 16, uppercase: true)
        var diagnostic = EngineDiagnostic(point: SourcePoint(file: file, line: line, column: column),
                                          reason: "Input byte 0x" + byte + " is not valid UTF-8 and has no assigned TeX category")
        // A single-byte round trip alone cannot identify Japanese input.
        // Only the original host can authorize its own upTeX text candidate.
        let canDecode = !categories.profile.isJapanese || (verifiedTextForUpTeX && categories.profile == .upTeX)
        if canDecode, !consumedPhysicalOctet, !categories.hasAssignedHighBytes {
            diagnostic.requirement = .unassignedInputByte
        }
        throw diagnostic
    }

    private func advance() {
        if !encodedBytes.isEmpty {
            byteIndex += 1
            if byteIndex < encodedBytes.count { return }
            encodedBytes.removeAll(keepingCapacity: true)
        }
        let end = reduced?.end ?? index + 1
        if isLineBoundary(end - 1) { line += 1; column = 1 }
        else { column += end - index }
        index = end
        reduced = nil
    }

    // The opening token has already installed this line's endlinechar.
    // A run of literal input characters cannot change brace depth, invoke
    // an outer macro, form a ^^ spelling, or advance to a new line. Leave
    // spaces and all non-ASCII input to next(), including partially read
    // bytes and reductions found by an earlier control-word lookahead.
    func hasGroupCharacter(_ categories: TeXCategories) -> Bool {
        configuredLine == line && reduced == nil && encodedBytes.isEmpty &&
            line <= (endLine ?? Int.max) && index < input.count && groupCategory(categories) != nil
    }

    private func groupCategory(_ categories: TeXCategories) -> Int? {
        let scalar = input[index]
        guard scalar.value >= 33 && scalar.value <= 126 else { return nil }
        let category = categories[scalar]
        return category == 11 || category == 12 ? category : nil
    }

    func appendGroupCharacters(to output: inout [TeXToken], categories: TeXCategories, limit: Int) -> Int {
        let start = index
        let stop = start + min(input.count - start, limit)
        while index < stop, let category = groupCategory(categories) {
            let scalar = input[index]
            output.append(TeXToken(symbol: .character(scalar, category),
                                   point: SourcePoint(file: file, line: line, column: column)))
            index += 1
            column += 1
        }
        if start != index {
            state = .midLine
            lastTokenLine = line
            lastTokenColumn = column - 1
        }
        return index - start
    }

    // The main execution loop can append adjacent, ordinary ASCII tokens to
    // the same source line in one operation. Stop before anything which the
    // usual scanner must translate, expand, skip, or diagnose.
    func appendLiteralRun(to output: inout String, after point: SourcePoint, categories: TeXCategories,
                          limit: Int) -> (count: Int, last: SourcePoint)? {
        guard line == point.line, reduced == nil, encodedBytes.isEmpty, limit > 0 else { return nil }
        let start = index
        let stop = start + min(input.count - start, limit)
        while index < stop {
            let scalar = input[index]
            if scalar.value < 32 || scalar.value > 126 { break }
            let cat = categories[scalar]
            if cat == 11 || cat == 12 {
                if scalar == " " { break } // The space character is a glyph under these catcodes.
                state = .midLine
            } else if scalar == " ", cat == 10, state == .midLine {
                state = .skipBlanks
            } else { break }
            index += 1
        }
        guard index != start else { return nil }
        let count = index - start
        column += count
        output.unicodeScalars.append(contentsOf: input[start..<index])
        return (count, SourcePoint(file: file, line: line, column: column - 1))
    }

    private func discardRest(of physicalLine: Int) {
        while index < input.count, line == physicalLine { advance() }
    }

    // Most control words in class and package files consist of ASCII letters.
    // Read a span under the current catcodes; peek handles the following token,
    // including ^^ reductions and upTeX control-word continuations.
    private func asciiControlWordPrefix(_ categories: TeXCategories) -> String? {
        guard reduced == nil, encodedBytes.isEmpty else { return nil }
        let start = index
        var end = start
        while end < input.count {
            let scalar = input[end]
            guard scalar.value < 128, !isLineBoundary(end), categories[scalar] == 11 else { break }
            end += 1
        }
        guard end > start else { return nil }
        column += end - start
        index = end
        return String(unsafeUninitializedCapacity: end - start) { buffer in
            for i in start..<end { buffer[i - start] = UInt8(input[i].value) }
            return end - start
        }
    }

    func next(categories: TeXCategories = TeXCategories(), endLineCharacter: Int = 13) throws -> TeXToken? {
        while index < input.count {
            if let endLine, line > endLine { return nil }
            if configuredLine != line {
                configuredLine = line
                if xeLine { xeNameShift = 0 }
                endLineScalar = (0...255).contains(endLineCharacter) ? Unicode.Scalar(endLineCharacter) : nil
            }
            if column == 1 && encodedBytes.isEmpty { state = terminalLine ? .midLine : .newLine }
            lastTokenLine = line
            lastTokenColumn = column
            let point = SourcePoint(file: file, line: line, column: column)
            let (c, category) = try peek(categories)
            try checkPhysicalOctet(categories)
            let sourceUTF8 = !xeLine && !categories.readsLuaScalars && !categories.profile.isJapanese &&
                input[index].value >= 128 && reduced == nil && encodedBytes.isEmpty && !octetPositions.contains(index)
            advance()
            switch category {
            case 0:
                // XeTeX returns null_cs if the escape is the last
                // character, including when the endline is the escape.
                // A disabled endline is not a literal U+0000.
                if xeLine, index == input.count || (endLineScalar == nil && isLineBoundary(index)) {
                    if index < input.count { advance() }
                    return TeXToken(symbol: .control(""), point: point)
                }
                guard index < input.count else {
                    throw EngineDiagnostic(point: point, reason: "Incomplete control sequence")
                }
                let firstCategory: Int
                var utf8Control = false
                var name: String
                if line == point.line, let prefix = asciiControlWordPrefix(categories) {
                    firstCategory = 11
                    name = prefix
                } else {
                    let first = try peek(categories, scanningName: true)
                    try checkPhysicalOctet(categories)
                    utf8Control = !xeLine && !categories.readsLuaScalars && !categories.profile.isJapanese &&
                        input[index].value >= 128 && reduced == nil && encodedBytes.isEmpty && !octetPositions.contains(index)
                    advance()
                    firstCategory = first.1
                    name = String(first.0)
                }
                if TeXCategories.isControlLetter(category: firstCategory) {
                    while index < input.count, line == point.line {
                        let (next, nextCategory) = try peek(categories, scanningName: true)
                        guard TeXCategories.isControlLetter(category: nextCategory) else { break }
                        try checkPhysicalOctet(categories)
                        name.unicodeScalars.append(next)
                        advance()
                    }
                    state = .skipBlanks
                } else if firstCategory == 10 {
                    state = .skipBlanks
                } else { state = .midLine }
                let symbol: TeXSymbol = xeLine ? .xeControlSequence(name) : .control(name)
                return TeXToken(symbol: symbol, point: point, spelling: utf8Control ? .utf8Scalar : .single)
            case 5:
                discardRest(of: point.line)
                let previous = state
                state = .newLine
                if previous == .newLine { return TeXToken(symbol: .control("par"), point: point) }
                if previous == .midLine { return TeXToken(symbol: .character(" ", 10), point: point) }
            case 9: continue
            case 10:
                if state == .midLine || state == .afterJapanese {
                    state = .skipBlanks
                    return TeXToken(symbol: .character(" ", 10), point: point)
                }
            case 14:
                discardRest(of: point.line)
                state = .newLine
            case 15: throw EngineDiagnostic(point: point, reason: "Invalid input character")
            case 1, 2:
                // In upTeX, braces after a Japanese character preserve its
                // end-of-line state. A literal space still produces a token.
                if state != .afterJapanese { state = .midLine }
                return TeXToken(symbol: .character(c, category), point: point, spelling: sourceUTF8 ? .utf8Scalar : .single)
            case 16...19:
                // upTeX's Hangul category (19) uses the ordinary endline
                // space, even when the assigned character is a CJK ideograph.
                state = category == 19 ? .midLine : .afterJapanese
                return TeXToken(symbol: .character(c, category), point: point, spelling: sourceUTF8 ? .utf8Scalar : .single)
            case 13:
                state = .midLine
                return TeXToken(symbol: .active(c), point: point, spelling: sourceUTF8 ? .utf8Scalar : .single)
            default:
                state = .midLine
                return TeXToken(symbol: .character(c, category), point: point, spelling: sourceUTF8 ? .utf8Scalar : .single)
            }
        }
        return nil
    }
}

// The only parameter occurrence occupies two tokens in the original
// replacement list. Retain that buffer once, together with the scanned
// argument. A group scanner asks for slices only when copying a run.
struct TeXTokenSplice {
    let body: [TeXToken]
    let marker: Int
    var argument: [TeXToken]

    init(body: [TeXToken], marker: Int, argument: [TeXToken]) {
        assert(marker >= 0 && marker <= body.count - 2)
        self.body = body
        self.marker = marker
        self.argument = argument
    }

    var prefix: ArraySlice<TeXToken> { body[..<marker] }
    var suffix: ArraySlice<TeXToken> { body[(marker + 2)...] }
    @inline(__always) var count: Int { body.count - 2 + argument.count }
    @inline(__always) subscript(index: Int) -> TeXToken {
        if index < marker { return body[index] }
        let offset = index - marker
        if offset < argument.count { return argument[offset] }
        return body[index - argument.count + 2]
    }
}

// A bounded table of immutable array views. Sequential reads usually stay in
// the same slice or enter its neighbor; arbitrary lookahead and cursor rewinds
// resolve the same logical token through the ordered offsets.
final class TeXTokenSegments {
    let slices: [ArraySlice<TeXToken>]
    let starts: [Int]
    let count: Int
    let copiesVerifiedRunsAcrossSlices: Bool

    init(_ slices: [ArraySlice<TeXToken>], copiesVerifiedRunsAcrossSlices: Bool = false) {
        self.copiesVerifiedRunsAcrossSlices = copiesVerifiedRunsAcrossSlices
        precondition(!slices.isEmpty && slices.allSatisfy { !$0.isEmpty })
        self.slices = slices
        var starts: [Int] = [], count = 0
        starts.reserveCapacity(slices.count)
        for slice in slices { starts.append(count); count += slice.count }
        self.starts = starts
        self.count = count
    }

    subscript(index: Int) -> TeXToken {
        var hint = 0
        return token(at: index, hint: &hint)
    }

    @inline(__always) func sliceIndex(at index: Int, hint currentSlice: inout Int) -> Int {
        precondition(index >= 0 && index < count)
        var selected = currentSlice
        if index < starts[selected] || index >= starts[selected] + slices[selected].count {
            if selected + 1 < slices.count, index >= starts[selected + 1],
               index < starts[selected + 1] + slices[selected + 1].count {
                selected += 1
            } else {
                var lower = 0, upper = starts.count
                while lower + 1 < upper {
                    let middle = lower + (upper - lower) / 2
                    if starts[middle] <= index { lower = middle }
                    else { upper = middle }
                }
                selected = lower
            }
            currentSlice = selected
        }
        return selected
    }

    @inline(__always) func token(at index: Int, hint currentSlice: inout Int) -> TeXToken {
        let selected = sliceIndex(at: index, hint: &currentSlice)
        let slice = slices[selected]
        return slice[slice.startIndex + index - starts[selected]]
    }
}

// This proof belongs to an already completed argument read, not to a macro
// name. Keep the exact value so later definition changes cannot alter it.
struct BalancedMacroArgument {
    let tokens: [TeXToken]
    // Zero denotes an unnumbered run with no certified spelling.
    var parameter: UInt8 = 0
    let paragraphFree: Bool
}

// Views share immutable expansion metadata. A forwarded argument
// narrows its interval. Neither input frames nor argument tokens are retained.
struct ArgumentLiteralView {
    fileprivate let groups: BoundMacroGroups
    fileprivate let start: Int
    fileprivate let count: Int
}

// First outer-level occurrences within a balanced macro argument. A
// delimiter cannot begin inside a brace group. Stop before the first
// unobserved outer token and never retain the input frame or token array.
struct ArgumentDelimiters {
    private var first: [TeXSymbol: Int] = [:]
    // Bounded offsets of later occurrences let a reader resume after an
    // earlier field. Keep the original first-occurrence lookup beyond the
    // window for scans starting at zero. No token storage is retained.
    private var repeats: [TeXSymbol: [Int]] = [:]
    private var origin = 0
    private static let window = 2048
    // Last complete top-level token in the window, never a raw size cap.
    // The window can end inside a group that contains a separator.
    private var boundary = 0
    // Completed top-level groups inside this particular argument.
    // Unlike the prefix table, these intervals need not cover the whole
    // argument. Record only pairs seen by the scanner itself. Inheriting
    // the start of a prefix never inherits a group ending beyond it.
    private(set) var nested: [Int: Int] = [:]

    mutating func group(_ start: Int, closedAt end: Int) {
        guard start > 0, end - start >= 4, nested.count < 128 else { return }
        nested[start] = end - start
    }

    private(set) var limit = Int.max

    mutating func observe(_ token: TeXToken, at offset: Int, distinctLimit: Int = 48) {
        guard limit == .max, token.symbol.category != 1, token.symbol.category != 2 else { return }
        if offset < Self.window { boundary = offset + 1 }
        if first[token.symbol] != nil {
            if offset < Self.window { repeats[token.symbol, default: []].append(offset) }
            return
        }
        guard first.count < distinctLimit else { limit = offset; return }
        first[token.symbol] = offset
    }

    // A bulk copy observes no individual tokens. Only an initial copy
    // from the very same parameter can inherit its proof without a scan.
    mutating func bulk(_ frame: TeXFrame, count: Int, at offset: Int) {
        guard limit == .max else { return }
        if offset == 0, let proof = frame.argumentDelimiters {
            inherit(proof, from: 0, count: count)
        } else { limit = offset }
    }

    // Narrow an existing index in its original coordinate system. The
    // limit remains local and excludes any subsequently appended tokens.
    mutating func inherit(_ source: ArgumentDelimiters, from offset: Int, count: Int) {
        guard limit == .max else { return }
        origin = source.origin + offset
        first = source.first
        repeats = source.repeats
        boundary = source.boundary
        limit = min(source.limit - offset, count)
    }

    private func next(_ symbol: TeXSymbol, from offset: Int) -> Int? {
        guard let initial = first[symbol] else { return nil }
        if initial >= offset { return initial }
        guard let list = repeats[symbol] else { return nil }
        var lo = 0, hi = list.count
        while lo < hi {
            let middle = lo + (hi - lo) / 2
            if list[middle] < offset { lo = middle + 1 } else { hi = middle }
        }
        return lo == list.count ? nil : list[lo]
    }

    func observedOutsideGroup(_ symbol: TeXSymbol, at offset: Int) -> Bool {
        let absolute = origin + offset
        return offset < limit && absolute < Self.window && next(symbol, from: absolute) == absolute
    }

    func prefix(before delimiter: [TeXToken], in tokens: [TeXToken], from offset: Int = 0) -> Int {
        let start = origin + offset
        let stop = min(limit, tokens.count)
        guard offset < stop else { return 0 }
        func before(_ symbol: TeXSymbol) -> Int {
            // A first occurrence (including absence) is exact throughout
            // the observed prefix, even after backing up the initial token.
            // Only a search for a later occurrence needs the window.
            guard let initial = first[symbol] else { return stop }
            if initial >= start { return min(stop, initial - origin) }
            let end = max(offset, min(stop, boundary - origin))
            guard let occurrence = next(symbol, from: start) else { return end }
            return min(end, occurrence - origin)
        }
        let a = delimiter[0].symbol
        guard a.category != 1, a.category != 2 else { return 0 }
        let beforeFirst = before(a)
        // A longer delimiter also has to match its first two tokens.
        // Leave a possible partial match to the ordinary scanner, even
        // when the rest of the delimiter lies on a different frame.
        guard delimiter.count >= 2 else { return beforeFirst }
        let b = delimiter[1].symbol
        guard b.category != 1, b.category != 2 else { return beforeFirst }
        var beforeSecond = before(b)
        if beforeSecond > offset, tokens[beforeSecond - 1].symbol == a { beforeSecond -= 1 }
        return max(beforeFirst, beforeSecond)
    }
}

// Index a short, immutable comma list once at definition time. Each
// occurrence has exactly the same tokens. Keep their original metadata
// on the frame, including any earlier alignment read on a non-brace.
final class FixedListDelimiters {
    let count: Int
    let positions: ArgumentDelimiters

    init?(_ body: [TeXToken]) {
        guard (8...256).contains(body.count) else { return nil }
        var commas = 0
        for token in body {
            let c = token.symbol.category
            guard c != 1, c != 2, c != 6, !token.protected, !token.alignmentEnd,
                  token.symbol != .loaderBoundary, token.symbol != .control("par") else { return nil }
            if token.symbol == .character(",", 12) { commas += 1 }
        }
        guard commas >= 2 else { return nil }
        count = body.count
        var index = ArgumentDelimiters()
        for (n, token) in body.enumerated() {
            index.observe(token, at: n, distinctLimit: 128)
        }
        positions = index
    }
}

struct CapturedArgumentLiterals {
    var delimiters: [Int: ArgumentDelimiters] = [:]
    var names: [Int: String] = [:]
    var views: [Int: ArgumentLiteralView] = [:]
}

final class TeXFrame {
    // Set only on a single character backed up by an inter-character
    // hook. If a macro consumes it as an argument the mark expires.
    var xeReplayedCharacter = false
    private(set) var reader: TeXReader?
    private(set) var xeFile: XeTeXInputSession.File?
    private(set) var luaFile: ExperimentalLuaInput?

    func replacePhysicalLine(_ line: TeXReader) {
        precondition((xeFile != nil || luaFile != nil) && reader?.file == line.file)
        reader = line
    }

    var tokens: [TeXToken] {
        didSet {
            borrowedTokens = nil
            segmentedTokens = nil
            balancedArguments = [:]
            branchLiteralLengths = nil
            hasLongLiteralBody = false
            conditionalEdges = nil
            conditionalArgumentWidths = 0
            conditionalMeanings = nil
            verifiedGroups = nil
            fixedList = nil
            kernelTextBreak = false
            endIndex = tokens.count
        }
    }
    private(set) var borrowedTokens: TeXTokenSplice?
    private(set) var segmentedTokens: TeXTokenSegments?
    private(set) var branchLiteralLengths: [Int: Int]?
    private var hasLongLiteralBody = false
    var literalExpansionCount: Int? {
        // Match the maximum amount copied by a single literal-name read.
        if hasLongLiteralBody { return min(64, tokenCount - cursor) }
        return literalName?.utf8.count
    }
    private(set) var conditionalEdges: ConditionalEdges?

    private(set) var conditionalArgumentWidths: UInt64 = 0

    // Present only for widths that relied on a live control meaning.
    private(set) var conditionalMeanings: BranchMeanings?

    func bindConditionalEdges(of macro: TeXMacro, arguments: [[TeXToken]], literals: CapturedArgumentLiterals,
                              controlProof: (TeXToken) -> BranchMeanings?) {
        // Only a non-empty replacement can carry either edge. An empty
        // replacement leaves a completely unrelated caller on the stack.
        guard let edges = macro.conditionalEdges, cursor == 0,
              tokenCount >= edges.prefix + edges.suffix else { return }
        conditionalEdges = edges
        conditionalArgumentWidths = 0
        conditionalMeanings = nil
        guard edges.acceptsLiteralArguments, (1...9).contains(arguments.count) else { return }
        // Exact vector, not a hash. Nine TeX parameters of 0...64 tokens
        // fit in 63 bits on both 32-bit WASI and the native engine. If any
        // operand lacks a complete proof, only the literal ends can be used.
        var widths: UInt64 = 0
        var meanings: BranchMeanings?
        var remaining = 16
        for i in arguments.indices {
            let argument = arguments[i]
            if argument.isEmpty { continue }
            guard argument.count <= 64 else { return }
            if argument.count == 1 || literals.names[i + 1]?.utf8.count != argument.count {
                // A short unindexed list may mix characters and inert controls.
                // Bound the extra inspection per call, not per parameter.
                if argument.count > 1 {
                    guard argument.count <= remaining else { return }
                    remaining -= argument.count
                }
                for token in argument where token.indexableASCII == nil {
                    guard let proof = controlProof(token), meanings == nil || meanings === proof else { return }
                    meanings = proof
                }
            }
            widths |= UInt64(argument.count) << (i * 7)
        }
        conditionalMeanings = meanings
        // Zero means unverified. The spare high bit uniquely denotes
        // all-empty arguments on a replacement with a literal edge.
        conditionalArgumentWidths = widths == 0 ? 1 << 63 : widths
    }

    // A nonnil proof certifies the entire immutable frame is balanced
    // and has no loader or alignment boundary. Both flags are conservative
    // over the full frame, including all parameter occurrences. Short
    // register expansions satisfy the same contract via indexableASCII.
    var verifiedGroups: BoundMacroGroups?
    var fixedList: FixedListDelimiters?
    var kernelTextBreak = false
    var balancedArguments: [Int: BalancedMacroArgument] = [:] {
        didSet {
            verifiedGroups = nil
            balancedArgumentStarts = balancedArguments.keys.sorted()
            argumentNames = [:]
            literalViews = [:]
            delimiterViews = [:]
        }
    }
    private var balancedArgumentStarts: [Int] = []

    // The caller bounds a verified run by the group, the next argument
    // and the cancellation interval. Normally one read stops at a slice
    // boundary. Only replacements previously stored flat can cross it.
    func appendGroupSlice(until limit: Int, to result: inout [TeXToken]) -> SourcePoint {
        func append(_ slice: ArraySlice<TeXToken>, at offset: Int) -> SourcePoint {
            let start = slice.startIndex + cursor - offset
            let stop = min(slice.endIndex, start + limit - cursor)
            result.append(contentsOf: slice[start..<stop])
            cursor += stop - start
            return slice[stop - 1].point
        }
        if let splice = borrowedTokens {
            if cursor < splice.marker { return append(splice.prefix, at: 0) }
            let suffix = splice.marker + splice.argument.count
            if cursor < suffix { return append(splice.argument[...], at: splice.marker) }
            return append(splice.suffix, at: suffix)
        }
        if let table = segmentedTokens {
            var last: SourcePoint
            repeat {
                let i = table.sliceIndex(at: cursor, hint: &currentSlice)
                last = append(table.slices[i], at: table.starts[i])
            } while table.copiesVerifiedRunsAcrossSlices && cursor < limit && cursor < table.count
            return last
        }
        return append(tokens[...], at: 0)
    }

    private func insertionIndex(after cursor: Int) -> Int {
        // Literal separators between many argument occurrences must not
        // rescan the complete range table. Cursor rewinds still use the same
        // ordered starts rather than a mutable one-way iterator.
        var lower = 0, upper = balancedArgumentStarts.count
        while lower < upper {
            let middle = lower + (upper - lower) / 2
            if balancedArgumentStarts[middle] <= cursor { lower = middle + 1 }
            else { upper = middle }
        }
        return lower
    }

    func nextBalancedArgumentStart(after cursor: Int) -> Int {
        let lower = insertionIndex(after: cursor)
        return lower < balancedArgumentStarts.count ? balancedArgumentStarts[lower] : tokenCount
    }

    // One spelling or literal view per parameter, shared by its occurrences.
    private(set) var argumentNames: [Int: String] = [:]
    private var literalViews: [Int: ArgumentLiteralView] = [:]
    private var delimiterViews: [Int: ArgumentDelimiters] = [:]
    var argumentDelimiters: ArgumentDelimiters? {
        guard !delimiterViews.isEmpty, let proof = balancedArguments[cursor] else { return nil }
        return delimiterViews[Int(proof.parameter)]
    }
    func delimiterPrefix(before delimiter: [TeXToken], after found: [TeXToken],
                         allowParagraph: Bool, limit: Int,
                         capture: inout ArgumentDelimiters?) -> Int {
        guard !delimiterViews.isEmpty, found.first?.symbol.category != 1 else { return 0 }
        let index = insertionIndex(after: cursor)
        guard index > 0 else { return 0 }
        let start = balancedArgumentStarts[index - 1]
        guard let argument = balancedArguments[start], allowParagraph || argument.paragraphFree,
              let proof = delimiterViews[Int(argument.parameter)] else { return 0 }
        let consumed = cursor - start, tokens = argument.tokens
        guard tokens.count > consumed, !found.isEmpty || tokens[consumed].symbol.category != 1 else { return 0 }
        // The scanner is at depth zero, but its input can start inside a
        // substituted group. Either adjacent token must prove this cursor
        // actually corresponds to the outer level of the recorded argument.
        let followsOuter = consumed > 0 && proof.observedOutsideGroup(tokens[consumed - 1].symbol, at: consumed - 1)
        guard consumed == 0 || followsOuter || proof.observedOutsideGroup(tokens[consumed].symbol, at: consumed) else { return 0 }
        let count = proof.prefix(before: delimiter, in: tokens, from: consumed) - consumed
        guard count >= 5, count + found.count < limit else { return 0 }
        // Retain the exact subrange only at a fresh start or after one
        // matching backed-up symbol. Otherwise the prior proof ends here.
        if found.isEmpty {
            capture?.inherit(proof, from: consumed, count: count)
        } else if followsOuter, found.count == 1, found[0].symbol == tokens[consumed - 1].symbol {
            capture?.inherit(proof, from: consumed - 1, count: count + 1)
        } else { capture?.bulk(self, count: count, at: found.count) }
        return count
    }
    func bindArgumentLiterals(_ capture: CapturedArgumentLiterals) {
        guard !balancedArguments.isEmpty else { return }
        delimiterViews = capture.delimiters
        argumentNames = capture.names
        literalViews = capture.views
    }

    // An argument may occur repeatedly or on either side of a rewind.
    // Identify the occurrence at this cursor, never a previous lookup.
    private func view(containing offset: Int) -> (ArgumentLiteralView, Int)? {
        guard !literalViews.isEmpty else { return nil }
        let index = insertionIndex(after: offset)
        guard index > 0 else { return nil }
        let start = balancedArgumentStarts[index - 1]
        guard let proof = balancedArguments[start], let view = literalViews[Int(proof.parameter)],
              proof.tokens.count == view.count, offset - start < view.count else { return nil }
        return (view, offset - start)
    }

    func literalView(start: Int, count: Int) -> ArgumentLiteralView? {
        let origin: Int, groups: BoundMacroGroups
        if let (parent, delta) = view(containing: start), count <= parent.count - delta {
            // Narrow an inherited view directly. Do not build a chain of
            // parent frames or scan the complete table on each handoff.
            groups = parent.groups
            origin = parent.start + delta
        } else {
            guard let local = verifiedGroups else { return nil }
            groups = local
            origin = start
        }
        // The single-name path owns complete names, including its fallback
        // when a contiguous copy ended early at a storage boundary.
        if let name = groups.names[origin], name.utf8.count >= count { return nil }
        return ArgumentLiteralView(groups: groups, start: origin, count: count)
    }

    // A marker-free source expansion also certifies any subrange inside
    // its view, even if this replacement adds an escaped # in the suffix.
    func markerFreeRange(count: Int) -> Bool {
        if verifiedGroups?.markerFree == true { return true }
        guard let (view, delta) = view(containing: cursor),
              count <= view.count - delta else { return false }
        return view.groups.markerFree
    }

    // A complete literal group can survive an argument scan and one or
    // more substitutions. Require both braces inside this occurrence,
    // including the close, which is excluded from the returned length.
    func verifiedGroupLength(allowParagraph: Bool) -> Int? {
        if let local = verifiedGroups, allowParagraph || local.paragraphFree,
           let count = local.lengths[cursor] { return count }
        // A repeated argument has a different base at every occurrence.
        // Keep both braces inside the same occurrence. Exclude any
        // unresolved paragraph test.
        if !delimiterViews.isEmpty {
            let position = insertionIndex(after: cursor)
            if position > 0 {
                let start = balancedArgumentStarts[position - 1]
                let delta = cursor - start
                if let arg = balancedArguments[start], delta > 0, delta < arg.tokens.count,
                   allowParagraph || arg.paragraphFree,
                   let count = delimiterViews[Int(arg.parameter)]?.nested[delta],
                   count < arg.tokens.count - delta { return count }
            }
        }
        guard let (view, delta) = view(containing: cursor), delta > 0,
              allowParagraph || view.groups.paragraphFree,
              let count = view.groups.lengths[view.start + delta],
              count < view.count - delta else { return nil }
        return count
    }

    // Only a complete, freshly installed expansion is eligible. Keep the
    // original tokens and source points even when the proof succeeds.
    func indexShortRegisterText() {
        guard cursor == 0, tokens.count == tokenCount, (3...64).contains(tokenCount) else { return }
        var word = ""
        word.reserveCapacity(tokenCount)
        for token in tokens {
            guard let byte = token.indexableASCII else { return }
            word.unicodeScalars.append(Unicode.Scalar(byte))
        }
        verifiedGroups = BoundMacroGroups(lengths: [:], names: [0: word], paragraphFree: true, markerFree: true)
    }

    var literalName: String? {
        if let name = verifiedGroups?.nameFragment(at: cursor, from: 0, to: tokenCount) { return name }
        if !argumentNames.isEmpty {
            let index = insertionIndex(after: cursor)
            if index > 0 {
                let start = balancedArgumentStarts[index - 1], delta = cursor - start
                if let proof = balancedArguments[start], let word = argumentNames[Int(proof.parameter)],
                   word.utf8.count == proof.tokens.count, word.utf8.count >= delta + 2 {
                    return delta == 0 ? word : String(decoding: word.utf8.dropFirst(delta), as: UTF8.self)
                }
            }
        }
        guard let (view, delta) = view(containing: cursor) else { return nil }
        return view.groups.nameFragment(at: view.start + delta, from: view.start, to: view.start + view.count)
    }

    // Delimiters are tested by token identity. When even the character
    // code cannot occur, a contiguous literal run can be copied at once.
    // A possible (including partial) match stays with the ordinary reader.
    func literalCount(before delimiter: TeXSymbol, nested: Bool) -> Int {
        guard let literal = literalName else { return 0 }
        let bytes = literal.utf8
        if !nested, case .character(let scalar, let category) = delimiter,
           (10...12).contains(category), scalar.value < 128,
           let index = bytes.firstIndex(of: UInt8(scalar.value)) {
            return bytes.distance(from: bytes.startIndex, to: index)
        }
        return bytes.count
    }

    func retainBalancedArgument(_ tokens: [TeXToken], index: Int, offset: Int,
                                balanced: UInt16, paragraphFree: UInt16) {
        guard index > 0, index <= 16, tokens.count > 1,
              balanced & (UInt16(1) << (index - 1)) != 0 else { return }
        balancedArguments[offset] = BalancedMacroArgument(tokens: tokens, parameter: UInt8(index),
            paragraphFree: paragraphFree & (UInt16(1) << (index - 1)) != 0)
    }
    // Other scanners can move the cursor, but never borrow the stored
    // fields. Keep repeated list reads local to this frame.
    private var position = 0
    private var endIndex: Int
    var cursor: Int {
        get { position }
        set { position = newValue }
    }
    var tokenCount: Int { endIndex }
    // A table can back several simultaneously active frames and saved
    // meanings. Only this reader owns its sequential lookup hint.
    private var currentSlice = 0
    @inline(__always) func token(at index: Int) -> TeXToken {
        // Both a splice and a segmented list own an empty flat array.
        // Replacing tokens detaches either view before the next read.
        if !tokens.isEmpty { return tokens[index] }
        if let segmentedTokens { return segmentedTokens.token(at: index, hint: &currentSlice) }
        guard let borrowedTokens else { preconditionFailure("Read past the end of a token list") }
        return borrowedTokens[index]
    }

    func appendLiteralRun(to output: inout String, after point: SourcePoint, categories: TeXCategories,
                          limit: Int) -> (count: Int, last: SourcePoint)? {
        if let reader {
            return reader.appendLiteralRun(to: &output, after: point, categories: categories, limit: limit)
        }
        guard limit > 0 else { return nil }
        let start = cursor
        let stop = start + min(tokenCount - start, limit)
        while cursor < stop {
            let token = token(at: cursor)
            guard !token.frozenRelax, token.xeSlotOrigin == .literal,
                  case .character(let scalar, let category) = token.symbol,
                  (10...12).contains(category), scalar.value < 128,
                  !(scalar == " " && category != 10),
                  token.point.line == point.line, token.point.file == point.file else { break }
            output.unicodeScalars.append(scalar)
            cursor += 1
        }
        return cursor == start ? nil : (cursor - start, token(at: cursor - 1).point)
    }
    @inline(__always) private var readyIndex: Int? {
        let index = cursor
        return index < tokenCount && reader == nil && optionExecution == nil ? index : nil
    }

    @inline(__always) var hasReadyToken: Bool { readyIndex != nil }

    // Keep the cursor test and advance in one place. Nothing on the
    // stack can be consumed until raw() has charged the corresponding read.
    @inline(__always) func takeReadyToken() -> TeXToken? {
        guard let index = readyIndex else { return nil }
        let next = token(at: index)
        cursor = index + 1
        return next
    }

    /// Only a plain, exhausted token list has no return action. Loaders, hooks
    /// and display boundaries must still unwind through raw().
    @inline(__always) var canFinishBeforeExpansion: Bool {
        isExhaustedExpansion && referenceTails.isEmpty
    }
    @inline(__always) var isExhaustedExpansion: Bool {
        cursor == tokenCount && reader == nil && optionExecution == nil &&
            !startsAlignmentEntry && displayDelimiterSite == nil && completesDocumentHook == nil &&
            !endsOptionBody && !endsLoader
    }
    private var options: LaTeXOptionExecution?
    var optionExecution: LaTeXOptionExecution? {
        get { options }
        set { options = newValue }
    }
    var startsAlignmentEntry = false
    var displayDelimiterSite: SourcePoint?
    var kernelDisplayPrefix = false
    var completesDocumentHook: DocumentHookKind?
    var referenceTails: [ReferenceState.Tail] = []
    var endsOptionBody = false
    var endsLoader = false
    // Braced LaTeX input restores file-hook variables when its reader returns.
    // The corresponding assignment sequence is not modeled yet.
    var requiresInputReturnAssignments = false
    var emittedLoaderBoundary = false
    var emittedEOF = false
    var restoreAt: Int?
    // Only a root reader and untouched, ordinary lists may straddle
    // the checkpoint. Never carry a borrowed cursor or a return action.
    var canResumePreamble: Bool {
        xeFile == nil && cursor == 0 && restoreAt == nil && !emittedEOF && !emittedLoaderBoundary &&
            !endsLoader && !requiresInputReturnAssignments && !endsOptionBody &&
            !startsAlignmentEntry && optionExecution == nil && completesDocumentHook == nil && referenceTails.isEmpty &&
            !kernelDisplayPrefix && displayDelimiterSite == nil && !kernelTextBreak &&
            borrowedTokens == nil && segmentedTokens == nil && fixedList == nil &&
            verifiedGroups == nil && balancedArguments.isEmpty && conditionalEdges == nil &&
            branchLiteralLengths == nil && !hasLongLiteralBody && argumentNames.isEmpty &&
            literalViews.isEmpty && delimiterViews.isEmpty && tokenCount == tokens.count &&
            (reader == nil || (tokens.isEmpty && reader?.forceEOF == false))
    }

    func copyPreambleFrame() -> TeXFrame {
        if let reader { return TeXFrame(TeXReader(copying: reader), restoreAt: nil) }
        return TeXFrame(tokens)
    }

    init(_ tokens: [TeXToken]) { reader = nil; self.tokens = tokens; endIndex = tokens.count }
    init(fixedBodyOf macro: TeXMacro) {
        reader = nil
        tokens = macro.body.plain ?? []
        segmentedTokens = macro.body.segments
        endIndex = macro.body.count
        branchLiteralLengths = macro.branchLiterals
        hasLongLiteralBody = macro.hasLongLiteralBody
    }
    init(_ splice: TeXTokenSplice) { reader = nil; tokens = []; borrowedTokens = splice; endIndex = splice.count }
    init(_ segments: TeXTokenSegments) { reader = nil; tokens = []; segmentedTokens = segments; endIndex = segments.count }
    init(_ reader: TeXReader, restoreAt: Int?, xeFile: XeTeXInputSession.File? = nil,
         luaFile: ExperimentalLuaInput? = nil) {
        self.xeFile = xeFile
        self.luaFile = luaFile
        self.reader = reader; self.restoreAt = restoreAt; self.tokens = []; endIndex = 0
    }
}
