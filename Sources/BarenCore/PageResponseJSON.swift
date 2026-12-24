#if os(WASI)
import FoundationEssentials
#else
import Foundation
#if compiler(>=6.0) && canImport(Synchronization)
import Dispatch
import Synchronization
#endif
#endif

/// Encode the command response before writing any bytes to stdout. A large
/// page may contain many thousands of paths with their own clip geometry.
/// Keeping the entire intermediate JSON tree as well as the final bytes can
/// exhaust the guest heap even when the response fits the host's limit.
package struct PageResponseJSON {
    private let json: JSONEncoder

    package init() {
        json = JSONEncoder()
        json.outputFormatting = [.sortedKeys]
    }

    /// The command envelope must be a nonempty, flat keyed record.
    package func encode<Response: Encodable>(_ response: Response) throws -> [Data] {
        try object(response)
    }

    private func object<T: Encodable>(_ model: T) throws -> [Data] {
        // Use the synthesized keys and encodeIfPresent behavior of the
        // command, document and page. Only these three flat keyed records
        // are intercepted. All leaf objects use Foundation's normal encoder.
        let fields = Fields(writer: self)
        let remainder = try JSONEncoder().encode(Record(model: model, fields: fields))
        guard remainder == Data("{}".utf8), !fields.values.isEmpty else {
            throw BarenError("Unexpected document encoding shape")
        }
        return try members(fields.values) { $0 }
    }

    private func members<Value>(_ values: [String: Value], encode: (Value) throws -> [Data]) throws -> [Data] {
        var parts = [Data("{".utf8)]
        for (index, item) in values.sorted(by: { $0.key < $1.key }).enumerated() {
            if index != 0 { parts.append(Data(",".utf8)) }
            parts.append(try json.encode(item.key))
            parts.append(Data(":".utf8))
            parts.append(contentsOf: try encode(item.value))
        }
        parts.append(Data("}".utf8))
        return parts
    }

    // Only callers that require contiguous bytes pay for concatenation.
    // A sole owner (standalone JSON) can release each part as it goes.
    static func joined(_ chunks: consuming [Data]) throws -> Data {
        try JobDeadline.check()
        if chunks.count == 1 { return chunks[0] }
        var parts = consume chunks
        var result = Data()
        result.reserveCapacity(parts.reduce(0) { $0 + $1.count })
        for index in parts.indices {
            try JobDeadline.check()
            result.append(parts[index])
            parts[index] = Data()
        }
        try JobDeadline.check()
        return result
    }

    #if !os(WASI) && compiler(>=6.0) && canImport(Synchronization)
    // Only the native PageDocument entry point enables this. Keep the
    // command envelope's bounded chunks and Wasm memory policy unchanged.
    private var nativePages: (([BarenPage]) throws -> [Data])?

    @available(macOS 15, iOS 18, watchOS 11, tvOS 18, visionOS 2, *)
    static func encodeDocument(_ document: PageDocument) throws -> Data {
        try JobDeadline.check()
        return try joined(documentParts(document))
    }

    @available(macOS 15, iOS 18, watchOS 11, tvOS 18, visionOS 2, *)
    static func documentParts(_ document: PageDocument) throws -> [Data] {
        try JobDeadline.check()
        var writer = Self()
        writer.nativePages = pageArray
        let parts = try writer.object(document)
        try JobDeadline.check()
        return parts
    }

    @available(macOS 15, iOS 18, watchOS 11, tvOS 18, visionOS 2, *)
    private static func pageArray(_ pages: [BarenPage]) throws -> [Data] {
        // Worker queues do not inherit the caller's task-local deadline.
        // Check it on the calling task between bounded batches. Each
        // encoder sees one immutable page and holds no lock while working.
        let width = min(4, max(1, ProcessInfo.processInfo.activeProcessorCount))
        var parts = [Data("[".utf8)]
        for start in stride(from: 0, to: pages.count, by: width) {
            try JobDeadline.check()
            let count = min(width, pages.count - start)
            let results = Mutex(Array<Result<[Data], Error>?>(repeating: nil, count: count))
            DispatchQueue.concurrentPerform(iterations: count) { offset in
                // Use the same bounded arrays as the command writer.
                // Large pages need not materialize the whole object graph
                // in each of the concurrent Foundation encoders.
                let page = pages[start + offset]
                let encoded = Result { () throws -> [Data] in
                    let parts = try Self().object(page)
                    // Keep a compact text page as a single fragment.
                    // Even one path or image can carry large nested data.
                    if page.runs.count <= 1024, (page.paintOrder?.count ?? 0) <= 1024,
                       page.rules.count <= 256, page.paths?.isEmpty != false,
                       page.images?.isEmpty != false {
                        return [try Self.joined(parts)]
                    }
                    return parts
                }
                results.withLock { $0[offset] = encoded }
            }
            try JobDeadline.check()
            try results.withLock { batch in
                for item in batch {
                    guard let item else { throw BarenError("Page encoding did not finish") }
                    if parts.count != 1 { parts.append(Data(",".utf8)) }
                    parts.append(contentsOf: try item.get())
                }
            }
        }
        parts.append(Data("]".utf8))
        return parts
    }
    #endif

    private func field<T: Encodable>(_ value: T) throws -> [Data] {
        #if !os(WASI) && compiler(>=6.0) && canImport(Synchronization)
        if let nativePages {
            if T.self == [BarenPage].self, let pages = value as? [BarenPage] {
                return try nativePages(pages)
            }
            // Preserve Foundation's sort order for dynamic dictionary keys.
            return [try json.encode(value)]
        }
        #endif
        if T.self == PageDocument.self { return try object(value) }
        if T.self == [BarenPage].self, let pages = value as? [BarenPage] {
            var parts = [Data("[".utf8)]
            for (index, page) in pages.enumerated() {
                if index != 0 { parts.append(Data(",".utf8)) }
                parts.append(contentsOf: try object(page))
            }
            parts.append(Data("]".utf8))
            return parts
        }
        if T.self == [PagePath].self, let paths = value as? [PagePath] {
            return try batches(paths, direct: PageRecordJSON.path)
        }
        if T.self == [GlyphRun].self, let runs = value as? [GlyphRun] {
            return try batches(runs, direct: PageRecordJSON.glyph)
        }
        if T.self == [PaintStep].self, let order = value as? [PaintStep] {
            return try batches(order, direct: PageRecordJSON.paint)
        }
        if T.self == [PageRule].self, let rules = value as? [PageRule] { return try batches(rules) }
        if T.self == [String: PageRaster].self, let images = value as? [String: PageRaster] {
            return try members(images) { [try json.encode($0)] }
        }
        return [try json.encode(value)]
    }

    private func batches<Element: Encodable>(
        _ values: [Element], direct: ((Element, inout PageRecordJSON) -> Bool)? = nil
    ) throws -> [Data] {
        var writer = PageRecordJSON()
        func encode(_ values: ArraySlice<Element>) throws -> Data {
            if let direct, let bytes = writer.batch(values, write: direct) { return bytes }
            return try json.encode(Array(values))
        }
        let count = 256
        guard values.count > count else { return [try encode(values[...])] }
        var parts = [Data("[".utf8)]
        for start in stride(from: 0, to: values.count, by: count) {
            if start != 0 { parts.append(Data(",".utf8)) }
            let chunk = try encode(values[start..<min(start + count, values.count)])
            // This is a nonempty JSON array. Only remove its brackets.
            parts.append(chunk.dropFirst().dropLast())
        }
        parts.append(Data("]".utf8))
        return parts
    }

    private final class Fields {
        let writer: PageResponseJSON
        var values: [String: [Data]] = [:]
        init(writer: PageResponseJSON) { self.writer = writer }
    }

    private struct Record<Model: Encodable>: Encodable {
        let model: Model
        let fields: Fields
        func encode(to encoder: Encoder) throws {
            try model.encode(to: Collector(base: encoder, fields: fields))
        }
    }

    // Forward unsupported container shapes to the backing encoder. A future
    // change to a record's representation must fail the empty-object check
    // above instead of silently omitting data.
    private struct Collector: Encoder {
        let base: Encoder
        let fields: Fields
        var codingPath: [CodingKey] { base.codingPath }
        var userInfo: [CodingUserInfoKey: Any] { base.userInfo }
        func container<Key: CodingKey>(keyedBy type: Key.Type) -> KeyedEncodingContainer<Key> {
            KeyedEncodingContainer(Members(base: base.container(keyedBy: type), fields: fields))
        }
        func unkeyedContainer() -> UnkeyedEncodingContainer { base.unkeyedContainer() }
        func singleValueContainer() -> SingleValueEncodingContainer { base.singleValueContainer() }
    }

    private struct Members<Key: CodingKey>: KeyedEncodingContainerProtocol {
        var base: KeyedEncodingContainer<Key>
        let fields: Fields
        var codingPath: [CodingKey] { base.codingPath }
        mutating func encodeNil(forKey key: Key) throws {
            fields.values[key.stringValue] = [Data("null".utf8)]
        }
        mutating func encode<T: Encodable>(_ value: T, forKey key: Key) throws {
            fields.values[key.stringValue] = try fields.writer.field(value)
        }
        mutating func nestedContainer<K: CodingKey>(keyedBy type: K.Type, forKey key: Key) -> KeyedEncodingContainer<K> {
            base.nestedContainer(keyedBy: type, forKey: key)
        }
        mutating func nestedUnkeyedContainer(forKey key: Key) -> UnkeyedEncodingContainer {
            base.nestedUnkeyedContainer(forKey: key)
        }
        mutating func superEncoder() -> Encoder { base.superEncoder() }
        mutating func superEncoder(forKey key: Key) -> Encoder { base.superEncoder(forKey: key) }
    }
}
