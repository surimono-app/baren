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

extension DocumentViewSpecial {
    static func parseEmptyCatalogPut(_ payload: String, at source: SourcePoint) throws -> Self? {
        // Recognize the candidate family before parsing its entire grammar.
        // Unknown objects, nonempty dictionaries and extra operators are errors.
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
            guard tokens.count <= 16 else { throw fail("token limit exceeded") }
            index += 1
        }
        flush()
        guard tokens == ["ps:SDict", "begin", "[", "{", "Catalog", "}", "<<", ">>", "/PUT", "pdfmark", "end"] else {
            throw fail("expected only an empty Catalog dictionary")
        }
        return Self(operation: .emptyCatalogPut, source: source)
    }
}
