#if os(WASI)
import FoundationEssentials
#else
import Foundation
#endif

extension PageDocument {
    /// DVI v2 shipout of encoded glyphs, horizontal JFMs, rules and typed dvips paths.
    /// A driver operation with no equivalent in this writer is a diagnostic.
    public func classicDVI() throws -> Data {
        guard (pdfMetadataXML == nil) == (dviMetadataPage == nil) else {
            throw BarenError("Classic DVI: direct PDF metadata is unsupported")
        }
        guard pdfInfo == nil else {
            throw BarenError("Classic DVI: direct PDF document information is unsupported")
        }
        guard !pages.contains(where: { $0.pdfLinks != nil }) else {
            throw BarenError("Classic DVI: direct PDF link annotations are unsupported")
        }
        guard pdfPageLabels == nil else {
            throw BarenError("Classic DVI: direct PDF page labels are unsupported")
        }
        try TextFace.requireKnown(Set(pages.lazy.flatMap { $0.runs.compactMap(\.textFace) }))
        var writer = ClassicDVIWriter()
        let result = try writer.encode(self)
        guard writer.hyperref?.links == dviHyperrefLinks else {
            throw BarenError("Classic DVI: hyperref links do not match shipped instructions")
        }
        guard writer.hyperref?.destinations == dviHyperrefDestinations else {
            throw BarenError("Classic DVI: hyperref destinations do not match shipped instructions")
        }
        guard try hasConsistentTextLinks else {
            throw BarenError("Classic DVI: text links do not match shipped destinations")
        }
        return result
    }

    mutating func resolveHyperrefDestinations() throws {
        guard pages.contains(where: { $0.rules.contains { $0.dviHyperref != nil } }) else { return }
        // Text links resolve against these destinations, so their annotations
        // cannot be written yet. They do not affect a driver position.
        var writer = ClassicDVIWriter(writesTextLinks: false)
        _ = try writer.encode(self)
        dviHyperrefDestinations = writer.hyperref?.destinations
        dviHyperrefLinks = writer.hyperref?.links
        if let missing = dviHyperrefLinks?.filter({ $0.unresolved == true }), let first = missing.first {
            let count = Set(missing.map(\.nameHex)).count
            messages.append("hdvips warning: \(missing.count) link(s) reference \(count) missing destination(s). First target (hex): \(first.nameHex)")
        }
    }
}

private struct ClassicDVIWriter {
    struct Font: Hashable {
        let name: String
        let size: Int64
        var horizontalPermille: Int64 = 1000

        var dviName: String {
            guard horizontalPermille != 1000 else { return name }
            let rate = horizontalPermille - 1000
            return name + (rate > 0 ? "+" : "") + String(rate)
        }
    }

    var writesTextLinks = true
    var data = Data()
    var fonts: [Font] = []
    var fontIDs: [Font: UInt8] = [:]
    var ink = RGBComponents(packed: 0)
    var selected: UInt8?
    var hyperref: DVIHyperrefShipout?
    var x: Int64 = 0
    var y: Int64 = 0
    var maxWidth: Int64 = 0
    var maxHeight: Int64 = 0
    var stackDepth = 0
    let oneInchSP = PageCoordinateOrigin.physicalOneInchSP
    let units: [UInt8] = [1, 131, 146, 192, 28, 59, 0, 0, 0, 0, 3, 232]

    func error(_ message: String) -> BarenError { BarenError("Classic DVI: " + message) }

    mutating func word(_ value: Int64) throws {
        guard let signed = Int32(exactly: value) else { throw error("32-bit DVI operand out of range") }
        uint32(UInt32(bitPattern: signed))
    }

    mutating func uint32(_ value: UInt32) {
        for shift in [24, 16, 8, 0] { data.append(UInt8(truncatingIfNeeded: value >> shift)) }
    }

    mutating func special(_ string: String) throws {
        let bytes = Array(string.utf8)
        data.append(242)
        try word(Int64(bytes.count))
        data.append(contentsOf: bytes)
    }

