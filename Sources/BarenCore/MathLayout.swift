// LaTeX-derived definitions are adapted for Baren and remain under LPPL-1.3c-or-later.
// See Notices/LaTeX-command-format.md for original sources, changes, and maintenance.
struct MathLayout {
    let baseSize: Int64
    let metrics: TeXFontMetrics
    var parameters: MathParameters
    var notices: MathAccentNotices? = nil
    var rendering = MathRendering()
    var recordsTree = false

    // fontmath.ltx declares text, script and scriptscript sizes independently.
    static let stockSizes: [Int64: (Int64, Int64)] = [
        327680: (327680, 327680), 393216: (327680, 327680), 458752: (327680, 327680),
        524288: (393216, 327680), 589824: (393216, 327680), 655360: (458752, 327680),
        717619: (524288, 393216), 786432: (524288, 393216),
        943718: (655360, 458752), 1132462: (786432, 655360),
        1359217: (943718, 786432), 1630536: (1359217, 1132462)
    ]

    func requestedSize(_ style: MathStyle) -> Int64 {
        if let sizes = parameters.declaredSizes { return sizes.size(style) }
        let logical = parameters.requestedFontSizeSP ?? baseSize
        if parameters.usesComputerModern, let (script, scriptscript) = Self.stockSizes[logical] {
            switch style {
            case .display, .text: return logical
            case .script: return script
            case .scriptscript: return scriptscript
            }
        }
        // latex.ltx calculates math sizes at the NFSS request before each
        // family chooses its own optical size. TeX stores .7 as 45875/65536.
        if let request = parameters.requestedFontSizeSP {
            switch style {
            case .display, .text: return request
            case .script: return request * 45875 / 65536
            case .scriptscript: return request / 2
            }
        }
        switch style {
        case .display, .text: return baseSize
        case .script: return max(1, baseSize * 7 / 10)
        case .scriptscript: return max(1, baseSize / 2)
        }
    }

    func size(_ style: MathStyle) -> Int64 {
        let requested = requestedSize(style)
        return parameters.usesComputerModern && (parameters.requestedFontSizeSP != nil || parameters.declaredSizes != nil)
            ? StockTextFace.canonicalSize(requested) : requested
    }

