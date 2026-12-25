/// A named GoTo or literal URI annotation in page coordinates. The four edges are absolute
/// so a reader frame can round each edge once. Absence of a PDF appearance
/// entry is distinct from explicitly selecting a zero-width border.
public struct PDFLinkAnnotation: Codable, Equatable, Sendable {
    public struct Appearance: Codable, Equatable, Sendable {
        public internal(set) var borderWidthBP: Int?
        public internal(set) var highlight: String?
        public internal(set) var color: [Double]?
        public internal(set) var flags: Int?
    }

    /// The local destination is empty only for an explicit URI action.
    public let target: String
    public internal(set) var uri: String? = nil
    public let leftSP, topSP, rightSP, bottomSP: Int64
    public let appearance: Appearance
    /// pdfTeX can emit a degenerate /Rect for an intervening zero-sized box.
    /// Preserve it for PDF export without creating a browser hit target.
    public internal(set) var zeroAreaContinuation: Bool? = nil
    /// True only when no shipped page has the named destination. The edges
    /// and appearance remain, but a PDF file gives the link no action.
    public internal(set) var unresolved: Bool? = nil

    func mapEdges(_ transform: (Int64) -> Int64) -> Self {
        Self(target: target, uri: uri, leftSP: transform(leftSP), topSP: transform(topSP),
             rightSP: transform(rightSP), bottomSP: transform(bottomSP), appearance: appearance,
             zeroAreaContinuation: zeroAreaContinuation, unresolved: unresolved)
    }

    static func validURI(_ address: String) -> Bool {
        // hyperref also writes an unqualified mailbox literally when passed
        // to \url. Never invent a scheme or resolve it against a file path.
        HDvipsAnnotation.acceptsURI(address) || HDvipsAnnotation.acceptsURI("mailto:" + address)
    }

    // The fixed hpdftex.def action form only. In particular no additional
    // actions, arbitrary dictionary entries or executable PDF content.
    static func uriAction(_ text: String) throws -> (address: String, printFlag: Bool)? {
        guard text.utf8.count <= 8192 else { return nil }
        var reader = HyperrefPositionTokens(bytes: Array(text.utf8), allowDictionary: true)
        func name(_ key: String) -> HyperrefPositionTokens.Token { .name(Array(key.utf8)) }
        guard try reader.next() == name("Subtype"), try reader.next() == name("Link") else { return nil }
        var key = try reader.next()
        let printFlag = key == name("F")
        if printFlag {
            guard try reader.next() == .atom([52]) else { return nil }
            key = try reader.next()
        }
        guard key == name("A"), try reader.next() == .openDictionary,
              try reader.next() == name("Type"), try reader.next() == name("Action"),
              try reader.next() == name("S"), try reader.next() == name("URI"),
              try reader.next() == name("URI"), case .string(let bytes)? = try reader.next(),
              try reader.next() == .closeDictionary, try reader.next() == nil else { return nil }
        let address = String(decoding: bytes, as: UTF8.self)
        guard validURI(address) else { return nil }
        return (address, printFlag)
    }

    static func validName(_ name: String) -> Bool {
        !name.isEmpty && name.utf8.count <= 256 &&
            !["pages", "baren-paper-style", "baren-document", "baren-document-view"].contains(name) &&
            name.utf8.allSatisfy { byte in
                switch byte {
                // hyperref uses a literal '*' for unnumbered headings.
                case 42, 45, 46, 48...57, 58, 65...90, 95, 97...122: return true
                default: return false
                }
            }
    }
}

extension PDFLinkAnnotation.Appearance {
    static func parse(_ text: String) -> Self? {
        guard let words = PDFWords.read(text) else { return nil }
        var remaining = words[...], result = Self()
        func take(_ word: String) -> Bool {
            guard remaining.first == word else { return false }
            remaining.removeFirst()
            return true
        }
        func component() -> Double? {
            guard let token = remaining.popFirst(), token.utf8.count <= 16,
                  token.utf8.allSatisfy({ $0 == 46 || (48...57).contains($0) }),
                  let value = Double(token), (0...1).contains(value) else { return nil }
            return value
        }
        while let key = remaining.popFirst() {
            switch key {
            case "/Border" where result.borderWidthBP == nil:
                guard take("["), take("0"), take("0"), let width = remaining.popFirst(),
                      width == "0" || width == "1", take("]") else { return nil }
                result.borderWidthBP = width == "0" ? 0 : 1
            case "/H" where result.highlight == nil:
                guard let value = remaining.popFirst(), ["/N", "/I", "/O", "/P"].contains(value) else { return nil }
                result.highlight = String(value.dropFirst())
            case "/C" where result.color == nil:
                guard take("["), let red = component(), let green = component(), let blue = component(),
                      take("]") else { return nil }
                result.color = [red, green, blue]
            case "/F" where result.flags == nil:
                guard take("4") else { return nil }
                result.flags = 4
            default: return nil
            }
        }
        return result
    }
}

