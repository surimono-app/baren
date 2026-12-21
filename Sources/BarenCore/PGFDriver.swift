/// An already painted driver path in page coordinates. SVG receives only
/// typed path commands and numeric attributes, never a PostScript program.
public struct PagePath: Codable, Sendable, Equatable {
    public enum Style: String, Codable, Sendable { case stroke, fill, evenOdd }
    public struct Segment: Codable, Sendable, Equatable {
        public enum Kind: String, Codable, Sendable { case move, line, curve, close }
        public let kind: Kind
        public var pointsSP: [Int64]
        func mapDimensions(_ f: (Int64) -> Int64) -> Self { Self(kind: kind, pointsSP: pointsSP.map(f)) }
    }
    public struct Clip: Codable, Sendable, Equatable {
        public let evenOdd: Bool
        public var segments: [Segment]
    }
    public let style: Style
    public var segments: [Segment]
    public let rgb: Int?
    public var rgbComponents: RGBComponents? = nil
    public var widthSP: Int64
    public let lineCap, lineJoin: Int
    public let miterLimit: Double
    public var dashSP: [Int64]
    public var dashPhaseSP: Int64
    public var clips: [Clip]
    /// Non-opaque paint in the normal PDF blend mode. The implicit
    /// opaque default keeps existing page data unchanged.
    public var opacity: Double? = nil
    /// ISO 32000-1 §11.7.4.4. A translucent stroke painted by B/B*
    /// replaces the fill underneath it, unlike a separate f followed by S.
    public struct KnockoutFill: Codable, Sendable, Equatable {
        public let evenOdd: Bool
        public let rgb: Int?
        public let rgbComponents: RGBComponents?
        public let opacity: Double?
    }
    public var knockoutFill: KnockoutFill? = nil

    // Paths in a figure often share the same clipping stack. Retain just
    // the last nonempty stack and its full projection for one coordinate
    // system. The arrays have value semantics, including the point lists.
    struct ClipProjection {
        private var source: [Clip] = []
        private var projected: [Clip] = []

        mutating func map(_ clips: [Clip], _ segment: (Segment) throws -> Segment) rethrows -> [Clip] {
            if clips.isEmpty { return [] }
            if clips == source { return projected }
            let result = try clips.map { Clip(evenOdd: $0.evenOdd, segments: try $0.segments.map(segment)) }
            source = clips
            projected = result
            return result
        }
    }

    func mapDimensions(_ f: (Int64) -> Int64) -> Self {
        var projection = ClipProjection()
        return mapDimensions(f, projection: &projection)
    }

    func mapDimensions(_ f: (Int64) -> Int64, projection: inout ClipProjection) -> Self {
        var result = self
        result.segments = segments.map { $0.mapDimensions(f) }
        result.widthSP = f(widthSP)
        result.dashSP = dashSP.map(f)
        result.dashPhaseSP = f(dashPhaseSP)
        result.clips = projection.map(clips) { $0.mapDimensions(f) }
        return result
    }
}

struct PGFDriver {
    static let spPerBP = 72.27 / 72 * 65536
    private struct Transform {
        var a = 1.0, b = 0.0, c = 0.0, d = 1.0, x = 0.0, y = 0.0
        var quarterTurn: QuarterTurn? {
            // PDF and PostScript use an upward y axis. PageGraphicsTransform
            // applies the matching rotation on the page's downward y axis.
            // Never approximate a near-turn, scale, reflection or shear.
            switch (a, b, c, d) {
            case (1, 0, 0, 1): return .zero
            case (0, 1, -1, 0): return .left
            case (-1, 0, 0, -1): return .half
            case (0, -1, 1, 0): return .right
            default: return nil
            }
        }
        var glyphMatrix: GlyphMatrix? {
            guard a == d, b == -c else { return nil }
            let matrix = GlyphMatrix(x: a, y: -b)
            return matrix.valid ? matrix : nil
        }
        func concat(_ m: [Double]) -> Self {
            Self(a: a*m[0]+c*m[1], b: b*m[0]+d*m[1],
                 c: a*m[2]+c*m[3], d: b*m[2]+d*m[3],
                 x: a*m[4]+c*m[5]+x, y: b*m[4]+d*m[5]+y)
        }
    }

