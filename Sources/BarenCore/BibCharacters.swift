// BibTeX treats a brace group starting with a control sequence at depth zero
// as one text character, for example {\'e} or {\oe}. The control sequence
// has different effects on case conversion, sorting, and width measurement.
enum BibCharacters {
    static func letter(_ b: UInt8) -> Bool { (65...90).contains(b) || (97...122).contains(b) }
    static func number(_ b: UInt8) -> Bool { (48...57).contains(b) }
    static func lower(_ b: UInt8) -> UInt8 { (65...90).contains(b) ? b + 32 : b }
    static func upper(_ b: UInt8) -> UInt8 { (97...122).contains(b) ? b - 32 : b }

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

    static func process(_ text: String, _ op: Operation) -> (text: String, value: Int) {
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
                default: specialGroup(group, op, out: &out, width: &value)
                }
                i = end
                afterColon = false; afterSpace = false
                continue
            }
            if b == 123 { depth += 1 }
            switch op {
            case .length, .prefix:
                if b != 123 && b != 125 { value += 1 }
                if case .prefix = op { out.append(b) }
            case .width: value += width(b)
            case .purify:
                if letter(b) || number(b) { out.append(b) }
                else if b == 32 || b == 45 || b == 126 { out.append(32) }
            case .lower: out.append(depth > 0 ? b : lower(b))
            case .upper: out.append(depth > 0 ? b : upper(b))
            case .title: out.append(depth > 0 || keepCase ? b : lower(b))
            }
            if b == 125 { depth = max(0, depth - 1) }
            if b == 58 && depth == 0 { afterColon = true; afterSpace = false }
            else if b == 32 && afterColon { afterSpace = true }
            else { afterColon = false; afterSpace = false }
            i += 1
        }
        if case .prefix = op, depth > 0 { out.append(contentsOf: repeatElement(125, count: depth)) }
        return (String(decoding: out, as: UTF8.self), value)
    }

    private static func width(_ b: UInt8) -> Int {
        (32...126).contains(b) ? BibText.widths[Int(b) - 32] : 0
    }

    private static func specialGroup(_ bytes: ArraySlice<UInt8>, _ op: Operation, out: inout [UInt8], width sum: inout Int) {
        var i = bytes.startIndex
        while i < bytes.endIndex {
            let b = bytes[i]
            if b != 92 {
                switch op {
                case .purify: if letter(b) || number(b) { out.append(b) }
                case .width: if b != 123 && b != 125 { sum += width(b) }
                case .upper: out.append(upper(b))
                default: out.append(lower(b))
                }
                i += 1
                continue
            }
            let start = i + 1
            i = start
            while i < bytes.endIndex && letter(bytes[i]) { i += 1 }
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
            else if letter(b) { return String(decoding: [b], as: UTF8.self) }
        }
        return ""
    }
}
