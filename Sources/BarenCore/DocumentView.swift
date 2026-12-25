#if os(WASI)
import FoundationEssentials
#else
import Foundation
#endif

/// Document-open settings shared by the dvips DOCVIEW and direct PDF drivers.
/// Language and the title preference belong only to the PDF catalog.
/// Coordinates are PDF default-user-space points, not TeX scaled points.
public struct DocumentView: Codable, Equatable, Sendable {
#if hasAttribute(nonexhaustive)
    @nonexhaustive
#endif
    public enum PageMode: String, Codable, Sendable { case useNone = "UseNone", useOutlines = "UseOutlines", useThumbs = "UseThumbs" }
    public struct Destination: Codable, Equatable, Sendable {
#if hasAttribute(nonexhaustive)
        @nonexhaustive
#endif
        public enum Kind: String, Codable, Sendable { case fit = "Fit", fitH = "FitH", fitV = "FitV", xyz = "XYZ" }
        public let page: Int
        public let kind: Kind
        public let parameters: [Double?]
    }
    public internal(set) var pageMode: PageMode?
    public internal(set) var destination: Destination?
    public internal(set) var language: String?
    public internal(set) var displayDocTitle: Bool?

    var isEmpty: Bool {
        pageMode == nil && destination == nil && language == nil && displayDocTitle == nil
    }

    // This finite subset accepts a short ASCII language and optional region.
    // Keep the grammar in sync with validate_document_view in webkit_pdf.py.
    static func acceptsLanguage(_ value: String) -> Bool {
        guard (2...6).contains(value.utf8.count) else { return false }
        let parts = value.utf8.split(separator: 45, omittingEmptySubsequences: false)
        return (parts.count == 1 || (parts.count == 2 && parts[1].count == 2))
            && (2...3).contains(parts[0].count)
            && parts.allSatisfy { $0.allSatisfy { (65...90).contains($0) || (97...122).contains($0) } }
    }

    func validate(pageCount: Int? = nil) throws {
        guard !isEmpty else { throw BarenError("Empty DOCVIEW is unsupported") }
        if let language, !Self.acceptsLanguage(language) { throw BarenError("Unsupported PDF catalog language") }
        if let destination {
            let arity = destination.kind == .fit ? 0 : destination.kind == .xyz ? 3 : 1
            guard destination.page > 0, destination.page <= 65_535,
                  destination.parameters.count == arity,
                  destination.parameters.allSatisfy({ number in
                      guard let number else { return true }
                      return number.isFinite && abs(number) <= 999_999
                          && (number == 0 || abs(number) >= 0.0001)
                          && Self.normalizedNumber(Float(number)) == number
                  }) else {
                throw BarenError("Unsupported DOCVIEW destination")
            }
            if let pageCount, destination.page > pageCount {
                throw BarenError("DOCVIEW destination refers to an unshipped page")
            }
        }
    }

    /// The accepted decimal domain uses at most six significant input digits.
    /// Normalize its binary32 real to six decimal digits from exact IEEE bits,
    /// without depending on a locale or a printf implementation. More precise
    /// input remains outside this finite driver profile.
    static func normalizedNumber(_ value: Float) -> Double {
        decimal(value, roundTrip: false)
    }

