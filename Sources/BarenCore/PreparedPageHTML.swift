#if !os(WASI)
import Foundation

/// A validated page template and the original JSON. The CLI can write
/// directly to its unpublished generation without constructing a second
/// document-sized string or an encoded copy of that string.
package struct PreparedPageHTML {
    private let before: String
    // Each encoder fragment contains complete UTF-8 scalars, even
    // when a JSON array is split across multiple fragments.
    private let chunks: [Data]
    private let after: String

    init(template: String, values: [String: String], pages: Data) throws {
        try self.init(template: template, values: values, chunks: [pages])
    }

    init(template: String, values: [String: String], chunks: [Data]) throws {
        // Inspect the trusted template only. Inserted data is never markup
        // to scan for another marker.
        var slots: [(Range<String.Index>, String?)] = []
        let placeholder = "__BAREN_PAGE_JSON__"
        guard values[placeholder] == nil else { throw BarenError("Reserved page JSON marker") }
        for key in Array(values.keys) + [placeholder] {
            guard let range = template.range(of: key, options: .literal),
                  template[range.upperBound...].range(of: key, options: .literal) == nil else {
                throw BarenError("Invalid HTML template marker: " + key)
            }
            slots.append((range, values[key]))
        }
        var text = ""
        var prefix = ""
        var cursor = template.startIndex
        for (range, value) in slots.sorted(by: { $0.0.lowerBound < $1.0.lowerBound }) {
            try JobDeadline.check()
            guard cursor <= range.lowerBound else { throw BarenError("Overlapping HTML template markers") }
            text.append(contentsOf: template[cursor..<range.lowerBound])
            if let value {
                text.append(value)
            } else {
                prefix = text
                text = ""
            }
            cursor = range.upperBound
        }
        text.append(contentsOf: template[cursor...])
        self.before = prefix
        self.chunks = chunks
        self.after = text
    }

    func string() throws -> String {
        try JobDeadline.check()
        var html = ""
        var size = before.utf8.count + after.utf8.count
        for pages in chunks {
            try JobDeadline.check()
            size += pages.withUnsafeBytes { bytes in
                bytes.reduce(bytes.count) { $0 + ($1 == 0x3c ? 5 : 0) }
            }
        }
        html.reserveCapacity(size)
        html.append(before)
        try writeJSON { html.append(String(decoding: $0, as: UTF8.self)) }
        html.append(after)
        try JobDeadline.check()
        return html
    }

    package func write(to emit: (Data) throws -> Void) throws {
        try JobDeadline.check()
        try emit(Data(before.utf8))
        try writeJSON(emit)
        try JobDeadline.check()
        try emit(Data(after.utf8))
        try JobDeadline.check()
    }

    // Each slice ends at a UTF-8 scalar boundary. U+003C cannot appear as
    // a byte in any other scalar. Do not split or interpret JSON escapes.
    private func writeJSON(_ emit: (Data) throws -> Void) throws {
        for pages in chunks { try writeJSON(pages, emit) }
    }

    private func writeJSON(_ pages: Data, _ emit: (Data) throws -> Void) throws {
        var start = pages.startIndex
        while start < pages.endIndex {
            try JobDeadline.check()
            var end = min(start + 64 * 1024, pages.endIndex)
            while end > start && end < pages.endIndex && pages[end] & 0xc0 == 0x80 { end -= 1 }
            guard end > start else { throw BarenError("Invalid UTF-8 boundary in page data") }
            let chunk = pages[start..<end]
            let escaped: Data? = chunk.withUnsafeBytes { (bytes: UnsafeRawBufferPointer) in
                guard var next = bytes.firstIndex(of: 0x3c) else { return nil }
                var result = [UInt8]()
                result.reserveCapacity(bytes.count)
                var cursor = 0
                while true {
                    result.append(contentsOf: bytes[cursor..<next])
                    result.append(contentsOf: "\\u003c".utf8)
                    cursor = next + 1
                    guard let index = bytes[cursor...].firstIndex(of: 0x3c) else { break }
                    next = index
                }
                result.append(contentsOf: bytes[cursor...])
                return Data(result)
            }
            try emit(escaped ?? chunk)
            start = end
        }
    }
}
#endif
