// Standalone UAX #15 check. See Notices/Unicode/README.md for data and build instructions.
// Compare scalar sequences, since Swift String equality treats canonical equivalents as equal.
import Foundation

@main
enum CheckXeNormalization {
    enum Failure: Error {
        case invalidRow(Int)
        case mismatch(line: Int, column: Int, composing: Bool)
        case unexpectedScalar(UInt32)
        case incomplete
        case usage
        case wrongVersion
    }

    enum Form {
        case nfc, nfd, bibliography
    }

    static func combiningClasses(_ path: String) throws -> [UInt8] {
        var values = [UInt8](repeating: 0, count: 0x110000)
        let data = try String(contentsOfFile: path, encoding: .utf8)
        for (index, row) in data.split(separator: "\n").enumerated() {
            let columns = row.split(separator: ";", omittingEmptySubsequences: false)
            guard columns.count == 15, let scalar = Int(columns[0], radix: 16),
                  values.indices.contains(scalar), let value = UInt8(columns[3]) else {
                throw Failure.invalidRow(index + 1)
            }
            values[scalar] = value
        }
        guard values.filter({ $0 != 0 }).count == 922 else { throw Failure.incomplete }
        return values
    }

    static func verify(_ input: String, _ expected: String, form: Form, classes: [UInt8]) throws -> Bool {
        if form == .bibliography {
            let actual = try CanonicalUnicode.collationUnits(input, limit: 65_536, checkpoint: {})
            return actual.lazy.map(\.scalar).elementsEqual(expected.unicodeScalars) &&
                   actual.allSatisfy { $0.order == classes[Int($0.scalar.value)] }
        }
        let composing = form == .nfc
        let actual = try XeCanonical.normalize(input, composing: composing, limit: 65_536, checkpoint: {})
        return actual.utf8.elementsEqual(expected.utf8)
    }

    static func main() {
        do { try run() }
        catch {
            FileHandle.standardError.write(Data("Normalization test failed: \(error)\n".utf8))
            exit(1)
        }
    }

    static func run() throws {
        let arguments = CommandLine.arguments.dropFirst()
        let bibliography = arguments.count == 2 && arguments.first == "--bibliography"
        guard arguments.isEmpty || bibliography else { throw Failure.usage }
        let classes: [UInt8]
        if bibliography, let path = arguments.last { classes = try combiningClasses(path) }
        else { classes = [] }
        let version = bibliography ? "15.0.0" : "15.1.0"
        let modes: [Form] = bibliography ? [.bibliography] : [.nfc, .nfd]
        var listed = [Bool](repeating: false, count: 0x110000)
        var part = -1
        var line = 0
        var rows = 0
        while let text = readLine() {
            line += 1
            if line == 1, text != "# NormalizationTest-\(version).txt" { throw Failure.wrongVersion }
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
                for mode in modes {
                    let composing = mode == .nfc
                    let target = (index < 3 ? 1 : 3) + (composing ? 0 : 1)
                    if try !verify(source, forms[target], form: mode, classes: classes) {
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
            for mode in modes {
                if try !verify(source, source, form: mode, classes: classes) {
                    throw Failure.unexpectedScalar(scalar.value)
                }
            }
            remaining += 1
        }
        guard part == 3, rows == 19_074, remaining == 1_095_035 else { throw Failure.incomplete }
        if bibliography {
            print("Unicode 15.0.0 passed \(rows * 5 + remaining) bibliography NFD checks")
        } else {
            print("Unicode 15.1.0 passed \(rows * 10 + remaining * 2) NFC/NFD checks")
        }
    }
}