    func row(_ items: [MathItem], style initial: MathStyle, cramped initiallyCramped: Bool = false, collectInlineGlue: Bool = false,
             breaks: InlineMathBreaks? = nil, boxed: BoxedMathParts? = nil) throws -> MathBox {
        var style = initial, cramped = initiallyCramped, result = MathBox()
        var atoms: [(item: MathItem, kind: MathAtomClass, style: MathStyle, cramped: Bool, breaksPair: Bool)] = []
        var pending = Array(items.reversed())
        let origins = recordsTree ? MathRowOrigins(count: items.count) : nil
        var previousAtomIndex: Int?
        var breaksPair = false
        while let item = pending.popLast() {
            origins?.consume()
            if case .choice(let alternatives) = item {
                atoms.append((.style(style), .ordinary, style, cramped, true))
                breaksPair = true
                let selected = style.selectedBranch(alternatives)
                origins?.expand(count: selected.count)
                pending.append(contentsOf: selected.reversed())
                continue
            }
            if case .style(let change) = item {
                style = change; cramped = false; breaksPair = true
                atoms.append((item, .ordinary, style, cramped, true))
                continue
            }
            switch item {
            case .penalty, .discretionary, .whatsit:
                atoms.append((item, .ordinary, style, cramped, true))
                breaksPair = true
                continue
            default: break
            }
            var kind = item.atomClass
            if case .space = item {
                atoms.append((item, kind, style, cramped, breaksPair))
                continue
            }
            let last = previousAtomIndex.map { atoms[$0].kind }
            if kind == .binary && (last == nil || last == .operatorAtom || last == .binary || last == .relation ||
                last == .opening || last == .punctuation) { kind = .ordinary }
            if last == .binary && (kind == .relation || kind == .closing || kind == .punctuation) {
                atoms[previousAtomIndex!].kind = .ordinary
            }
            previousAtomIndex = atoms.count
            atoms.append((item, kind, style, cramped, breaksPair))
            breaksPair = false
        }
        if let previousAtomIndex, atoms[previousAtomIndex].kind == .binary { atoms[previousAtomIndex].kind = .ordinary }
        func appendSpace(_ glue: TeXGlue) {
            if breaks?.collectLeading(glue) != true {
                result.appendMathSpace(glue, collect: collectInlineGlue)
            }
        }
        func appendPenalty(_ value: Int64) {
            guard let breaks, value < 10_000 else { return }
            breaks.finish(result, penalty: value)
            result = MathBox()
        }
        var previous: MathAtomClass?
        // e-upTeX appends a zero-width displacement node after the three
        // lists. Explicit penalties and kerns are inserted before that node.
        // A break discards material up to it, preserving everything beyond.
        var pendingDisplacement = false
        var paintCount = 0
        var index = 0
        var hasFirstNode = false
        while index < atoms.count {
            var atom = atoms[index]
            defer { index += 1 }
            try JobDeadline.check()
            if case .style = atom.item { continue }
            if !hasFirstNode {
                if case .space(let space) = atom.item {
                    switch space {
                    case .fixed, .mu: break
                    default: result.startsWithGlue = true
                    }
                }
                hasFirstNode = true
            }
            switch atom.item {
            case .space(let space): breaks?.noteSpace(space)
            // A color change after a nucleus cannot hide either
            // visible edge. Retain its paint order in the box below.
            case .whatsit(.color) where breaks?.hasNucleus == true: break
            case .penalty, .whatsit, .discretionary: breaks?.marginEdges = nil
            default: break
            }
            if case .penalty(let value) = atom.item { appendPenalty(value); continue }
            if case .whatsit(let operation) = atom.item {
                if case .color = operation {
                    guard paintCount < 32768 else {
                        try rendering.unavailable(BarenError("Formula exceeds 32768 paint operations"))
                        continue
                    }
                    paintCount += 1
                }
                operation.append(to: &result)
                breaks?.hasNucleus = true
                // A whatsit is not an atom: it neither changes adjacent atom
                // classes nor contributes inter-atom space or box dimensions.
                continue
            }
            if case .space(let space) = atom.item, pendingDisplacement {
                switch space {
                case .fixed, .mu:
                    appendSpace(try physicalSpace(space, style: atom.style))
                    continue
                default: break
                }
            }
            if pendingDisplacement {
                breaks?.hasNucleus = true
                pendingDisplacement = false
            }
            if case .discretionary(let alternatives) = atom.item {
                pendingDisplacement = alternatives.appendsDisplacement
                if let breaks {
                    breaks.finish(result, penalty: nil, discretionary: alternatives)
                    result = MathBox()
                }
                continue
            }
            // A leader is glue, not a noad. Keep the previous atom class
            // and stretch only when the surrounding horizontal box is packed.
            if case .space(.leader(let leader)) = atom.item, let boxed {
                boxed.append(result, before: leader)
                result = MathBox()
                continue
            }
            if case .space(let space) = atom.item {
                appendSpace(try physicalSpace(space, style: atom.style))
                continue
            }
            // TeX's make_ord marks the left character as a math_text_char
            // before consulting the lig/kern program. Text fonts then omit
            // its italic correction even when this pair has no instruction.
            let first = index
            var suppressItalic = false
            var trailingKern: Int64 = 0
            while parameters.usesComputerModern, atom.kind == .ordinary, index + 1 < atoms.count,
                  !atoms[index + 1].breaksPair, atoms[index + 1].kind != .inner,
                  let (family, left) = atom.item.mathCharacter(includingScripts: false),
                  let (nextFamily, right) = atoms[index + 1].item.mathCharacter(includingScripts: true),
                  family == nextFamily {
                guard let face = try characterFont(family: family, style: atom.style) else { break }
                suppressItalic = face.metrics.interwordGlue(at: face.size)?.space != 0
                switch face.metrics.pairAction(after: left, before: right) {
                case .kern(let word):
                    trailingKern = TeXFontMetrics.scaleFixWord(word, sizeSP: face.size)!
                case .ligature(let operation, let replacement):
                    guard operation == 0 else {
                        let error = BarenError("Unsupported math ligature operation " + String(operation))
                        try rendering.unavailable(error)
                        break
                    }
                    let symbol = MathItem.symbol(MathSymbol(code: (family & 15) * 256 + Int(replacement),
                        text: face.textForAlphabetSlot(replacement), family: family))
                    let next = atoms[index + 1].item
                    if case .scripts(_, let upper, let lower) = next {
                        atom.item = .scripts(symbol, upper: upper, lower: lower)
                    } else { atom.item = symbol }
                    index += 1
                    suppressItalic = false
                    continue
                case nil: break
                }
                break
            }
            var child = try box(atom.item, style: atom.style, cramped: atom.cramped)
            if suppressItalic, let glyph = child.runs.first { child.widthSP = glyph.advanceSP }
            guard paintCount + child.paintOrder.count <= 32768 else {
                try rendering.unavailable(BarenError("Formula exceeds 32768 painted glyphs and rules"))
                continue
            }
            if let previous, let glue = spacing(from: previous, to: atom.kind, style: atom.style) {
                appendSpace(glue)
            }
            paintCount += child.paintOrder.count
            // Even a zero-sized box contributes a visible node.
            boxed?.hasDisplayEdge = true
            // Use the final atom after ligature formation, not the original
            // spelling. Never recover a proof once an unknown node was seen.
            var recoveredCharacter = false
            if notices?.recovered == true, breaks != nil || (boxed != nil && atom.item.exposesAccentNucleus),
               let recovered = try recoveredAccentCharacter(atom.item, style: atom.style) {
                // A nested accent keeps its sub-list even if both marks
                // are missing. Only an original character field is bare.
                recoveredCharacter = atom.item.exposesAccentNucleus && recovered.singleGlyph
                // A choice contributes a style marker and its selected list.
                if items.count == 1, index == atoms.count - 1,
                   atoms[..<index].allSatisfy({ if case .style = $0.item { return true }; return false }) {
                    breaks?.singleCharacter = recoveredCharacter
                }
                breaks?.appendNucleus(recovered, style: atom.style)
            } else {
                breaks?.appendNucleus(atom.item, style: atom.style)
            }
            let origin = result.widthSP
            place(child, in: &result, as: .atom, x: origin, y: 0,
                  items: origins?.range(from: first, through: index))
            result.widthSP = origin + child.widthSP + trailingKern
            if breaks != nil || boxed != nil {
                // A bare math character can be followed by an italic
                // correction kern. A packed nucleus contributes its full width.
                // A class command such as \mathrel can carry a character
                // field directly. An operator or a braced list that did not
                // reduce to a character still contributes the entire box.
                let direct: Bool
                if case .classed(_, let field) = atom.item {
                    direct = field.singleGlyph
                } else {
                    direct = atom.item.singleGlyph
                }
                let advance = direct || recoveredCharacter ? child.runs.first?.advanceSP : nil
                result.displayEdge = .init(widthSP: origin + (advance ?? child.widthSP),
                                           glueCount: result.inlineGlues.count)
            }
            // TeX tests the immediate next mlist node, before skipping style,
            // explicit glue and other nodes. It omits the automatic penalty
            // before another relation, an explicit penalty, or the list end.
            if breaks != nil, atom.kind == .binary || atom.kind == .relation,
               index + 1 < atoms.count, atoms[index + 1].item.allowsPrecedingMathPenalty {
                appendPenalty(atom.kind == .binary ? parameters.binaryOperatorPenalty : parameters.relationPenalty)
            }
            previous = atom.kind
        }
        if pendingDisplacement { breaks?.hasNucleus = true }
        return result
    }