// Two adjacent hboxes can have identical baselines and dimensions.
// pdfTeX creates a separate rectangle in each box for a running link.
// Paragraph lines bind their own continuation rectangles. Reject
// endpoints in separate nested boxes to keep their hit areas distinct.
final class PDFLinkBox: Sendable, Equatable {
    enum Role { case ordinary, lineNumber, header, footer, picture }
    let role: Role

    init(_ role: Role = .ordinary) { self.role = role }

    static func == (lhs: PDFLinkBox, rhs: PDFLinkBox) -> Bool { lhs === rhs }
}

extension Fragment {
    mutating func bindPDFLink(to owner: inout PDFLinkBox?) {
        guard case .pdfLink(var boundary) = mark, boundary.box == nil else { return }
        if owner == nil { owner = PDFLinkBox() }
        boundary.box = owner
        mark = .pdfLink(boundary)
    }
}

// Pair the two synthetic edges of one line break by identity. A copy or
// split of the containing list must not turn an orphan edge into a link.
final class PDFLinkContinuation: Sendable, Equatable {
    let action: PDFLinkBoundary.Start
    let source: SourcePoint

    init(_ action: PDFLinkBoundary.Start, at source: SourcePoint) {
        self.action = action
        self.source = source
    }

    static func == (lhs: PDFLinkContinuation, rhs: PDFLinkContinuation) -> Bool { lhs === rhs }
}

/// A link is a pair of nonpainting whatsits. Both positions follow the
/// containing box, including glue, copies and any subsequent page break.
package struct PDFLinkBoundary: Sendable, Equatable {
    struct Start: Sendable, Equatable {
        let target: String
        var uri: String? = nil
        let appearance: PDFLinkAnnotation.Appearance
        let reservation: Int
    }
    let start: Start?
    let source: SourcePoint
    var box: PDFLinkBox?
    var height: Int64?
    var depth: Int64?
    var continuation: PDFLinkContinuation?
}

extension EngineJob {
    func scanPDFLink(start: Bool, at source: SourcePoint) throws -> PDFLinkBoundary {
        guard document, !isPackingStandardOutputLayer, !isPackingRunningHead,
              !isPackingRunningPageMaterial, !inMathMode, try inHorizontalList() else {
            throw fail("A PDF link requires a horizontal list", at: source)
        }
        guard start else { return PDFLinkBoundary(start: nil, source: source) }
        // Reserve before expanding the attributes. The previous last-link
        // number remains visible to the scanner until the action is complete.
        guard pdfResources.linkReservations < 65_535 else {
            throw fail("PDF link reservation limit exceeded", at: source)
        }
        let number: Int?
        if pageProbe?.physicalShipoutCount == 0, !dviOutput.firstHookChecked {
            number = nextPDFObjectNumber()
        } else { number = nil }
        pdfResources.linkReservations += 1
        let style = try glueKeyword("attr") ? try expandedPDFText() : ""
        guard var appearance = PDFLinkAnnotation.Appearance.parse(style) else {
            throw fail("Unsupported PDF link attributes", at: source)
        }
        if try glueKeyword("user") {
            let text = try expandedPDFText()
            guard let action = try? PDFLinkAnnotation.uriAction(text),
                  !action.printFlag || appearance.flags == nil else {
                throw fail("Unsupported PDF user link action", at: source)
            }
            if action.printFlag { appearance.flags = 4 }
            pdfResources.lastLink = number
            return PDFLinkBoundary(start: .init(target: "", uri: action.address, appearance: appearance,
                                                reservation: pdfResources.linkReservations), source: source)
        }
        guard try glueKeyword("goto"), try glueKeyword("name") else {
            throw fail("Unsupported PDF link action or dimensions", at: source)
        }
        let target = try expandedPDFText()
        guard PDFLinkAnnotation.validName(target) else {
            throw fail("Unsupported PDF link destination name", at: source)
        }
        // The optional window keywords consume leading spaces even when
        // absent. Both require an external file action in pdfTeX.
        guard try !glueKeyword("newwindow"), try !glueKeyword("nonewwindow") else {
            throw fail("Unsupported window option on a local PDF link", at: source)
        }
        pdfResources.lastLink = number
        return PDFLinkBoundary(start: .init(target: target, appearance: appearance,
                                            reservation: pdfResources.linkReservations), source: source)
    }
}

/// Keep the instruction out of the inline size of ordinary page rules.
final class PackedPDFLink: Sendable, Equatable {
    static func == (lhs: PackedPDFLink, rhs: PackedPDFLink) -> Bool { lhs.boundary == rhs.boundary }
    let boundary: PDFLinkBoundary
    init(_ boundary: PDFLinkBoundary) { self.boundary = boundary }
}

