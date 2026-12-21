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
        case imageMatrix(PDFRasterMatrix)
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
        let imageMatrix: PDFRasterMatrix?
        var imagesBeforeMatrix: Int? = nil
    }

    static func resolve(_ pages: inout [BarenPage], imagePaths: [Int: Set<Int>]) throws {
        var carry: PDFLinkContinuation?
        for index in pages.indices {
            let incoming = pages[index].edgeLink(incoming: true, role: .header)
                ?? pages[index].edgeLink(incoming: true, role: .picture)
            if let link = carry ?? incoming, carry !== incoming {
                throw EngineDiagnostic(point: link.source, reason: "Separated PDF link continuation across physical pages")
            }
            guard pages[index].anchorOnlyPaintOrder
                || pages[index].rules.contains(where: { $0.pgf?.isPagePlacement == true || $0.rotationAnchorID != nil || $0.pdfLink != nil }) else { continue }
            let outgoing = index + 1 < pages.count
                ? pages[index].edgeLink(incoming: false, role: .footer) : nil
            try resolve(&pages[index], imagePaths: imagePaths[index] ?? [], incoming: incoming, outgoing: outgoing)
            carry = outgoing
        }
    }

    // The accepted EPS vocabulary paints rectangles and rectangular crops.
    // Detect singular or sub-sp dimensions after the final page projection.
    private static func validateImageRectangle(_ segments: [PagePath.Segment]) throws {
        guard segments.map(\.kind) == [.move, .line, .line, .line, .close] else {
            throw BarenError("Unsupported EPS path under an image matrix")
        }
        let p = segments[0].pointsSP, q = segments[1].pointsSP, r = segments[3].pointsSP
        guard (q[0] - p[0]) * (r[1] - p[1]) != (q[1] - p[1]) * (r[0] - p[0]) else {
            throw BarenError("Collapsed EPS image under an image matrix")
        }
    }

    private static func resolve(_ page: inout BarenPage, imagePaths: Set<Int>,
                                incoming: PDFLinkContinuation?, outgoing: PDFLinkContinuation?) throws {
        guard let order = page.paintOrder else {
            guard !page.rules.contains(where: { $0.pgf?.isPagePlacement == true || $0.pdfLink != nil }) else {
                throw BarenError("Rotation nodes require a physical paint order")
            }
            // Unrotated anchors need no painting order. Their carriers stayed
            // with boxes until final placement and can now be discarded.
            page.rules.removeAll { $0.rotationAnchorID != nil }
            page.anchorOnlyPaintOrder = false
            return
        }
        // The segment function depends on both transforms. Reset its
        // one-entry projection even on restore, not only on concatenate.
        var projection = PagePath.ClipProjection()
        var transform = PageGraphicsTransform() {
            didSet { projection = PagePath.ClipProjection() }
        }
        var images: [PageImage] = []
        var imagePaintCount = 0
        var imageMatrix: PDFRasterMatrix? = nil {
            didSet { projection = PagePath.ClipProjection() }
        }
        var saved: [Saved] = []
        var rules: [PageRule] = [], painted: [PaintStep] = []
        var ruleIndices: [Int] = []
        for rule in page.rules {
            ruleIndices.append(rules.count)
            if rule.pgf?.isPagePlacement != true && rule.rotationAnchorID == nil && rule.pdfLink == nil { rules.append(rule) }
        }
        var links = PDFLinkShipout(continuation: incoming)
        var anchorIndices: [String: Int] = [:]
        for (index, anchor) in page.anchors.enumerated() {
            guard anchorIndices.updateValue(index, forKey: anchor.id) == nil else { throw BarenError("Duplicate rotation destination anchor: " + anchor.id) }
        }
        func segment(_ value: PagePath.Segment) throws -> PagePath.Segment {
            var result = value
            for i in stride(from: 0, to: result.pointsSP.count, by: 2) {
                if let matrix = imageMatrix {
                    let p = try transform.imagePoint(matrix.point(Double(result.pointsSP[i]), Double(result.pointsSP[i + 1])))
                    result.pointsSP[i] = p.xSP; result.pointsSP[i + 1] = p.ySP
                } else {
                    let p = try transform.point(result.pointsSP[i], result.pointsSP[i + 1])
                    result.pointsSP[i] = p.x; result.pointsSP[i + 1] = p.y
                }
            }
            return result
        }
        for step in order {
            try JobDeadline.check()
            // A box inserted after line breaking may itself need another
            // rectangle. Never skip it between a pair of continued edges.
            if let open = links.continuation, step.kind != "rule" || page.rules[step.index].pdfLink == nil {
                throw EngineDiagnostic(point: open.source, reason: "Intervening material in a PDF link continuation")
            }
            let vectorImage = step.kind == "path" && imagePaths.contains(step.index)
            if imageMatrix != nil, !vectorImage,
               step.kind != "rule" || page.rules[step.index].pgf?.isPagePlacement != true {
                let reason = "Only images may be painted under an image matrix"
                if let origin = saved.last(where: { $0.imagesBeforeMatrix != nil }) {
                    throw EngineDiagnostic(point: origin.source, reason: reason)
                }
                throw BarenError(reason)
            }
            switch step.kind {
            case "run":
                page.runs[step.index] = try transform.glyph(page.runs[step.index])
                painted.append(step)
            case "path":
                guard page.paths?.indices.contains(step.index) == true, var path = page.paths?[step.index] else {
                    throw BarenError("Missing graphics path during page placement")
                }
                path.segments = try path.segments.map(segment)
                path.clips = try projection.map(path.clips, segment)
                if let matrix = imageMatrix {
                    try validateImageRectangle(path.segments)
                    for clip in path.clips { try validateImageRectangle(clip.segments) }
                    switch path.style {
                    case .fill, .evenOdd: break
                    case .stroke:
                        guard path.dashSP.isEmpty else { throw BarenError("Dashed EPS image stroke under an image matrix") }
                        path.widthSP = try matrix.strokeWidth(path.widthSP, outer: transform)
                    }
                } else { path.widthSP = try transform.length(path.widthSP) }
                if vectorImage { imagePaintCount += 1 }
                path.dashSP = try path.dashSP.map(transform.length)
                path.dashPhaseSP = try transform.displacement(path.dashPhaseSP)
                page.paths?[step.index] = path
                painted.append(step)
            case "rule":
                let rule = page.rules[step.index]
                if let special = rule.pgf, case .pdfImage(let box) = special.body {
                    let image = try box.placed(x: rule.xSP, y: rule.ySP, transform: transform, inner: imageMatrix)
                    painted.append(PaintStep(kind: "image", index: images.count))
                    images.append(image)
                    imagePaintCount += 1
                } else if let special = rule.pgf, case .pageTransform(let operation) = special.body {
                    let here = (x: rule.xSP, y: rule.ySP)
                    func save(origin: (x: Int64, y: Int64)? = nil, scale: GraphicsScale? = nil) throws {
                        guard saved.count < 64 else {
                            let kind = scale == nil ? "rotation" : "scale"
                            throw EngineDiagnostic(point: operation.source, reason: "Graphics \(kind) stack limit exceeded")
                        }
                        saved.append(Saved(transform: transform, source: operation.source, origin: origin, scale: scale,
                                           imageMatrix: imageMatrix))
                    }
                    if imageMatrix != nil {
                        switch operation.body {
                        case .begin, .beginScale, .endScale:
                            throw EngineDiagnostic(point: operation.source, reason: "Mixed PDF and DVI image transforms")
                        default: break
                        }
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
                    case .imageMatrix(let matrix):
                        guard saved.last?.origin != nil, saved.last?.scale == nil else {
                            throw EngineDiagnostic(point: operation.source, reason: "PDF image matrix requires a saved graphics state")
                        }
                        imageMatrix = try (imageMatrix ?? .identity).followed(by: matrix, about: here.x, here.y)
                        saved[saved.count - 1].imagesBeforeMatrix = imagePaintCount
                    case .scaleMatrix(let scale):
                        guard saved.last?.origin != nil, saved.last?.scale == nil else {
                            throw EngineDiagnostic(point: operation.source, reason: "PDF scale requires a saved graphics state")
                        }
                        if let active = imageMatrix {
                            imageMatrix = try active.followed(by: .scale(scale), about: here.x, here.y)
                        } else { transform = try transform.followed(by: scale, about: here.x, here.y) }
                    case .matrix(let turn):
                        guard saved.last?.origin != nil, saved.last?.scale == nil else {
                            throw EngineDiagnostic(point: operation.source, reason: "PDF rotation requires a saved graphics state")
                        }
                        if let active = imageMatrix {
                            imageMatrix = try active.followed(by: .rotate(turn), about: here.x, here.y)
                        } else { transform = try transform.followed(by: turn, about: here.x, here.y) }
                    case .end:
                        guard let prior = saved.popLast(), prior.scale == nil else {
                            throw EngineDiagnostic(point: operation.source, reason: "Graphics rotation restore without a saved rotation")
                        }
                        if let origin = prior.origin, here != origin {
                            throw EngineDiagnostic(point: operation.source, reason: "PDF graphics restore at a different position is unsupported")
                        }
                        if let count = prior.imagesBeforeMatrix, count == imagePaintCount {
                            throw EngineDiagnostic(point: prior.source, reason: "Expected a PDF image under the image matrix")
                        }
                        transform = prior.transform
                        imageMatrix = prior.imageMatrix
                    }
                } else if let marker = rule.pdfLink {
                    guard saved.isEmpty else {
                        throw EngineDiagnostic(point: marker.boundary.source, reason: "PDF link in a graphics transform is unsupported")
                    }
                    try links.consume(marker.boundary, atX: rule.xSP, y: rule.ySP, margin: page.pdfLinkMargin)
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
                        rules[ruleIndices[step.index]] = try transform.rule(rule)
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
        page.pdfLinks = try links.finish(continuing: outgoing)
        page.rules = rules
        page.images = images.isEmpty ? nil : images
        page.paintOrder = page.anchorOnlyPaintOrder && images.isEmpty ? nil : painted
        page.anchorOnlyPaintOrder = false
    }
}