    // TeX's eight math atom classes. 1 is thin in text/display; 2 is thin
    // in every style. Medium (3) and thick (4) spacing disappear in scripts.
    private static let spacingTable = [
        "02340001", "22*40001", "33**3**3", "44*04004",
        "00*00000", "02340001", "11*11111", "12341011"
    ].flatMap { $0.utf8 }
    private func spacing(from left: MathAtomClass, to right: MathAtomClass, style: MathStyle) -> TeXGlue? {
        let entry = Self.spacingTable[8 * left.rawValue + right.rawValue]
        guard entry == 50 || style == .text || style == .display else { return nil }
        let glue: TeXGlue
        switch entry {
        case 49, 50: glue = parameters.thinMuGlue
        case 51: glue = parameters.mediumMuGlue
        case 52: glue = parameters.thickMuGlue
        default: return nil
        }
        return physicalMuGlue(glue, style: style)
    }

    private func physicalMuGlue(_ glue: TeXGlue, style: MathStyle) -> TeXGlue {
        let unit = symbolParameter(.quad, style) / 18
        func convert(_ part: TeXGluePart) -> TeXGluePart {
            part.order == 0 ? TeXGluePart(amountSP: muWidth(part.amountSP, unit: unit)) : part
        }
        return TeXGlue(widthSP: muWidth(glue.widthSP, unit: unit), stretch: convert(glue.stretch), shrink: convert(glue.shrink))
    }

