#if os(WASI)
import FoundationEssentials
#else
import Foundation
#endif

package struct MathRun: Sendable, Equatable {
    package internal(set) var text: String
    package var xSP: Int64
    package var ySP: Int64
    package let sizeSP: Int64
    package let advanceSP: Int64
    package var texFont: String? = nil
    package var texSlot: UInt8? = nil
    // The inner paragraph already chose this glyph's expansion. Preserve
    // it while translating the box, without expanding the formula again.
    var horizontalPermille: Int64? = nil
    // A packed text box keeps the JFM origin and its VF outline placement
    // while the enclosing formula translates the glyph, e.g. in a vcenter.
    var japaneseFont: String? = nil
    var inkOffsetSP: Int64? = nil
    var japaneseDVICharacter: Int? = nil
    var outlineSizeSP: Int64? = nil
    // A text hbox exposes its outer characters to protrusion, but its
    // contents do not participate in the enclosing line's expansion.
    enum PackedText: Sendable { case psnfss, romanDigit }
    var packedText: PackedText?
}

package struct MathRule: Sendable, Equatable {
    package var xSP: Int64
    package var ySP: Int64
    package let widthSP: Int64
    package let heightSP: Int64
    var pgf: PGFSpecial? = nil
    var centeredScaleMarker = false
    var dviPaper: DVIPaperSpecial? = nil
    var documentView: DocumentViewSpecial? = nil
    var dviEmptySpecial: DVIEmptySpecial? = nil
    var dviHyperref: DVIHyperrefSpecial? = nil
    var deferredIO: Int? = nil
    var savesPosition = false
    var rotationAnchorID: String? = nil
    var pdfLink: PackedPDFLink? = nil
}

/// In an inline formula, TeX exposes the glue between outer math atoms to
/// the enclosing horizontal list. Nested math boxes keep their natural size.
struct InlineMathGlue: Equatable, Sendable {
    let glue: TeXGlue
    let firstFollowingRun: Int
    let firstFollowingRule: Int
}

