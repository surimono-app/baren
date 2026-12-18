#if !os(WASI)
import Foundation

/// Locally generated display data. TeX input cannot specify a catalog.
/// See Tools/build_newtx_display.py and Notices/NewTX.md.
public struct NewTXDisplayCatalog: Sendable {
    /// Size of the current catalog. Older, smaller catalogs remain valid
    /// for their original faces. Neither format admits partial downloads.
    public static let byteCount = 3_861_655
    private static let digest = "16abd3b07ded490b9af9abbad05fa4a0cd0b44ed1b47043580e050ad31945ddb"
    private static let previousDigest = "b27011d8cfa9896ebddf21bef96951240d15e43581f7bc33f3f8b8801b2b802b"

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

    public init(data: Data) throws {
        let expected: (sha256: String, names: Set<String>)
        switch data.count {
        case Self.byteCount: expected = (Self.digest, NewTXFonts.names)
        case 3_136_599: expected = (Self.previousDigest, NewTXFonts.legacyNames)
        default: throw BarenError("Unexpected NewTX display catalog. See Notices/NewTX.md")
        }
        guard DisplayCatalogDigest.sha256(data) == expected.sha256 else {
            throw BarenError("Unexpected NewTX display catalog. See Notices/NewTX.md")
        }
        let file = try JSONDecoder().decode(Catalog.self, from: data)
        guard file.format == "baren-newtx-display-v1", Set(file.faces.keys) == expected.names,
              file.faces.values.allSatisfy({ $0.slots.count == 256 && $0.paths.count == 256 }) else {
            throw BarenError("Incomplete NewTX display data")
        }
        faces = file.faces
        notice = file.notice
    }

    func displayFaces(_ names: Set<String>, in document: PageDocument) throws -> [String: String] {
        for page in document.pages {
            for run in page.runs {
                guard let name = run.texFont, names.contains(name) else { continue }
                guard let face = faces[name] else { throw BarenError("Missing NewTX display face " + name) }
                guard let slot = run.texSlot, let path = face.paths[Int(slot)],
                      !path.isEmpty || face.slots[Int(slot)][run.text] != nil else {
                    throw BarenError("Unavailable NewTX display slot in " + name)
                }
            }
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        var used: [String: String] = [:]
        for name in names {
            guard let face = faces[name] else { throw BarenError("Missing NewTX display face " + name) }
            used[name] = String(decoding: try encoder.encode(face), as: UTF8.self)
        }
        return used
    }
}
#endif
