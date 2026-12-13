// A group saves the whole TeX state. In a document with thousands of
// definitions, changing one local meaning must not copy every macro body.
// Array and Dictionary are both copy-on-write: a snapshot shares the array,
// and a first write copies the directory and just the affected bucket.
// The partition uses the same Hashable equivalence as TeXSymbol lookup.
// Bucket positions and iteration order are local to this process.
struct TeXDefinitions {
    private static let bucketCount = 128
    private var buckets = Array(repeating: [TeXSymbol: TeXMeaning](), count: bucketCount)

    private static func bucket(_ key: TeXSymbol) -> Int {
        key.hashValue & (bucketCount - 1)
    }

    subscript(key: TeXSymbol) -> TeXMeaning? {
        get { buckets[Self.bucket(key)][key] }
        set { buckets[Self.bucket(key)][key] = newValue }
    }

    @discardableResult
    mutating func removeValue(forKey key: TeXSymbol) -> TeXMeaning? {
        buckets[Self.bucket(key)].removeValue(forKey: key)
    }

    mutating func fillMissing(from defaults: TeXDefinitions) {
        for i in buckets.indices where !defaults.buckets[i].isEmpty {
            if buckets[i].isEmpty {
                buckets[i] = defaults.buckets[i]
            } else {
                buckets[i].merge(defaults.buckets[i]) { existing, _ in existing }
            }
        }
    }

    var entries: FlattenSequence<[[TeXSymbol: TeXMeaning]]> { buckets.joined() }
}
