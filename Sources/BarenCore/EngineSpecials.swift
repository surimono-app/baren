// LaTeX-derived definitions are adapted for Baren and remain under LPPL-1.3c-or-later.
// See Notices/LaTeX-format-initialization.md for original sources, changes, and maintenance.

// Resolve only the instructions shared by ordinary, internal vertical
// and math lists. Each consumer owns its delivery and fallback policy.
enum DVIListSpecial {
    case positioned(PositionedDVISpecial)
    case page(VerticalPageSpecial)

    enum Context { case ordinary, verticalBox, math }
}

extension EngineJob {
    func specialPayload(at token: TeXToken) throws -> String {
        guard engineProfile == .pdfTeX else {
            let tokens = try expandList(argument())
            let text = try spellTokens(tokens)
            if isPackingStandardOutputLayer, engineProfile == .dvi, text.hasPrefix(DVIXMPMark.prefix + "(") {
                guard let raw = String(validating: try driverStringBytes(tokens), as: UTF8.self) else {
                    throw fail("Expected UTF-8 dvips metadata", at: token.point)
                }
                return raw
            }
            return text
        }
        // pdfTeX still creates a whatsit (which affects box layout), but
        // there is no driver operation to perform for a truly empty list.
        guard try expandList(generalText()).isEmpty else {
            throw fail("DVI specials are unsupported in the pdftex profile", at: token.point)
        }
        return ""
    }

    func listSpecial(_ payload: String, in context: DVIListSpecial.Context,
                     at source: SourcePoint) throws -> DVIListSpecial? {
        let marker: PositionedDVISpecial
        if payload.isEmpty {
            marker = .empty
        } else if acceptsHDvipsPositions, let value = try DVIHyperrefSpecial.parse(payload, at: source) {
            marker = .hyperref(value)
        } else {
            return try pageSpecial(payload, at: source).map(DVIListSpecial.page)
        }
        if isPackingRunningHead || (context == .ordinary && inMathMode) {
            let what: String
            switch marker {
            case .empty: what = "An empty special"
            case .hyperref: what = "A hyperref position"
            }
            let place = context == .ordinary ? "this mode" : "a running head"
            throw fail(what + " in " + place + " is unsupported", at: source)
        }
        return .positioned(marker)
    }

    private func pageSpecial(_ payload: String, at source: SourcePoint) throws -> VerticalPageSpecial? {
        if let paper = try dviPaperSpecial(payload, at: source) {
            guard !isPackingRunningHead else {
                throw fail("A papersize special inside a running head is unsupported", at: source)
            }
            guard engineProfile.usesPDFTeXPrimitives else {
                throw fail("Direct papersize special requires the latex or pdflatex profile", at: source)
            }
            return .paper(paper)
        }
        if let view = try DocumentViewSpecial.parse(payload, at: source)
            ?? DocumentViewSpecial.parseCatalogPut(payload, at: source) {
            return .view(view)
        }
        return nil
    }

    func readMathSpecial(_ token: TeXToken) throws -> DeferredMathOperation {
        let payload = try specialPayload(at: token)
        if engineProfile != .pdfTeX, let color = try driverColorSpecial(payload, at: token.point) {
            switch color {
            case .push, .pushRGB, .pop: return .color(color)
            default: throw fail("Only scoped colors are supported in math", at: token.point)
            }
        }
        switch try listSpecial(payload, in: .math, at: token.point) {
        case .positioned(.empty): return .emptySpecial
        case .positioned(.hyperref(let marker)): return .hyperref(marker)
        case .page(.paper(let paper)): return .paper(paper)
        case .page(.view(let view)): return .view(view)
        case nil: throw fail("Unsupported math special: " + String(payload.prefix(160)), at: token.point)
        }
    }

    func executeSpecial(_ token: TeXToken) throws {
        let payload = try specialPayload(at: token)
        if isPackingHyperrefPageAnchor && engineProfile != .pdfTeX {
            if let ink = try driverColorSpecial(payload, at: token.point) {
                emit(.colorSpecial(ink, token.point))
            } else if let marker = try DVIHyperrefSpecial.parse(payload, at: token.point) {
                emit(.hyperrefSpecial(marker))
            } else {
                throw fail("Unsupported special in hdvips page anchor", at: token.point)
            }
            return
        }
        if isPackingStandardOutputLayer {
            if engineProfile != .pdfTeX, let color = try driverColorSpecial(payload, at: token.point) {
                switch color {
                case .push, .pushRGB, .pop:
                    emit(.colorSpecial(color, token.point))
                    return
                default:
                    throw fail("Only scoped colors are supported in a standard shipout layer", at: token.point)
                }
            }
            if engineProfile == .dvi, let mark = try DVIXMPMark.parse(payload, at: token.point) {
                emit(.documentViewSpecial(DocumentViewSpecial(operation: .xmp(mark), source: token.point), token.point))
                return
            }
            guard let declaration = try PGFSpecial.layerDeclaration(payload, at: token.point) else {
                throw fail("Painted or observable material in a standard shipout layer is unsupported")
            }
            // A declaration in a discarded box or an unplaced leader
            // must never become a document prolog. The layer adapter
            // records only nodes that reach its final packed list.
            emit(.pgfSpecial(declaration, token.point))
            return
        }
        switch try listSpecial(payload, in: .ordinary, at: token.point) {
        case .positioned(let marker):
            if try !queueExplicitOutputNode(.positionedSpecial(marker, token.point), at: token.point) {
                emit(.positionedSpecial(marker, token.point))
            }
        case .page(let value):
            // A declaration alone does not start a custom page. Leave
            // it on the outer list until a box chooses an output path.
            // A live explicit page already owns its vertical material.
            if try !explicitOutput.hasPending || !queueExplicitOutputNode(.pageSpecial(value), at: token.point) {
                emit(value.event)
            }
        case nil:
            try executeDrawingSpecial(payload, at: token.point)
        }
    }

    private func executeDrawingSpecial(_ payload: String, at source: SourcePoint) throws {
        if let instruction = try driverColorSpecial(payload, at: source) {
            emit(.colorSpecial(instruction, source))
        } else if payload.hasPrefix("PSfile=") {
            emit(.pgfSpecial(try epsSpecial(payload, at: source), source))
        } else if let instruction = try PGFSpecial.parse(payload, at: source) {
            if case .pageTransform(let operation) = instruction.body, !allowsGraphicsTransform(operation) {
                let kind = operation.body.isScale ? "scale" : "rotation"
                throw fail("Graphics \(kind) special requires the latex DVI profile", at: source)
            }
            emit(.pgfSpecial(instruction, source))
        } else {
            throw fail("Unsupported DVI special: " + String(payload.prefix(160)))
        }
    }
}
