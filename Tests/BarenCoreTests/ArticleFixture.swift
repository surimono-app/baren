import Foundation

/// Read an article reference as a compact-class test. Match the same
/// literal as the original tests. Declarations with options stay intact.
enum ArticleFixture {
    static func compactSource(at url: URL) throws -> String {
        try String(contentsOf: url, encoding: .utf8)
            .replacingOccurrences(of: #"\documentclass{article}"#, with: #"\documentclass{baren}"#)
    }
}