    private struct Graphics {
        var transform = Transform()
        var path: [PagePath.Segment] = []
        var clips: [PagePath.Clip] = []
        var rgb: RGBComponents?, strokeColor: RGBComponents?, fillColor: RGBComponents?
        var strokeOpacity: Double?, fillOpacity: Double?
        var width = 1.0, miterLimit = 10.0, dashPhase = 0.0
        var dash: [Double] = []
        var cap = 0, join = 0
        var textBoxPainted = false
        var fillHatch: Int?
        var pdfHatch: Int?
    }
    private var objects: [Int: [PGFCommand]] = [:]
    private var state = Graphics()
    private var saved: [(isGSave: Bool, state: Graphics)] = []
    private var origin: (x: Int64, y: Int64)?
    private var section = false, picture = false
    private var pendingCallback: [PGFCommand]?
    private enum TextBoxStage { case needsSectionEnd, text, needsRestore }
    private var textBoxStage: TextBoxStage?
    private var textBoxSavedDepth: Int?
    private struct SuspendedPicture {
        let origin: (x: Int64, y: Int64)
        let state: Graphics
        let saved: [(isGSave: Bool, state: Graphics)]
        let textBoxSavedDepth: Int
    }
    private var suspendedPictures: [SuspendedPicture] = []
    private var nestedInitialState: Graphics?
    private var pdfStack: [(x: Int64, y: Int64, state: Graphics)] = []
    private var pdfClipPending = false
    private var entryInk: RGBComponents?
    private var source = SourcePoint(file: "", line: 0, column: 0)
    private var work = 0
    // A plot is compact until placement. Repeated copies of a TeX box
    // still pay both the decode and geometry costs on every page.
    private var plotBudget = GnuplotEPS.PlacementBudget()
    private var paintingPlot = false
    private var pendingHatches: [Int: HatchReference] = [:]

    // dvips scans all shipped prologs before rendering the first page. In
    // particular a definition in a discarded TeX box never enters the table.
    /// Keep image provenance for the following placement pass only. Other
    /// paths must never gain access to an image-only transformation.
    static func resolve(_ pages: inout [BarenPage]) throws -> [Int: Set<Int>] {
        var driver = PGFDriver()
        guard pages.contains(where: { $0.rules.contains { $0.pgf != nil } }) else { return [:] }
        for page in pages {
            for item in page.paintOrder ?? [] where item.kind == "rule" {
                if let special = page.rules[item.index].pgf, case let .object(id, commands) = special.body {
                    driver.source = special.source
                    try driver.charge(commands.count + 1)
                    guard driver.objects.count < 4096 || driver.objects[id] != nil else { throw driver.error("PGF object limit exceeded") }
                    driver.objects[id] = commands
                }
            }
        }
        var indices: [Int: Set<Int>] = [:]
        for index in pages.indices {
            var images: Set<Int> = []
            try driver.paint(&pages[index], imagePaths: &images)
            if !images.isEmpty { indices[index] = images }
        }
        return indices
    }

