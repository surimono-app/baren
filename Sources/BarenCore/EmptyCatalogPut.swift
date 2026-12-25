#if os(WASI)
import FoundationEssentials
#else
import Foundation
#endif

/// A finite empty Catalog dictionary update, never an executable PS program.
enum EmptyCatalogPut {
    static let payload = "ps:SDict begin [ {Catalog}<<>> /PUT pdfmark end"
    static let maximumDeclarations = 1024

    static func validate(_ pages: [Int], pageCount: Int) throws {
        guard pages.count <= maximumDeclarations,
              pages.allSatisfy({ $0 > 0 && $0 <= pageCount }),
              zip(pages, pages.dropFirst()).allSatisfy({ $0 <= $1 }) else {
            throw BarenError("Invalid shipped empty Catalog PUT declarations")
        }
    }
}

/// A nonempty, literal Catalog update scoped to a shipped physical page.
/// Only the final field values are used by the PDF bridge.
///
/// - Experimental: This declaration can change in a minor release.
public struct DVICatalogPut: Codable, Equatable, Sendable {
    public let page: Int
    public let language: String?
    public let displayDocTitle: Bool?

    func payload() throws -> String {
        guard language != nil || displayDocTitle != nil else { throw BarenError("Empty DVI Catalog preferences") }
        var fields = ""
        if let displayDocTitle { fields += "/ViewerPreferences<</DisplayDocTitle \(displayDocTitle)>>" }
        if let language {
            guard DocumentView.acceptsLanguage(language) else { throw BarenError("Invalid DVI Catalog language") }
            fields += "/Lang(" + language + ")"
        }
        return "ps:SDict begin [ {Catalog}<<" + fields + ">> /PUT pdfmark end"
    }

    func apply(to view: inout DocumentView) {
        if let language { view.language = language }
        if let displayDocTitle { view.displayDocTitle = displayDocTitle }
    }

    /// A direct PDF catalog does not imply the presence of a DVI declaration.
    /// Require the shipped events to account for both exported preferences.
    static func prepare(_ document: PageDocument) throws -> (view: String?, puts: [Int: [String]]) {
        let pageCount = document.pages.count
        let declarations = document.dviCatalogPuts ?? []
        guard !declarations.isEmpty else {
            return (try document.documentView?.dviPayload(pageCount: pageCount), [:])
        }
        guard declarations.count <= EmptyCatalogPut.maximumDeclarations - (document.dviEmptyCatalogPuts?.count ?? 0),
              var view = document.documentView else { throw BarenError("Invalid DVI Catalog declarations") }
        var last = 1, selected = DocumentView(), puts: [Int: [String]] = [:]
        for entry in declarations {
            guard entry.page >= last, entry.page <= pageCount else { throw BarenError("Invalid DVI Catalog page") }
            last = entry.page
            puts[last, default: []].append(try entry.payload())
            entry.apply(to: &selected)
        }
        guard view.language == selected.language, view.displayDocTitle == selected.displayDocTitle else {
            throw BarenError("Inconsistent DVI Catalog preferences")
        }
        view.language = nil
        view.displayDocTitle = nil
        return (view.isEmpty ? nil : try view.dviPayload(pageCount: pageCount), puts)
    }
}

extension DocumentViewSpecial {
    static func parseCatalogPut(_ payload: String, at source: SourcePoint) throws -> Self? {
        // Recognize the candidate family before parsing its entire grammar.
        // Never interpret arbitrary objects, operators or nested strings.
        let text = payload.drop(while: {
            $0 == " " || $0 == "\t" || $0 == "\n" || $0 == "\r" || $0 == "\u{b}" || $0 == "\u{c}"
        })
        guard text.hasPrefix("ps:SDict"), text.contains("/PUT") else { return nil }
        func fail(_ reason: String) -> EngineDiagnostic {
            EngineDiagnostic(point: source, reason: "Unsupported Catalog PUT: " + reason)
        }
        guard payload.utf8.count <= 4096 else { throw fail("payload limit exceeded") }
        let bytes = Array(text.utf8)
        var tokens: [String] = [], current: [UInt8] = [], index = 0
        func flush() {
            if !current.isEmpty {
                tokens.append(String(decoding: current, as: UTF8.self))
                current.removeAll(keepingCapacity: true)
            }
        }
        while index < bytes.count {
            let byte = bytes[index]
            switch byte {
            case 9...13, 32: flush()
            case 91, 93, 123, 125: flush(); tokens.append(String(decoding: [byte], as: UTF8.self))
            case 40:
                flush()
                guard let end = bytes[index...].firstIndex(of: 41), end - index <= 7 else {
                    throw fail("invalid language literal")
                }
                let name = String(decoding: bytes[(index + 1)..<end], as: UTF8.self)
                guard DocumentView.acceptsLanguage(name) else { throw fail("invalid language literal") }
                tokens.append("(" + name + ")")
                index = end
            case 47: flush(); current.append(byte)
            case 60, 62:
                flush()
                guard index + 1 < bytes.count, bytes[index + 1] == byte else {
                    throw fail("expected literal dictionary delimiters")
                }
                tokens.append(byte == 60 ? "<<" : ">>"); index += 1
            default:
                guard byte >= 33, byte < 127, ![37, 40, 41, 92].contains(byte) else { throw fail("nonliteral token") }
                current.append(byte)
            }
            guard tokens.count <= 20 else { throw fail("token limit exceeded") }
            index += 1
        }
        flush()
        guard tokens.count >= 11, tokens.prefix(7) == ["ps:SDict", "begin", "[", "{", "Catalog", "}", "<<"],
              tokens.suffix(4) == [">>", "/PUT", "pdfmark", "end"] else { throw fail("expected a Catalog dictionary") }
        if tokens.count == 11 { return Self(operation: .emptyCatalogPut, source: source) }
        var entries = tokens.dropFirst(7).dropLast(4), language: String?, title: Bool?
        while let key = entries.popFirst() {
            switch key {
            case "/Lang" where language == nil:
                guard let name = entries.popFirst(), name.hasPrefix("(") else { throw fail("expected language") }
                language = String(name.dropFirst().dropLast())
            case "/ViewerPreferences" where title == nil:
                guard entries.popFirst() == "<<", entries.popFirst() == "/DisplayDocTitle",
                      let value = entries.popFirst(), value == "true" || value == "false",
                      entries.popFirst() == ">>" else { throw fail("invalid viewer preferences") }
                title = value == "true"
            default: throw fail("unknown or repeated catalog entry")
            }
        }
        return Self(operation: .catalogPut(language, title), source: source)
    }
}
