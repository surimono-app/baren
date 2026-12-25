/// A positioned DVI whatsit. Ordinary empty specials keep their original
/// Page IR spelling and share the same packing, splitting and shipout path.
enum PositionedDVISpecial: Sendable {
    case empty
    case hyperref(DVIHyperrefSpecial)

    var emptyMarker: DVIEmptySpecial? {
        if case .empty = self { return .empty }
        return nil
    }

    var hyperrefMarker: DVIHyperrefSpecial? {
        if case .hyperref(let value) = self { return value }
        return nil
    }
}

extension PageRule {
    var positionedSpecial: PositionedDVISpecial? {
        if let dviHyperref { return .hyperref(dviHyperref) }
        return dviEmptySpecial == nil ? nil : .empty
    }
}

extension HyperrefStringBytes {
    var hex: String {
        let table = Array("0123456789abcdef".utf8)
        return String(decoding: bytes.flatMap { [table[Int($0 >> 4)], table[Int($0 & 15)]] }, as: UTF8.self)
    }

    init(hex: String) throws {
        let bad = BarenError("Invalid hex-encoded hyperref name")
        guard hex.utf8.count <= 2048, hex.utf8.count.isMultiple(of: 2) else { throw bad }
        var result: [UInt8] = []
        var high: UInt8?
        for byte in hex.utf8 {
            let digit: UInt8
            switch byte {
            case 48...57: digit = byte - 48
            case 97...102: digit = byte - 87
            default: throw bad
            }
            if let value = high {
                result.append(value << 4 | digit)
                high = nil
            } else { high = digit }
        }
        try self.init(result)
    }

    // Quote every byte. Even a name containing parentheses, whitespace, NUL
    // or a backslash is emitted as data inside one PostScript string.
    var octal: String {
        var data: [UInt8] = []
        for byte in bytes {
            data += [92, 48 + (byte >> 6), 48 + ((byte >> 3) & 7), 48 + (byte & 7)]
        }
        return String(decoding: data, as: UTF8.self)
    }
}

// The DVI origin is one inch plus the physical page's TeX offsets.
// Keep the unscaled inputs only for shifted pages. A Reader scales the
// entire coordinate once, including negative origins.
struct HDvipsPageOffset: Codable, Equatable, Sendable {
    let xSP, ySP, percent: Int64

    func check(x: Int64, y: Int64) throws {
        let limit: Int64 = 1_073_741_823
        guard (-limit...limit).contains(xSP), (-limit...limit).contains(ySP),
              xSP != 0 || ySP != 0, (80...200).contains(percent) else {
            throw BarenError("Invalid hdvips shipout offset")
        }
        func scaledOrigin(_ delta: Int64) -> Int64 {
            let raw = (PageCoordinateOrigin.physicalOneInchSP + delta) * percent
            return (raw + (raw < 0 ? -50 : 50)) / 100
        }
        guard x == scaledOrigin(xSP), y == scaledOrigin(ySP) else {
            throw BarenError("Invalid shifted hdvips declaration origin")
        }
    }
}

/// Finite hdvips operations. No raw PostScript is stored in a document.
/// Use a shared immutable payload so ordinary PageRules stay small.
///
/// - Experimental: This declaration can change in a minor release.
public final class DVIHyperrefSpecial: Codable, Equatable, Sendable {
    public static func == (lhs: DVIHyperrefSpecial, rhs: DVIHyperrefSpecial) -> Bool {
        lhs.kind == rhs.kind && lhs.operand == rhs.operand && lhs.nameHex == rhs.nameHex && lhs.source == rhs.source
            && lhs.pageOffset == rhs.pageOffset && lhs.documentInfo == rhs.documentInfo
            && lhs.omitsDocumentInfo == rhs.omitsDocumentInfo
            && lhs.leadingHeaderCount == rhs.leadingHeaderCount
            && lhs.outline == rhs.outline && lhs.pageLabels == rhs.pageLabels && lhs.annotation == rhs.annotation
    }

    public enum Kind: String, Codable, Sendable {
        case prolog, start, anchor, line, rectangle, border, destination
        case packageProlog, distiller, outline, pageLabels, annotation
    }

    public let kind: Kind
    public let operand: Float?
    public let nameHex: String?
    public let source: SourcePoint

    let pageOffset: HDvipsPageOffset?
    let documentInfo: HDvipsDocumentInfo?
    // Absent in older documents, whose prolog includes the default DOCINFO.
    let omitsDocumentInfo: Bool?
    // How many of the standard backend headers preceded the complete
    // hdvips setup. Absent for the usual setup-first order.
    let leadingHeaderCount: Int?
    let outline: HDvipsOutline?
    let pageLabels: [PDFPageLabel]?
    let annotation: HDvipsAnnotation?
    var isPagePrefix: Bool { kind == .packageProlog || kind == .distiller }