/// All dimensions are sp. The baseline is y = 0; downward offsets are positive.
package struct MathBox: Sendable, Equatable {
    package internal(set) var widthSP: Int64 = 0
    package internal(set) var ascentSP: Int64 = 0
    package internal(set) var descentSP: Int64 = 0
    package internal(set) var runs: [MathRun] = []
    package internal(set) var rules: [MathRule] = []

    var inlineGlues: [InlineMathGlue] = []
    // A display sees the last outer noad, before any trailing space.
    // Glue after that node can affect subsequent text but not this edge.
    struct DisplayEdge: Sendable, Equatable {
        let widthSP: Int64
        let glueCount: Int
    }
    var displayEdge: DisplayEdge?
    var startsWithGlue = false
    package internal(set) var paintOrder: [PaintStep] = []
    // Parent-relative placements only, with no glyph or rule copies.
    // Empty on the normal document path.
    var placements: [MathPlacement] = []

    init(widthSP: Int64 = 0, ascentSP: Int64 = 0, descentSP: Int64 = 0, runs: [MathRun] = []) {
        self.widthSP = widthSP
        self.ascentSP = ascentSP
        self.descentSP = descentSP
        self.runs = runs
        paintOrder = runs.indices.map { PaintStep(kind: "run", index: $0) }
    }

    // Recognize only a complete driver scale around one fixed symbol.
    // Keep the markers in paint order: the page driver still owns the
    // transform, including its origin and the matching restore.
    var isScaledSymbol: Bool {
        guard runs.count == 1, let glyph = runs.first, glyph.texSlot != nil,
              let font = glyph.texFont, !FontProtrusionCode.supports(font),
              font.hasPrefix("cmmi") || font.hasPrefix("cmsy") || font.hasPrefix("cmex"),
              inlineGlues.isEmpty, !startsWithGlue, rules.count == 2 || rules.count == 3,
              paintOrder.count == rules.count + 1 else { return false }
        var operations: [GraphicsTransformSpecial.Body] = []
        for (index, step) in paintOrder.enumerated() {
            if index == rules.count - 1 {
                guard step.kind == "run", step.index == 0 else { return false }
            } else {
                guard step.kind == "rule", step.index == operations.count else { return false }
                let rule = rules[step.index]
                guard rule.widthSP == 0, rule.heightSP == 0,
                      case .pageTransform(let operation)? = rule.pgf?.body else { return false }
                operations.append(operation.body)
            }
        }
        if operations.count == 2, case .beginScale(let scale) = operations[0] {
            return operations[1] == .endScale(scale)
        }
        if operations.count == 3, operations[0] == .pdfSave, case .scaleMatrix = operations[1] {
            return operations[2] == .end
        }
        return false
    }

    // These marks move with the ink through glue adjustment, scripts,
    // alignment and rotation. They are removed from the final paint list.
    var destinations: [PageAnchor] {
        guard rules.contains(where: { $0.rotationAnchorID != nil }) else { return [] }
        return paintOrder.compactMap { step in
            guard step.kind == "rule" else { return nil }
            let rule = rules[step.index]
            guard let id = rule.rotationAnchorID else { return nil }
            return PageAnchor(id: id, xSP: rule.xSP, ySP: rule.ySP)
        }
    }

    var destinationIDs: [String] { destinations.map(\.id) }

    mutating func appendMathSpace(_ glue: TeXGlue, collect: Bool) {
        widthSP += glue.widthSP
        if collect && (glue.stretch.amountSP != 0 || glue.shrink.amountSP != 0) {
            inlineGlues.append(InlineMathGlue(glue: glue, firstFollowingRun: runs.count, firstFollowingRule: rules.count))
        }
    }

    mutating func addRule(_ rule: MathRule, first: Bool = false) {
        if first {
            rules.insert(rule, at: 0)
            paintOrder = [PaintStep(kind: "rule", index: 0)] + paintOrder.map {
                $0.kind == "rule" ? PaintStep(kind: "rule", index: $0.index + 1) : $0
            }
        } else {
            paintOrder.append(PaintStep(kind: "rule", index: rules.count))
            rules.append(rule)
        }
    }

    mutating func place(_ child: MathBox, x: Int64, y: Int64) {
        widthSP = max(widthSP, x + child.widthSP)
        ascentSP = max(ascentSP, child.ascentSP - y)
        descentSP = max(descentSP, child.descentSP + y)
        let runBase = runs.count, ruleBase = rules.count
        paintOrder += child.paintOrder.map {
            $0.rebased(runs: runBase, rules: ruleBase)
        }
        for var r in child.runs { r.xSP += x; r.ySP += y; runs.append(r) }
        for var rule in child.rules { rule.xSP += x; rule.ySP += y; rules.append(rule) }
    }
}

/// Immutable contents of one glue node. Keep the tile out of ordinary
/// math glue and out of the formula string, including unselected choices.
final class MathLeader: Equatable, Sendable {
    let alignment: LeaderAlignment
    let tile: MathBox
    let glue: TeXGlue

    init(alignment: LeaderAlignment, tile: MathBox, glue: TeXGlue) {
        self.alignment = alignment
        self.tile = tile
        self.glue = glue
    }

    static func == (lhs: MathLeader, rhs: MathLeader) -> Bool {
        lhs === rhs || (lhs.alignment == rhs.alignment && lhs.tile == rhs.tile && lhs.glue == rhs.glue)
    }
}

/// TeX dimensions captured when the math list is converted. All values are sp.
struct ScannedMathGlue: Equatable, Sendable {
    let value: TeXGlue
    let mu: Bool
    var leader: MathLeader? = nil
    // This internal control symbol occupies two bytes regardless of the
    // spelling of the dimensions. The scanner has already expanded macros.
    static let controlSymbol = "0"
    static let marker = "\\" + controlSymbol
}

