/// TeX's decimal representation of a scaled dimension, without a unit suffix.
/// The stopping rule recovers the original sp when TeX reads the text again;
/// rounding independently to five places does not always choose the same text.
enum TeXDimensionFormat {
    static func decimal(_ signed: Int64) -> String {
        let value = signed.magnitude
        var result = (signed < 0 ? "-" : "") + String(value / 65_536) + "."
        var rest = Int64(10 * (value % 65_536) + 5)
        var delta: Int64 = 10
        repeat {
            if delta > 65_536 { rest += 32_768 - 50_000 }
            result += String(rest / 65_536)
            rest = 10 * (rest % 65_536)
            delta *= 10
        } while rest > delta
        return result
    }
}
