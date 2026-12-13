/// Unquantized sRGB components carried by a painted element. The compact
/// JSON representation is [red, green, blue]. The existing packed RGB field
/// remains a nearest-eight-bit projection for older Page IR consumers.
public struct RGBComponents: Codable, Sendable, Equatable {
    public let red, green, blue: Double

    public init(red: Double, green: Double, blue: Double) throws {
        guard [red, green, blue].allSatisfy({ $0.isFinite && (0...1).contains($0) }) else {
            throw BarenError("Invalid sRGB components")
        }
        self.red = red == 0 ? 0 : red
        self.green = green == 0 ? 0 : green
        self.blue = blue == 0 ? 0 : blue
    }

    init(packed: Int) {
        red = Double((packed >> 16) & 255) / 255
        green = Double((packed >> 8) & 255) / 255
        blue = Double(packed & 255) / 255
    }

    var values: [Double] { [red, green, blue] }
    var packed: Int { values.reduce(0) { ($0 << 8) | Int(($1 * 255).rounded()) } }
    /// Omit the additional field when the legacy representation is exact.
    var unquantized: Self? { self == Self(packed: packed) ? nil : self }

    public init(from decoder: Decoder) throws {
        var values = try decoder.unkeyedContainer()
        let red = try values.decode(Double.self)
        let green = try values.decode(Double.self)
        let blue = try values.decode(Double.self)
        guard values.isAtEnd else {
            throw DecodingError.dataCorruptedError(in: values, debugDescription: "Expected three sRGB components")
        }
        do { try self.init(red: red, green: green, blue: blue) }
        catch {
            throw DecodingError.dataCorruptedError(in: values, debugDescription: "Invalid sRGB components")
        }
    }

    public func encode(to encoder: Encoder) throws {
        var values = encoder.unkeyedContainer()
        try values.encode(red)
        try values.encode(green)
        try values.encode(blue)
    }
}

extension GlyphRun {
    mutating func setInk(_ components: RGBComponents?) {
        fillRGB = components?.packed
        fillRGBComponents = components?.unquantized
    }
}

extension PageRule {
    mutating func setInk(_ components: RGBComponents?) {
        // A position marker moves with the colored box but paints no ink.
        guard dviHyperref == nil else { return }
        fillRGB = components?.packed
        fillRGBComponents = components?.unquantized
    }
}
