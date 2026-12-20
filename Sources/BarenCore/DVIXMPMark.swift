// hyperxmp's dvips backend builds one named stream in a private namespace.
// These are typed whatsits. Only a complete sequence in the final packed
// last-page hook can contribute a packet to the document.
enum DVIXMPMark: Equatable, Sendable {
    case begin, object, dictionary, packet(String), link, end

    static let start = "ps:SDict begin [ /NamespacePush pdfmark end"
    static let objectDefinition = "ps:SDict begin [ /_objdef {hyxmp@Metadata} /type /stream /OBJ pdfmark end"
    static let streamType = "ps:SDict begin [ {hyxmp@Metadata} 2 dict begin /Type /Metadata def /Subtype /XML def currentdict end  /PUT pdfmark end"
    static let prefix = "ps:SDict begin [ {hyxmp@Metadata} "
    static let suffix = " /PUT pdfmark end"
    static let attach = "ps:SDict begin [ {Catalog} {hyxmp@Metadata} /Metadata pdfmark end"
    static let finish = "ps:SDict begin [ /NamespacePop pdfmark end"

    static func parse(_ text: String, at source: SourcePoint) throws -> Self? {
        guard text.hasPrefix("ps:SDict begin [ ") else { return nil }
        switch text {
        case start: return .begin
        case objectDefinition: return .object
        case streamType: return .dictionary
        case attach: return .link
        case finish: return .end
        default:
            guard text.hasPrefix(prefix + "("), text.hasSuffix(")" + suffix) else { return nil }
            let literal = text.dropFirst(prefix.count + 1).dropLast(suffix.count + 1)
            guard let xml = decode(literal), valid(xml) else {
                throw EngineDiagnostic(point: source, reason: "Unsupported dvips XMP literal")
            }
            return .packet(xml)
        }
    }

    // The driver escapes parentheses in title strings. Only unescaped
    // parentheses change the nesting level of the outer PostScript string.
    private static func decode(_ literal: Substring) -> String? {
        guard literal.utf8.count <= 2 * 65_535 else { return nil }
        var bytes: [UInt8] = []
        var input = literal.utf8.makeIterator(), depth = 0
        while let byte = input.next() {
            guard bytes.count < 65_535 else { return nil }
            if byte == 92 {
                guard let escaped = input.next(), escaped == 40 || escaped == 41 else { return nil }
                bytes.append(escaped)
            } else {
                if byte == 40 { depth += 1 }
                if byte == 41 { depth -= 1 }
                guard (0...64).contains(depth) else { return nil }
                bytes.append(byte)
            }
        }
        guard depth == 0 else { return nil }
        return String(decoding: bytes, as: UTF8.self)
    }

    // Reject controls that require PostScript newline normalization.
    static func valid(_ xml: String) -> Bool {
        guard xml.utf8.count <= 65_535, xml.hasPrefix("<?xpacket begin=\"\u{FEFF}\" id=\"W5M0MpCehiHzreSzNTczkc9d\"?>\n"),
              xml.hasSuffix("<?xpacket end=\"w\"?>\n") else { return false }
        return xml.utf8.allSatisfy { $0 == 9 || $0 == 10 || ($0 >= 32 && $0 != 92) }
    }

    static func assembled(_ marks: [Self]) throws -> String {
        guard marks.count == 6, marks[0] == .begin, marks[1] == .object, marks[2] == .dictionary,
              case .packet(let xml) = marks[3], marks[4] == .link, marks[5] == .end else {
            throw BarenError("Incomplete or out-of-order dvips XMP declarations")
        }
        return xml
    }

    static func payloads(_ xml: String) throws -> [String] {
        guard valid(xml) else { throw BarenError("Invalid DVI metadata packet") }
        // Build a hex string exclusively from data bytes. Never concatenate
        // manuscript text as executable PostScript.
        let alphabet = Array("0123456789abcdef".utf8)
        var hex = [UInt8]()
        hex.reserveCapacity(xml.utf8.count * 2)
        for byte in xml.utf8 {
            hex.append(alphabet[Int(byte >> 4)])
            hex.append(alphabet[Int(byte & 15)])
        }
        return [start, objectDefinition, streamType,
                prefix + "<" + String(decoding: hex, as: UTF8.self) + ">" + suffix, attach, finish]
    }
}
