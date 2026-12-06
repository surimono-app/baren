#if os(WASI)
import FoundationEssentials
#else
import Foundation
#endif

/// TeX Live's pLaTeX base classes contain JIS X 0208 and ASCII runs separated
/// by ISO-2022-JP escapes. The byte stream is valid UTF-8 (entirely ASCII);
/// retain the original file in portable projects and decode only for TeX input.
enum PTeXSourceEncoding {
    static func decode(_ file: TeXInputFile, path: String) throws -> TeXInputFile {
        switch file {
        case .text(let text), .decodedUTF8(let text, _): return .text(try decode(text, path: path))
        case .bytes(let bytes):
            guard bytes.contains(27) else { return file }
            let source = file.forTeX()
            guard source.text.contains("\u{1b}$") else { return file }
            var output = Data()
            try transcode(source.text, path: path) { scalar, originalOffset in
                if let originalOffset, source.rawOctets.contains(originalOffset) {
                    output.append(UInt8(scalar.value))
                } else {
                    output.append(contentsOf: scalar.utf8)
                }
            }
            return TeXInputFile(data: output)
        }
    }

    static func decode(_ input: String, path: String) throws -> String {
        guard input.contains("\u{1b}$") else { return input }
        var output = String.UnicodeScalarView()
        try transcode(input, path: path) { scalar, _ in output.append(scalar) }
        return String(output)
    }

    private static func transcode(_ input: String, path: String,
                                  emit: (Unicode.Scalar, Int?) -> Void) throws {
        let scalars = input.unicodeScalars
        var cursor = scalars.startIndex
        var kanji = false, offset = 0
        var line = 1, column = 1
        func error() -> EngineDiagnostic {
            EngineDiagnostic(point: SourcePoint(file: path, line: line, column: column),
                             reason: "Invalid or unsupported ISO-2022-JP sequence in pTeX input")
        }
        func next() -> Unicode.Scalar? {
            guard cursor < scalars.endIndex else { return nil }
            let scalar = scalars[cursor]
            scalars.formIndex(after: &cursor)
            offset += 1
            return scalar
        }
        while let first = next() {
            if first == "\u{1b}" {
                guard let mode = next(), let end = next() else { throw error() }
                if mode == "$" && (end == "B" || end == "@") { kanji = true }
                else if mode == "(" && (end == "B" || end == "J") { kanji = false }
                else { throw error() }
            } else if kanji {
                guard (33...126).contains(first.value), let second = next(), (33...126).contains(second.value) else { throw error() }
                let jis = Int(first.value << 8 | second.value)
                guard let scalar = Unicode.Scalar(PTeXCharacters.convert(jis + 0x8080, using: "toucs")) else { throw error() }
                emit(scalar, nil)
                column += 1
            } else {
                emit(first, offset - 1)
                if first == "\n" { line += 1; column = 1 } else { column += 1 }
            }
        }
    }
}