    // Ghostscript writes a real with six significant digits if the value
    // round-trips to binary32. Computed H.V operands may require nine.
    static func decimal(_ value: Float, roundTrip: Bool) -> Double {
        if value == 0 { return 0 }
        let bits = value.bitPattern
        let exponent = Int((bits >> 23) & 255)
        let significand = (bits & 0x7fffff) | (exponent == 0 ? 0 : 0x800000)
        let power = exponent == 0 ? -149 : exponent - 150
        // Exact value = significand * 2^power. Decimal integers are tiny
        // here: at most 150 digits for the supported binary32 domain.
        var digits = String(significand).utf8.reversed().map { Int($0 - 48) }
        let factor = power < 0 ? 5 : 2
        for _ in 0..<abs(power) {
            var carry = 0
            for i in digits.indices {
                let product = digits[i] * factor + carry
                digits[i] = product % 10
                carry = product / 10
            }
            while carry > 0 { digits.append(carry % 10); carry /= 10 }
        }
        digits.reverse()
        let scale = max(0, -power)
        let sign = bits & 0x80000000 == 0 ? "" : "-"
        func rounded(_ count: Int) -> Double {
            let kept = min(count, digits.count)
            var coefficient = digits.prefix(kept).reduce(Int64(0)) { $0 * 10 + Int64($1) }
            if digits.count > kept {
                let next = digits[kept]
                let roundUp = next > 5 || next == 5 && (digits.dropFirst(kept + 1).contains(where: { $0 != 0 }) || coefficient % 2 != 0)
                if roundUp { coefficient += 1 }
            }
            // A bounded IEEE float and at most nine digits always produce
            // a finite decimal here; no manuscript string is concatenated.
            return Double(sign + String(coefficient) + "e" + String(digits.count - kept - scale))!
        }
        let short = rounded(6)
        return roundTrip && Float(short) != value ? rounded(9) : short
    }

    // This is used only after checking the finite range of each protocol.
    // A valid decimal may have a shortest binary32 spelling with an exponent.
    static func dviDecimal<T: BinaryFloatingPoint & LosslessStringConvertible>(_ value: T) -> String {
        if value.rounded(.towardZero) == value { return String(Int(value)) }
        let text = String(value)
        let parts = text.lowercased().split(separator: "e")
        guard parts.count == 2, let exponent = Int(parts[1]) else { return text }
        let sign = parts[0].first == "-" ? "-" : ""
        let mantissa = sign.isEmpty ? String(parts[0]) : String(parts[0].dropFirst())
        let decimal = mantissa.firstIndex(of: ".") ?? mantissa.endIndex
        let position = mantissa.distance(from: mantissa.startIndex, to: decimal) + exponent
        let digits = mantissa.filter { $0 != "." }
        if position <= 0 { return sign + "0." + String(repeating: "0", count: -position) + digits }
        if position >= digits.count { return sign + digits + String(repeating: "0", count: position - digits.count) }
        let split = digits.index(digits.startIndex, offsetBy: position)
        return sign + digits[..<split] + "." + digits[split...]
    }

    /// Emit only validated names and finite numeric operands, never source PS.
    func dviPayload(pageCount: Int) throws -> String {
        guard language == nil, displayDocTitle == nil else {
            throw BarenError("Classic DVI: direct PDF viewer preferences and language are unsupported")
        }
        try validate(pageCount: pageCount)
        var fields: [String] = []
        if let pageMode { fields += ["/PageMode", "/" + pageMode.rawValue] }
        if let destination {
            fields += ["/Page", String(destination.page), "/View", "[/" + destination.kind.rawValue]
            fields += destination.parameters.map { value in
                guard let value else { return "null" }
                return Self.dviDecimal(value)
            }
            fields.append("]")
        }
        return "ps:SDict begin [ " + fields.joined(separator: " ") + " /DOCVIEW pdfmark end"
    }
}