    private func physicalSpace(_ space: MathSpace, style: MathStyle) throws -> TeXGlue {
        switch space {
        case .control:
            let face = parameters.usesComputerModern ? try StockTextFace.select(.regular, at: baseSize).metrics : metrics
            return face.controlSpace(at: baseSize)
        case .fixed(let amount): return TeXGlue(widthSP: amount)
        case .mu(let amount): return physicalMuGlue(TeXGlue(widthSP: amount), style: style)
        case .leader(let leader):
            try rendering.unavailable(BarenError("A math leader requires the outer formula of a horizontal box"))
            return leader.glue
        case .glue(let value, let mu): return mu ? physicalMuGlue(value, style: style) : value
        case .named(let name):
            let glue: TeXGlue
            switch name {
            case .thin, .negativeThin: glue = parameters.thinMuGlue
            case .medium: glue = parameters.mediumMuGlue
            case .thick: glue = parameters.thickMuGlue
            }
            return physicalMuGlue(name.read(glue), style: style)
        case .quad(let count):
            let face: TeXFontMetrics
            if parameters.usesComputerModern {
                guard let operators = try characterFont(family: 0, style: .text) else { return TeXGlue(widthSP: 0) }
                face = operators.metrics
            } else { face = metrics }
            return TeXGlue(widthSP: count * (face.quad(at: baseSize) ?? baseSize))
        }
    }

    private func muWidth(_ scaled: Int64, unit: Int64) -> Int64 {
        (scaled / 65536) * unit + (scaled % 65536) * unit / 65536
    }