struct EquationNumber: Equatable, Sendable {
    let source: String
    let left: Bool
    var scannedGlues: [ScannedMathGlue] = []
    var extendedFamilies: [Int: Int] = [:]
    var tracingLostChars: Int64 = 2
}

package struct MathParameters: Equatable, Sendable {
    package var nullDelimiterSpaceSP: Int64
    package var scriptSpaceSP: Int64
    package var surroundSP: Int64
    package var delimiterFactor: Int64
    package var delimiterShortfallSP: Int64
    var binaryOperatorPenalty: Int64 = 700
    var relationPenalty: Int64 = 500
    var capturedBoxes: [MathBox] = []
    var isSoleVerticalBox = false
    var hasDigitChoices = false
    var discretionaries: [DiscretionaryLists] = []
    var scannedGlues: [ScannedMathGlue] = []
    var extendedFamilies: [Int: Int] = [:]
    var tracingLostChars: Int64 = 2
    var deferredOperations: [DeferredMathOperation] = []
    var equationNumber: EquationNumber?
    var arrayFormats: [MathArrayFormat] = []
    var requestedFontSizeSP: Int64?
    var declaredSizes: NFSSMathSizes?
    var verticalBracketWidthSP: Int64?
    var displayWidthOverrideSP: Int64?
    var displayIndentOverrideSP: Int64?
    var declaredSkewSlots: [String: UInt8] = [:]
    var declaredFonts: [String: NFSSMathFonts] = [:]
    var localTextFontZero: FontInstance?
    package var familyFaces: [Int: String]
    package var thinMuGlue, mediumMuGlue, thickMuGlue: TeXGlue
    package var thinMu: Int64 {
        get { thinMuGlue.widthSP }
        set { thinMuGlue = TeXGlue(widthSP: newValue, stretch: thinMuGlue.stretch, shrink: thinMuGlue.shrink) }
    }
    package var mediumMu: Int64 {
        get { mediumMuGlue.widthSP }
        set { mediumMuGlue = TeXGlue(widthSP: newValue, stretch: mediumMuGlue.stretch, shrink: mediumMuGlue.shrink) }
    }
    package var thickMu: Int64 {
        get { thickMuGlue.widthSP }
        set { thickMuGlue = TeXGlue(widthSP: newValue, stretch: thickMuGlue.stretch, shrink: thickMuGlue.shrink) }
    }
    package var usesComputerModern: Bool
    package init(nullDelimiterSpaceSP: Int64 = 78643, scriptSpaceSP: Int64 = 32768, surroundSP: Int64 = 0, usesComputerModern: Bool = false,
                delimiterFactor: Int64 = 901, delimiterShortfallSP: Int64 = 327680,
                thinMu: Int64 = 3 * 65536, mediumMu: Int64 = 4 * 65536, thickMu: Int64 = 5 * 65536, familyFaces: [Int: String] = [:]) {
        self.familyFaces = familyFaces.filter { EngineJob.defaultSymbolFaces[$0.key] != $0.value }
        thinMuGlue = TeXGlue(widthSP: thinMu)
        mediumMuGlue = TeXGlue(widthSP: mediumMu, stretch: .init(amountSP: 2 * 65536), shrink: .init(amountSP: 4 * 65536))
        thickMuGlue = TeXGlue(widthSP: thickMu, stretch: .init(amountSP: 5 * 65536))
        self.nullDelimiterSpaceSP = nullDelimiterSpaceSP
        self.scriptSpaceSP = scriptSpaceSP
        self.surroundSP = surroundSP
        self.usesComputerModern = usesComputerModern
        self.delimiterFactor = delimiterFactor
        self.delimiterShortfallSP = delimiterShortfallSP
    }
    package static let standard = Self()
}