    private func physicalMetrics(_ name: String) throws -> TeXFontMetrics? {
        if let font = PSNFSSMath(rawValue: name) { return try font.metrics() }
        if let metrics = try PSNFSSCompanion.metrics(name) { return metrics }
        return try MathFont.catalog.get()[name] ?? StockTextFace.catalog.get()[name]?.metrics ??
            NewTXFonts.lookup(name) ?? PSNFSSTimesFace(rawValue: name)?.metrics() ??
            PSNFSSPalatinoFace(rawValue: name)?.metrics() ?? PSNFSSCourierFace(rawValue: name)?.metrics() ??
            PSNFSSHelveticaFace(rawValue: name)?.metrics()
    }

    mutating func define(_ font: Font, id: UInt8) throws {
        guard font.size > 0, font.size < 1 << 27 else { throw error("unsupported TeX font or size: " + font.name) }
        let checksum: UInt32, designSize: Int64
        if let metrics = try physicalMetrics(font.name) {
            checksum = metrics.checksum
            designSize = metrics.designSizeSP
        } else if JapaneseFontSelection.supportedNames.contains(font.name) {
            let face = JapaneseFontSelection(name: font.name, sizeSP: font.size)
            guard !face.vertical else { throw error("vertical Japanese font in horizontal DVI") }
            let metrics = try face.metrics()
            checksum = metrics.checksum
            designSize = metrics.designSizeSP
        } else if let pinned = DvipsTextFace.checksum(font.name) {
            checksum = pinned
            designSize = 655360
        } else if let header = TextCompanion.dviHeaders[font.name] {
            checksum = header.checksum
            designSize = header.designSizeSP
        } else { throw error("unsupported TeX font or size: " + font.name) }
        data.append(contentsOf: [243, id])
        // pdfTeX's auto_expand_font keeps the design size and emits a
        // synthetic font with zero checksum and a signed per-mille suffix.
        uint32(font.horizontalPermille == 1000 ? checksum : 0)
        try word(font.size)
        try word(designSize)
        let name = font.dviName
        data.append(contentsOf: [0, UInt8(name.utf8.count)])
        data.append(contentsOf: name.utf8)
    }

    mutating func select(_ font: Font) throws {
        let id: UInt8
        if let registered = fontIDs[font] { id = registered }
        else {
            guard let next = UInt8(exactly: fonts.count) else { throw error("more than 256 font sizes") }
            id = next
            try define(font, id: id)
            fontIDs[font] = id
            fonts.append(font)
        }
        if selected != id {
            data.append(contentsOf: [235, id])
            selected = id
            hyperref?.motion.selectFont(sizeSP: font.size)
        }
    }

    mutating func move(_ newX: Int64, _ newY: Int64) throws {
        guard Int32(exactly: newX) != nil, Int32(exactly: newY) != nil else { throw error("coordinate out of range") }
        if newX != x {
            data.append(146); try word(newX - x)
            hyperref?.motion.right(newX - x)
            x = newX
        }
        if newY != y {
            data.append(160); try word(newY - y)
            hyperref?.motion.down(newY - y)
            y = newY
        }
    }

    func checkedInk(_ rgb: Int?, components: RGBComponents?) throws -> RGBComponents {
        guard rgb.map({ (0...0xffffff).contains($0) }) ?? true else { throw error("invalid RGB color") }
        if let components, let rgb, components.packed != rgb {
            throw error("RGB components do not match their packed projection")
        }
        return components ?? RGBComponents(packed: rgb ?? 0)
    }

    mutating func setInk(_ rgb: Int?, components: RGBComponents?) throws {
        let next = try checkedInk(rgb, components: components)
        if next == ink { return }
        let channels = next.values.map { String($0) }
        try special("color rgb " + channels.joined(separator: " "))
        ink = next
    }