// Only the live, single-column LaTeX page program packs these two
// actual horizontal lists at the same hlist depth as the body lines.
struct PDFRunningFields: Sendable {
    let width: Int64
    let headHeight: Int64
    let headDepth: Int64
    let headOffset: Int64
    let footHeight: Int64
    let footDepth: Int64
}

extension BarenPage {
    // Never search past a float, write carrier, rule, or other page ink.
    // A page edge must be the exact start/end of a continued line.
    func edgeLink(incoming: Bool, role: PDFLinkBox.Role) -> PDFLinkContinuation? {
        guard let step = incoming ? paintOrder?.first : paintOrder?.last,
              step.kind == "rule", rules.indices.contains(step.index),
              let node = rules[step.index].pdfLink?.boundary,
              (node.start != nil) == incoming, node.box?.role == role else { return nil }
        return node.continuation
    }

    mutating func appendRunningField(_ field: BarenPage, x: Int64, y: Int64, ink: RGBComponents?,
                                     fields: PDFRunningFields?, header: Bool, link: PDFLinkContinuation?) {
        let owner = PDFLinkBox(header ? .header : .footer)
        func edge(_ opening: Bool, on page: inout BarenPage) {
            guard let fields, let link else { return }
            let height = header ? fields.headHeight : fields.footHeight
            let depth = header ? fields.headDepth : fields.footDepth
            guard fields.width > 0, height + depth > 0 else { return }
            let node = PDFLinkBoundary(start: opening ? link.action : nil, source: link.source,
                box: owner, height: height, depth: depth, continuation: link)
            page.trackPaintOrder(forAnchorsOnly: true)
            page.paintOrder?.append(PaintStep(kind: "rule", index: page.rules.count))
            let baseline = y + (header ? fields.headOffset : 0)
            page.rules.append(PageRule(xSP: x + (opening ? 0 : fields.width), ySP: baseline,
                widthSP: 0, heightSP: 0, pdfLink: PackedPDFLink(node)))
        }
        edge(true, on: &self)
        if let ink { appendColor(.pushRGB(ink)) }
        appendContents(of: field, x: x, y: y)
        if ink != nil { appendColor(.pop) }
        edge(false, on: &self)
    }
}

struct PDFLinkShipout {
    private var pending: (start: PDFLinkBoundary.Start, x: Int64, y: Int64, height: Int64, depth: Int64, box: PDFLinkBox?, point: SourcePoint)?
    private(set) var continuation: PDFLinkContinuation?
    private var result: [PDFLinkAnnotation] = []

    init(continuation: PDFLinkContinuation? = nil) {
        self.continuation = continuation
    }

    mutating func consume(_ node: PDFLinkBoundary, atX x: Int64, y: Int64, margin: Int64) throws {
        guard let height = node.height, let depth = node.depth else {
            throw EngineDiagnostic(point: node.source, reason: "Missing PDF link box dimensions")
        }
        if let start = node.start {
            guard continuation === node.continuation else {
                throw EngineDiagnostic(point: node.source, reason: "Separated PDF link continuation")
            }
            continuation = nil
            guard pending == nil else { throw EngineDiagnostic(point: node.source, reason: "Unsupported nested PDF links") }
            pending = (start, x, y, height, depth, node.box, node.source)
            return
        }
        guard let open = pending else {
            throw EngineDiagnostic(point: node.source, reason: "PDF link end without a shipped start")
        }
        guard open.box == node.box, open.y == y, open.height == height, open.depth == depth else {
            throw EngineDiagnostic(point: node.source, reason: "PDF link crosses unsupported lines or boxes")
        }
        let left = open.x - margin, right = x + margin, top = y - height - margin, bottom = y + depth + margin
        let degenerate = left == right || top == bottom
        guard left <= right, top <= bottom, result.count < 65_535,
              !degenerate || ((node.box?.role == .lineNumber || node.box?.role == .picture)
                              && node.continuation != nil && margin == 0) else {
            throw EngineDiagnostic(point: node.source, reason: "Invalid PDF link rectangle or too many links")
        }
        result.append(PDFLinkAnnotation(target: open.start.target, uri: open.start.uri, leftSP: left, topSP: top, rightSP: right,
                                        bottomSP: bottom, appearance: open.start.appearance,
                                        zeroAreaContinuation: degenerate ? true : nil))
        pending = nil
        continuation = node.continuation
    }

    func finish(continuing outgoing: PDFLinkContinuation? = nil) throws -> [PDFLinkAnnotation]? {
        if let open = continuation ?? outgoing, continuation !== outgoing {
            throw EngineDiagnostic(point: open.source, reason: "PDF link across physical pages is unsupported")
        }
        if let open = pending {
            throw EngineDiagnostic(point: open.point, reason: "Unclosed PDF link at page boundary")
        }
        return result.isEmpty ? nil : result
    }
}
