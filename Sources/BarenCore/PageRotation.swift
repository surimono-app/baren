/// A finite counterclockwise rotation, in quarter turns. Page coordinates
/// increase downwards, so a positive turn sends a rightward baseline upwards.
public enum QuarterTurn: Int, Codable, Sendable {
    case zero = 0, left = 1, half = 2, right = 3

    func vector(_ x: Int64, _ y: Int64) -> (x: Int64, y: Int64) {
        switch self {
        case .zero: return (x, y)
        case .left: return (y, -x)
        case .half: return (-x, -y)
        case .right: return (-y, x)
        }
    }
}

/// Paired dvips turns and uniform scales retain the physical box origin.
/// The pdfTeX driver uses a separate save and one or more matrix operations.
struct GraphicsTransformSpecial: Sendable, Equatable {
    enum Body: Sendable, Equatable {
        case begin(QuarterTurn), pdfSave, matrix(QuarterTurn), end
        case beginScale(GraphicsScale), endScale(GraphicsScale), scaleMatrix(GraphicsScale)

        var isScale: Bool {
            switch self {
            case .beginScale, .endScale, .scaleMatrix: return true
            default: return false
            }
        }
    }
    let body: Body
    let source: SourcePoint

    static func pdfMatrix(_ value: String, at source: SourcePoint) throws -> Body {
        // Never round a tiny scale or shear to a quarter turn. Keep positive
        // equal diagonal factors as exact fractions through final placement.
        func invalid() -> EngineDiagnostic {
            EngineDiagnostic(point: source, reason: "PDF matrix requires an exact quarter-turn rotation or a positive uniform scale")
        }
        guard value.utf8.count <= 1024 else { throw invalid() }
        let words = value.utf8.split { [9, 10, 12, 13, 32].contains($0) }
        guard words.count == 4 else { throw invalid() }
        func unit(_ word: String.UTF8View.SubSequence) throws -> Int {
            var digits = word
            let negative = digits.first == 45
            if negative || digits.first == 43 { digits = digits.dropFirst() }
            let parts = digits.split(separator: 46, omittingEmptySubsequences: false)
            guard (1...2).contains(parts.count), digits.contains(where: { (48...57).contains($0) }),
                  parts.count == 1 || parts[1].allSatisfy({ $0 == 48 }) else { throw invalid() }
            let significant = parts[0].drop(while: { $0 == 48 })
            if significant.isEmpty { return 0 }
            guard significant.count == 1, significant.first == 49 else { throw invalid() }
            return negative ? -1 : 1
        }
        if try unit(words[1]) == 0, try unit(words[2]) == 0,
           let scale = GraphicsScale(String(decoding: words[0], as: UTF8.self)),
           scale == GraphicsScale(String(decoding: words[3], as: UTF8.self)) {
            return scale.numerator == scale.denominator ? .matrix(.zero) : .scaleMatrix(scale)
        }
        switch try words.map(unit) {
        case [0, 1, -1, 0]: return .matrix(.left)
        case [-1, 0, 0, -1]: return .matrix(.half)
        case [0, -1, 1, 0]: return .matrix(.right)
        default: throw invalid()
        }
    }

