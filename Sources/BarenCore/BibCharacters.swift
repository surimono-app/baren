// BibTeX treats a brace group starting with a control sequence at depth zero
// as one text character, for example {\'e} or {\oe}. The control sequence
// has different effects on case conversion, sorting, and width measurement.
//
// Lengths and positions count UTF-8 bytes, as in BibTeX and upBibTeX. BibTeX
// can cut a character in half, and LaTeX then rejects the .bbl file. Cuts here
// never separate the bytes of a character, which is also the rule of upBibTeX.
enum BibCharacters {
    static func letter(_ b: UInt8) -> Bool { (65...90).contains(b) || (97...122).contains(b) }
    // BibTeX classifies every byte above 127 as a letter.
    static func alphabetic(_ b: UInt8) -> Bool { letter(b) || b >= 128 }
    static func number(_ b: UInt8) -> Bool { (48...57).contains(b) }
    static func lower(_ b: UInt8) -> UInt8 { (65...90).contains(b) ? b + 32 : b }
    static func upper(_ b: UInt8) -> UInt8 { (97...122).contains(b) ? b - 32 : b }

    static func lower(_ name: String) -> String { String(decoding: key(name), as: UTF8.self) }

    // Swift strings are equal if they are canonically equivalent. BibTeX
    // compares the bytes of keys.
    static func key(_ name: String) -> [UInt8] { name.utf8.map(lower) }

    // The end of the character that starts at i.
    static func next(_ bytes: [UInt8], _ i: Int) -> Int {
        var end = i + 1
        while end < bytes.count && bytes[end] & 0xC0 == 0x80 { end += 1 }
        return end
    }

    // Look only at the bytes near a cut. A style can take many small parts
    // from one long text.
    private static func inside(_ bytes: String.UTF8View, _ i: Int) -> Bool {
        i < bytes.count && bytes[bytes.index(bytes.startIndex, offsetBy: i)] & 0xC0 == 0x80
    }
    private static func before(_ bytes: String.UTF8View, _ i: Int) -> Int {
        var i = i
        while inside(bytes, i) { i -= 1 }
        return i
    }
    private static func after(_ bytes: String.UTF8View, _ i: Int) -> Int {
        var i = i
        while inside(bytes, i) { i += 1 }
        return i
    }

    // The far end of a cut includes a divided character. The near end leaves
    // it out, so a style that walks over a text sees each character once.
    // upBibTeX leaves it out only at the edge of the text, where styles remove
    // one character, and includes it elsewhere.
    static func substring(_ text: String, start: Int, count: Int, japanese: Bool) -> String {
        let bytes = text.utf8, length = bytes.count
        guard count > 0, start != 0, Int64(start).magnitude <= UInt64(length) else { return "" }
        var lo = start > 0 ? start - 1 : max(0, length + start + 1 - min(count, length))
        var hi = start > 0 ? lo + min(count, length - lo) : length + start + 1
        if start > 0 {
            let wide = before(bytes, lo)
            lo = japanese && wide > 0 ? wide : after(bytes, lo)
            hi = after(bytes, hi)
        } else {
            let wide = after(bytes, hi)
            hi = japanese && wide < length ? wide : before(bytes, hi)
            lo = before(bytes, lo)
        }
        return lo < hi ? String(Substring(bytes.dropFirst(lo).prefix(hi - lo))) : ""
    }

    static func prefix(_ text: String, bytes count: Int) -> String {
        String(Substring(text.utf8.prefix(before(text.utf8, count))))
    }

    // The letters whose case upBibTeX changes. BibTeX changes ASCII only.
    private static let casedLetters: [ClosedRange<UInt32>] = [
        0xC0...0x12F, 0x132...0x148, 0x14A...0x17E, 0x370...0x377, 0x391...0x3AA, 0x3B1...0x3C1,
        0x3C3...0x3CA, 0x3D8...0x3EF, 0x3F7...0x3F8, 0x3FA...0x3FB, 0x400...0x52F
    ]

    private static func appendCased(_ unit: ArraySlice<UInt8>, upper: Bool, japanese: Bool, to out: inout [UInt8]) {
        if unit.count == 1 { out.append(upper ? self.upper(unit.first!) : lower(unit.first!)); return }
        let text = String(decoding: unit, as: UTF8.self)
        guard japanese, let c = text.unicodeScalars.first,
              casedLetters.contains(where: { $0.contains(c.value) }) else { out += unit; return }
        out += (upper ? c.properties.uppercaseMapping : c.properties.lowercaseMapping).utf8
    }

    static let accentedLetters: [String:(text:String, width:Int)] = [
        "i":("i",278), "j":("j",306), "oe":("oe",778), "OE":("OE",1014),
        "ae":("ae",722), "AE":("AE",903), "aa":("a",500), "AA":("A",750),
        "o":("o",500), "O":("O",778), "l":("l",278), "L":("L",625), "ss":("ss",500)
    ]