    private mutating func japaneseRun(_ glyph: GlyphRun, name: String) throws {
        let face = JapaneseFontSelection(name: name, sizeSP: glyph.sizeSP)
        guard JapaneseFontSelection.supportedNames.contains(name), !face.vertical,
              glyph.sizeSP > 0, glyph.sizeSP < 1 << 27,
              glyph.texFont == nil, glyph.texSlot == nil, glyph.glyphOffsetsSP == nil,
              glyph.glyphMatrix == nil, (glyph.quarterTurns ?? .zero) == .zero,
              glyph.link == nil, glyph.text.unicodeScalars.count == 1,
              let scalar = glyph.text.unicodeScalars.first else {
            throw error("unsupported horizontal Japanese glyph")
        }
        let unicode = Int(scalar.value)
        let code = face.metricCode(unicode)
        guard let slot = UInt16(exactly: code),
              glyph.japaneseDVICharacter == (face.usesJIS ? code : nil),
              glyph.inkOffsetSP != nil, face.inkOffset(for: unicode) != nil else {
            throw error("invalid or unverified Japanese DVI character in " + name)
        }
        let dimensions = try face.metrics().dimensions(of: code, at: glyph.sizeSP)
        try setInk(glyph.fillRGB, components: glyph.fillRGBComponents)
        try select(Font(name: name, size: glyph.sizeSP))
        // The selected VF applies the ink offset and outline scale. Position
        // the character at its JFM origin, never at the displaced outline.
        try move(glyph.xSP, glyph.ySP)
        // pTeX and upTeX both use set2 here, even below character 256.
        data.append(contentsOf: [129, UInt8(slot >> 8), UInt8(truncatingIfNeeded: slot)])
        x += dimensions.widthSP
        hyperref?.motion.advanceGlyph(widthSP: dimensions.widthSP)
    }

    private func adjustedWidth(_ width: Int64, _ glyph: GlyphRun) throws -> Int64 {
        guard let scale = glyph.horizontalPermille else { return width }
        guard (500...2000).contains(scale), (0...1_073_741_823).contains(width) else {
            throw error("invalid expanded glyph width")
        }
        return (width * scale + 500) / 1000
    }

    mutating func run(_ glyph: GlyphRun) throws {
        if let scale = glyph.horizontalPermille {
            guard (500...2000).contains(scale), glyph.japaneseFont == nil,
                  glyph.inkOffsetSP == nil, glyph.glyphOffsetsSP == nil,
                  let name = glyph.texFont,
                  try StockT1Metric.expandableVirtual.contains(name) || StockTextFace.catalog.get()[name] != nil else {
                throw error("invalid expanded glyph")
            }
        }
        if let name = glyph.japaneseFont { return try japaneseRun(glyph, name: name) }
        guard glyph.japaneseDVICharacter == nil, glyph.outlineSizeSP == nil,
              let font = glyph.texFont, let slot = glyph.texSlot else {
            var diagnostic = error("expected an encoded Computer Modern glyph")
            if glyph.japaneseDVICharacter == nil, glyph.outlineSizeSP == nil, glyph.texFont == nil {
                diagnostic.requirement = .encodedDVIGlyph
            }
            throw diagnostic
        }
        if FontAwesomeFree.names.contains(font), slot != FontAwesomeFree.circle {
            throw error("Unavailable Font Awesome display slot")
        }
        try setInk(glyph.fillRGB, components: glyph.fillRGBComponents)
        try select(Font(name: font, size: glyph.sizeSP, horizontalPermille: glyph.horizontalPermille ?? 1000))
        try move(glyph.xSP, glyph.ySP)
        if let m = glyph.glyphMatrix {
            guard glyph.quarterTurns == nil, glyph.link == nil, glyph.glyphOffsetsSP == nil,
                  glyph.inkOffsetSP == nil else { throw error("invalid oblique glyph") }
            try m.checkSize(glyph.sizeSP)
            // dvips has the same downward y-axis as the sheet at this point.
            // Save at the glyph anchor and leave DVI advancement untouched.
            try special("ps: gsave currentpoint currentpoint translate [\(m.x) \(m.y) \(-m.y) \(m.x) 0 0] concat neg exch neg exch translate")
        } else if let turn = glyph.quarterTurns, turn != .zero {
            try special("ps: gsave currentpoint currentpoint translate " + String(turn.rawValue * 90)
                        + " neg rotate neg exch neg exch translate")
        }
        // dvips performs device-space rounding differently for relative moves
        // and ordinary character advancement. Preserve the DVI text run when
        // the next Page IR position really follows this font's natural width.
        let advance: Int64?
        if DvipsTextFace.accepts(font) {
            // Keep the DVI cursor independent of the following pair kern,
            // the caller's input files and any Page IR round trip.
            advance = DvipsTextFace.dimensions(slot, in: font, at: glyph.sizeSP)?.0
        } else if let metrics = try physicalMetrics(font) {
            advance = metrics.width(of: slot, at: glyph.sizeSP)
        } else {
            advance = try TextCompanion.physicalWidth(of: slot, in: font, at: glyph.sizeSP)
        }
        guard let baseWidth = advance else { throw error("missing TFM width for encoded slot in " + font) }
        let width = try adjustedWidth(baseWidth, glyph)
        if slot < 128 { data.append(slot) }
        else { data.append(contentsOf: [128, slot]) }
        x += width
        hyperref?.motion.advanceGlyph(widthSP: width)
        if glyph.glyphMatrix != nil || (glyph.quarterTurns ?? .zero) != .zero {
            try special("ps: currentpoint grestore moveto")
        }
    }