    private func error(_ text: String) -> EngineDiagnostic { EngineDiagnostic(point: source, reason: text) }
    private mutating func charge(_ amount: Int) throws {
        if paintingPlot {
            guard plotBudget.charge(amount) else { throw error("Gnuplot drawing work limit exceeded") }
            return
        }
        work += amount
        guard work <= 500_000 else { throw error("PGF drawing work limit exceeded") }
        try JobDeadline.check()
    }
    private mutating func paint(_ page: inout BarenPage, imagePaths: inout Set<Int>) throws {
        // PDF q/Q save the physical ink independently of pdfTeX's logical
        // colour stack. Changes to stack 0 can outlive the saved PDF state.
        var savedPDFInk: [RGBComponents?] = []
        guard page.rules.contains(where: { $0.pgf != nil }), let order = page.paintOrder else { return }
        var rules: [PageRule] = [], paths: [PagePath] = [], painted: [PaintStep] = []
        // Ordinary rules retain their array order even if the paint sequence
        // differs (for example a radical or a running head).
        var ruleIndices: [Int] = []
        for rule in page.rules {
            ruleIndices.append(rules.count)
            if rule.pgf == nil || rule.pgf?.isPagePlacement == true { rules.append(rule) }
        }
        for step in order {
            if !picture, !suspendedPictures.isEmpty, step.kind != "rule" {
                throw error("DVI paint or color during an incomplete nested PGF picture")
            }
            if step.kind == "pgfPageInk" {
                entryInk = step.ink ?? (step.index >= 0 ? RGBComponents(packed: step.index) : nil)
                continue
            }
            if step.kind == "pgfRawBlack" || step.kind == "pgfRawRGB" {
                let color = step.ink ?? RGBComponents(packed: step.kind == "pgfRawBlack" ? 0 : step.index)
                if picture, textBoxStage == .text {
                    state.rgb = color
                } else if !section, !picture {
                    entryInk = color
                } else {
                    throw error("Raw PostScript color inside an active PGF section is unsupported")
                }
                continue
            }
            if step.kind == "pgfInk" {
                let color = step.ink ?? (step.index >= 0 ? RGBComponents(packed: step.index) : nil)
                if !pdfStack.isEmpty {
                    guard state.path.isEmpty else { throw error("PDF ink inside a path is unsupported") }
                    state.strokeColor = color
                    state.fillColor = color
                    state.pdfHatch = nil
                } else if picture { state.rgb = color }
                else { entryInk = color }
                continue
            }
            if step.kind == "run" {
                if picture || !pdfStack.isEmpty {
                    guard state.pdfHatch == nil else { throw error("PDF hatch on text is unsupported") }
                    guard page.runs[step.index].link == nil else {
                        throw error("Links inside a PGF text box are unsupported")
                    }
                    let run = page.runs[step.index]
                    if let matrix = state.transform.glyphMatrix {
                        let pivot = try textOrigin()
                        page.runs[step.index] = try matrix.place(run, about: pivot,
                            translation: (state.transform.x, -state.transform.y))
                    } else {
                        page.runs[step.index] = try textBoxTransform().glyph(run)
                    }
                    page.runs[step.index].setInk(pdfStack.isEmpty ? state.rgb : state.fillColor)
                    if textBoxStage == .text { state.textBoxPainted = true }
                } else { page.runs[step.index].setInk(entryInk) }
                painted.append(step)
                continue
            }
            guard step.kind == "rule" else { painted.append(step); continue }
            let marker = page.rules[step.index]
            if !pdfStack.isEmpty, let special = marker.pgf {
                guard case .pdfLiteral = special.body else {
                    throw EngineDiagnostic(point: special.source, reason: "Mixed graphics inside a PDF drawing")
                }
            }
            if let special = marker.pgf, case .pageTransform(let node) = special.body, section || picture {
                let kind = node.body.isScale ? "scale" : "rotation"
                throw EngineDiagnostic(point: special.source, reason: "Graphics \(kind) inside an active PGF section is unsupported")
            }
            if let special = marker.pgf, case .pageTransform(let node) = special.body {
                switch node.body {
                case .pdfSave:
                    guard savedPDFInk.count < 64 else {
                        throw EngineDiagnostic(point: node.source, reason: "Graphics rotation stack limit exceeded")
                    }
                    savedPDFInk.append(entryInk)
                case .end where !savedPDFInk.isEmpty:
                    entryInk = savedPDFInk.removeLast()
                default: break // The transform pass validates pairing and origins.
                }
            }
            if let special = marker.pgf, case .pdfImage = special.body,
               section || picture || !suspendedPictures.isEmpty {
                throw EngineDiagnostic(point: special.source, reason: "PDF image in a PGF picture is unsupported")
            }
            guard let special = marker.pgf, !special.isPagePlacement else {
                guard picture || suspendedPictures.isEmpty else {
                    throw error("DVI metadata during an incomplete nested PGF picture")
                }
                if picture || !pdfStack.isEmpty {
                    guard state.pdfHatch == nil else { throw error("PDF hatch on a rule is unsupported") }
                    guard marker.rotationAnchorID == nil, marker.pdfLink == nil, marker.documentView == nil,
                          marker.dviPaper == nil, marker.positionedSpecial == nil, marker.deferredIO == nil, !marker.savesPosition else {
                        throw error("Positioned metadata inside a PGF text box is unsupported")
                    }
                    if state.transform.glyphMatrix != nil {
                        throw error("Rules inside oblique PGF text boxes are unsupported")
                    }
                    rules[ruleIndices[step.index]] = try textBoxTransform().rule(marker)
                    rules[ruleIndices[step.index]].setInk(pdfStack.isEmpty ? state.rgb : state.fillColor)
                    if textBoxStage == .text { state.textBoxPainted = true }
                } else { rules[ruleIndices[step.index]].setInk(entryInk) }
                painted.append(PaintStep(kind: "rule", index: ruleIndices[step.index]))
                continue
            }
            source = special.source
            try charge(1)
            switch special.body {
            case .pageTransform: break // Resolved after vector paths have been painted.
            case .pdfImage(let image):
                guard let commands = image.vectorPlacement else { throw error("Unexpected raster image in drawing pass") }
                let count = paths.count
                try drawPDF(commands, at: marker, paths: &paths)
                imagePaths.formUnion(count..<paths.count)
                for i in count..<paths.count { painted.append(PaintStep(kind: "path", index: i)) }
            case .setup: break
            case .hatchDeclaration: throw error("Hatch declaration outside a shipout layer")
            case .object: break
            case .resetTextColorProcedures:
                guard picture, !section, textBoxStage == .text else {
                    throw error("PGF box color reset requires a suspended text box")
                }
                // Clear both procedures in the VM saved by pgfs. Nested
                // pictures inherit the reset. Current ink and the DVI color
                // stack stay intact, and pgfr restores the saved definitions.
                state.strokeColor = nil
                state.fillColor = nil
                state.fillHatch = nil
            case .origin:
                if picture, textBoxStage == .text, !section,
                   let parentOrigin = origin, let depth = textBoxSavedDepth {
                    guard suspendedPictures.count < 64 else { throw error("PGF picture nesting limit exceeded") }
                    guard state.path.isEmpty else { throw error("Nested PGF pictures require an empty suspended path") }
                    guard state.transform.quarterTurn == .zero else {
                        throw error("Nested PGF pictures in rotated text boxes are unsupported")
                    }
                    // pgfo is legal here only because pgfs has returned to
                    // ordinary DVI coordinates. A nested @beginspecial keeps
                    // the inherited line style and cumulative translation,
                    // uses the empty suspended path, and selects black ink.
                    try charge(state.path.count + saved.count + 1)
                    suspendedPictures.append(SuspendedPicture(origin: parentOrigin, state: state,
                        saved: saved, textBoxSavedDepth: depth))
                    var initial = state
                    initial.path = []
                    initial.rgb = RGBComponents(packed: 0)
                    nestedInitialState = initial
                    saved = []
                    textBoxStage = nil
                    textBoxSavedDepth = nil
                    picture = false
                } else {
                    guard !section, !picture, nestedInitialState == nil else {
                        throw error("Unexpected PGF origin in picture")
                    }
                }
                origin = (marker.xSP, marker.ySP)
            case .begin:
                if picture, textBoxStage == .text, !section {
                    section = true
                    textBoxStage = .needsRestore
                } else {
                    guard origin != nil, !section, !picture else { throw error("PGF section without origin or already open") }
                    section = true
                }
            case .end:
                if picture, textBoxStage == .needsSectionEnd, section {
                    section = false
                    state.textBoxPainted = false
                    textBoxStage = .text
                } else {
                    guard section, !picture, nestedInitialState == nil else { throw error("Unbalanced PGF section") }
                    section = false
                    origin = nil
                    if let parent = suspendedPictures.popLast() {
                        origin = parent.origin
                        state = parent.state
                        saved = parent.saved
                        textBoxSavedDepth = parent.textBoxSavedDepth
                        textBoxStage = .text
                        picture = true
                    }
                }
            case .gnuplot(let plot, let frame):
                let count = paths.count
                try drawPlot(plot, frame: frame, at: marker, paths: &paths)
                for i in count..<paths.count { painted.append(PaintStep(kind: "path", index: i)) }
            case .pdfLiteral(let commands), .eps(let commands):
                let count = paths.count
                try drawPDF(commands, at: marker, paths: &paths)
                for i in count..<paths.count { painted.append(PaintStep(kind: "path", index: i)) }
            case .draw(let commands):
                // Text decorations can emit one ps:: color while pgfs has
                // temporarily returned to DVI text. Its saved state, including
                // this color, is restored by pgfr. Drawing still needs a section.
                if !section, picture, textBoxStage == .text, commands.count == 1,
                   case .color(let color) = commands[0] {
                    // A bare ps:: writes into dvips' stream without flushing
                    // pending DVI characters. Only accept it before any ink.
                    guard !state.textBoxPainted else {
                        throw error("PostScript color after PGF text-box material is unsupported")
                    }
                    state.rgb = color
                    continue
                }
                guard section else { throw error("PGF drawing outside a picture section") }
                let count = paths.count
                try execute(commands, paths: &paths)
                for i in count..<paths.count { painted.append(PaintStep(kind: "path", index: i)) }
            }
        }
        guard pdfStack.isEmpty else { throw error("Unclosed PDF drawing state") }
        guard !picture, !section, saved.isEmpty, pendingCallback == nil, textBoxStage == nil,
              suspendedPictures.isEmpty, nestedInitialState == nil else { throw error("Unclosed PGF picture or graphics state") }
        origin = nil
        page.rules = rules
        page.paths = paths.isEmpty ? nil : paths
        page.pendingHatches = pendingHatches
        pendingHatches = [:]
        page.paintOrder = painted
    }

