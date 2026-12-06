// The decimal adapter is original Baren code under MIT. The TeX definitions below are
// adapted from l3fp-assign.dtx, l3fp-convert.dtx, l3tl.dtx and l3expan.dtx,
// l3kernel 2025-01-18, under LPPL-1.3c-or-later. See Notices/LaTeX-command-format.md.
extension EngineJob {
    private struct FiniteFloatingPoint {
        var negative: Bool
        var exponent: Int
        // Exactly sixteen decimal digits for a nonzero value; empty for zero.
        var digits: [UInt8]

        var decimal: String {
            let sign = negative ? "-" : ""
            guard !digits.isEmpty else { return sign + "0" }
            var body: String
            if exponent <= 0 {
                body = "0." + String(repeating: "0", count: -exponent)
                    + String(decoding: digits, as: UTF8.self)
            } else if exponent >= digits.count {
                return sign + String(decoding: digits, as: UTF8.self)
                    + String(repeating: "0", count: exponent - digits.count)
            } else {
                body = String(decoding: digits.prefix(exponent), as: UTF8.self) + "."
                    + String(decoding: digits.dropFirst(exponent), as: UTF8.self)
            }
            while body.last == "0" { body.removeLast() }
            if body.last == "." { body.removeLast() }
            return sign + body
        }
    }

    private func floatingPointBoundary() -> EngineDiagnostic {
        fail("Floating-point expressions beyond a finite scalar literal are unsupported (fp_set:Nn / fp_to_decimal:n)")
    }

    private func parseFloatingPointLiteral(_ text: [UInt8]) throws -> FiniteFloatingPoint {
        guard !text.isEmpty && text.count <= 25_000 else { throw floatingPointBoundary() }
        var i = 0, negative = false
        while i < text.count && (text[i] == 43 || text[i] == 45) {
            if text[i] == 45 { negative.toggle() }; i += 1
        }
        var digits: [UInt8] = [], integerDigits = 0, hasDot = false
        while i < text.count {
            let value = text[i]
            if value >= 48 && value <= 57 {
                digits.append(value)
                if !hasDot { integerDigits += 1 }
            } else if value == 46 && !hasDot { hasDot = true }
            else { break }
            i += 1
        }
        guard !digits.isEmpty else { throw floatingPointBoundary() }
        var power: Int64 = 0
        if i < text.count && (text[i] == 101 || text[i] == 69) {
            i += 1
            var negativePower = false
            while i < text.count && (text[i] == 43 || text[i] == 45) {
                if text[i] == 45 { negativePower.toggle() }; i += 1
            }
            let start = i
            while i < text.count && text[i] >= 48 && text[i] <= 57 {
                let digit = Int64(text[i] - 48)
                guard power <= (2_147_483_647 - digit) / 10 else {
                    throw fail("Number too big in floating-point literal exponent")
                }
                power = power * 10 + digit; i += 1
            }
            guard i > start else { throw floatingPointBoundary() }
            if negativePower { power = -power }
        }
        guard i == text.count else { throw floatingPointBoundary() }
        guard let first = digits.firstIndex(where: { $0 != 48 }) else {
            return .init(negative: negative, exponent: 0, digits: [])
        }
        // The exponent itself follows TeX's integer scanner. Widen before
        // adding the decimal-point offset, including on the wasm32 target.
        var exponent = Int64(integerDigits - first) + power
        digits = Array(digits.dropFirst(first))
        if digits.count > 16 {
            let next = digits[16]
            let roundUp = next > 53 || (next == 53 &&
                (digits.dropFirst(17).contains(where: { $0 != 48 }) || (digits[15] - 48) % 2 == 1))
            digits = Array(digits.prefix(16))
            if roundUp {
                var carry = true
                for position in digits.indices.reversed() where carry {
                    if digits[position] == 57 { digits[position] = 48 }
                    else { digits[position] += 1; carry = false }
                }
                if carry { digits[0] = 49; exponent += 1 }
            }
        } else { digits += Array(repeating: 48, count: 16 - digits.count) }
        // Overflow/underflow and their configurable exception handlers are a
        // separate operation. Never silently turn them into zero or infinity.
        guard (-10_000...10_000).contains(exponent) else { throw floatingPointBoundary() }
        return .init(negative: negative, exponent: Int(exponent), digits: digits)
    }

    private func storedFloatingPoint(after marker: TeXToken) throws -> FiniteFloatingPoint {
        guard marker.symbol == .control("s__fp"),
              try take("floating-point check function").symbol == .control("__fp_chk:w") else {
            throw fail("Unsupported or malformed floating-point value in fp_to_decimal:N")
        }
        let kind = try take("floating-point kind")
        let sign = try take("floating-point sign")
        guard kind.symbol == .character("0", 12) || kind.symbol == .character("1", 12) else {
            throw fail("Nonfinite and tuple floating-point conversion is unsupported in fp_to_decimal:N")
        }
        guard sign.symbol == .character("0", 12) || sign.symbol == .character("2", 12) else {
            throw fail("Unsupported or malformed floating-point sign in fp_to_decimal:N")
        }
        let negative = sign.symbol == .character("2", 12)
        if kind.symbol == .character("0", 12) {
            guard try take("floating-point zero marker").symbol == .control("s__fp_exact"),
                  try take("floating-point separator").symbol == .control("__fp_sep:") else {
                throw fail("Malformed floating-point zero in fp_to_decimal:N")
            }
            return .init(negative: negative, exponent: 0, digits: [])
        }
        func plain(_ list: [TeXToken]) throws -> String {
            guard list.allSatisfy({ $0.symbol.category == 12 }) else {
                throw fail("Malformed floating-point components in fp_to_decimal:N")
            }
            return try spellTokens(list)
        }
        guard let exponent = Int(try plain(argument())), (-10_000...10_000).contains(exponent) else {
            throw fail("Unsupported floating-point exponent in fp_to_decimal:N")
        }
        var digits: [UInt8] = []
        for _ in 0..<4 {
            let chunk = Array(try plain(argument()).utf8)
            guard chunk.count == 4 && chunk.allSatisfy({ $0 >= 48 && $0 <= 57 }) else {
                throw fail("Malformed floating-point mantissa in fp_to_decimal:N")
            }
            digits += chunk
        }
        guard digits[0] != 48,
              try take("floating-point separator").symbol == .control("__fp_sep:") else {
            throw fail("Malformed floating-point representation in fp_to_decimal:N")
        }
        return .init(negative: negative, exponent: exponent, digits: digits)
    }