    static func parse(_ payload: String, at source: SourcePoint) throws -> Self? {
        func space(_ byte: UInt8) -> Bool { [9, 10, 12, 13, 32].contains(byte) }
        let text = payload.utf8.drop(while: space)
        guard text.starts(with: [112, 115, 58]), !text.starts(with: [112, 115, 58, 58]) else { return nil }
        func error(_ text: String) -> EngineDiagnostic { EngineDiagnostic(point: source, reason: text) }
        guard text.allSatisfy({ $0 < 128 }) else { throw error("Non-ASCII graphics rotation special") }
        let words = text.split(whereSeparator: space).map { String(decoding: $0, as: UTF8.self) }
        if words.starts(with: ["ps:", "currentpoint", "currentpoint", "translate"]) {
            guard payload.utf8.count <= 1024 else { throw error("Graphics scale special exceeds size limit") }
            guard words.suffix(6).elementsEqual(["scale", "neg", "exch", "neg", "exch", "translate"]) else {
                throw error("Unsupported graphics scale special")
            }
            let a: String, b: String, closing: Bool
            if words.count == 12 {
                (a, b, closing) = (words[4], words[5], false)
            } else if words.count == 16, words[4] == "1", words[6] == "div", words[7] == "1", words[9] == "div" {
                (a, b, closing) = (words[5], words[8], true)
            } else {
                throw error("Unsupported graphics scale special")
            }
            guard let scale = GraphicsScale(a), scale == GraphicsScale(b) else {
                throw error("Graphics scale requires equal positive decimal factors")
            }
            return Self(body: closing ? .endScale(scale) : .beginScale(scale), source: source)
        }
        let restores = words == ["ps:", "currentpoint", "grestore", "moveto"]
        guard restores || words.starts(with: ["ps:", "gsave", "currentpoint", "currentpoint", "translate"]) else { return nil }
        guard payload.utf8.count <= 1024 else { throw error("Graphics rotation special exceeds size limit") }
        if restores { return Self(body: .end, source: source) }
        guard words.count == 13,
              Array(words.suffix(7)) == ["neg", "rotate", "neg", "exch", "neg", "exch", "translate"],
              !words[5].isEmpty else {
            throw error("Unsupported graphics rotation special")
        }
        var number = words[5][...]
        let negative = number.first == "-"
        if number.first == "+" || negative { number.removeFirst() }
        let parts = number.split(separator: ".", omittingEmptySubsequences: false)
        guard (1...2).contains(parts.count), !number.isEmpty,
              number.contains(where: { $0 >= "0" && $0 <= "9" }),
              parts.allSatisfy({ $0.allSatisfy({ $0 >= "0" && $0 <= "9" }) }),
              let whole = Int(parts[0].isEmpty ? "0" : String(parts[0])), whole <= 360_000 else {
            throw error("Unsupported graphics rotation special")
        }
        // Parse exact decimal text, without platform floating-point rounding
        // accidentally admitting a nonzero fractional rotation.
        guard whole % 90 == 0, parts.count == 1 || parts[1].allSatisfy({ $0 == "0" }) else {
            throw error("Graphics rotation requires an exact multiple of 90 degrees")
        }
        let turns = (negative ? -whole : whole) / 90
        let quarter = ((turns % 4) + 4) % 4
        return Self(body: .begin(QuarterTurn(rawValue: quarter)!), source: source)
    }
}

/// Graphics nodes travel in packed boxes with ordinary ink. Resolve them only
/// after page breaking, box placement, stock-font expansion and PGF drawing.
/// Box dimensions remain the dimensions computed by the live graphics macros.
enum PageRotation {
    private struct Saved {
        let transform: PageGraphicsTransform
        let source: SourcePoint
        let origin: (x: Int64, y: Int64)?
        let scale: GraphicsScale?
    }

    static func resolve(_ pages: inout [BarenPage]) throws {
        for index in pages.indices {
            guard pages[index].anchorOnlyPaintOrder
                || pages[index].rules.contains(where: { $0.pgf?.isPageTransform == true || $0.rotationAnchorID != nil }) else { continue }
            try resolve(&pages[index])
        }
    }