    // In the supported set-origin form of pdfliteral, the outer q and Q
    // use the same TeX point. PDF q/Q do not save a path. Keep them outside
    // path construction, with separate stroke and nonstroking color.
    private mutating func drawPlot(_ plot: GnuplotEPS, frame: [PDFDrawing], at marker: PageRule,
                                   paths: inout [PagePath]) throws {
        guard pdfStack.isEmpty, plotBudget.place(plot.data.count) else {
            throw error("Nested or excessive Gnuplot placement")
        }
        let x = plot.boundingBox[0], y = plot.boundingBox[1]
        var drawing = GnuplotDrawing(profile: plot.profile, data: plot.data, corner: (x, y), at: source)
        paintingPlot = true
        defer { paintingPlot = false }
        try drawPDF(frame, at: marker, paths: &paths)
        try drawPDF([.geometry(.transform([0.05, 0, 0, 0.05, x, y]))], at: marker, paths: &paths)
        try drawPDF(drawing.decode(), at: marker, paths: &paths)
        try drawPDF([.restore], at: marker, paths: &paths)
    }

    private mutating func drawPDF(_ commands: [PDFDrawing], at marker: PageRule,
                                  paths: inout [PagePath]) throws {
        guard !picture, !section, suspendedPictures.isEmpty else {
            throw error("PDF content inside a PostScript picture is unsupported")
        }
        try charge(commands.count)
        for (index, command) in commands.enumerated() {
            if index & 1023 == 1023 { try JobDeadline.check() }
            if pdfStack.isEmpty {
                guard command == .save else { throw error("PDF drawing requires an initial q") }
                origin = (marker.xSP, marker.ySP)
                state = Graphics()
                state.fillColor = entryInk
                state.strokeColor = entryInk
            } else if origin?.x != marker.xSP || origin?.y != marker.ySP {
                // pdfTeX shifts its origin to the current position. For a
                // translated CTM this commutes with the local translation.
                // Q discards the CTM and must return to the matching q.
                let t = state.transform
                guard state.path.isEmpty, command == .restore ||
                        (t.a == 1 && t.b == 0 && t.c == 0 && t.d == 1) else {
                    throw error("Moving a transformed or unfinished PDF path is unsupported")
                }
                origin = (marker.xSP, marker.ySP)
            }
            if pdfClipPending, command != .geometry(.newPath) {
                throw error("Expected n after a PDF clipping path")
            }
            switch command {
            case .geometry(.move), .geometry(.line), .geometry(.curve), .geometry(.closePath),
                 .geometry(.rectangle), .geometry(.newPath):
                guard textBoxStage == nil else {
                    throw error("PGF text-box protocol requires section end, section begin and pgfr")
                }
                if case .geometry(let op) = command { try appendGeometry(op) }
                pdfClipPending = false
                continue
            case .paint, .clip: break
            default:
                guard state.path.isEmpty else { throw error("Unexpected operator inside a PDF path") }
            }
            switch command {
            case .save:
                guard pdfStack.count < 64 else { throw error("PDF drawing state limit exceeded") }
                pdfStack.append((marker.xSP, marker.ySP, state))
            case .restore:
                guard let prior = pdfStack.popLast(), prior.x == marker.xSP, prior.y == marker.ySP else {
                    throw error("PDF drawing must return to its saved origin")
                }
                state = prior.state
                if pdfStack.isEmpty { origin = nil }
            case .clip(let evenOdd):
                guard !state.path.isEmpty else { throw error("Empty PDF clipping path") }
                try execute([.clip(evenOdd)], paths: &paths)
                pdfClipPending = true
            case let .color(ink, stroke):
                if stroke { state.strokeColor = ink }
                else { state.fillColor = ink; state.pdfHatch = nil }
            case let .opacity(value, stroke):
                guard value.isFinite, (0...1).contains(value) else { throw error("Invalid PDF paint opacity") }
                let amount = value == 1 ? nil : value
                if stroke { state.strokeOpacity = amount }
                else { state.fillOpacity = amount }
            case let .hatch(id, ink):
                state.fillColor = ink
                state.pdfHatch = id
            case .geometry(let op):
                // Line style and matrix commands still run the PGF state
                // machine. Only path construction was dispatched above.
                try execute([op], paths: &paths)
            case let .paint(style, thenStroke):
                // PGF can emit a final S after the marks have already been
                // filled and stroked with B. There is no geometry left to
                // stroke. The command was charged and the clip, stack and
                // origin checks above still apply. Never replay the last path.
                if style == .stroke && !thenStroke && state.path.isEmpty { continue }
                guard !state.path.isEmpty else { throw error("Empty PDF drawing path") }
                let knockout = style != .stroke && thenStroke && state.strokeOpacity != nil
                if knockout && state.pdfHatch != nil { throw error("Transparent PDF hatching is unsupported") }
                if style != .stroke && !knockout {
                    state.rgb = state.fillColor
                    if state.pdfHatch != nil, state.fillOpacity != nil {
                        throw error("Transparent PDF hatching is unsupported")
                    }
                    paths.append(try paintedPath(style))
                    if let id = state.pdfHatch { pendingHatches[paths.count - 1] = .pdf(id) }
                }
                if style == .stroke || thenStroke {
                    state.rgb = state.strokeColor
                    var path = try paintedPath(.stroke)
                    if knockout {
                        // A common opacity after painting the opaque outline
                        // works exactly when the fill is no more opaque.
                        guard (state.fillOpacity ?? 1) <= (state.strokeOpacity ?? 1) else {
                            throw error("PDF knockout fill more opaque than its stroke is unsupported")
                        }
                        path.knockoutFill = .init(evenOdd: style == .evenOdd, rgb: state.fillColor?.packed,
                                                  rgbComponents: state.fillColor?.unquantized, opacity: state.fillOpacity)
                    }
                    guard path.widthSP > 0 else { throw error("PDF stroke width outside supported range") }
                    paths.append(path)
                }
                state.path.removeAll(keepingCapacity: false)
            }
        }
    }

