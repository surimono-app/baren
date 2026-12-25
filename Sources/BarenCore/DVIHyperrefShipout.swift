/// Track the state of the *emitted* DVI stream. The same writer is used at
/// compilation and at re-export. Horizontal character motion cannot be
/// reconstructed from rounded anchor coordinates after the fact.
final class DVIHyperrefShipout {
    var motion = Dvips600Motion()
    let hasPackagePrefix: Bool
    private let namedA4: Bool
    private var geometry: Dvips600PageGeometry?
    private var page = 0
    private var state = HyperrefPositionState()
    private var table = HyperrefDestinationTable()
    private var navigation = HDvipsNavigationState()
    private var annotations: [DVIHyperrefLink] = []
    private var references: [(Int, HyperrefDestinationName, SourcePoint)] = []
    var links: [DVIHyperrefLink]? { annotations.isEmpty ? nil : annotations }
    private let anchors: Set<[UInt8]>
    private var byteCount = 0

    init?(_ document: PageDocument) throws {
        var prologs = 0, packageCount = 0, distillers = 0
        var prefixScale: Int64?
        var first: DVIHyperrefSpecial?
        for page in document.pages {
            var pagePrefix: DVIHyperrefSpecial?
            for rule in page.rules {
                guard let special = rule.dviHyperref else { continue }
                first = first ?? special
                if special.isPagePrefix {
                    let scale: Int64
                    if let offset = special.pageOffset {
                        try offset.check(x: rule.xSP, y: rule.ySP)
                        scale = offset.percent
                    } else {
                        let inch = PageCoordinateOrigin.physicalOneInchSP
                        let origin = rule.xSP
                        guard origin == rule.ySP, origin > 0, origin <= 2 * inch else {
                            throw BarenError("Invalid hdvips declaration origin")
                        }
                        scale = (origin * 100 + inch / 2) / inch
                        guard scale >= 80, (inch * scale + 50) / 100 == origin else {
                            throw BarenError("Invalid hdvips declaration scale")
                        }
                    }
                    guard scale == (prefixScale ?? scale),
                          pagePrefix == nil || pagePrefix?.pageOffset == special.pageOffset else {
                        throw BarenError("Inconsistent hdvips declaration origin")
                    }
                    pagePrefix = special
                    prefixScale = scale
                } else if special.pageOffset != nil {
                    throw BarenError("Unexpected hdvips shipout offset")
                }
                switch special.kind {
                case .prolog: prologs += 1
                case .packageProlog: prologs += 1; packageCount += 1
                case .distiller: distillers += 1
                default: break
                }
            }
        }
        guard let first else {
            if document.dviHyperrefDefaultA4 != nil || document.dviHyperrefDestinations != nil ||
                document.dviHyperrefLinks != nil {
                throw BarenError("Hyperref metadata without shipped position instructions")
            }
            return nil
        }
        hasPackagePrefix = packageCount != 0
        guard packageCount <= 1, distillers == (hasPackagePrefix ? document.pages.count : 0) else {
            throw BarenError("Incomplete hdvips package shipout declarations")
        }
        guard prologs > 0 else {
            let operation: String
            switch first.kind {
            case .start: operation = "H.S"
            case .anchor: operation = "H.A"
            case .line: operation = "H.L"
            case .rectangle: operation = "H.R"
            case .border: operation = "HyperBorder"
            case .destination: operation = "DEST"
            case .annotation: operation = "ANN"
            case .outline: operation = "OUT"
            case .pageLabels: operation = "PageLabels"
            case .prolog, .packageProlog, .distiller: operation = "hdvips"
            }
            throw EngineDiagnostic(point: first.source, reason: operation + " requires a shipped hdvips prolog")
        }
        guard prologs <= 1024 else {
            throw EngineDiagnostic(point: first.source, reason: "Hyperref prolog limit exceeded")
        }
        namedA4 = document.dviHyperrefDefaultA4 == true
        anchors = Set(document.pages.flatMap { $0.anchors.map { Array($0.id.utf8) } })
    }

    func begin(_ number: Int, paper: DVIPaperEncoding) throws -> String {
        motion = Dvips600Motion()
        page = number
        if namedA4 {
            let expected = EngineJob.pdfTeXFormatPaper
            guard paper.width.physicalSP == expected.width, paper.height.physicalSP == expected.height else {
                throw BarenError("Inconsistent hyperref A4 default")
            }
        }
        geometry = try Dvips600PageGeometry(paper: paper, namedA4: namedA4)
        return namedA4 ? "papersize=210mm,297mm" : paper.payload
    }

    func emit(_ node: DVIHyperrefSpecial) throws -> String {
        do {
            guard let geometry else { throw BarenError("Hyperref position outside shipout") }
            if node.kind == .annotation || node.annotation != nil {
                guard node.kind == .annotation, let annotation = node.annotation, node.nameHex == nil,
                      node.operand == nil, node.pageOffset == nil, node.documentInfo == nil,
                      node.outline == nil, node.pageLabels == nil, annotations.count < 65_535 else {
                    throw BarenError("Invalid or excessive hdvips annotations")
                }
                let name = try annotation.checkedDestination()
                let link = try DVIHyperrefLink(annotation, state: state, geometry: geometry, page: page)
                annotations.append(link)
                if let name { references.append((annotations.count - 1, name, node.source)) }
                return try budget(annotation.payload())
            }
            if let payload = try navigation.emit(node) { return try budget(payload) }
            let command = try node.command()
            if let command {
                let point = try motion.currentPoint(on: geometry)
                if let dest = try state.apply(command, currentPoint: point,
                                              paperHeightBP: geometry.paperHeightBP, page: page),
                   case .destination(let name) = command {
                    guard !anchors.contains(name.bytes) else {
                        throw BarenError("A hyperref destination collides with a page anchor")
                    }
                    try table.record(name, destination: dest)
                }
            }
            let encoded = node.kind == .distiller ? DVIHyperrefSpecial.distiller : DVIHyperrefSpecial.payload(command)
            return try budget(encoded)
        } catch where !JobDeadline.isInterruption(error) {
            throw EngineDiagnostic(point: node.source, reason: String(describing: error))
        }
    }

    private func budget(_ encoded: String) throws -> String {
        byteCount += encoded.utf8.count
        guard byteCount <= 16 * 1024 * 1024 else { throw BarenError("Hyperref position byte limit exceeded") }
        return encoded
    }

    func finish() throws {
        try navigation.finish(pages: page, destinations: table)
        // Only the package route has a checked prolog and a declaration
        // for each physical page. Preserve its literal /Dest, even for
        // an author's broken hyperlink. Standalone specials, geometry
        // and outlines retain their strict checks.
        for (index, name, point) in references where table.values[name] == nil {
            guard hasPackagePrefix else {
                throw EngineDiagnostic(point: point, reason: "Missing hdvips link destination")
            }
            annotations[index].unresolved = true
        }
    }

    var destinations: [DVIHyperrefDestination] {
        table.values.sorted { $0.key.bytes.lexicographicallyPrecedes($1.key.bytes) }.map { name, target in
            DVIHyperrefDestination(nameHex: name.hex, page: target.page,
                xBP: DocumentView.decimal(target.xBP, roundTrip: true),
                yBP: DocumentView.decimal(target.yBP, roundTrip: true))
        }
    }
}
