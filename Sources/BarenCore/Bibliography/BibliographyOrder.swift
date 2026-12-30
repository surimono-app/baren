/// Stable Unicode ordering of prepared bibliography fields. Supply plain
/// text in the order of the sorting template, for example an author's
/// reading, then a title. This API does not expand TeX or read a database.
///
/// - Experimental: This declaration can change in a minor release.
public enum BibliographyOrder {
    /// The pinned English, German and French profiles use the default
    /// table. Spanish and Swedish use their standard order. Japanese uses
    /// kana and JIS X 0208 order, without inferring pronunciations.
    public enum Language: String, Sendable {
        case english = "en-US"
        case german = "de-DE"
        case french = "fr-FR"
        case spanish = "es-ES"
        case swedish = "sv-SE"
        case japanese = "ja-JP"

        fileprivate var collation: BibliographyCollation {
            switch self {
            case .english, .german, .french: return .standard
            case .spanish: return .spanish
            case .swedish: return .swedish
            case .japanese: return .japanese
            }
        }
    }

    public enum CaseOrder: Sendable {
        case upperFirst
        case lowerFirst
        /// Compare only primary and secondary weights, like Biber's
        /// sortcase=false. This also ignores other distinctions at the
        /// last two levels, including hiragana versus katakana.
        case ignoreCase
    }

    /// Return a permutation of the zero-based row indices in ascending
    /// order. The selected language and case order apply to every field.
    /// Each field is compared at every requested level before moving
    /// to the next field. All rows are retained, including equivalent ones,
    /// in their original order for ties. An empty field is a valid value.
    ///
    /// Supply at most 8,192 rows of the same width (1...16 fields each).
    /// The total limits are 1 MiB of UTF-8 and 1,048,576 collation elements.
    /// Each field allows 16,384 NFD scalars and 65,536 elements.
    /// Throws a BarenError on invalid dimensions or resource exhaustion.
    /// Row and field numbers in error messages start at one.
    /// Observes task cancellation and the current Baren time budget.
    public static func sortedIndices(
        of rows: [[String]], language: Language, caseOrder: CaseOrder = .upperFirst
    ) throws -> [Int] {
        try order(rows, language: language, caseOrder: caseOrder, checkpoint: JobDeadline.check)
    }

    static func order(_ rows: [[String]], language: Language, caseOrder: CaseOrder,
                      checkpoint: () throws -> Void) throws -> [Int] {
        try checkpoint()
        guard rows.count <= 8192 else { throw BarenError("Bibliography exceeds 8192 rows") }
        guard let width = rows.first?.count else { return [] }
        guard (1...16).contains(width) else { throw BarenError("Expected 1 to 16 bibliography fields per row") }
        for (i, row) in rows.enumerated() {
            if i & 255 == 255 { try checkpoint() }
            guard row.count == width else {
                throw BarenError("Bibliography row \(i + 1) has \(row.count) fields, expected \(width)")
            }
        }

        let collation = language.collation
        var remainingBytes = 1_048_576
        var remainingElements = 1_048_576
        var keys: [BibliographyKey] = []
        keys.reserveCapacity(rows.count * width)
        for (i, row) in rows.enumerated() {
            for (j, value) in row.enumerated() {
                try checkpoint()
                let length = value.utf8.count
                guard length <= remainingBytes else {
                    throw BarenError("Bibliography exceeds 1 MiB of UTF-8 at row \(i + 1), field \(j + 1)")
                }
                remainingBytes -= length
                let key: BibliographyKey
                do {
                    key = try BibliographyKey(value, collation: collation, upperFirst: caseOrder == .upperFirst,
                                              remainingTotal: &remainingElements, checkpoint: checkpoint)
                } catch BibliographyKey.Failure.size {
                    throw BarenError("Bibliography row \(i + 1), field \(j + 1) exceeds 16384 NFD scalars or 65536 elements")
                } catch BibliographyKey.Failure.total {
                    throw BarenError("Bibliography exceeds 1048576 elements at row \(i + 1), field \(j + 1)")
                } catch BibliographyKey.Failure.work {
                    throw BarenError("Bibliography scan limit exceeded at row \(i + 1), field \(j + 1)")
                } catch BibliographyKey.Failure.table {
                    throw BarenError("Invalid embedded bibliography collation table")
                }
                keys.append(key)
            }
        }

        // Each input is keyed only once. Keep the caller's identifiers
        // separate from String equality, even for canonically equal text.
        try checkpoint()
        let full = caseOrder != .ignoreCase
        let result = try rows.indices.sorted { a, b in
            try checkpoint()
            for field in 0..<width {
                let x = keys[a * width + field]
                let y = keys[b * width + field]
                if let before = try precedes(x.primary, y.primary, checkpoint) { return before }
                if let before = try precedes(x.secondary, y.secondary, checkpoint) { return before }
                if full {
                    if let before = try precedes(x.tertiary, y.tertiary, checkpoint) { return before }
                    if let before = try precedes(x.fourth, y.fourth, checkpoint) { return before }
                }
            }
            return a < b
        }
        try checkpoint()
        return result
    }

    private static func precedes(_ a: [UInt16], _ b: [UInt16],
                                 _ checkpoint: () throws -> Void) throws -> Bool? {
        for i in 0..<min(a.count, b.count) {
            if i & 1023 == 1023 { try checkpoint() }
            if a[i] != b[i] { return a[i] < b[i] }
        }
        return a.count == b.count ? nil : a.count < b.count
    }
}
