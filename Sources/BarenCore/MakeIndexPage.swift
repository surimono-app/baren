/// Ordering and notation for the default MakeIndex English page-number profile.
/// A book can switch from roman-numbered front matter to Arabic pages and to
/// appendix pages such as A-3. Component notation affects range eligibility.
struct MakeIndexPage: Equatable {
    enum Kind: Character {
        case lowerRoman = "r", decimal = "n", lowerLetter = "a", upperRoman = "R", upperLetter = "A"

        var rankWidth: Int {
            switch self {
            case .lowerLetter, .upperLetter: 26
            default: 10000
            }
        }
    }

    struct Component: Equatable {
        let kind: Kind
        let value: Int
        let position: Int
    }

    let spelling: String
    let components: [Component]

    func precedes(_ other: Self) -> Bool {
        components.lexicographicallyPrecedes(other.components) { $0.position < $1.position }
    }

    /// In MakeIndex a large decimal and an alphabetic component can receive the
    /// same rank. Refuse ambiguous prefixes so two chapters never collapse.
    func conflicts(with other: Self) -> Bool {
        for (a, b) in zip(components, other.components) {
            if a.position != b.position { return false }
            if a != b { return true }
        }
        return false
    }

    func hasSameSeries(as other: Self) -> Bool {
        components.count == other.components.count &&
        components.last?.kind == other.components.last?.kind &&
        components.dropLast().elementsEqual(other.components.dropLast())
    }

    func follows(_ previous: Self) -> Bool {
        hasSameSeries(as: previous) && components.last!.value == previous.components.last!.value + 1
    }

    /// MakeIndex disambiguates a single I/V/X/L/C/D/M using earlier entries at
    /// the same component depth. Keep this state local to one index invocation.
    struct Scanner {
        private var lastKind = [Kind?](repeating: nil, count: 10)

        private let compositor: String
        private let offsets: [Kind: Int]

        init(_ syntax: MakeIndexStyle.Syntax) {
            compositor = syntax.compositor
            var rank = 0
            var table: [Kind: Int] = [:]
            for character in syntax.pagePrecedence {
                let kind = Kind(rawValue: character)!
                table[kind] = rank
                rank += kind.rankWidth
            }
            offsets = table
        }

        private func component(_ kind: Kind, _ value: Int, line: Int) throws -> Component {
            guard let offset = offsets[kind] else {
                throw BarenError("Index line \(line): This page numbering style is disabled by page_precedence")
            }
            return Component(kind: kind, value: value, position: value + offset)
        }

        mutating func read(_ text: Substring, line: Int) throws -> MakeIndexPage {
            let fields = text.split(separator: compositor, omittingEmptySubsequences: false)
            guard (1...lastKind.count).contains(fields.count), !fields.contains(where: { $0.isEmpty }) else {
                throw BarenError("Index line \(line): Expected one to ten page components separated by hyphens")
            }
            var components: [Component] = []
            for (depth, field) in fields.enumerated() {
                let component = try readComponent(field, previous: lastKind[depth], line: line)
                lastKind[depth] = component.kind
                components.append(component)
            }
            return MakeIndexPage(spelling: String(text), components: components)
        }

        private func readComponent(_ text: Substring, previous: Kind?, line: Int) throws -> Component {
            let first = text.utf8.first!
            if (48...57).contains(first) {
                guard text.utf8.count <= 9, text.utf8.allSatisfy({ (48...57).contains($0) }),
                      let value = Int(text), String(value) == text else {
                    throw BarenError("Index line \(line): Expected an unpadded decimal page of at most nine digits")
                }
                return try component(.decimal, value, line: line)
            }
            let upper = (65...90).contains(first)
            guard upper || (97...122).contains(first) else {
                throw BarenError("Index line \(line): Invalid page component '\(text)'")
            }
            let roman: Kind = upper ? .upperRoman : .lowerRoman
            let letter: Kind = upper ? .upperLetter : .lowerLetter
            let word = text.uppercased()
            let characters = word.utf8
            if offsets[roman] != nil, (upper ? text == word : text == text.lowercased()),
               characters.allSatisfy({ Self.romanValues[$0] != nil }),
               characters.count > 1 || offsets[letter] == nil || previous == roman ||
                (previous != letter && [73, 86, 88].contains(characters.first!)) {
                // Read the conventional subtractive spelling (I..MMMCMXCIX).
                // Different spellings with equal ranks make duplicate resolution
                // order-dependent; reject them before writing a misleading index.
                guard characters.count <= 15 else {
                    throw BarenError("Index line \(line): Roman page exceeds 3999")
                }
                var value = 0
                var greatest = 0
                for character in characters.reversed() {
                    let n = Self.romanValues[character]!
                    value += n < greatest ? -n : n
                    greatest = max(greatest, n)
                }
                guard (1...3999).contains(value), Self.romanString(value) == word else {
                    throw BarenError("Index line \(line): Invalid canonical Roman page '\(text)'")
                }
                return try component(roman, value, line: line)
            }
            guard text.utf8.count == 1 else {
                throw BarenError("Index line \(line): Expected a Roman numeral or a single page letter in '\(text)'")
            }
            return try component(letter, Int(first - (upper ? 65 : 97)), line: line)
        }

        private static let romanValues: [UInt8: Int] = [73: 1, 86: 5, 88: 10, 76: 50, 67: 100, 68: 500, 77: 1000]
        private static func romanString(_ n: Int) -> String {
            let digits = [(1000,"M"),(900,"CM"),(500,"D"),(400,"CD"),(100,"C"),(90,"XC"),
                          (50,"L"),(40,"XL"),(10,"X"),(9,"IX"),(5,"V"),(4,"IV"),(1,"I")]
            var remainder = n
            var result = ""
            for (value, spelling) in digits {
                while remainder >= value {
                    result += spelling
                    remainder -= value
                }
            }
            return result
        }
    }
}