    mutating func rule(_ rule: PageRule) throws {
        if let marker = rule.dviHyperref {
            guard let hyperref, rule.dviEmptySpecial == nil, rule.widthSP == 0, rule.heightSP == 0,
                  rule.fillRGB == nil, rule.fillRGBComponents == nil else {
                throw error("invalid hyperref position carrier")
            }
            try move(rule.xSP, rule.ySP)
            try special(hyperref.emit(marker))
            return
        }
        if rule.dviEmptySpecial != nil {
            guard rule.widthSP == 0, rule.heightSP == 0 else { throw error("invalid empty special carrier") }
            try move(rule.xSP, rule.ySP)
            try special("")
            return
        }
        try setInk(rule.fillRGB, components: rule.fillRGBComponents)
        guard rule.widthSP >= 0, rule.heightSP >= 0,
              let y = Int32(exactly: rule.ySP), let h = Int32(exactly: rule.heightSP) else {
            throw error("invalid rule rectangle")
        }
        try move(rule.xSP, Int64(y) + Int64(h))
        data.append(137)
        try word(rule.heightSP)
        try word(rule.widthSP)
    }

    // pdfmark view coordinates use PDF's default user space, not dvips'
    // current device transform. Keep the conversion deterministic in Wasm.
    func pdfCoordinate(_ value: Int64) throws -> String {
        guard Int32(exactly: value) != nil else { throw error("navigation coordinate out of range") }
        let denominator: Int64 = 65_536 * 7_227
        let scaled = (abs(value) * 7_200 * 100_000 + denominator / 2) / denominator
        let digits = String(scaled % 100_000)
        return (value < 0 ? "-" : "") + String(scaled / 100_000) + "."
            + String(repeating: "0", count: 5 - digits.count) + digits
    }

    // Use the same origin and scale as the driver uses for the DVI paint
    // stream. Only these writer-owned operations are emitted, never input
    // PostScript. pdfmark transforms /Rect but expects /View in default
    // user space, so a destination explicitly converts its point back.
    private static let navigationTransform =
        "ps: gsave currentpoint translate Resolution 72 div VResolution 72 div scale DVImag dup scale"