    func box(_ item: MathItem, style: MathStyle, cramped: Bool) throws -> MathBox {
        let em = size(style)
        switch item {
        case .whatsit: throw BarenError("A deferred math operation cannot be used as an operand")
        case .discretionary: throw BarenError("A discretionary cannot be used as a math operand")
        case .penalty: throw BarenError("A math penalty cannot be used as an operand")
        case .style: throw BarenError("A math style cannot be used as an operand")
        case .choice: throw BarenError("A math choice used as a script or bar operand must be grouped")
        case .space(let space): return try MathBox(widthSP: physicalSpace(space, style: style).widthSP)
        case .array(let format, let contents, let extras):
            let cells: MathArrayCells
            if let ready = contents.cells {
                cells = ready
            } else {
                // Cell diagnostics were emitted at parse time, including
                // in other branches. Recreate just the paint for this use.
                var layout = self
                layout.notices = MathAccentNotices()
                cells = try layout.arrayCells(format, rows: contents.rows)
            }
            switch cells {
            case .success(let boxes): return try array(format, cells: boxes, extras: extras, style: style)
            case .failure(let error):
                try rendering.unavailable(error)
                return MathBox()
            }
        case let .packed(value, centeredOnAxis):
            guard centeredOnAxis else { return value }
            let extent = value.ascentSP + value.descentSP
            let ascent = symbolParameter(.axis, style) + half(extent)
            var box = MathBox()
            box.place(value, x: 0, y: value.ascentSP - ascent)
            if value.isScaledSymbol {
                for i in box.rules.indices { box.rules[i].centeredScaleMarker = true }
            }
            box.widthSP = value.widthSP
            box.ascentSP = ascent
            box.descentSP = extent - ascent
            return box
        case .classed(_, let body): return try box(body, style: style, cramped: cramped)
        case .smashed(let body):
            var result = try box(body, style: style, cramped: cramped)
            result.ascentSP = 0
            result.descentSP = 0
            return result
        case .operatorNucleus(let body, let placement):
            return try operatorNucleus(body, placement: placement, upper: nil, lower: nil, style: style, cramped: cramped)
        case .symbol(let symbol):
            guard let face = try characterFont(family: symbol.family, style: style) else { return MathBox() }
            return try face.glyph(symbol.slot, text: symbol.text.isEmpty ? face.textForAlphabetSlot(symbol.slot) : symbol.text)
        case .glyph(let c):
            if parameters.usesComputerModern { return try ordinaryCharacter(c, style: style) }
            guard let w = metrics.width(of: c, at: em), let h = metrics.height(of: c, at: em),
                  let d = metrics.depth(of: c, at: em), min(w, min(h,d)) >= 0 else {
                try rendering.unavailable(BarenError("Glyph is unavailable in the math font"))
                return MathBox()
            }
            return MathBox(widthSP: w, ascentSP: h, descentSP: d, runs: [
                MathRun(text: String(decoding: [c], as: UTF8.self), xSP: 0, ySP: 0, sizeSP: em, advanceSP: w)
            ])
        case .accent(let accent, let nucleus):
            return try accented(accent, nucleus: nucleus, upper: nil, lower: nil, style: style, cramped: cramped)
        case .largeOperator(let op, let placement):
            return try largeOperator(op, placement: placement, upper: nil, lower: nil, style: style, cramped: cramped)
        case .radical(let sign, let degree, let body):
            return try radical(sign: sign, degree: degree, body: body, style: style)
        case .delimited(let left, let items, let right):
            return try delimited(left, items: items, right, style: style, cramped: cramped)
        case .rule(let width, let height, let depth):
            var result = MathBox(widthSP: width, ascentSP: max(0, height), descentSP: max(0, depth))
            if width > 0 && height + depth > 0 {
                result.addRule(MathRule(xSP: 0, ySP: -height, widthSP: width, heightSP: height + depth))
            }
            return result
        case .group(let items): return try row(items, style: style, cramped: cramped)
        case .fraction(let numerator, let denominator, let layout):
            return try fraction(top: row(numerator, style: style.fractionChild, cramped: cramped),
                                bottom: row(denominator, style: style.fractionChild, cramped: true), layout: layout, style: style)
        case .scripts(let nucleus, let upper, let lower):
            return try scripts(nucleus: nucleus, upper: upper, lower: lower, style: style, cramped: cramped)
        case .bar(let nucleus, let above):
            var result = try box(nucleus, style: style, cramped: cramped || above)
            let thickness = try defaultRule(style)
            let drawsRule = result.widthSP > 0 && thickness > 0
            wrapNucleus(&result, afterRule: above && drawsRule)
            let y: Int64
            if above {
                y = -result.ascentSP - 4 * thickness
                result.ascentSP += 5 * thickness
            } else {
                y = result.descentSP + 3 * thickness
                result.descentSP += 5 * thickness
            }
            if drawsRule {
                let rule = MathRule(xSP: 0, ySP: y, widthSP: result.widthSP, heightSP: thickness)
                placeRule(rule, in: &result, first: above)
            }
            return result
        }
    }

