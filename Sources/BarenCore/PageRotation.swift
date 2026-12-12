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

/// A dvips turn combines save and rotation. The pdfTeX driver generates
/// separate save and matrix operations. Both retain the physical box origin.
struct RotationSpecial: Sendable, Equatable {
    enum Body: Sendable, Equatable { case begin(QuarterTurn), pdfSave, matrix(QuarterTurn), end }
    let body: Body
    let source: SourcePoint

    static func pdfMatrix(_ value: String, at source: SourcePoint) throws -> QuarterTurn {
        // Never round a tiny scale or shear to a quarter turn. Recognize the
        // four exact rotation matrices using decimal syntax only.
        func invalid() -> EngineDiagnostic {
            EngineDiagnostic(point: source, reason: "PDF matrix requires an exact quarter-turn rotation")
        }
        guard value.utf8.count <= 1024 else { throw invalid() }
        let words = value.utf8.split { [9, 10, 12, 13, 32].contains($0) }
        guard words.count == 4 else { throw invalid() }
        let numbers: [Int] = try words.map { word in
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
        switch numbers {
        case [1, 0, 0, 1]: return .zero
        case [0, 1, -1, 0]: return .left
        case [-1, 0, 0, -1]: return .half
        case [0, -1, 1, 0]: return .right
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

/// Rotation nodes travel in packed boxes with ordinary ink. Resolve them only
/// after page breaking, box placement, stock-font expansion and PGF drawing.
/// Box dimensions remain the dimensions computed by the live graphics macros.
enum PageRotation {
    private struct Transform {
        var turn = QuarterTurn.zero
        var x: Int64 = 0, y: Int64 = 0
        func point(_ px: Int64, _ py: Int64) -> (x: Int64, y: Int64) {
            let v = turn.vector(px, py)
            return (v.x + x, v.y + y)
        }
        func followed(by next: QuarterTurn, about px: Int64, _ py: Int64) -> Self {
            let combined = QuarterTurn(rawValue: (turn.rawValue + next.rawValue) % 4)!
            let origin = point(px, py), rotated = combined.vector(px, py)
            return Self(turn: combined, x: origin.x - rotated.x, y: origin.y - rotated.y)
        }
    }

    static func resolve(_ pages: inout [BarenPage]) throws {
        for index in pages.indices {
            guard pages[index].anchorOnlyPaintOrder
                || pages[index].rules.contains(where: { $0.pgf?.isRotation == true || $0.rotationAnchorID != nil }) else { continue }
            try resolve(&pages[index])
        }
    }

    private static func resolve(_ page: inout BarenPage) throws {
        guard let order = page.paintOrder else {
            guard !page.rules.contains(where: { $0.pgf?.isRotation == true }) else {
                throw BarenError("Rotation nodes require a physical paint order")
            }
            // Unrotated anchors need no painting order. Their carriers stayed
            // with boxes until final placement and can now be discarded.
            page.rules.removeAll { $0.rotationAnchorID != nil }
            page.anchorOnlyPaintOrder = false
            return
        }
        var transform = Transform()
        var saved: [(transform: Transform, source: SourcePoint, pdfOrigin: (x: Int64, y: Int64)?)] = []
        var rules: [PageRule] = [], painted: [PaintStep] = []
        var ruleIndices: [Int] = []
        for rule in page.rules {
            ruleIndices.append(rules.count)
            if rule.pgf?.isRotation != true && rule.rotationAnchorID == nil { rules.append(rule) }
        }
        var anchorIndices: [String: Int] = [:]
        for (index, anchor) in page.anchors.enumerated() {
            guard anchorIndices.updateValue(index, forKey: anchor.id) == nil else { throw BarenError("Duplicate rotation destination anchor: " + anchor.id) }
        }
        func segment(_ value: PagePath.Segment) -> PagePath.Segment {
            var result = value
            for i in stride(from: 0, to: result.pointsSP.count, by: 2) {
                let p = transform.point(result.pointsSP[i], result.pointsSP[i + 1])
                result.pointsSP[i] = p.x; result.pointsSP[i + 1] = p.y
            }
            return result
        }
        for step in order {
            try JobDeadline.check()
            switch step.kind {
            case "run":
                let run = page.runs[step.index], p = transform.point(run.xSP, run.ySP)
                var placed = run.offset(byX: p.x - run.xSP, y: p.y - run.ySP)
                let turn = (transform.turn.rawValue + (run.quarterTurns?.rawValue ?? 0)) % 4
                placed.quarterTurns = turn == 0 ? nil : QuarterTurn(rawValue: turn)
                page.runs[step.index] = placed
                painted.append(step)
            case "path":
                var path = page.paths![step.index]
                path.segments = path.segments.map(segment)
                path.clips = path.clips.map { PagePath.Clip(evenOdd: $0.evenOdd, segments: $0.segments.map(segment)) }
                page.paths![step.index] = path
                painted.append(step)
            case "rule":
                let rule = page.rules[step.index]
                if let special = rule.pgf, case .rotation(let rotation) = special.body {
                    switch rotation.body {
                    case .begin(let turn):
                        guard saved.count < 64 else { throw EngineDiagnostic(point: rotation.source, reason: "Graphics rotation stack limit exceeded") }
                        saved.append((transform, rotation.source, nil))
                        transform = transform.followed(by: turn, about: rule.xSP, rule.ySP)
                    case .pdfSave:
                        guard saved.count < 64 else { throw EngineDiagnostic(point: rotation.source, reason: "Graphics rotation stack limit exceeded") }
                        saved.append((transform, rotation.source, (rule.xSP, rule.ySP)))
                    case .matrix(let turn):
                        guard saved.last?.pdfOrigin != nil else {
                            throw EngineDiagnostic(point: rotation.source, reason: "PDF rotation requires a saved graphics state")
                        }
                        transform = transform.followed(by: turn, about: rule.xSP, rule.ySP)
                    case .end:
                        guard let prior = saved.popLast() else { throw EngineDiagnostic(point: rotation.source, reason: "Graphics rotation restore without a saved rotation") }
                        if let origin = prior.pdfOrigin, origin.x != rule.xSP || origin.y != rule.ySP {
                            throw EngineDiagnostic(point: rotation.source, reason: "PDF graphics restore at a different position is unsupported")
                        }
                        transform = prior.transform
                    }
                } else if let id = rule.rotationAnchorID {
                    if let index = anchorIndices[id] {
                        let p = transform.point(rule.xSP, rule.ySP)
                        page.anchors[index] = PageAnchor(id: id, xSP: p.x, ySP: p.y)
                    }
                } else {
                    if rule.dviEmptySpecial != nil, !saved.isEmpty {
                        throw BarenError("An empty special inside graphics rotation is unsupported")
                    }
                    // Document-level and I/O whatsits have no painted geometry.
                    if rule.dviPaper == nil && rule.documentView == nil && rule.dviEmptySpecial == nil && rule.deferredIO == nil {
                        let corners = [(rule.xSP, rule.ySP), (rule.xSP + rule.widthSP, rule.ySP),
                                       (rule.xSP, rule.ySP + rule.heightSP), (rule.xSP + rule.widthSP, rule.ySP + rule.heightSP)]
                            .map { transform.point($0.0, $0.1) }
                        let x = corners.map(\.x).min()!, y = corners.map(\.y).min()!
                        rules[ruleIndices[step.index]] = PageRule(xSP: x, ySP: y,
                            widthSP: corners.map(\.x).max()! - x, heightSP: corners.map(\.y).max()! - y, fillRGB: rule.fillRGB, fillRGBComponents: rule.fillRGBComponents)
                    }
                    painted.append(PaintStep(kind: "rule", index: ruleIndices[step.index]))
                }
            default: painted.append(step)
            }
        }
        guard saved.isEmpty else {
            throw EngineDiagnostic(point: saved.last!.source, reason: "Unclosed graphics rotation at page boundary")
        }
        page.rules = rules
        page.paintOrder = page.anchorOnlyPaintOrder ? nil : painted
        page.anchorOnlyPaintOrder = false
    }
}