// Search the TeX node tree before flattening it into paint order.
// A horizontal box exposes its children. A vertical box (including
// stacked scripts, the fraction stack or a radical's overbar) does not.
struct InlineMathEdges: Sendable {
    struct Context {
        let style: MathStyle
        let fixedOperators: Bool

        var fixedDelimiters = false

        var scriptChild: Self {
            Self(style: style.scriptChild, fixedOperators: fixedOperators, fixedDelimiters: fixedDelimiters)
        }
    }

    private(set) var left = true
    private(set) var right = true

    mutating func stopRightEdge() { right = false }

    mutating func append(_ atom: MathItem, first: Bool,
                         context: Context = .init(style: .text, fixedOperators: false)) -> Bool {
        guard let child = Self.edges(of: atom, context: context) else { return false }
        if first { left = child.left }
        right = child.right
        return true
    }

    // amsbsy boxes one symbol per style. Sized delimiters can
    // also arrive in a horizontal box. A single CM math glyph
    // cannot carry a text protrusion code. Do not generalize this
    // to arbitrary packed text, where the box can hide other edges.
    private static func isFixedMathGlyph(_ item: MathItem) -> Bool {
        guard case .packed(let box, false) = item,
              box.rules.isEmpty, box.inlineGlues.isEmpty, !box.startsWithGlue,
              box.runs.count == 1, let glyph = box.runs.first, glyph.texSlot != nil,
              let name = glyph.texFont, !FontProtrusionCode.supports(name) else { return false }
        return name.hasPrefix("cmmi") || name.hasPrefix("cmsy") || name.hasPrefix("cmex")
    }

    private static func isPackedText(_ item: MathItem) -> Bool {
        guard case .packed(let box, false) = item, !box.runs.isEmpty,
              box.rules.isEmpty, box.inlineGlues.isEmpty, !box.startsWithGlue else { return false }
        return box.runs.allSatisfy { $0.packedText != nil }
    }

    private static func isCenteredSymbol(_ item: MathItem) -> Bool {
        switch item {
        case .packed(let box, true): return box.isScaledSymbol
        case .classed(_, let body): return isCenteredSymbol(body)
        case .group(let items) where items.count == 1: return isCenteredSymbol(items[0])
        default: return false
        }
    }

    private static func groupEdges(_ items: ArraySlice<MathItem>, context: Context) -> Self? {
        guard !items.isEmpty else { return nil }
        var visible = items
        // Color changes stay in the paint list, but neither edge
        // of a group is determined by a color whatsit.
        while case .whatsit(.color)? = visible.first { visible = visible.dropFirst() }
        while case .whatsit(.color)? = visible.last { visible = visible.dropLast() }
        guard !visible.isEmpty else { return nil }
        var row = Self()
        for (index, item) in visible.enumerated() {
            if case .whatsit(.color) = item { continue }
            // An internal space changes width, but neither exposed edge.
            if case .space = item, index > 0, index + 1 < visible.count { continue }
            guard row.append(item, first: index == 0, context: context) else { return nil }
        }
        return row
    }