    // The DOM bridge distinguishes absence (the default record) from
    // malformed input. Do not silently turn an explicit null into absence.
    public init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        kind = try fields.decode(Kind.self, forKey: .kind)
        operand = try fields.decodeIfPresent(Float.self, forKey: .operand)
        nameHex = try fields.decodeIfPresent(String.self, forKey: .nameHex)
        source = try fields.decode(SourcePoint.self, forKey: .source)
        pageOffset = fields.contains(.pageOffset)
            ? try fields.decode(HDvipsPageOffset.self, forKey: .pageOffset) : nil
        documentInfo = fields.contains(.documentInfo)
            ? try fields.decode(HDvipsDocumentInfo.self, forKey: .documentInfo) : nil
        if fields.contains(.omitsDocumentInfo) {
            guard kind == .packageProlog, documentInfo == nil, try fields.decode(Bool.self, forKey: .omitsDocumentInfo) else {
                throw BarenError("Invalid omitted hdvips document information")
            }
            omitsDocumentInfo = true
        } else { omitsDocumentInfo = nil }
        leadingHeaderCount = fields.contains(.leadingHeaderCount)
            ? try fields.decode(Int.self, forKey: .leadingHeaderCount) : nil
        if let count = leadingHeaderCount, kind != .packageProlog || !(1...1024).contains(count) {
            throw BarenError("Invalid hdvips leading header count")
        }
        annotation = fields.contains(.annotation) ? try fields.decode(HDvipsAnnotation.self, forKey: .annotation) : nil
        outline = fields.contains(.outline) ? try fields.decode(HDvipsOutline.self, forKey: .outline) : nil
        pageLabels = fields.contains(.pageLabels) ? try fields.decode([PDFPageLabel].self, forKey: .pageLabels) : nil
    }

    // This fixed group consists of pdfmark setup, the finite document
    // information and the position procedures, in that exact order. Only
    // the checked shipout path can construct it from TeX input.
    init(pagePrefix first: Bool, offset: HDvipsPageOffset? = nil,
         info: HDvipsDocumentInfo? = nil, omitsInfo: Bool = false, leadingHeaders: Int = 0, at source: SourcePoint) {
        omitsDocumentInfo = omitsInfo ? true : nil
        leadingHeaderCount = leadingHeaders == 0 ? nil : leadingHeaders
        outline = nil
        pageLabels = nil
        annotation = nil
        documentInfo = info
        pageOffset = offset
        self.source = source
        kind = first ? .packageProlog : .distiller
        operand = nil
        nameHex = nil
    }

    // Exact fixed declarations emitted by hdvips.def and pdfmark.def.
    // See THIRD_PARTY_NOTICES.md.
    static let setup = "! systemdict /pdfmark known{userdict /?pdfmark systemdict /exec get put}{userdict /?pdfmark systemdict /pop get put userdict /pdfmark systemdict /cleartomark get put}ifelse"
    static let defaultInfo = "ps:SDict begin [/Producer (dvips + Distiller)/Title ()/Subject ()/Creator (LaTeX with hyperref)/Author ()/Keywords () /DOCINFO pdfmark end"
    static let distiller = "ps:SDict begin /product where{pop product(Distiller)search{pop pop pop version(.)search{exch pop exch pop(3011)eq{gsave newpath 0 0 moveto closepath clip/Courier findfont 10 scalefont setfont 72 72 moveto(.)show grestore}if}{pop}ifelse}{pop}ifelse}if end"
    static let prolog = "! /DvipsToPDF{72.27 mul Resolution div} def/PDFToDvips{72.27 div Resolution mul} def/BPToDvips{72 div Resolution mul}def product (Ghostscript) search {pop pop pop revision 927 gt}{pop false} ifelse{/BorderArrayPatch{} def}{/BorderArrayPatch{[exch{dup dup type/integertype eq exch type/realtype eq or{BPToDvips}if}forall]}def} ifelse /HyperBorder {1 PDFToDvips} def/H.V {pdf@hoff pdf@voff null} def/H.B {/Rect[pdf@llx pdf@lly pdf@urx pdf@ury]} def/H.S {currentpoint HyperBorder add /pdf@lly exch def dup DvipsToPDF 72 add /pdf@hoff exch def HyperBorder sub /pdf@llx exch def} def/H.L {2 sub dup/HyperBasePt exch def PDFToDvips /HyperBaseDvips exch def currentpoint HyperBaseDvips sub /pdf@ury exch def/pdf@urx exch def} def/H.A {H.L currentpoint exch pop vsize 72 sub exch DvipsToPDF HyperBasePt sub sub /pdf@voff exch def} def/H.R {currentpoint HyperBorder sub /pdf@ury exch def HyperBorder add /pdf@urx exch def currentpoint exch pop vsize 72 sub exch DvipsToPDF sub /pdf@voff exch def} def"

    init(_ command: HyperrefPositionCommand?, at source: SourcePoint) {
        pageOffset = nil
        documentInfo = nil
        omitsDocumentInfo = nil
        leadingHeaderCount = nil
        outline = nil
        pageLabels = nil
        annotation = nil
        self.source = source
        switch command {
        case nil: kind = .prolog; operand = nil; nameHex = nil
        case .start: kind = .start; operand = nil; nameHex = nil
        case .rectangle: kind = .rectangle; operand = nil; nameHex = nil
        case .anchor(let baseline): kind = .anchor; operand = baseline; nameHex = nil
        case .line(let baseline): kind = .line; operand = baseline; nameHex = nil
        case .border(let border): kind = .border; operand = border; nameHex = nil
        case .destination(let name): kind = .destination; operand = nil; nameHex = name.hex
        }
    }

    private init(navigation: HDvipsNavigation, at point: SourcePoint) {
        pageOffset = nil
        documentInfo = nil
        omitsDocumentInfo = nil
        leadingHeaderCount = nil
        operand = nil
        nameHex = nil
        source = point
        annotation = nil
        switch navigation {
        case .outline(let entry): kind = .outline; outline = entry; pageLabels = nil
        case .pageLabels(let entries): kind = .pageLabels; outline = nil; pageLabels = entries
        }
    }

    private init(annotation: HDvipsAnnotation, at point: SourcePoint) {
        pageOffset = nil
        documentInfo = nil
        omitsDocumentInfo = nil
        leadingHeaderCount = nil
        operand = nil
        nameHex = nil
        outline = nil
        pageLabels = nil
        source = point
        kind = .annotation
        self.annotation = annotation
    }

    static func parse(_ payload: String, at point: SourcePoint) throws -> DVIHyperrefSpecial? {
        if payload.utf8.elementsEqual(prolog.utf8) { return DVIHyperrefSpecial(nil, at: point) }
        do {
            if let navigation = try HDvipsNavigation.parse(payload) {
                return DVIHyperrefSpecial(navigation: navigation, at: point)
            }
            if let link = try HDvipsAnnotation.parse(payload) {
                return DVIHyperrefSpecial(annotation: link, at: point)
            }
            guard let command = try HyperrefPositionCommand.parse(payload) else { return nil }
            return DVIHyperrefSpecial(command, at: point)
        } catch where !JobDeadline.isInterruption(error) {
            throw EngineDiagnostic(point: point, reason: String(describing: error))
        }
    }

    // Revalidate decoded operands before use. Only the fixed vocabulary
    // below can reach the driver, including on a JSON round trip.
    func command() throws -> HyperrefPositionCommand? {
        if outline != nil || pageLabels != nil || annotation != nil { throw BarenError("Unexpected hdvips navigation data") }
        if omitsDocumentInfo != nil && (kind != .packageProlog || documentInfo != nil) {
            throw BarenError("Conflicting hdvips document information")
        }
        if kind != .packageProlog && documentInfo != nil {
            throw BarenError("Unexpected hdvips document information")
        }
        switch (kind, operand, nameHex) {
        case (.prolog, nil, nil), (.packageProlog, nil, nil), (.distiller, nil, nil): return nil
        case (.start, nil, nil): return .start
        case (.rectangle, nil, nil): return .rectangle
        case (.line, let value?, nil) where value.isFinite && abs(value) <= 16_384:
            return .line(baseline: value)
        case (.anchor, let value?, nil) where value.isFinite && abs(value) <= 16_384:
            return .anchor(baseline: value)
        case (.border, let value?, nil) where value.isFinite && abs(value) <= 16_384:
            return .border(value)
        case (.destination, nil, let hex?): return .destination(try HyperrefDestinationName(hex: hex))
        default: throw BarenError("Invalid hyperref position operands")
        }
    }

    static func payload(_ command: HyperrefPositionCommand?) -> String {
        let body: String
        switch command {
        case nil: return prolog
        case .start: body = "H.S"
        case .rectangle: body = "H.R"
        case .line(let value): body = DocumentView.dviDecimal(value) + " H.L"
        case .anchor(let value): body = DocumentView.dviDecimal(value) + " H.A"
        case .border(let value): body = "/HyperBorder {" + DocumentView.dviDecimal(value) + " PDFToDvips} def"
        case .destination(let name):
            // Ghostscript 10.05.1 appends a zero to names containing NUL
            // when passed through cvn. Distinct keys can then disappear.
            // pdfmark accepts a literal byte string for the same XYZ view.
            let conversion = name.bytes.contains(0) ? "" : " cvn"
            body = "[ /View [/XYZ H.V] /Dest (" + name.octal + ")" + conversion + " /DEST pdfmark"
        }
        return "ps:SDict begin " + body + " end"
    }
}

/// A final driver destination. page is one-based, coordinates are bp with
/// the origin at the lower-left of the resolved physical sheet.
///
/// - Experimental: This declaration can change in a minor release.
public struct DVIHyperrefDestination: Codable, Equatable, Sendable {
    public let nameHex: String
    public let page: Int
    public let xBP: Double
    public let yBP: Double
}