    // The family-2 dimensions are 12.20 fix_words from parameters
    // 8...12, 22, 5, 6 and 13...19 of the original CM symbol TFMs.
    // The companion INITEX harness selects these font families independently.
    private static let textParameters: [UInt32] = [709370, 412858, 465286, 719272, 361592, 262144, 451470, 1048579, 432949, 380520, 302922, 157286, 259226, 404864, 52429, 2506096, 1059062]
    private static let scriptParameters: [UInt32] = [767886, 402551, 494094, 788686, 360935, 262144, 451470, 1227506, 526955, 452057, 299593, 149797, 299593, 370327, 74898, 1782578, 1213353]
    private static let smallParameters: [UInt32] = [970186, 406285, 528621, 1075043, 557747, 262144, 451469, 1543757, 528016, 423158, 308749, 209715, 419430, 518464, 104858, 2076179, 1488979]

    enum SymbolParameter: Int {
        case num1, num2, num3, denom1, denom2, axis, xHeight, quad, sup1, sup2, sup3, sub1, sub2, supDrop, subDrop, delimiterDisplay, delimiterText
    }
    // TeX reserves a math quad beside an equation number. The symbol
    // family has its own optical sizes, independent of the text face.
    func equationNumberQuad() throws -> Int64 {
        guard parameters.usesComputerModern else { return symbolParameter(.quad, .text) }
        let symbols = try font(family: 2, style: .text)
        guard let quad = symbols.metrics.quad(at: symbols.size) else {
            throw BarenError("The selected symbol font has no math quad for an equation number")
        }
        return quad
    }

    func tabularAxis() throws -> Int64 {
        guard parameters.usesComputerModern else { return symbolParameter(.axis, .text) }
        let symbols = try font(family: 2, style: .text)
        guard let axis = symbols.metrics.mathParameter(22, at: symbols.size) else {
            throw BarenError("The selected symbol font has no math axis for a centered table")
        }
        return axis
    }

    func symbolParameter(_ parameter: SymbolParameter, _ style: MathStyle) -> Int64 {
        if parameters.usesComputerModern, let face = try? font(family: 2, style: style) {
            let numbers = [8, 9, 10, 11, 12, 22, 5, 6, 13, 14, 15, 16, 17, 18, 19, 20, 21]
            let number = numbers[parameter.rawValue]
            if number == 5 { return face.metrics.xHeight(at: face.size)! }
            if number == 6 { return face.metrics.quad(at: face.size)! }
            if let value = face.metrics.mathParameter(number, at: face.size) { return value }
        }
        let params: [UInt32]
        switch style {
        case .display, .text: params = Self.textParameters
        case .script: params = Self.scriptParameters
        case .scriptscript: params = Self.smallParameters
        }
        return TeXFontMetrics.scaleFixWord(params[parameter.rawValue], sizeSP: size(style))!
    }

    private func scripts(nucleus: MathItem, upper: MathItem?, lower: MathItem?,
                         style: MathStyle, cramped: Bool) throws -> MathBox {
        if let (accent, body) = nucleus.accentAbsorbingScripts {
            return try accented(accent, nucleus: body, upper: upper, lower: lower, style: style, cramped: cramped)
        }
        if case .largeOperator(let op, let placement) = nucleus {
            return try largeOperator(op, placement: placement, upper: upper, lower: lower, style: style, cramped: cramped)
        }
        if case .operatorNucleus(let body, let placement) = nucleus {
            return try operatorNucleus(body, placement: placement, upper: upper, lower: lower, style: style, cramped: cramped)
        }
        let nucleusBox = try box(nucleus, style: style, cramped: cramped)
        return try sideScripts(nucleusBox, upper: upper, lower: lower, style: style, cramped: cramped,
                               singleGlyph: nucleus.singleGlyph, italic: parameters.usesComputerModern && nucleus.singleGlyph)
    }