    private static func edges(of atom: MathItem, context: Context) -> Self? {
        switch atom {
        case .glyph, .symbol: return Self()
        case .largeOperator where context.fixedOperators: return Self(left: false, right: false)
        case .operatorNucleus(.group(let items), let placement)
            where placement.usesSideScripts(in: context.style):
            // amsopn starts an operator name with a zero kern. The
            // horizontal box exposes the next character. Resolve automatic
            // limits in the same style as operatorScripts. Stacked limits
            // produce a vertical box and stay outside this proof.
            if case .space(.fixed(0))? = items.first { return groupEdges(items.dropFirst(), context: context) }
            return groupEdges(items[...], context: context)
        case .classed(_, let body), .operatorNucleus(let body, .side): return edges(of: body, context: context)
        case .group(let items):
            // A local leading style produces no list node. Keep the
            // changed style inside the group, including for limit placement.
            if case .style(let style)? = items.first {
                guard style != .display else { return nil }
                let child = Context(style: style, fixedOperators: context.fixedOperators,
                                    fixedDelimiters: context.fixedDelimiters)
                return groupEdges(items.dropFirst(), context: child)
            }
            return groupEdges(items[...], context: context)
        case .scripts(let base, let upper, let lower):
            // Stacked limits are inside the operator's vertical box. Side
            // scripts have the same exposed edge as on an ordinary nucleus.
            if case .largeOperator(_, let placement) = base, !placement.usesSideScripts(in: context.style) {
                guard context.fixedOperators else { return nil }
                return Self(left: false, right: false)
            }
            // A single-character accent absorbs its scripts inside the
            // vertical box. With a longer nucleus the scripts sit outside.
            if base.accentAbsorbingScripts != nil {
                return Self(left: false, right: false)
            }
            guard let nucleus = edges(of: base, context: context), let single = upper ?? lower else { return nil }
            if upper != nil && lower != nil {
                return Self(left: nucleus.left, right: false)
            }
            if case .group(let items) = single, items.count == 1,
               case .space(.fixed(0)) = items[0] {
                // url.sty suppresses ligatures with an invisible
                // subscript. Its zero kern has no margin character.
                return nucleus
            }
            guard let script = edges(of: single, context: context.scriptChild) else { return nil }
            return Self(left: nucleus.left, right: script.right)
        case .packed where isPackedText(atom):
            return Self()
        case .packed where isFixedMathGlyph(atom) || isCenteredSymbol(atom):
            return Self(left: false, right: false)
        case .choice(let choices):
            // An unexpanded choice inside a group may see a different
            // style. Require the same result for every alternative.
            if choices.count == 4, choices.allSatisfy({ $0.count == 1 && isPackedText($0[0]) }) {
                return Self()
            }
            guard choices.count == 4, choices.allSatisfy({ items in
                if items.count == 1 { return isFixedMathGlyph(items[0]) || isCenteredSymbol(items[0]) }
                // The mathpalette expansion of smash can insert an empty
                // group before a single math box. Neither node exposes a
                // character with a protrusion code. Keep text boxes out.
                guard items.count == 2, case .group(let empty) = items[0], empty.isEmpty else { return false }
                return isFixedMathGlyph(items[1])
            }) else { return nil }
            return Self(left: false, right: false)
        case .delimited(let left, _, let right) where context.fixedDelimiters:
            // The two variable delimiters enclose the whole inner list.
            // Use its actual outer glyphs, including a small CM roman
            // parenthesis. A null delimiter's empty box shields its side.
            guard left.value == 0 || MathDelimiterCode.semantic[left.value] != nil,
                  right.value == 0 || MathDelimiterCode.semantic[right.value] != nil else { return nil }
            return Self(left: left.value != 0, right: right.value != 0)
        case .fraction(_, _, let shape) where shape.left.value == 0 && shape.right.value == 0:
            return Self(left: false, right: false)
        case .bar, .accent:
            return Self(left: false, right: false)
        case .radical(let sign, nil, _) where sign.value == MathDelimiterCode.squareRoot.value:
            // Use the actual sign on the left. A multi-piece sign is
            // assembled vertically from extension glyphs, for which no
            // protrusion codes are admitted. The overbar blocks the right.
            return Self(left: true, right: false)
        default: return nil
        }
    }
}

/// The paragraph breaker owns each boundary's penalty and following discardable
/// glue. A nested mlist or a restricted horizontal box never receives a collector.
struct InlineMathSegment {
    let box: MathBox
    let leading: [TeXGlue]
    let hasNucleus: Bool
    // A whatsit or pTeX displacement can stop a leading-glue scan
    // without setting the final visible position before a display.
    let hasDisplayEdge: Bool
    let singleCharacter: Bool
    var loneScript = false
    var marginEdges: InlineMathEdges?
    let penalty: Int64?
    var discretionary: DiscretionaryLists? = nil
    var followingLeader: MathLeader? = nil
}

