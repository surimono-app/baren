// Standalone UAX #15 check. See Notices/Unicode/README.md for data and build instructions.
// Compare scalar sequences, since Swift String equality treats canonical equivalents as equal.
@main
enum CheckXeNormalization {
    enum Failure: Error {
        case invalidRow(Int)
        case mismatch(line: Int, column: Int, composing: Bool)
        case unexpectedScalar(UInt32)
        case incomplete
    }

    static func verify(_ input: String, _ expected: String, composing: Bool) throws -> Bool {
        let actual = try XeCanonical.normalize(input, composing: composing, limit: 65_536, checkpoint: {})
        return actual.utf8.elementsEqual(expected.utf8)
    }

    static func main() throws {
        var listed = [Bool](repeating: false, count: 0x110000)
        var part = -1
        var line = 0
        var rows = 0
        while let text = readLine() {
            line += 1
            let data = text.prefix { $0 != "#" }
            if data.allSatisfy({ $0.isWhitespace }) { continue }
            if data.hasPrefix("@Part") {
                let number = data.dropFirst(5).prefix { $0.isNumber }
                guard Int(number) == part + 1 else { throw Failure.invalidRow(line) }
                part += 1
                continue
            }
            let columns = data.split(separator: ";", omittingEmptySubsequences: false)
            guard part >= 0, columns.count == 6, columns[5].allSatisfy({ $0.isWhitespace }) else {
                throw Failure.invalidRow(line)
            }
            let forms = try columns.prefix(5).map { column -> String in
                var form = String.UnicodeScalarView()
                for code in column.split(whereSeparator: { $0.isWhitespace }) {
                    guard let value = UInt32(code, radix: 16), let scalar = Unicode.Scalar(value) else {
                        throw Failure.invalidRow(line)
                    }
                    form.append(scalar)
                }
                if form.isEmpty { throw Failure.invalidRow(line) }
                return String(form)
            }
            if part == 1 {
                guard let c = forms[0].unicodeScalars.first, forms[0].unicodeScalars.count == 1 else {
                    throw Failure.invalidRow(line)
                }
                listed[Int(c.value)] = true
            }
            for (index, source) in forms.enumerated() {
                for composing in [true, false] {
                    let target = (index < 3 ? 1 : 3) + (composing ? 0 : 1)
                    if try !verify(source, forms[target], composing: composing) {
                        throw Failure.mismatch(line: line, column: index + 1, composing: composing)
                    }
                }
            }
            rows += 1
        }
        var remaining = 0
        for i in listed.indices where !listed[i] {
            guard let scalar = Unicode.Scalar(i) else { continue }
            let source = String(scalar)
            for composing in [false, true] {
                if try !verify(source, source, composing: composing) {
                    throw Failure.unexpectedScalar(scalar.value)
                }
            }
            remaining += 1
        }
        guard part == 3, rows == 19_074, remaining == 1_095_035 else { throw Failure.incomplete }
        print("Unicode 15.1.0 passed \(rows * 10 + remaining * 2) NFC/NFD checks")
    }
}
