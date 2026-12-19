#if !os(WASI)
import Foundation

/// Layout-independent, checked display data. The host selects a concrete
/// catalog and its expected digest before any font or path is decoded.
struct LocalDisplayCatalog: Sendable {
    private struct Face: Codable, Sendable {
        let id: String
        let fonts: [String]
        let slots: [[String: Int]]
        let paths: [String?]
    }

    private struct Catalog: Decodable {
        let format: String
        let faces: [String: Face]
        let notice: String
    }

    private let faces: [String: Face]
    let notice: String

    private let family: String

    init(data: Data, digest: String, family: String, format: String, names: Set<String>, invalid: String) throws {
        self.family = family
        guard DisplayCatalogDigest.sha256(data) == digest else { throw BarenError(invalid) }
        let file = try JSONDecoder().decode(Catalog.self, from: data)
        guard file.format == format, Set(file.faces.keys) == names,
              file.faces.values.allSatisfy({ $0.slots.count == 256 && $0.paths.count == 256 }) else {
            throw BarenError("Incomplete \(family) display data")
        }
        faces = file.faces
        notice = file.notice
    }

    func displayFaces(_ names: Set<String>, in document: PageDocument) throws -> [String: String] {
        for page in document.pages {
            for run in page.runs {
                guard let name = run.texFont, names.contains(name) else { continue }
                guard let face = faces[name] else { throw BarenError("Missing \(family) display face " + name) }
                guard let slot = run.texSlot, let path = face.paths[Int(slot)],
                      !path.isEmpty || face.slots[Int(slot)][run.text] != nil else {
                    throw BarenError("Unavailable \(family) display slot in " + name)
                }
            }
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        var used: [String: String] = [:]
        for name in names {
            guard let face = faces[name] else { throw BarenError("Missing \(family) display face " + name) }
            used[name] = String(decoding: try encoder.encode(face), as: UTF8.self)
        }
        return used
    }
}
#endif