    private static func resolve(_ page: inout BarenPage) throws {
        guard let order = page.paintOrder else {
            guard !page.rules.contains(where: { $0.pgf?.isPageTransform == true }) else {
                throw BarenError("Rotation nodes require a physical paint order")
            }
            // Unrotated anchors need no painting order. Their carriers stayed
            // with boxes until final placement and can now be discarded.
            page.rules.removeAll { $0.rotationAnchorID != nil }
            page.anchorOnlyPaintOrder = false
            return
        }
        var transform = PageGraphicsTransform()
        var saved: [Saved] = []
        var rules: [PageRule] = [], painted: [PaintStep] = []
        var ruleIndices: [Int] = []
        for rule in page.rules {
            ruleIndices.append(rules.count)
            if rule.pgf?.isPageTransform != true && rule.rotationAnchorID == nil { rules.append(rule) }
        }
        var anchorIndices: [String: Int] = [:]
        for (index, anchor) in page.anchors.enumerated() {
            guard anchorIndices.updateValue(index, forKey: anchor.id) == nil else { throw BarenError("Duplicate rotation destination anchor: " + anchor.id) }
        }
        func segment(_ value: PagePath.Segment) throws -> PagePath.Segment {
            var result = value
            for i in stride(from: 0, to: result.pointsSP.count, by: 2) {
                let p = try transform.point(result.pointsSP[i], result.pointsSP[i + 1])
                result.pointsSP[i] = p.x; result.pointsSP[i + 1] = p.y
            }
            return result
        }
        for step in order {
            try JobDeadline.check()
            switch step.kind {
            case "run":
                page.runs[step.index] = try transform.glyph(page.runs[step.index])
                painted.append(step)
            case "path":
                var path = page.paths![step.index]
                path.segments = try path.segments.map(segment)
                path.clips = try path.clips.map { PagePath.Clip(evenOdd: $0.evenOdd, segments: try $0.segments.map(segment)) }
                path.widthSP = try transform.length(path.widthSP)
                path.dashSP = try path.dashSP.map(transform.length)
                path.dashPhaseSP = try transform.displacement(path.dashPhaseSP)
                page.paths![step.index] = path
                painted.append(step)
            case "rule":
                let rule = page.rules[step.index]
                if let special = rule.pgf, case .pageTransform(let operation) = special.body {
                    let here = (x: rule.xSP, y: rule.ySP)
                    func save(origin: (x: Int64, y: Int64)? = nil, scale: GraphicsScale? = nil) throws {
                        guard saved.count < 64 else {
                            let kind = scale == nil ? "rotation" : "scale"
                            throw EngineDiagnostic(point: operation.source, reason: "Graphics \(kind) stack limit exceeded")
                        }
                        saved.append(Saved(transform: transform, source: operation.source, origin: origin, scale: scale))
                    }
                    switch operation.body {
                    case .begin(let turn):
                        try save()
                        transform = try transform.followed(by: turn, about: here.x, here.y)
                    case .beginScale(let scale):
                        try save(origin: here, scale: scale)
                        transform = try transform.followed(by: scale, about: here.x, here.y)
                    case .endScale(let scale):
                        guard let prior = saved.popLast(), prior.scale == scale, let origin = prior.origin,
                              here == origin else {
                            throw EngineDiagnostic(point: operation.source, reason: "Graphics scale restore requires the matching factor and origin")
                        }
                        transform = prior.transform
                    case .pdfSave:
                        try save(origin: here)
                    case .scaleMatrix(let scale):
                        guard saved.last?.origin != nil, saved.last?.scale == nil else {
                            throw EngineDiagnostic(point: operation.source, reason: "PDF scale requires a saved graphics state")
                        }
                        transform = try transform.followed(by: scale, about: here.x, here.y)
                    case .matrix(let turn):
                        guard saved.last?.origin != nil, saved.last?.scale == nil else {
                            throw EngineDiagnostic(point: operation.source, reason: "PDF rotation requires a saved graphics state")
                        }
                        transform = try transform.followed(by: turn, about: here.x, here.y)
                    case .end:
                        guard let prior = saved.popLast(), prior.scale == nil else {
                            throw EngineDiagnostic(point: operation.source, reason: "Graphics rotation restore without a saved rotation")
                        }
                        if let origin = prior.origin, here != origin {
                            throw EngineDiagnostic(point: operation.source, reason: "PDF graphics restore at a different position is unsupported")
                        }
                        transform = prior.transform
                    }
                } else if let id = rule.rotationAnchorID {
                    if let index = anchorIndices[id] {
                        let p = try transform.point(rule.xSP, rule.ySP)
                        page.anchors[index] = PageAnchor(id: id, xSP: p.x, ySP: p.y)
                    }
                } else {
                    if let position = rule.dviHyperref, !saved.isEmpty {
                        throw EngineDiagnostic(point: position.source, reason: "A hyperref position inside a graphics transform is unsupported")
                    }
                    if rule.dviEmptySpecial != nil, !saved.isEmpty {
                        let kind = saved.last?.scale == nil ? "rotation" : "scale"
                        throw BarenError("An empty special inside graphics \(kind) is unsupported")
                    }
                    // Document-level and I/O whatsits have no painted geometry.
                    if rule.dviPaper == nil && rule.documentView == nil && rule.positionedSpecial == nil && rule.deferredIO == nil {
                        // Map the corner that becomes top left. Round the two
                        // lengths independently, just like Reader page scaling.
                        let turn = transform.turn
                        let x = rule.xSP + (turn == .left || turn == .half ? rule.widthSP : 0)
                        let y = rule.ySP + (turn == .right || turn == .half ? rule.heightSP : 0)
                        let p = try transform.point(x, y)
                        let swap = turn == .left || turn == .right
                        rules[ruleIndices[step.index]] = try PageRule(xSP: p.x, ySP: p.y,
                            widthSP: transform.length(swap ? rule.heightSP : rule.widthSP),
                            heightSP: transform.length(swap ? rule.widthSP : rule.heightSP),
                            fillRGB: rule.fillRGB, fillRGBComponents: rule.fillRGBComponents)
                    }
                    painted.append(PaintStep(kind: "rule", index: ruleIndices[step.index]))
                }
            default:
                guard saved.isEmpty else { throw BarenError("Unsupported paint operation in graphics transform") }
                painted.append(step)
            }
        }
        guard saved.isEmpty else {
            let reason = saved.last!.scale == nil ? "Unclosed graphics rotation at page boundary" : "Unclosed graphics scale at page boundary"
            throw EngineDiagnostic(point: saved.last!.source, reason: reason)
        }
        page.rules = rules
        page.paintOrder = page.anchorOnlyPaintOrder ? nil : painted
        page.anchorOnlyPaintOrder = false
    }
}