    // PDF strings are byte strings. Hex encoding keeps parentheses, backslashes,
    // UTF-8 and PostScript syntax in names/URLs entirely outside executable code.
    func pdfString(_ string: String, allowsEmpty: Bool = false) throws -> String {
        let bytes = Array(string.utf8)
        guard allowsEmpty || !bytes.isEmpty, bytes.count <= 65_535 else { throw error("invalid navigation string length") }
        let digits = Array("0123456789abcdef".utf8)
        var encoded: [UInt8] = [60]
        encoded.reserveCapacity(bytes.count * 2 + 2)
        for byte in bytes { encoded.append(digits[Int(byte >> 4)]); encoded.append(digits[Int(byte & 15)]) }
        encoded.append(62)
        return String(decoding: encoded, as: UTF8.self)
    }

    mutating func destination(_ anchor: PageAnchor, height: Int64) throws {
        guard Int32(exactly: anchor.ySP) != nil else { throw error("navigation coordinate out of range") }
        try special(Self.navigationTransform + " [ /Dest " + pdfString(anchor.id)
                    + " /View [/XYZ " + pdfCoordinate(anchor.xSP) + " 72 sub "
                    + pdfCoordinate(height) + " " + pdfCoordinate(height - anchor.ySP)
                    + " sub 72 sub transform matrix defaultmatrix itransform null] /DEST pdfmark grestore")
    }

    struct LinkRectangle {
        let target: String
        let baseline: Int64
        let source: SourcePoint?
        let maximumGap: Int64
        var left, top, right, bottom: Int64
    }

    func linkRectangle(_ glyph: GlyphRun) throws -> LinkRectangle? {
        guard let target = glyph.link, glyph.unresolvedLink != true else { return nil }
        guard let name = glyph.texFont, let slot = glyph.texSlot,
              Int32(exactly: glyph.xSP) != nil, Int32(exactly: glyph.ySP) != nil else {
            throw error("invalid linked glyph")
        }
        let baseWidth: Int64, height: Int64, depth: Int64
        // Use the same exact TFM as the encoded glyph and its DVI font definition.
        if let metrics = try physicalMetrics(name),
           let w = metrics.width(of: slot, at: glyph.sizeSP),
           let h = metrics.height(of: slot, at: glyph.sizeSP),
           let d = metrics.depth(of: slot, at: glyph.sizeSP) {
            (baseWidth, height, depth) = (w, h, d)
        } else if let dimensions = DvipsTextFace.dimensions(slot, in: name, at: glyph.sizeSP) {
            (baseWidth, height, depth) = dimensions
        } else if let dimensions = try TextCompanion.physicalDimensions(of: slot, in: name, at: glyph.sizeSP) {
            (baseWidth, height, depth) = dimensions
        } else { throw error("missing linked glyph metrics in " + name) }
        let width = try adjustedWidth(baseWidth, glyph)
        guard width >= 0, Int32(exactly: width) != nil,
              Int32(exactly: height) != nil, Int32(exactly: depth) != nil else {
            throw error("invalid linked glyph dimensions")
        }
        let turn = glyph.quarterTurns ?? .zero
        let corners = [(Int64(0), -height), (width, -height), (Int64(0), depth), (width, depth)]
            .map { turn.vector($0.0, $0.1) }
        return LinkRectangle(target: target, baseline: glyph.ySP, source: glyph.source,
                             maximumGap: glyph.sizeSP, left: glyph.xSP + corners.map(\.x).min()!,
                             top: glyph.ySP + corners.map(\.y).min()!,
                             right: glyph.xSP + corners.map(\.x).max()!, bottom: glyph.ySP + corners.map(\.y).max()!)
    }

    mutating func annotation(_ rectangle: LinkRectangle, height: Int64) throws {
        let action: String
        if rectangle.target.hasPrefix("#") {
            // The driver protocol also admits an empty name.
            action = "/Dest " + (try pdfString(String(rectangle.target.dropFirst()), allowsEmpty: true))
        } else {
            action = "/Action << /Subtype /URI /URI " + (try pdfString(rectangle.target)) + " >>"
        }
        let mediaHeight = try pdfCoordinate(height)
        let coordinates = try pdfCoordinate(rectangle.left) + " 72 sub " + mediaHeight + " "
            + pdfCoordinate(height - rectangle.bottom) + " sub 72 sub "
            + pdfCoordinate(rectangle.right) + " 72 sub " + mediaHeight + " "
            + pdfCoordinate(height - rectangle.top) + " sub 72 sub"
        try special(Self.navigationTransform + " [ /Rect [" + coordinates + "] /Border [0 0 0] "
                    + action + " /Subtype /Link /ANN pdfmark grestore")
    }