    static func groupEnd(_ bytes: [UInt8], _ start: Int) -> Int {
        var p = start + 1, depth = 1
        while p < bytes.count && depth > 0 {
            if bytes[p] == 123 { depth += 1 }
            else if bytes[p] == 125 { depth -= 1 }
            p += 1
        }
        return p
    }

    enum Operation { case purify, width, lower, upper, title, length, prefix(Int) }

    static func process(_ text: String, _ op: Operation, japanese: Bool = false) -> (text: String, value: Int) {
        let bytes = Array(text.utf8)
        var out: [UInt8] = [], value = 0, i = 0, depth = 0
        var afterColon = false, afterSpace = false
        while i < bytes.count {
            if case let .prefix(n) = op, value >= n { break }
            let b = bytes[i]
            let special = b == 123 && depth == 0 && i + 1 < bytes.count && bytes[i+1] == 92
            let keepCase = i == 0 || afterSpace
            if special {
                let end = groupEnd(bytes, i)
                let group = bytes[i..<end]
                switch op {
                case .length: value += 1
                case .prefix: value += 1; out += group
                case .title where keepCase: out += group
                default: specialGroup(group, op, japanese: japanese, out: &out, width: &value)
                }
                i = end
                afterColon = false; afterSpace = false
                continue
            }
            if b == 123 { depth += 1 }
            let end = next(bytes, i), unit = bytes[i..<end]
            switch op {
            case .length, .prefix:
                if b != 123 && b != 125 { value += unit.count }
                if case .prefix = op { out += unit }
            case .width: value += width(b, japanese)
            case .purify:
                if alphabetic(b) || number(b) { out += unit }
                else if b == 32 || b == 45 || b == 126 { out.append(32) }
            case .lower, .upper, .title:
                var upper = false, keep = depth > 0
                if case .upper = op { upper = true }
                if case .title = op, keepCase { keep = true }
                if keep { out += unit } else { appendCased(unit, upper: upper, japanese: japanese, to: &out) }
            }
            if b == 125 { depth = max(0, depth - 1) }
            if b == 58 && depth == 0 { afterColon = true; afterSpace = false }
            else if b == 32 && afterColon { afterSpace = true }
            else { afterColon = false; afterSpace = false }
            i = end
        }
        if case .prefix = op, depth > 0 { out.append(contentsOf: repeatElement(125, count: depth)) }
        return (String(decoding: out, as: UTF8.self), value)
    }

    // Pass the first byte of a character. BibTeX gives no width to the bytes
    // above 127, and upBibTeX uses one width for all longer characters.
    private static func width(_ b: UInt8, _ japanese: Bool) -> Int {
        if b >= 128 { return japanese ? 1028 : 0 }
        return (32...126).contains(b) ? BibText.widths[Int(b) - 32] : 0
    }

    private static func specialGroup(_ group: ArraySlice<UInt8>, _ op: Operation, japanese: Bool, out: inout [UInt8], width sum: inout Int) {
        let bytes = Array(group)
        var i = 0
        while i < bytes.endIndex {
            let b = bytes[i]
            if b != 92 {
                let end = next(bytes, i), unit = bytes[i..<end]
                switch op {
                case .purify: if alphabetic(b) || number(b) { out += unit }
                case .width: if b != 123 && b != 125 { sum += width(b, japanese) }
                case .upper: appendCased(unit, upper: true, japanese: japanese, to: &out)
                default: appendCased(unit, upper: false, japanese: japanese, to: &out)
                }
                i = end
                continue
            }
            let start = i + 1
            i = start
            while i < bytes.endIndex && alphabetic(bytes[i]) { i += 1 }
            if start == i && i < bytes.endIndex { i += 1 }
            let name = String(decoding: bytes[start..<i], as: UTF8.self)
            let known = accentedLetters[name]
            switch op {
            case .purify, .width:
                if let known {
                    if case .width = op { sum += known.width } else { out += known.text.utf8 }
                }
                while i < bytes.endIndex && bytes[i] == 32 { i += 1 }
            case .upper where known != nil:
                if ["i","j","ss"].contains(name) {
                    out += name.uppercased().utf8
                    while i < bytes.endIndex && bytes[i] == 32 { i += 1 }
                } else { out.append(92); out += name.uppercased().utf8 }
            case .lower, .title:
                out.append(92); out += (known == nil ? name : name.lowercased()).utf8
            default: out.append(92); out += name.utf8
            }
        }
    }

    static func initial(_ token: String) -> String {
        let bytes = Array(token.utf8)
        var depth = 0
        for i in bytes.indices {
            let b = bytes[i]
            if b == 123 {
                if depth == 0, i+1 < bytes.count, bytes[i+1] == 92 {
                    return String(decoding: bytes[i..<groupEnd(bytes,i)], as: UTF8.self)
                }
                depth += 1
            } else if b == 125 { depth -= 1 }
            else if alphabetic(b) { return String(decoding: bytes[i..<next(bytes, i)], as: UTF8.self) }
        }
        return ""
    }
}
