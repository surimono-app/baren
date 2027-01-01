/// Liang's pattern algorithm for the ASCII alphabet. Custom patterns can
/// represent another language with the same alphabet. Positions count letters
/// before the hyphen; boundary dots never count as letters.
///
/// - Experimental: This declaration can change in a minor release.
public struct TeXHyphenator: Sendable {
    public enum PatternError: Error { case invalidPattern, duplicatePattern, limitExceeded }
    private struct Node: Sendable {
        var children: [UInt8: Int] = [:]
        var weights: [UInt8] = []
    }
    private let nodes: [Node]
    private let exceptions: [String: [Int]]
    public let patternCount: Int

    public init(patterns: [String], exceptions: [String] = []) throws {
        var trie = [Node()]
        guard patterns.count <= 65_535, exceptions.count <= 65_535 else { throw PatternError.limitExceeded }
        for pattern in patterns {
            guard !pattern.isEmpty, pattern.utf8.count <= 127 else { throw PatternError.invalidPattern }
            var index = 0
            var weights: [UInt8] = [0]
            var previousDigit = false
            for c in pattern.utf8 {
                if (48...57).contains(c) {
                    guard !previousDigit else { throw PatternError.invalidPattern }
                    weights[weights.count-1] = c-48
                    previousDigit = true
                } else {
                    guard c == 46 || c == 39 || (97...122).contains(c), weights.count <= 63 else { throw PatternError.invalidPattern }
                    previousDigit = false
                    weights.append(0)
                    if let next = trie[index].children[c] { index = next }
                    else {
                        guard trie.count < 250_000 else { throw PatternError.limitExceeded }
                        trie[index].children[c] = trie.count
                        index = trie.count
                        trie.append(Node())
                    }
                }
            }
            guard index != 0, trie[index].weights.isEmpty else { throw PatternError.duplicatePattern }
            trie[index].weights = weights
        }
        var known: [String: [Int]] = [:]
        for entry in exceptions {
            var letters: [UInt8] = []
            var positions: [Int] = []
            for c in entry.utf8 {
                if c == 45 { positions.append(letters.count) }
                else {
                    guard c == 39 || (97...122).contains(c), letters.count < 63 else { throw PatternError.invalidPattern }
                    letters.append(c)
                }
            }
            guard !letters.isEmpty else { throw PatternError.invalidPattern }
            known[String(decoding: letters, as: UTF8.self)] = positions
        }
        nodes = trie
        self.exceptions = known
        patternCount = patterns.count
    }

    /// The unmodified Plain TeX American English patterns and their exceptions.
    public static let americanEnglish = bundled(PackageResources.hyphen_tex)

    /// Claudio Beccari's Italian patterns. For Italian typography both
    /// minimums are normally two. The caller supplies those TeX parameters.
    public static let italian = bundled(PackageResources.hyph_it_tex)

    private static func bundled(_ bytes: [UInt8]) -> Self {
        let source = String(decoding: bytes, as: UTF8.self)
        let text = source.split(separator: "\n").map { $0.prefix(while: { $0 != "%" }) }.joined(separator: "\n")
        let groups = text.split(separator: "{").dropFirst().map {
            $0.prefix(while: { $0 != "}" }).split(whereSeparator: { $0.isWhitespace }).map(String.init)
        }
        return try! Self(patterns: groups[0], exceptions: groups.count > 1 ? groups[1] : [])
    }

    public func positions(in word: String, leftMinimum: Int = 2, rightMinimum: Int = 3,
                          uppercaseInitial: Bool = true) -> [Int] {
        let bytes = word.utf8
        let left = max(1, min(63, leftMinimum)), right = max(1, min(63, rightMinimum))
        guard bytes.count <= 63, bytes.count >= left + right else { return [] }
        if !uppercaseInitial, let first = bytes.first, (65...90).contains(first) { return [] }
        var letters: [UInt8] = [46]
        letters.reserveCapacity(bytes.count+2)
        for c in bytes {
            if (65...90).contains(c) { letters.append(c+32) }
            else if c == 39 || (97...122).contains(c) { letters.append(c) }
            else { return [] }
        }
        if let found = exceptions[String(decoding: letters.dropFirst(), as: UTF8.self)] {
            return found.filter { $0 >= left && $0 + right <= bytes.count }
        }
        letters.append(46)
        return patternPositions(letters, left: left, right: right, check: {})
    }

    // LuaTeX first checks the word length. For an exception it then uses
    // the entire exception list. Only pattern results use the two minima.
    package func positions(inLuaWord word: [UInt8], left: Int, right: Int, useExceptions: Bool) throws -> [Int] {
        try CompilationDeadline.check()
        guard (1...63).contains(left), (1...63).contains(right),
              (left + right...8_192).contains(word.count),
              word.allSatisfy({ (97...122).contains($0) }) else { return [] }
        if useExceptions, let found = exceptions[String(decoding: word, as: UTF8.self)] { return found }
        return try patternPositions([46] + word + [46], left: left, right: right, check: CompilationDeadline.check)
    }

    // The first and last bytes are boundary dots.
    private func patternPositions(_ letters: [UInt8], left: Int, right: Int,
                                  check: () throws -> Void) rethrows -> [Int] {
        var scores = [UInt8](repeating: 0, count: letters.count+1)
        for start in letters.indices {
            if start.isMultiple(of: 64) { try check() }
            var state = 0
            for i in start..<letters.count {
                guard let next = nodes[state].children[letters[i]] else { break }
                state = next
                let weights = nodes[state].weights
                for j in weights.indices where weights[j] > scores[start+j] { scores[start+j] = weights[j] }
            }
        }
        return (left...(letters.count-2-right)).filter { scores[$0+1] % 2 == 1 }
    }
}
