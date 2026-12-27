#if os(WASI)
import WASILibc
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Darwin)
import Darwin
#elseif canImport(Musl)
import Musl
#elseif canImport(Android)
import Android
#elseif canImport(CRT)
import CRT
#else
import Foundation
#endif

enum LuaNumber {
    // Called for both source numerals and byte strings used in arithmetic.
    // Double's parser also accepts non-numerals such as "nan". Validate
    // the Lua grammar before handing it the final numeric conversion.
    static func parse(_ bytes: [UInt8], line: Int, budget: LuaBudget) throws -> LuaValue? {
        func space(_ b: UInt8) -> Bool { b == 32 || (9...13).contains(b) }
        var i = 0, end = bytes.count
        // The caller has already charged for the full byte string. Poll
        // even when most of it is padding around a short number.
        while i < end, space(bytes[i]) {
            i += 1
            if i % 1024 == 0 { try budget.poll() }
        }
        while end > i, space(bytes[end - 1]) {
            end -= 1
            if end % 1024 == 0 { try budget.poll() }
        }
        guard i < end else { return nil }
        guard end - i <= 1024 else { throw LuaError(.limit, line, "Lua numeral too long") }
        let start = i
        let negative = bytes[i] == 45
        if negative || bytes[i] == 43 { i += 1 }
        let hex = end - i >= 2 && bytes[i] == 48 && bytes[i + 1] | 32 == 120
        if hex { i += 2 }
        var digits = 0
        var fraction = false
        var integer: UInt64 = 0
        while i < end {
            let b = bytes[i], folded = b | 32
            if b == 46, !fraction {
                fraction = true
            } else if (48...57).contains(b) {
                if hex { integer = (integer << 4) | UInt64(b - 48) }
                digits += 1
            } else if hex, (97...102).contains(folded) {
                integer = (integer << 4) | UInt64(folded - 87)
                digits += 1
            } else { break }
            i += 1
        }
        guard digits > 0 else { return nil }
        if i < end {
            guard bytes[i] | 32 == (hex ? 112 : 101) else { return nil }
            i += 1
            if i < end, bytes[i] == 45 || bytes[i] == 43 { i += 1 }
            guard i < end, bytes[i..<end].allSatisfy({ (48...57).contains($0) }) else { return nil }
            fraction = true
        }
        if hex, !fraction {
            let v = Int64(bitPattern: integer)
            return .integer(negative ? 0 &- v : v)
        }
        try budget.charge(line, work: end - start, bytes: (end - start) * 2 + 64)
        let text = String(decoding: bytes[start..<end], as: UTF8.self).lowercased()
        if !fraction, let n = Int64(text) { return .integer(n) }
        guard let n = Double(text) else { return nil }
        return .float(n)
    }

    static func convert(_ value: LuaValue, line: Int, budget: LuaBudget) throws -> LuaValue? {
        switch value {
        case .integer, .float: return value
        case .bytes(let s): return try parse(s, line: line, budget: budget)
        default: return nil
        }
    }

    private static func integer(_ value: LuaValue) -> Int64? {
        switch value {
        case .integer(let n): return n
        case .float(let n): return Int64(exactly: n)
        default: return nil
        }
    }

    static func real(_ value: LuaValue, line: Int, budget: LuaBudget) throws -> Double? {
        switch try convert(value, line: line, budget: budget) {
        case .integer(let n): return Double(n)
        case .float(let n): return n
        default: return nil
        }
    }

    // An in-range integral float compares as an integer, including
    // the neighbors of 2^53. Above Int64.max even Double(Int64.max)
    // rounds to 2^63, so avoid converting the integer there.
    private static func compare(_ n: Int64, _ d: Double) -> Int? {
        if d.isNaN { return nil }
        if d >= 0x1p63 { return -1 }
        if d < -0x1p63 { return 1 }
        if let whole = Int64(exactly: d) {
            return n == whole ? 0 : (n < whole ? -1 : 1)
        }
        return Double(n) < d ? -1 : 1
    }