/// A bounded document metadata declaration remains material until its box ships.
package struct DocumentViewSpecial: Equatable, Sendable {
    enum Operation: Equatable, Sendable {
        case documentView(DocumentView)
        case emptyCatalogPut
        case catalogPut(String?, Bool?)
        case xmp(DVIXMPMark)
    }
    let operation: Operation
    let source: SourcePoint
    var value: DocumentView? {
        if case .documentView(let value) = operation { return value }
        return nil
    }

    static func parse(_ payload: String, at source: SourcePoint) throws -> Self? {
        let text = String(payload.drop(while: { $0.isWhitespace })
            .reversed().drop(while: { $0.isWhitespace }).reversed())
        guard text.hasPrefix("ps:SDict"), text.contains("/DOCVIEW") else { return nil }
        func fail(_ reason: String) -> EngineDiagnostic { EngineDiagnostic(point: source, reason: "Unsupported DOCVIEW: " + reason) }
        guard text.utf8.count <= 4096 else { throw fail("payload limit exceeded") }
        // Slash names and brackets are PS token boundaries, including in the
        // compact PageMode /UseOutlines/Page spelling used by hyperref.
        var tokens: [String] = [], current = ""
        func flush() { if !current.isEmpty { tokens.append(current); current = "" } }
        for scalar in text.unicodeScalars {
            if scalar.value == 32 || (9...13).contains(scalar.value) { flush() }
            else if scalar == "[" || scalar == "]" { flush(); tokens.append(String(scalar)) }
            else if scalar == "/" { flush(); current = "/" }
            else {
                guard scalar.value < 127, scalar.value >= 33,
                      !"(){}<>%\\".unicodeScalars.contains(scalar) else { throw fail("nonliteral token") }
                current.unicodeScalars.append(scalar)
            }
        }
        flush()
        guard tokens.count <= 64, tokens.count >= 7,
              Array(tokens.prefix(3)) == ["ps:SDict", "begin", "["],
              Array(tokens.suffix(3)) == ["/DOCVIEW", "pdfmark", "end"] else { throw fail("expected a bounded pdfmark declaration") }
        let fields = Array(tokens.dropFirst(3).dropLast(3))
        var i = 0, seen: Set<String> = []
        var mode: DocumentView.PageMode?, page: Int?, kind: DocumentView.Destination.Kind?
        var parameters: [Double?] = []
        func next() throws -> String {
            guard i < fields.count else { throw fail("missing field operand") }
            defer { i += 1 }; return fields[i]
        }
        func number(_ token: String) throws -> Double? {
            if token == "null" { return nil }
            let digits = token.first == "+" || token.first == "-" ? token.dropFirst() : token[...]
            guard token.utf8.count <= 64, digits.contains(where: { $0 >= "0" && $0 <= "9" }),
                  digits.allSatisfy({ $0 == "." || ($0 >= "0" && $0 <= "9") }),
                  digits.filter({ $0 == "." }).count <= 1,
                  let value = Double(token), value.isFinite, abs(value) <= 999_999,
                  let real = Float(token), real.isFinite else { throw fail("expected a bounded decimal or null") }
            let significant = digits.filter { $0 != "." }.drop(while: { $0 == "0" })
                .reversed().drop(while: { $0 == "0" })
            // The reference driver's decimal reader and its PDF exponent
            // formatting have additional rounding at these boundaries.
            // Keep them explicit instead of claiming a general PS real parser.
            guard real == 0 || abs(real) >= Float(0.0001) else { throw fail("small nonzero coordinates are unsupported") }
            guard significant.count <= 6 else { throw fail("decimal precision exceeds six significant digits") }
            return DocumentView.normalizedNumber(real)
        }
        while i < fields.count {
            let key = try next()
            guard seen.insert(key).inserted else { throw fail("duplicate field") }
            switch key {
            case "/PageMode":
                let token = try next()
                guard token.first == "/", let value = DocumentView.PageMode(rawValue: String(token.dropFirst())) else { throw fail("PageMode") }
                mode = value
            case "/Page":
                let token = try next()
                guard !token.isEmpty, token.allSatisfy({ $0 >= "0" && $0 <= "9" }),
                      let value = Int(token), value > 0, value <= 65_535 else { throw fail("Page must be a positive integer") }
                page = value
            case "/View":
                guard try next() == "[" else { throw fail("View must be a literal array") }
                let token = try next()
                guard token.first == "/", let value = DocumentView.Destination.Kind(rawValue: String(token.dropFirst())) else { throw fail("View name") }
                kind = value
                let count = value == .fit ? 0 : value == .xyz ? 3 : 1
                for _ in 0..<count { parameters.append(try number(next())) }
                guard try next() == "]" else { throw fail("View operand count") }
            default: throw fail("unknown field " + key)
            }
        }
        guard (page == nil) == (kind == nil) else { throw fail("Page and View must occur together") }
        let destination = page.flatMap { page in kind.map { DocumentView.Destination(page: page, kind: $0, parameters: parameters) } }
        let value = DocumentView(pageMode: mode, destination: destination)
        do { try value.validate() } catch { throw fail(String(describing: error)) }
        return Self(operation: .documentView(value), source: source)
    }

    static func resolve(_ document: PageDocument, applies: Bool) throws -> PageDocument {
        var selected = document.documentView
        var catalogPuts = document.dviEmptyCatalogPuts ?? []
        var preferences = document.dviCatalogPuts ?? []
        var pages: [BarenPage] = []
        for (pageIndex, original) in document.pages.enumerated() {
            guard original.rules.contains(where: { $0.documentView != nil }) else { pages.append(original); continue }
            var page = original, rules: [PageRule] = [], indices: [Int] = []
            for rule in original.rules {
                indices.append(rules.count)
                if rule.documentView == nil { rules.append(rule) }
            }
            let order = original.paintOrder ?? original.rules.indices.map { PaintStep(kind: "rule", index: $0) }
                + original.runs.indices.map { PaintStep(kind: "run", index: $0) }
            page.paintOrder = try order.compactMap { step in
                guard step.kind == "rule" else { return step }
                if let special = original.rules[step.index].documentView {
                    guard applies else { return nil }
                    switch special.operation {
                    case .documentView(let value):
                        if selected == nil { selected = value }
                        else {
                            if let mode = value.pageMode { selected?.pageMode = mode }
                            if let destination = value.destination { selected?.destination = destination }
                        }
                    case .xmp:
                        throw EngineDiagnostic(point: special.source, reason: "Misplaced dvips XMP declaration")
                    case .catalogPut(let language, let title):
                        guard catalogPuts.count + preferences.count < EmptyCatalogPut.maximumDeclarations else {
                            throw EngineDiagnostic(point: special.source, reason: "Catalog PUT declaration limit exceeded")
                        }
                        let entry = DVICatalogPut(page: pageIndex + 1, language: language, displayDocTitle: title)
                        var view = selected ?? DocumentView()
                        entry.apply(to: &view)
                        selected = view
                        preferences.append(entry)
                    case .emptyCatalogPut:
                        guard catalogPuts.count + preferences.count < EmptyCatalogPut.maximumDeclarations else {
                            throw EngineDiagnostic(point: special.source, reason: "Empty Catalog PUT declaration limit exceeded")
                        }
                        catalogPuts.append(pageIndex + 1)
                    }
                    return nil
                }
                return PaintStep(kind: "rule", index: indices[step.index])
            }
            page.rules = rules; pages.append(page)
        }
        try selected?.validate(pageCount: pages.count)
        try EmptyCatalogPut.validate(catalogPuts, pageCount: pages.count)
        return PageDocument(version: document.version, units: document.units, producer: document.producer,
                            pages: pages, inputs: document.inputs, messages: document.messages,
                            dviHeaderFiles: document.dviHeaderFiles, dviPGFPrologs: document.dviPGFPrologs,
                            pdfGlyphToUnicodeMappings: document.pdfGlyphToUnicodeMappings,
                            pdfGenerateUnicode: document.pdfGenerateUnicode, pdfInfo: document.pdfInfo,
                            pdfMetadataXML: document.pdfMetadataXML,
                            documentView: selected,
                            dviEmptyCatalogPuts: catalogPuts.isEmpty ? nil : catalogPuts,
                            dviCatalogPuts: preferences.isEmpty ? nil : preferences)
    }
}