    mutating func navigation(_ page: BarenPage, height: Int64) throws {
        for anchor in page.anchors { try destination(anchor, height: height) }
        guard writesTextLinks else { return }
        var pending: LinkRectangle?
        for glyph in page.runs {
            let rectangle = try linkRectangle(glyph)
            if var previous = pending, let rectangle,
               isSameLink(previous.target, rectangle.target), previous.baseline == rectangle.baseline,
               // Repeated macro calls can share a definition SourcePoint.
               // Bound joining to one em so unrelated large gaps remain
               // unlinked. Very stretched words may use separate annotations.
               rectangle.left - previous.right <= min(previous.maximumGap, rectangle.maximumGap),
               (previous.source != nil ? previous.source == rectangle.source
                : rectangle.source == nil && rectangle.left <= previous.right),
               rectangle.left >= previous.left {
                previous.top = min(previous.top, rectangle.top)
                previous.right = max(previous.right, rectangle.right)
                previous.bottom = max(previous.bottom, rectangle.bottom)
                pending = previous
            } else {
                if let pending { try annotation(pending, height: height) }
                pending = rectangle
            }
        }
        if let pending { try annotation(pending, height: height) }
    }

    mutating func page(_ page: BarenPage, number: Int, previous: Int64, headers: [String], pgfPrologs: [Int], documentView: String?, preferences: [String], metadata: String?, emptyCatalogPutCount: Int) throws {
        let width = page.mediaWidthSP ?? page.widthSP
        let height = page.mediaHeightSP ?? page.heightSP
        guard width > 0, height > 0, Int32(exactly: width) != nil, Int32(exactly: height) != nil else {
            throw error("unsupported paper")
        }
        let paths = page.paths ?? []
        guard paths.isEmpty || page.paintOrder != nil else {
            throw error("vector paths require explicit paint order")
        }
        maxWidth = max(width, maxWidth)
        maxHeight = max(height, maxHeight)
        data.append(139)
        try word(Int64(number))
        data.append(contentsOf: repeatElement(UInt8(0), count: 36))
        try word(previous)
        x = oneInchSP
        y = oneInchSP
        selected = nil
        // Convert sp to ordinary TeX points for dvips' papersize parser.
        let paper = try DVIPaperEncoding(widthSP: width, heightSP: height)
        let stock = try hyperref?.begin(number, paper: paper) ?? paper.payload
        var rules = Set<Int>(), prefixCount = 0
        if hyperref?.hasPackagePrefix == true {
            // The backend can register its header before the driver.
            // Preserve both groups around the intact setup and stock.
            var leadingHeaders = 0
            let expected: [DVIHyperrefSpecial.Kind] = number == 1 ? [.packageProlog, .distiller] : [.distiller]
            guard let order = page.paintOrder, order.count >= expected.count,
                  (page.dviBoxRanges?.first?.first ?? expected.count) >= expected.count else {
                throw error("missing hdvips page prefix")
            }
            for (index, kind) in expected.enumerated() {
                let step = order[index]
                guard step.kind == "rule", page.rules.indices.contains(step.index),
                      rules.insert(step.index).inserted else { throw error("invalid hdvips page prefix") }
                let marker = page.rules[step.index]
                guard marker.dviHyperref?.kind == kind else {
                    throw error("misplaced hdvips page prefix")
                }
                try move(marker.xSP, marker.ySP)
                if kind == .packageProlog {
                    leadingHeaders = marker.dviHyperref?.leadingHeaderCount ?? 0
                    guard (0...headers.count).contains(leadingHeaders) else {
                        throw error("missing hdvips leading header")
                    }
                    for header in headers.prefix(leadingHeaders) { try special("header=" + header) }
                    try special(DVIHyperrefSpecial.setup)
                    if marker.dviHyperref?.omitsDocumentInfo != true {
                        try special(marker.dviHyperref?.documentInfo?.payload() ?? DVIHyperrefSpecial.defaultInfo)
                    }
                } else {
                    try special(stock)
                    for header in headers.dropFirst(leadingHeaders) { try special("header=" + header) }
                }
                try rule(marker)
            }
            prefixCount = expected.count
            if let documentView { try special(documentView) }
        } else {
            try special(stock)
            if let documentView { try special(documentView) }
            for header in headers { try special("header=" + header) }
        }
        for index in pgfPrologs { try special(PGFStandardPrologs.payloads[index]) }
        // Empty updates preserve the Catalog and can be emitted at the start
        // of their shipped page. Only the fixed trusted payload is reconstructed.
        for payload in preferences { try special(payload) }
        for _ in 0..<emptyCatalogPutCount { try special(EmptyCatalogPut.payload) }
        if !page.anchors.isEmpty || page.runs.contains(where: { $0.link != nil && $0.unresolvedLink != true }) {
            let restore = x != oneInchSP || y != oneInchSP
            let oldX = x, oldY = y, oldMotion = hyperref?.motion
            if restore {
                data.append(141)
                stackDepth = max(stackDepth, 1)
                try move(oneInchSP, oneInchSP)
            }
            try navigation(page, height: height)
            if restore {
                data.append(142)
                x = oldX
                y = oldY
                if let oldMotion { hyperref?.motion.restorePosition(oldMotion) }
            }
        }
        if let order = page.paintOrder {
            var runs = Set<Int>(), paintedPaths = Set<Int>()
            let boxes = page.dviBoxRanges ?? []
            if !boxes.isEmpty && (hyperref == nil || !page.rules.contains(where: { $0.dviHyperref != nil })) {
                throw error("DVI box ranges without a positioned hdvips instruction")
            }
            var nextBox = 0
            var stack: [(last: Int, x: Int64, y: Int64, motion: Dvips600Motion)] = []
            for (index, step) in order.enumerated().dropFirst(prefixCount) {
                if index.isMultiple(of: 1024) { try JobDeadline.check() }
                while nextBox < boxes.count, boxes[nextBox].first == index {
                    let box = boxes[nextBox]
                    guard let hyperref, index <= box.last, box.last <= (stack.last?.last ?? order.count - 1),
                          stack.count < DVIBoxRange.maxDepth else { throw error("invalid DVI box range") }
                    stack.append((box.last, x, y, hyperref.motion))
                    nextBox += 1
                    stackDepth = max(stackDepth, stack.count)
                    data.append(141)
                }
                switch step.kind {
                case "run" where page.runs.indices.contains(step.index) && runs.insert(step.index).inserted:
                    try run(page.runs[step.index])
                case "rule" where page.rules.indices.contains(step.index) && rules.insert(step.index).inserted:
                    try rule(page.rules[step.index])
                case "path" where paths.indices.contains(step.index) && paintedPaths.insert(step.index).inserted:
                    let path = paths[step.index]
                    let color = try checkedInk(path.rgb, components: path.rgbComponents)
                    try move(oneInchSP, oneInchSP)
                    try special(DVIPathEncoding.payload(for: path, color: color))
                default: throw error("unsupported or invalid paint operation: " + step.kind)
                }
                while let prior = stack.last, prior.last == index {
                    data.append(142)
                    x = prior.x
                    y = prior.y
                    hyperref?.motion.restorePosition(prior.motion)
                    stack.removeLast()
                }
            }
            guard stack.isEmpty, nextBox == boxes.count else { throw error("invalid DVI box order") }
            guard runs.count == page.runs.count, rules.count == page.rules.count,
                  paintedPaths.count == paths.count else { throw error("incomplete paint order") }
        } else {
            guard page.dviBoxRanges == nil else { throw error("DVI boxes require explicit paint order") }
            for (index, item) in page.rules.enumerated() {
                if index.isMultiple(of: 1024) { try JobDeadline.check() }
                try rule(item)
            }
            for (index, item) in page.runs.enumerated() {
                if index.isMultiple(of: 1024) { try JobDeadline.check() }
                try run(item)
            }
        }
        if let metadata {
            for payload in try DVIXMPMark.payloads(metadata) { try special(payload) }
        }
        try setInk(nil, components: nil)
        data.append(140)
    }

