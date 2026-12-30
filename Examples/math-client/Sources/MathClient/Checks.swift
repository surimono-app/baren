import BarenCore

// Exercise the public boundary from a different Swift package. Run the
// same checks on WASI without XCTest, platform fonts or a file system.
func checkAPI() throws {
    let x = Item.character("x")
    let formula = MathFormula([x])
    precondition(formula.items == [x])
    precondition(MathFormula.supportedSizesSP.contains(655360))
    var settings = MathFormula.Settings()
    settings.style = .script
    settings.cramped = true
    settings.sizeSP = 655360
    settings.nullDelimiterSpaceSP = 0
    settings.scriptSpaceSP = 0
    settings.thinMu = 0
    settings.mediumMu = 0
    settings.thickMu = 0
    let script = try formula.typeset(settings)
    guard case .glyph(let g) = script.paint.first, g.sizeSP == 458752 else {
        fatalError("Expected the script-size glyph")
    }
    let accent = Item.accent("hat", .character("A"))
    let value = try MathFormula([.scripts(.group([accent]), upper: .character("2"))]).typeset()
    guard case .glyph(let last) = value.paint.last, last.ySP == -270593 else {
        fatalError("Unexpected grouped superscript")
    }
    var nested = x
    for i in 0..<32 {
        switch i % 4 {
        case 0: nested = .fraction(numerator: [nested], denominator: [x])
        case 1: nested = .radical(body: nested)
        case 2: nested = .scripts(nested, upper: x)
        default: nested = .group([nested])
        }
    }
    let deep = try MathFormula([nested]).typeset()
    precondition(deep.paint.count > 32)
    for invalid in [Item.group([nested]), .symbol("missing"), .group([Item](repeating: x, count: 4096))] {
        do {
            _ = try MathFormula([invalid]).typeset()
            fatalError("Invalid list was accepted")
        } catch is BarenError {}
    }
    let fraction = try MathFormula(parsing: #"\frac{x_i}{2}"#)
    guard case .fraction(let numerator, let denominator) = fraction.items.first else {
        fatalError("Missing fraction fields")
    }
    precondition(denominator == [.character("2")])
    let changed = try MathFormula([.fraction(numerator: numerator, denominator: [.character("3")])]).typeset()
    let expected = try MathFormula(parsing: #"\frac{x_i}{3}"#).typeset()
    precondition(changed == expected)
    let nestedSource = String(repeating: "{", count: 32) + "x" + String(repeating: "}", count: 32)
    let deepSource = try MathFormula(parsing: nestedSource).typeset()
    precondition(deepSource.paint.count == 1)
    let bytes = try MathFormula(parsing: String(repeating: "a", count: 4096))
    precondition(bytes.items.count == 4096)
    for invalid in ["{" + nestedSource + "}", String(repeating: "x", count: 4097),
                    #"\mathchoice{a}{}{}{\penalty0}"#, #"\frac{x}"#, #"\input{file}"#] {
        do {
            _ = try MathFormula(parsing: invalid)
            fatalError("Invalid source was accepted")
        } catch is BarenError {}
    }
}