    private mutating func execute(_ commands: [PGFCommand], paths: inout [PagePath]) throws {
        try charge(commands.count)
        var nextHatch: Int?
        for (index, op) in commands.enumerated() {
            guard textBoxStage == nil || op == .endTextBox else {
                throw error("PGF text-box protocol requires section end, section begin and pgfr")
            }
            if op == .open {
                guard !picture else { throw error("Nested PGF picture") }
                guard suspendedPictures.isEmpty || nestedInitialState != nil else {
                    throw error("A nested PGF picture must end its section before reopening")
                }
                picture = true
                if let initial = nestedInitialState {
                    state = initial
                    nestedInitialState = nil
                } else {
                    // pgfo enters @beginspecial. The pinned special.pro
                    // normalscale selects black, even when the surrounding
                    // DVI or raw PostScript ink is colored. Keep entryInk for
                    // the graphics state restored at the picture's end.
                    state = Graphics()
                }
                continue
            }
            guard picture || !pdfStack.isEmpty else { throw error("PGF command outside active picture") }
            switch op {
            case .open: break
            case .beginTextBox:
                guard pendingCallback == nil, state.clips.isEmpty else {
                    throw error("Clipped or pending PGF text boxes are unsupported")
                }
                guard state.transform.quarterTurn != nil || state.transform.glyphMatrix != nil else {
                    throw error("PGF text boxes require a translation or an exact quarter turn")
                }
                let depth = saved.count
                // pgfs switches back to DVI coordinates and subtracts the
                // origin saved by pgfo. Rotate glyphs and rules relative to
                // that origin. pgfr restores the original drawing state.
                try execute([.save(false)], paths: &paths)
                textBoxSavedDepth = depth
                textBoxStage = .needsSectionEnd
            case .endTextBox:
                guard textBoxStage == .needsRestore, let depth = textBoxSavedDepth,
                      saved.count == depth + 1, saved.last?.isGSave == false else {
                    throw error("PGF text-box restore without its matching saved state")
                }
                textBoxStage = nil
                textBoxSavedDepth = nil
                try execute([.restore(false)], paths: &paths)
            case .close:
                guard saved.isEmpty, pendingCallback == nil else { throw error("Unbalanced PGF graphics state at end of picture") }
                picture = false
            case .save(let gsave):
                guard saved.count < 64 else { throw error("PGF graphics state stack limit exceeded") }
                // A later path mutation copies the saved graphics state.
                try charge(state.path.count)
                saved.append((gsave, state))
            case .restore(let gsave):
                guard let prior = saved.last, prior.isGSave == gsave else { throw error("Mismatched PGF graphics state restore") }
                saved.removeLast()
                // grestore restores only graphics parameters. A definition
                // in the PostScript dictionary survives until a VM restore.
                let stroke = state.strokeColor, fill = state.fillColor, hatch = state.fillHatch
                state = prior.state
                if gsave { state.strokeColor = stroke; state.fillColor = fill; state.fillHatch = hatch }
            case .move, .line, .curve, .closePath, .rectangle, .newPath:
                try appendGeometry(op)
            case .paint(let style):
                if !state.path.isEmpty {
                    paths.append(try paintedPath(style))
                    if let id = nextHatch {
                        pendingHatches[paths.count - 1] = .dvips(id)
                        nextHatch = nil
                    }
                }
                state.path.removeAll(keepingCapacity: false)
            case .clip(let evenOdd):
                guard state.clips.count < 32 else { throw error("PGF clipping depth limit exceeded") }
                try charge(state.path.count)
                state.clips.append(PagePath.Clip(evenOdd: evenOdd, segments: state.path))
            case .color(let rgb): state.rgb = rgb
            case let .defineColor(stroke, rgb):
                if stroke { state.strokeColor = rgb }
                else { state.fillColor = rgb; state.fillHatch = nil }
            case let .defineHatch(id, rgb):
                state.fillColor = rgb
                state.fillHatch = id
            case .useColor(let stroke):
                if !stroke, let id = state.fillHatch {
                    // PGF confines the pattern colorspace to this single fill.
                    guard index > 0, index + 2 < commands.count, commands[index-1] == .save(true),
                          case .paint(let style) = commands[index+1], style != .stroke,
                          commands[index+2] == .restore(true), !state.path.isEmpty else {
                        throw error("Unsupported use of a PGF hatch procedure")
                    }
                    nextHatch = id
                }
                if let rgb = stroke ? state.strokeColor : state.fillColor { state.rgb = rgb }
            case .width(let width): state.width = width
            case .cap(let cap): state.cap = cap
            case .join(let join): state.join = join
            case .miter(let limit): state.miterLimit = limit
            case .dash(let pattern, let phase): state.dash = pattern; state.dashPhase = phase
            case .transform(let m):
                let next = state.transform.concat(m)
                guard [next.a,next.b,next.c,next.d,next.x,next.y].allSatisfy({ $0.isFinite && abs($0) <= 1_000_000 }) else {
                    throw error("PGF transformation outside supported range")
                }
                state.transform = next
            case .callback(let body):
                guard pendingCallback == nil else { throw error("Unconsumed PGF object argument") }
                pendingCallback = body
            case .call(let id):
                guard let body = objects[id] else { throw error("Undefined PGF object pgf" + String(id)) }
                guard let callback = pendingCallback else { throw error("Missing PGF object procedure argument") }
                pendingCallback = nil
                let depth = saved.count
                try execute([.save(true)], paths: &paths)
                try execute(callback, paths: &paths)
                try execute(body, paths: &paths)
                guard saved.count == depth + 1 else { throw error("Unbalanced PGF object graphics state") }
                try execute([.restore(true)], paths: &paths)
            }
        }
    }

