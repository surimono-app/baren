// Compare the full non-ignorable data on stdin. See Notices/Unicode/README.md.
// The Unicode test file specifies three levels. The bibliography engine's
// optional fourth level and upper-first option have separate tests.
import Foundation

@main
enum CheckBibliographyWeights {
    enum Failure: Error {
        case invalidInput(Int)
        case mismatch(Int)
        case incomplete
    }

    static func main() {
        do { try run() }
        catch {
            print("Collation check failed: \(error)")
            exit(1)
        }
    }

    static func run() throws {
        var number = 0, strings = 0, numeric = 0
        var version = false, header = false
        while let line = readLine() {
            number += 1
            if line == "# CollationTest_NON_IGNORABLE.txt" { header = true }
            if line == "# UCA Version: 13.0.0" { version = true }
            if line.isEmpty || line.hasPrefix("#") { continue }
            guard version && header,
                  let separator = line.firstIndex(of: ";"),
                  let start = line.lastIndex(of: "["),
                  separator < start, line.hasSuffix("]") else { throw Failure.invalidInput(number) }
            let levels = line[line.index(after: start)..<line.index(before: line.endIndex)]
                .split(separator: "|", omittingEmptySubsequences: false)
            guard levels.count == 4, levels[3].isEmpty else { throw Failure.invalidInput(number) }

            var input = String.UnicodeScalarView()
            var prefix: [[UInt16]] = [[], [], []]
            var raw = false
            for token in line[..<separator].split(separator: " ") {
                guard let n = UInt32(token, radix: 16) else { throw Failure.invalidInput(number) }
                if let scalar = Unicode.Scalar(n) {
                    input.append(scalar)
                } else if (0xD800...0xDFFF).contains(n) && input.isEmpty && !raw {
                    // Thirty rows start with a surrogate. Exercise the numeric
                    // lookup alone there. Never substitute U+FFFD in the string.
                    guard BibliographyWeights.available else { throw Failure.incomplete }
                    raw = true
                    BibliographyWeights.single(n).apply { element in
                        if element.primary != 0 { prefix[0].append(element.primary) }
                        if element.secondary != 0 { prefix[1].append(element.secondary) }
                        if element.tertiary != 0 { prefix[2].append(element.tertiary) }
                    }
                } else {
                    throw Failure.invalidInput(number)
                }
            }
            let key = try BibliographyKey(String(input), upperFirst: false, checkpoint: {})
            for (level, weights) in [key.primary, key.secondary, key.tertiary].enumerated() {
                let expected = try levels[level].split(separator: " ").map { token -> UInt16 in
                    guard let value = UInt16(token, radix: 16) else { throw Failure.invalidInput(number) }
                    return value
                }
                guard prefix[level] + weights == expected else { throw Failure.mismatch(number) }
            }
            if raw { numeric += 1 }
            else { strings += 1 }
        }
        guard strings == 207_239 && numeric == 30 else { throw Failure.incomplete }
        print("DUCET 13.0.0: \(strings) strings and \(numeric) numeric-prefix checks passed")
    }
}