    mutating func encode(_ document: PageDocument) throws -> Data {
        try document.validateExportFormat()
        guard document.rasterImages?.isEmpty != false, !document.pages.contains(where: { $0.images?.isEmpty == false }) else {
            throw error("PDF images cannot be represented by Classic DVI")
        }
        guard !document.pages.isEmpty, document.pages.count <= 65_535 else { throw error("invalid page count") }
        if let page = document.dviMetadataPage {
            guard page > 0, page <= document.pages.count, document.pdfMetadataXML != nil else {
                throw error("invalid DVI metadata page")
            }
            for rule in document.pages[0].rules where rule.dviHyperref?.kind == .packageProlog {
                guard rule.dviHyperref?.omitsDocumentInfo == true else {
                    throw error("conflicting hdvips document information and XMP packet")
                }
            }
        }
        hyperref = try DVIHyperrefShipout(document)
        let headers = document.dviHeaderFiles ?? []
        let pgfPrologs = document.dviPGFPrologs ?? []
        let (documentView, preferences) = try DVICatalogPut.prepare(document)
        let catalogPuts = document.dviEmptyCatalogPuts ?? []
        try EmptyCatalogPut.validate(catalogPuts, pageCount: document.pages.count)
        let catalogPutCounts = catalogPuts.reduce(into: [Int: Int]()) { $0[$1, default: 0] += 1 }
        guard headers.count <= 1024, headers.allSatisfy({ $0 == "l3backend-dvips.pro" }) else {
            throw error("unsupported PostScript header dependency")
        }
        guard pgfPrologs.count <= 1024, pgfPrologs.allSatisfy({ PGFStandardPrologs.payloads.indices.contains($0) }) else {
            throw error("unsupported PGF prolog declaration")
        }
        var destinations = Set<String>()
        for page in document.pages {
            for anchor in page.anchors {
                guard destinations.insert(anchor.id).inserted else { throw error("duplicate navigation destination: " + anchor.id) }
            }
        }
        data.append(contentsOf: [247, 2])
        data.append(contentsOf: units)
        data.append(0)
        var previous: Int64 = -1
        for (index, item) in document.pages.enumerated() {
            try JobDeadline.check()
            let start = Int64(data.count)
            try page(item, number: index + 1, previous: previous, headers: index == 0 ? headers : [],
                     pgfPrologs: index == 0 ? pgfPrologs : [], documentView: index == 0 ? documentView : nil,
                     preferences: preferences[index + 1, default: []],
                     metadata: document.dviMetadataPage == index + 1 ? document.pdfMetadataXML : nil,
                     emptyCatalogPutCount: catalogPutCounts[index + 1, default: 0])
            previous = start
        }
        try hyperref?.finish()
        let post = Int64(data.count)
        data.append(248)
        try word(previous)
        data.append(contentsOf: units)
        try word(maxHeight)
        try word(maxWidth)
        data.append(contentsOf: [UInt8(stackDepth >> 8), UInt8(stackDepth & 255), UInt8(document.pages.count >> 8), UInt8(truncatingIfNeeded: document.pages.count)])
        for (index, font) in fonts.enumerated().reversed() { try define(font, id: UInt8(index)) }
        data.append(249)
        try word(post)
        data.append(contentsOf: [2, 223, 223, 223, 223])
        while data.count % 4 != 0 { data.append(223) }
        return data
    }
}