    private func textOrigin() throws -> (x: Int64, y: Int64) {
        if !pdfStack.isEmpty {
            guard state.clips.isEmpty, state.path.isEmpty else {
                throw error("PDF text or rule requires an unclipped origin and an empty path")
            }
        } else {
            guard textBoxStage == .text, !section else {
                throw error("DVI text or rules inside an active PGF section are unsupported")
            }
        }
        guard let origin else { throw error("Missing PGF text origin") }
        return origin
    }

    private func textBoxTransform() throws -> PageGraphicsTransform {
        let origin = try textOrigin()
        let t = state.transform
        guard let turn = t.quarterTurn else {
            throw error("PDF text or rule requires a translation or an exact quarter turn")
        }
        return try PageGraphicsTransform().followed(by: turn, about: origin.x, origin.y)
            .translated(byX: scaled(t.x), y: -scaled(t.y))
    }

    private func scaled(_ bp: Double) throws -> Int64 {
        let sp = (bp * Self.spPerBP).rounded()
        guard sp.isFinite, abs(sp) <= 1_073_741_823 else { throw error("PGF dimension outside TeX range") }
        return Int64(sp)
    }
    // Both interpreters charge their command stream before dispatch.
    // Construction of the current path does not start a nested program.
    private mutating func appendGeometry(_ op: PGFCommand) throws {
        switch op {
        case .move(let v): try add(.move, v)
        case .line(let v): try add(.line, v)
        case .curve(let v): try add(.curve, v)
        case .closePath: try add(.close, [])
        case .rectangle(let v):
            let h=v[0], w=v[1], x=v[2], y=v[3]
            try add(.move, [x,y]); try add(.line, [x+w,y]); try add(.line, [x+w,y+h])
            try add(.line, [x,y+h]); try add(.close, [])
        case .newPath: state.path.removeAll(keepingCapacity: false)

        default: throw error("Expected path geometry")
        }
    }

