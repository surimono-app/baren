/// A direct pdfTeX bookmark in preorder. The absolute value of count is the
/// number of immediate children. A negative count initially closes the item.
public struct PDFOutline: Codable, Sendable, Equatable {
    public let target: String
    public let title: String
    public let count: Int
    /// Preserve a source byte order mark even when the decoded title fits
    /// in PDFDocEncoding. Older documents leave this hint absent.
    public let titleUTF16BE: Bool?
    /// True only when no shipped page has the target. The bookmark keeps
    /// its title and place in the tree, but a PDF file gives it no action.
    public internal(set) var unresolved: Bool? = nil

    // pdf_print_str preserves an already delimited literal or complete
    // hexadecimal string. Otherwise pdfTeX supplies the parentheses.
    fileprivate static func titleBytes(_ text: String) throws -> HyperrefStringBytes? {
        guard text.utf8.count <= 32_768, text.utf8.allSatisfy({ $0 < 128 }) else { return nil }
        if text.first == "<", text.last == ">", text.utf8.count.isMultiple(of: 2) {
            let hex = text.dropFirst().dropLast()
            if hex.allSatisfy({ $0.isHexDigit }) {
                return try HyperrefStringBytes(hex: hex.lowercased())
            }
        }
        let literal = text.first == "(" && text.last == ")" ? text : "(" + text + ")"
        var reader = HyperrefPositionTokens(bytes: Array(literal.utf8))
        guard case .string(let bytes)? = try reader.next(), reader.cursor == reader.bytes.count else { return nil }
        return try HyperrefStringBytes(bytes)
    }

    static func finalized(_ items: [Self], targets: ShippedDestinations) throws -> [Self] {
        var result = items
        var remaining: [(index: Int, missing: Int)] = []
        for (index, item) in items.enumerated() {
            if !targets.contains(item.target) { result[index].unresolved = true }
            if !remaining.isEmpty { remaining[remaining.count - 1].missing -= 1 }
            if item.count != 0 {
                guard remaining.count < 64 else { throw BarenError("Excessive PDF outline depth") }
                remaining.append((index, abs(item.count)))
            }
            while remaining.last?.missing == 0 { remaining.removeLast() }
        }
        // pdfTeX's open_subentries walks the actual child chains at EOF.
        // In particular, hyperref may count the same children for two
        // bookmarks with the same destination. Keep the original preorder
        // and open flags. PageDocument stores direct, not visible, counts.
        for (index, missing) in remaining where missing > 0 {
            let item = items[index]
            let children = abs(item.count) - missing
            guard children > 0 else { throw BarenError("Incomplete PDF outline tree") }
            result[index] = Self(target: item.target, title: item.title, count: item.count < 0 ? -children : children,
                                 titleUTF16BE: item.titleUTF16BE, unresolved: result[index].unresolved)
        }
        return result
    }
}

extension EngineJob {
    // Unlike a link whatsit, an outline writes immediately, even in a box
    // which is never shipped. Its destination can be on a future page.
    func scanPDFOutline(at source: SourcePoint) throws {
        // A measurement or a replay of a running field must never issue
        // a second immediate write for a command in the page template.
        guard !isMeasuringNativeColumn, !isPackingRunningHead, !isPackingRunningPageMaterial,
              !isPackingStandardOutputLayer, !isRunningNativeCustomOutput else {
            throw fail("Unsupported PDF outline in an output template", at: source)
        }
        guard pdfResources.outlines.count < 65_535, try glueKeyword("goto"), try glueKeyword("name") else {
            throw fail("Unsupported PDF outline action or attributes", at: source)
        }
        let name = try expandedPDFText()
        guard PDFLinkAnnotation.validName(name) else {
            throw fail("Unsupported PDF outline destination", at: source)
        }
        let count = try glueKeyword("count") ? try integer() : 0
        guard (-65_535...65_535).contains(count) else { throw fail("Invalid PDF outline count", at: source) }
        let text = try expandedPDFText()
        guard let bytes = try? PDFOutline.titleBytes(text), let title = bytes.documentText, !title.isEmpty else {
            throw fail("Unsupported PDF outline title", at: source)
        }
        pdfResources.outlineBytes += title.utf8.count + name.utf8.count + 32
        guard pdfResources.outlineBytes <= 4_194_304 else { throw fail("Excessive PDF outline data", at: source) }
        try checkPDFHeader(at: source)
        pdfResources.namedDestinations.insert(name)
        pdfResources.outlines.append(.init(target: name, title: title, count: count,
                                          titleUTF16BE: bytes.bytes.starts(with: [0xfe, 0xff]) ? true : nil))
    }
}