    static func compare(_ a: LuaValue, _ b: LuaValue) -> Int? {
        switch (a, b) {
        case let (.integer(l), .integer(r)): return l == r ? 0 : (l < r ? -1 : 1)
        case let (.float(l), .float(r)):
            if l.isNaN || r.isNaN { return nil }
            return l == r ? 0 : (l < r ? -1 : 1)
        case let (.integer(n), .float(d)): return compare(n, d)
        case let (.float(d), .integer(n)): return compare(n, d).map { -$0 }
        default: return nil
        }
    }

    // The compiler can eliminate a conditional jump after a purely
    // numeric constant expression. Do not coerce strings or move a runtime
    // error into the parser. Lua also leaves floating zero and NaN unfolded.
    static func folded(_ op: String, _ a: LuaValue, _ b: LuaValue, line: Int, budget: LuaBudget) throws -> LuaValue? {
        guard a.typeName == "number", b.typeName == "number" else { return nil }
        switch op {
        case "/", "//", "%":
            if compare(b, .integer(0)) == 0 { return nil }
        case "&", "|", "~", "<<", ">>":
            guard integer(a) != nil, integer(b) != nil else { return nil }
        case "+", "-", "*", "^": break
        default: return nil
        }
        let result = try binary(op, a, b, line: line, budget: budget)
        if case .float(let d) = result, d.isNaN || d == 0 { return nil }
        return result
    }

    static func binary(_ op: String, _ a: LuaValue, _ b: LuaValue, line: Int, budget: LuaBudget) throws -> LuaValue {
        switch op {
        case "&", "|", "~", "<<", ">>":
            // The type error for either operand takes precedence over
            // the integer-representation error for a fractional number.
            func number(_ v: LuaValue) throws -> LuaValue {
                guard let n = try convert(v, line: line, budget: budget) else {
                    throw LuaError(.runtime, line, "attempt to perform bitwise operation on a \(v.typeName) value")
                }
                return n
            }
            let first = try number(a), second = try number(b)
            guard let l = integer(first), let r = integer(second) else {
                throw LuaError(.runtime, line, "number has no integer representation")
            }
            switch op {
            case "&": return .integer(l & r)
            case "|": return .integer(l | r)
            case "~": return .integer(l ^ r)
            default:
                if r <= -64 || r >= 64 { return .integer(0) }
                let left = (op == "<<") != (r < 0)
                let bits = UInt64(bitPattern: l)
                return .integer(Int64(bitPattern: left ? bits << abs(r) : bits >> abs(r)))
            }
        default: break
        }
        if case let .integer(l) = a, case let .integer(r) = b {
            switch op {
            case "+": return .integer(l &+ r)
            case "-": return .integer(l &- r)
            case "*": return .integer(l &* r)
            case "//", "%":
                if r == 0 {
                    let reason = op == "//" ? "attempt to divide by zero" : "attempt to perform 'n%0'"
                    throw LuaError(.runtime, line, reason)
                }
                if r == -1 { return .integer(op == "%" ? 0 : 0 &- l) }
                let (q, rem) = l.quotientAndRemainder(dividingBy: r)
                let adjust = rem != 0 && (rem < 0) != (r < 0)
                if op == "%" { return .integer(adjust ? rem + r : rem) }
                return .integer(adjust ? q - 1 : q)
            default: break
            }
        }
        func number(_ v: LuaValue) throws -> Double {
            guard let n = try real(v, line: line, budget: budget) else {
                throw LuaError(.runtime, line, "attempt to perform arithmetic on a \(v.typeName) value")
            }
            return n
        }
        let l = try number(a), r = try number(b)
        let result: Double
        switch op {
        case "+": result = l + r
        case "-": result = l - r
        case "*": result = l * r
        case "/": result = l / r
        case "^": result = pow(l, r)
        case "//": result = (l / r).rounded(.down)
        case "%":
            let rem = l.truncatingRemainder(dividingBy: r)
            result = rem * r < 0 ? rem + r : rem
        default: throw LuaError(.runtime, line, "unknown numeric operator")
        }
        // The NaN sign affects concatenation. Wasm arithmetic may choose
        // either sign. Use the first NaN input's sign if present, otherwise
        // match the reference engine's negative NaN for invalid operations.
        if result.isNaN {
            let sign = l.isNaN ? l.sign : (r.isNaN ? r.sign : .minus)
            return .float(sign == .minus ? -Double.nan : Double.nan)
        }
        return .float(result)
    }
}
