// Unicode Standard Annex #15. The tables and Hangul arithmetic are shared by
// Native and WASI. Never use host collation or String equality for scalar identity.
typealias XeCanonical = CanonicalUnicode

enum CanonicalUnicode {
    enum Failure: Error { case limit }
    enum Context { case unicode, xeInputLine }
    typealias Scalar = Unicode.Scalar

    struct Unit {
        let scalar: Scalar
        let order: UInt8
    }

    private static let pairs: [UInt64: Scalar] = {
        var result: [UInt64: Scalar] = [:]
        let data = XeCanonicalTables.decompositions
        for i in stride(from: 0, to: data.count, by: 3) where data[i + 2] < 0x80000000 {
            result[key(data[i + 1], data[i + 2])] = Scalar(data[i])!
        }
        return result
    }()

    private static func key(_ x: UInt32, _ y: UInt32) -> UInt64 {
        UInt64(x) << 21 | UInt64(y)
    }

    // Greatest first word less than or equal to the target, or nil.
    private static func search(_ table: [UInt32], _ value: UInt32) -> Int? {
        var start = 0
        var end = table.count / 3
        while start < end {
            let mid = start + (end - start) / 2
            if table[mid * 3] <= value { start = mid + 1 }
            else { end = mid }
        }
        return start > 0 ? (start - 1) * 3 : nil
    }

    private static func order(_ value: UInt32) -> UInt8 {
        if value < 128 { return 0 }
        let classes = XeCanonicalTables.classes
        guard let i = search(classes, value), value <= classes[i + 1] else { return 0 }
        return UInt8(classes[i + 2])
    }

    private static let leading: UInt32 = 0x1100, vowel: UInt32 = 0x1161
    private static let trailing: UInt32 = 0x11A7, first: UInt32 = 0xAC00
    private static let leads: UInt32 = 19, vowels: UInt32 = 21, tails: UInt32 = 28
    private static let step = vowels * tails
    private static let end = first + leads * step

    // Recursive decomposition is bounded by generation from an acyclic
    // map with at most four final scalars for any Unicode 15.1 input.
    private static func split(_ c: Scalar, into result: inout [Unit]) {
        let n = c.value
        if n < 128 {
            result.append(Unit(scalar: c, order: 0))
        } else if first <= n && n < end {
            let s = n - first
            result.append(Unit(scalar: Scalar(leading + s / step)!, order: 0))
            result.append(Unit(scalar: Scalar(vowel + (s % step) / tails)!, order: 0))
            let t = s % tails
            if t != 0 {
                result.append(Unit(scalar: Scalar(trailing + t)!, order: 0))
            }
        } else {
            let data = XeCanonicalTables.decompositions
            if let i = search(data, n), data[i] == n {
                split(Scalar(data[i + 1])!, into: &result)
                let b = data[i + 2] & 0x7fffffff
                if b != 0 { split(Scalar(b)!, into: &result) }
            } else {
                result.append(Unit(scalar: c, order: order(n)))
            }
        }
    }

    private static func compose(_ a: UInt32, _ b: UInt32) -> Scalar? {
        if a >= leading, a < leading + leads, b >= vowel, b < vowel + vowels {
            return Scalar(first + ((a - leading) * vowels + (b - vowel)) * tails)
        }
        if a >= first, a < end, (a - first) % tails == 0,
           b > trailing, b < trailing + tails {
            return Scalar(a + (b - trailing))
        }
        if b < 128 { return nil }
        return pairs[key(a, b)]
    }

    // Swift's stable sort preserves the source order of equal classes.
    // Poll during comparisons as well as traversal of long combining runs.
    private static func orderMarks(_ units: inout [Unit], from first: Int,
                                   checkpoint: () throws -> Void) throws {
        var start = first
        var sorted = true
        var last: UInt8 = 0
        for i in first...units.count {
            if i & 1023 == 1023 { try checkpoint() }
            let current = i == units.count ? 0 : units[i].order
            if current == 0 {
                if !sorted {
                    var count = 0
                    try units[start..<i].sort {
                        count += 1
                        if count & 1023 == 0 { try checkpoint() }
                        return $0.order < $1.order
                    }
                }
                start = i + 1
                sorted = true
            } else if current < last { sorted = false }
            last = current
        }
    }

    /// Ordered NFD units for one field, with combining classes
    /// retained for matching collation elements. No bibliography or TeX I/O.
    static func collationUnits(_ text: String, limit: Int,
                               checkpoint: () throws -> Void) throws -> [Unit] {
        try checkpoint()
        return try decompose(text, composing: false, limit: limit, context: .unicode,
                             checkpoint: checkpoint).parts
    }

    private static func decompose(_ text: String, composing: Bool, limit: Int, context: Context,
                                  checkpoint: () throws -> Void) throws -> (parts: [Unit], initialMark: Bool) {
        guard limit >= 0 else { throw Failure.limit }
        var parts: [Unit] = []
        var count = 0
        for c in text.unicodeScalars {
            if count & 255 == 0 { try checkpoint() }
            guard count < limit else { throw Failure.limit }
            split(c, into: &parts)
            // NFD can only grow. NFC may still combine several parts.
            if !composing && parts.count > limit { throw Failure.limit }
            count += 1
        }
        // XeTeX resets TECkit for each input line. In TECkit 2.5.12 the
        // first decomposed scalar stays in place even if it is a combining
        // mark. In Unicode normalization the whole initial run is ordered.
        let initialMark = context == .xeInputLine && (parts.first?.order ?? 0) != 0
        try orderMarks(&parts, from: initialMark ? 1 : 0, checkpoint: checkpoint)
        return (parts, initialMark)
    }

    /// Normalize a single decoded line. Both input and output are bounded.
    static func normalize(_ text: String, composing: Bool, limit: Int,
                          context: Context = .unicode, checkpoint: () throws -> Void) throws -> String {
        let (parts, initialMark) = try decompose(text, composing: composing, limit: limit,
                                                 context: context, checkpoint: checkpoint)
        var output = [Scalar]()
        output.reserveCapacity(min(parts.count, limit))
        var starter: Int?
        var last: UInt8 = 0
        for (index, item) in parts.enumerated() {
            if index & 1023 == 1023 { try checkpoint() }
            // A retained intervening mark of equal or higher class blocks
            // composition. A mark absorbed into the starter cannot block it.
            if composing, let k = starter, last == 0 || last < item.order,
               let merged = compose(output[k].value, item.scalar.value) {
                output[k] = merged
                continue
            }
            guard output.count < limit else { throw Failure.limit }
            if initialMark && index == 0 {
                // This mark can combine only across a retained mark of
                // lower class. It cannot absorb its immediate neighbor.
                starter = 0
                last = .max
            } else {
                if item.order == 0 { starter = output.count }
                last = item.order
            }
            output.append(item.scalar)
        }
        return String(String.UnicodeScalarView(output))
    }
}
