extension LuaNumber {
    /// Lua 5.3's default numeric conversion prints 14 significant digits,
    /// adds a decimal point for integral floats, and uses a two-digit
    /// minimum exponent. Compute rounding from the binary value so this
    /// remains reproducible without a process locale or printf on WASI.
    static func text(_ n: Double) -> String {
        let sign = n.sign == .minus ? "-" : ""
        guard n.isFinite else { return sign + (n.isNaN ? "nan" : "inf") }
        if n == 0 { return sign + "0.0" }
        let raw = n.bitPattern
        let e = Int((raw >> 52) & 2047)
        let m = (raw & 0x000f_ffff_ffff_ffff) | (e == 0 ? 0 : 1 << 52)
        let binary = max(e, 1) - 1075
        // m * 2^(-k) = m * 5^k * 10^(-k). The exact decimal expansion
        // needs at most 768 significant digits, including subnormals.
        let base: UInt64 = 1_000_000_000
        var words = [m % base]
        if m >= base { words.append(m / base) }
        var remaining = abs(binary)
        while remaining > 0 {
            let shift = min(remaining, binary > 0 ? 29 : 12)
            var scale: UInt64 = 1
            for _ in 0..<shift { scale *= binary > 0 ? 2 : 5 }
            remaining -= shift
            var carry: UInt64 = 0
            for i in words.indices {
                let v = words[i] * scale + carry
                words[i] = v % base
                carry = v / base
            }
            if carry > 0 { words.append(carry) }
        }
        var digits = [UInt8]()
        for word in words.reversed() {
            let text = String(word).utf8
            if !digits.isEmpty { digits += repeatElement(48, count: 9 - text.count) }
            digits += text
        }
        var exponent = digits.count - 1 + min(0, binary)
        if digits.count > 14 {
            let tieUp = digits[13] & 1 == 1 || digits.dropFirst(15).contains { $0 != 48 }
            let roundUp = digits[14] > 53 || (digits[14] == 53 && tieUp)
            digits.removeLast(digits.count - 14)
            if roundUp {
                while digits.last == 57 { digits.removeLast() }
                if digits.isEmpty {
                    digits = [49]
                    exponent += 1
                } else {
                    digits[digits.count - 1] += 1
                }
            }
        }
        while digits.last == 48 { digits.removeLast() }
        if exponent < -4 || exponent >= 14 {
            if digits.count > 1 { digits.insert(46, at: 1) }
            let exp = (exponent < 0 ? "e-" : "e+") + (abs(exponent) < 10 ? "0" : "")
            return sign + String(decoding: digits, as: UTF8.self) + exp + String(abs(exponent))
        }
        let point = exponent + 1
        if point <= 0 {
            return sign + "0." + String(repeating: "0", count: -point) + String(decoding: digits, as: UTF8.self)
        }
        if point >= digits.count {
            return sign + String(decoding: digits, as: UTF8.self) + String(repeating: "0", count: point - digits.count) + ".0"
        }
        digits.insert(46, at: point)
        return sign + String(decoding: digits, as: UTF8.self)
    }
}