/// Split a restricted horizontal formula only at a leader. The enclosing
/// hbox will pack each intervening formula and leader in list order.
final class BoxedMathParts {
    private(set) var segments: [InlineMathSegment] = []

    var hasDisplayEdge = false

    func append(_ box: MathBox, before leader: MathLeader? = nil) {
        segments.append(InlineMathSegment(box: box, leading: [], hasNucleus: true,
                                          hasDisplayEdge: hasDisplayEdge, singleCharacter: false,
                                          penalty: nil, followingLeader: leader))
        hasDisplayEdge = false
    }
}

final class InlineMathBreaks {
    private(set) var segments: [InlineMathSegment] = []
    private var leading: [TeXGlue] = []
    var hasNucleus = false
    private var hasDisplayEdge = false
    var singleCharacter = false
    var marginEdges: InlineMathEdges? = InlineMathEdges()
    private var pendingSpace = false

    // A large operator uses family 3 in every style. Never infer its
    // margin behavior from a command name when the family was replaced.
    private let fixedOperators: Bool
    private let fixedDelimiters: Bool

    init(parameters: MathParameters = MathParameters()) {
        let family = parameters.familyFaces[3] ?? EngineJob.defaultSymbolFaces[3]
        if family == FontIdentifiers.stockExtensionFace {
            let fonts = parameters.declaredFonts[FontIdentifiers.stockExtensionFace]
            fixedOperators = [MathStyle.text, .script, .scriptscript].allSatisfy { style in
                let name = fonts?.font(style).name ?? "cmex10"
                return name.hasPrefix("cmex") && !FontProtrusionCode.supports(name)
            }
        } else {
            fixedOperators = false
        }
        // The known delimiter codes use families 0 and 2 for small
        // glyphs and family 3 for larger glyphs and vertical recipes.
        fixedDelimiters = fixedOperators && parameters.localTextFontZero == nil &&
            parameters.nullDelimiterSpaceSP > 0 && [0, 2].allSatisfy { index in
                guard let face = EngineJob.defaultSymbolFaces[index],
                      parameters.familyFaces[index] == nil || parameters.familyFaces[index] == face else { return false }
                guard let loaded = parameters.declaredFonts[face] else { return true }
                let prefix = index == 0 ? "cmr" : "cmsy"
                return [MathStyle.text, .script, .scriptscript].allSatisfy { loaded.font($0).name.hasPrefix(prefix) }
            }
    }

    private var rigidTail = false

    func noteSpace(_ space: MathSpace) {
        switch space {
        case .fixed(let amount): rigidTail = amount > 0
        case .quad: rigidTail = true
        case .glue(let glue, false):
            rigidTail = glue.widthSP > 0 && glue.stretch == TeXGluePart() && glue.shrink == TeXGluePart()
        default: rigidTail = false
        }
        if !hasNucleus {
            guard let previous = segments.last, previous.penalty != nil,
                  previous.hasNucleus, previous.marginEdges != nil else {
                marginEdges = nil
                return
            }
        }
        pendingSpace = true
    }

    func appendNucleus(_ item: MathItem, style: MathStyle) {
        // A space after a binary or relation penalty is collected as
        // leading glue. The line builder keeps it on an unbroken line
        // and drops it at a break. Require both the glue and its nucleus.
        if pendingSpace && !hasNucleus && leading.isEmpty { marginEdges = nil }
        pendingSpace = false
        let context = InlineMathEdges.Context(style: style, fixedOperators: fixedOperators,
                                              fixedDelimiters: fixedDelimiters)
        if marginEdges?.append(item, first: !hasNucleus, context: context) == false { marginEdges = nil }
        hasNucleus = true
        hasDisplayEdge = true
    }