    func sideScripts(_ nucleusBox: MathBox, upper: MathItem?, lower: MathItem?, style: MathStyle,
                     cramped: Bool, singleGlyph: Bool, italic: Bool) throws -> MathBox {
        var result = nucleusBox
        wrapNucleus(&result)
        let upperX = result.widthSP, child = style.scriptChild
        // A math-character nucleus tucks the subscript under its italic
        // correction. The superscript starts beyond that correction.
        let lowerX: Int64
        if lower != nil, italic, let run = result.runs.first {
            lowerX = run.advanceSP
            result.widthSP = lowerX
        } else { lowerX = upperX }
        let xHeight = abs(symbolParameter(.xHeight, style))
        var up = singleGlyph ? 0 : result.ascentSP - symbolParameter(.supDrop, child)
        var down = singleGlyph ? 0 : result.descentSP + symbolParameter(.subDrop, child)
        var sup = try upper.map { try box($0, style: child, cramped: cramped) }
        var sub = try lower.map { try box($0, style: child, cramped: true) }
        // TeX appends scriptspace to the packed script, including an empty one.
        sup?.widthSP += parameters.scriptSpaceSP
        sub?.widthSP += parameters.scriptSpaceSP
        if let sup {
            let minimum = symbolParameter(cramped ? .sup3 : (style == .display ? .sup1 : .sup2), style)
            up = max(up, minimum, sup.descentSP + xHeight / 4)
            if let sub {
                down = max(down, symbolParameter(.sub2, style))
                let clearance = up - sup.descentSP - sub.ascentSP + down
                let shortage = 4 * (try defaultRule(style)) - clearance
                if shortage > 0 {
                    down += shortage
                    let lift = 4 * xHeight / 5 - (up - sup.descentSP)
                    if lift > 0 { up += lift; down -= lift }
                }
            }
            place(sup, in: &result, as: .superscript, x: upperX, y: -up)
        } else if let sub {
            down = max(down, symbolParameter(.sub1, style), sub.ascentSP - 4 * xHeight / 5)
        }
        if let sub { place(sub, in: &result, as: .subscript, x: lowerX, y: down) }
        return result
    }

    func defaultRule(_ style: MathStyle) throws -> Int64 {
        guard let extensionFont = try characterFont(family: 3, style: style) else { return 0 }
        guard let thickness = extensionFont.metrics.mathParameter(8, at: extensionFont.size) else {
            throw BarenError("The selected math extension font has no default rule thickness")
        }
        return thickness
    }
    func half(_ value: Int64) -> Int64 { value.isMultiple(of: 2) ? value / 2 : (value + 1) / 2 }

    private func fraction(top: MathBox, bottom: MathBox, layout: FractionLayout, style: MathStyle) throws -> MathBox {
        let thickness: Int64
        switch layout.rule {
        case .standard: thickness = try defaultRule(style)
        case .none: thickness = 0
        case .explicit(let amount): thickness = amount
        }
        let displayed = style == .display
        var up = symbolParameter(displayed ? .num1 : (thickness == 0 ? .num3 : .num2), style)
        var down = symbolParameter(displayed ? .denom1 : .denom2, style)
        let axis = symbolParameter(.axis, style)
        let width = max(top.widthSP, bottom.widthSP)
        var result = MathBox(widthSP: width)
        if thickness == 0 {
            let gap = down - bottom.ascentSP + up - top.descentSP
            let shortage = half((displayed ? 7 : 3) * (try defaultRule(style)) - gap)
            if shortage > 0 { up += shortage; down += shortage }
        } else {
            let clearance = (displayed ? 3 : 1) * thickness
            let delta = half(thickness)
            up = max(up, top.descentSP + axis + delta + clearance)
            down = max(down, bottom.ascentSP - axis + delta + clearance)
        }
        place(top, in: &result, as: .numerator, x: half(width - top.widthSP), y: -up)
        if thickness > 0 && width > 0 {
            placeRule(MathRule(xSP: 0, ySP: -axis - half(thickness), widthSP: width, heightSP: thickness), in: &result)
        }
        // TeX builds the vertical list with two half-thickness distances and
        // one rule, then explicitly sets its depth. An odd sp thickness can
        // move the painted denominator by one sp without changing that depth.
        let paintedDown = down + thickness - 2 * half(thickness)
        place(bottom, in: &result, as: .denominator, x: half(width - bottom.widthSP), y: paintedDown)
        result.widthSP = width
        result.descentSP = max(0, down + bottom.descentSP)
        let required = symbolParameter(displayed ? .delimiterDisplay : .delimiterText, style)
        return try fenced(result, left: layout.left, right: layout.right, target: required, style: style, role: .fraction)
    }
}