    private func floatingPointTokens(_ value: FiniteFloatingPoint, at point: SourcePoint) -> [TeXToken] {
        let sign = value.negative ? "2" : "0"
        var tokens = [controlToken("s__fp"), controlToken("__fp_chk:w")]
        if value.digits.isEmpty {
            tokens += symbolList("0" + sign, point) + [controlToken("s__fp_exact")]
        } else {
            tokens += symbolList("1" + sign, point)
            tokens += braceKeyArgument(symbolList(String(value.exponent), point))
            for start in stride(from: 0, to: 16, by: 4) {
                tokens += braceKeyArgument(symbolList(String(decoding: value.digits[start..<start + 4], as: UTF8.self), point))
            }
        }
        return tokens + [controlToken("__fp_sep:")]
    }

    func expandFloatingPointLiteral() throws {
        let location = point
        let tokens = try argument()
        let value = try scanArgument(tokens) { () throws -> FiniteFloatingPoint in
            var text: [UInt8] = [], stored: FiniteFloatingPoint?
            while let token = try raw() {
                if isScannedSpace(token) { continue }
                if !token.protected && token.symbol == .control("s__fp") {
                    guard stored == nil && text.allSatisfy({ $0 == 43 || $0 == 45 }) else {
                        throw floatingPointBoundary()
                    }
                    var number = try storedFloatingPoint(after: token)
                    if text.filter({ $0 == 45 }).count % 2 == 1 { number.negative.toggle() }
                    stored = number
                    continue
                }
                if try expandOne(token) { continue }
                if !token.protected && token.symbol.name != nil && !isDefined(token.symbol) {
                    throw fail("Undefined control sequence in floating-point literal")
                }
                guard stored == nil, let literal = token.symbol.literal,
                      literal.utf8.count == 1, let byte = literal.utf8.first,
                      token.symbol.category != nil else {
                    throw floatingPointBoundary()
                }
                text.append(byte)
                guard text.count <= 25_000 else { throw floatingPointBoundary() }
            }
            return try stored ?? parseFloatingPointLiteral(text)
        }
        try push(floatingPointTokens(value, at: location))
    }

    func expandFloatingPointDecimal() throws {
        let location = point
        let marker = try take("floating-point marker")
        let value = try storedFloatingPoint(after: marker)
        try push(symbolList(value.decimal, location))
    }

    static let explFloatingPointLiteralDefinitions = #"""
    \ExplSyntaxOn
    \group_begin:
      \catcode `\^^@ = 13~
      \cs_new_protected:Npn\exp_end_continue_f:w{`^^@}
    \group_end:
    \long\def\exp_not:f#1{
      \__kernel_exp_not:w\exp_after:wN{\exp:w\exp_end_continue_f:w#1}}
    \long\def\__fp_parse:n#1{\baren@fpparse{#1}}
    \long\def\__fp_to_decimal_dispatch:w#1{\__fp_to_decimal:w#1}
    \let\__fp_to_decimal:w\baren@fpdecimal
    \protected\long\def\tl_const:Nn#1#2{
      \__kernel_chk_if_free_cs:N#1\cs_gset_nopar:Npe#1{\__kernel_exp_not:w{#2}}}
    \cs_generate_variant:Nn\tl_const:Nn{NV,Ne,c,cV,ce}
    \cs_generate_variant:Nn\tl_const:Nn{Nx,cx}
    \protected\long\def\fp_set:Nn#1#2{
      \__kernel_tl_set:Nx#1{\exp_not:f{\__fp_parse:n{#2}}}}
    \protected\long\def\fp_gset:Nn#1#2{
      \__kernel_tl_gset:Nx#1{\exp_not:f{\__fp_parse:n{#2}}}}
    \protected\long\def\fp_const:Nn#1#2{
      \tl_const:Ne#1{\exp_not:f{\__fp_parse:n{#2}}}}
    \cs_generate_variant:Nn\fp_set:Nn{NV,c,cV}
    \cs_generate_variant:Nn\fp_gset:Nn{NV,c,cV}
    \cs_generate_variant:Nn\fp_const:Nn{c}
    \long\def\fp_to_decimal:N#1{\exp_after:wN\__fp_to_decimal_dispatch:w#1}
    \cs_generate_variant:Nn\fp_to_decimal:N{c}
    \long\def\fp_to_decimal:n{
      \exp_after:wN\__fp_to_decimal_dispatch:w\exp:w\exp_end_continue_f:w\__fp_parse:n}
    \let\fp_use:N\fp_to_decimal:N
    \cs_generate_variant:Nn\fp_use:N{c}
    \let\fp_eval:n\fp_to_decimal:n
    \ExplSyntaxOff
    """#
}