    func collectLeading(_ glue: TeXGlue) -> Bool {
        if hasNucleus { return false }
        leading.append(glue)
        return true
    }

    func finish(_ box: MathBox, penalty: Int64?, discretionary: DiscretionaryLists? = nil) {
        if pendingSpace {
            // At a formula end a positive, rigid skip masks the last
            // glyph. Keep a pending break or discretionary conservative.
            if hasNucleus && rigidTail && penalty == nil && discretionary == nil {
                marginEdges?.stopRightEdge()
            } else {
                marginEdges = nil
            }
        }
        segments.append(InlineMathSegment(box: box, leading: leading, hasNucleus: hasNucleus,
                                        hasDisplayEdge: hasDisplayEdge,
                                        singleCharacter: singleCharacter, marginEdges: marginEdges,
                                        penalty: penalty, discretionary: discretionary))
        pendingSpace = false
        marginEdges = InlineMathEdges()
        leading = []
        hasNucleus = false
        hasDisplayEdge = false
    }
}

package enum MathPresentation: Sendable { case inline, display }

package enum DisplayMath {
    /// The default profile preserves the supplied TFM for ordinary ASCII.
    /// Set usesComputerModern for the bundled NFSS font families and their
    /// design-size-specific metrics, kerning, accents, and extensions.
    package static func typeset(_ source: String, sizeSP: Int64, metrics: TeXFontMetrics,
                               presentation: MathPresentation = .display, parameters: MathParameters = .standard) throws -> MathBox {
        try convert(source, sizeSP: sizeSP, metrics: metrics, presentation: presentation, parameters: parameters, collectInlineGlue: false, breaks: nil).box
    }

    /// Display packing needs the outer glue's shrink components when the
    /// formula competes with an equation number for the line measure.
    static func displayList(_ source: String, sizeSP: Int64, metrics: TeXFontMetrics,
                            parameters: MathParameters, notices: MathAccentNotices? = nil) throws
        -> (formula: MathBox, number: DisplayMathRow.Number?) {
        // TeX has already packed inner boxes and array cells when it
        // converts the equation number. The display list comes last.
        var number: DisplayMathRow.Number?
        let formula = try convert(source, sizeSP: sizeSP, metrics: metrics, presentation: .display,
                                  parameters: parameters, collectInlineGlue: true, breaks: nil, notices: notices) {
            number = try parameters.equationNumber?.typeset(sizeSP: sizeSP, metrics: metrics,
                                                           parameters: parameters, notices: notices)
        }
        return (formula.box, number)
    }

    /// Only the outer list of an inline formula in a paragraph contributes
    /// breakpoints. An explicit horizontal box still shares its glue ratio
    /// with the formula but remains a single item in the enclosing paragraph.
    static func inlineSegments(_ source: String, sizeSP: Int64, metrics: TeXFontMetrics,
                               parameters: MathParameters, inParagraph: Bool, inHorizontalBox: Bool,
                               notices: MathAccentNotices? = nil) throws -> [InlineMathSegment] {
        let breaks = inParagraph ? InlineMathBreaks(parameters: parameters) : nil
        // A formula in an hbox can later return to the paragraph via
        // \unhbox. Preserve its visible edge even without any leaders.
        let parts = inHorizontalBox ? BoxedMathParts() : nil
        let last = try convert(source, sizeSP: sizeSP, metrics: metrics, presentation: .inline,
                               parameters: parameters, collectInlineGlue: true, breaks: breaks, boxed: parts, notices: notices)
        if let parts, !parts.segments.isEmpty {
            parts.append(last.box)
            return parts.segments
        }
        guard let breaks else {
            return [InlineMathSegment(box: last.box, leading: [], hasNucleus: true,
                                      hasDisplayEdge: parts?.hasDisplayEdge ?? true, singleCharacter: false,
                                      loneScript: last.loneScript, penalty: nil)]
        }
        breaks.finish(last.box, penalty: nil)
        return breaks.segments
    }

    static func convert(_ source: String, sizeSP: Int64, metrics: TeXFontMetrics, presentation: MathPresentation,
                        parameters: MathParameters, collectInlineGlue: Bool, breaks: InlineMathBreaks?,
                        boxed: BoxedMathParts? = nil, notices: MathAccentNotices? = nil,
                        beforeLayout: () throws -> Void = {}) throws -> (box: MathBox, loneScript: Bool) {
        guard source.utf8.count <= 4096 else { throw BarenError("Display formula exceeds 4096 bytes") }
        guard sizeSP > 0 && sizeSP < (1 << 27) else { throw BarenError("Invalid math font size") }
        guard [parameters.nullDelimiterSpaceSP, parameters.scriptSpaceSP, parameters.surroundSP, parameters.delimiterShortfallSP,
               parameters.thinMu, parameters.mediumMu, parameters.thickMu]
            .allSatisfy({ (-1_073_741_823...1_073_741_823).contains($0) }),
              [parameters.thinMuGlue, parameters.mediumMuGlue, parameters.thickMuGlue].allSatisfy({ glue in
                  [glue.stretch, glue.shrink].allSatisfy { (-1_073_741_823...1_073_741_823).contains($0.amountSP) && (0...3).contains($0.order) }
              }) else {
            throw BarenError("Math parameters exceed the TeX dimension range")
        }
        guard (-2_147_483_647...2_147_483_647).contains(parameters.delimiterFactor) else {
            throw BarenError("Delimiter factor exceeds the TeX integer range")
        }
        if source.allSatisfy({ $0.isWhitespace }) && presentation == .inline { return (MathBox(), false) }
        guard !parameters.usesComputerModern || MathLayout.stockSizes[sizeSP] != nil || parameters.requestedFontSizeSP != nil else {
            throw BarenError("Unsupported Computer Modern math base size; expected a declared NFSS size between 5 and 24.88 pt")
        }
        var parser = MathParser(bytes: Array(source.utf8), capturedBoxes: parameters.capturedBoxes, discretionaries: parameters.discretionaries, arrayFormats: parameters.arrayFormats, scannedGlues: parameters.scannedGlues, extendedFamilies: parameters.extendedFamilies, deferredOperations: parameters.deferredOperations)
        let layout = MathLayout(baseSize: sizeSP, metrics: metrics, parameters: parameters, notices: notices)
        if !parameters.arrayFormats.isEmpty { parser.buildCells = layout.arrayCells }
        let list = try parser.row(depth: 0, until: .end)
        // A lone character is an outer character node in pTeX. A box
        // painting one glyph is not interchangeable with that node.
        breaks?.singleCharacter = list.count == 1 && list[0].singleGlyph
        if parser.hasLiteralQuotes {
            // The bundled profile does not run the TeX ligature program.
            // A rebound operator family may also use different slots.
            guard parameters.usesComputerModern else { throw BarenError("Literal math quotes require TeX font metrics") }
            for style in [MathStyle.text, .script, .scriptscript] {
                let face = try layout.font(family: 0, style: style)
                guard face.supportsLiteralMathQuotes else {
                    throw BarenError("Unsupported operator encoding for literal math quotes: " + face.name)
                }
            }
        }
        try beforeLayout()
        let box = try layout.row(list, style: presentation == .display ? .display : .text,
                                 collectInlineGlue: collectInlineGlue, breaks: breaks, boxed: boxed)
        let digitChoice = parameters.hasDigitChoices && MathItem.isScriptDigitChoice(list)
        guard list.count == 1 else { return (box, digitChoice) }
        var single = list[0]
        if notices?.recovered == true, case .scripts = single {
            let style: MathStyle = presentation == .display ? .display : .text
            single = try layout.recoveredAccentCharacter(single, style: style) ?? single
        }
        return (box, single.isLoneScriptGlyph)
    }
}