    private mutating func add(_ kind: PagePath.Segment.Kind, _ v: [Double]) throws {
        guard let origin, state.path.count < 8192 else { throw error("Missing PGF origin or path limit exceeded") }
        guard kind == .move || !state.path.isEmpty else { throw error("PGF path has no current point") }
        var points: [Int64] = []
        let t = state.transform
        for i in stride(from: 0, to: v.count, by: 2) {
            let x = v[i], y = v[i+1]
            points.append(origin.x + (try scaled(t.a*x + t.c*y + t.x)))
            points.append(origin.y - (try scaled(t.b*x + t.d*y + t.y)))
        }
        state.path.append(PagePath.Segment(kind: kind, pointsSP: points))
    }
    private mutating func paintedPath(_ style: PagePath.Style) throws -> PagePath {
        try charge(state.path.count + state.clips.reduce(0) { $0 + $1.segments.count })
        let t = state.transform
        let scale = (t.a*t.a + t.b*t.b).squareRoot()
        if style == .stroke {
            let other = (t.c*t.c + t.d*t.d).squareRoot()
            guard scale > 0, abs(scale - other) <= 1e-9 * scale,
                  abs(t.a*t.c + t.b*t.d) <= 1e-9 * scale * other else {
                throw error("Nonuniform PGF stroke transformation is unsupported")
            }
        }
        return try PagePath(style: style, segments: state.path, rgb: state.rgb?.packed, rgbComponents: state.rgb?.unquantized,
                            widthSP: style == .stroke ? scaled(state.width * scale) : 0,
                            lineCap: state.cap, lineJoin: state.join, miterLimit: state.miterLimit,
                            dashSP: style == .stroke ? state.dash.map { try scaled($0 * scale) } : [],
                            dashPhaseSP: style == .stroke ? scaled(state.dashPhase * scale) : 0, clips: state.clips,
                            opacity: style == .stroke ? state.strokeOpacity : state.fillOpacity)
    }
}
