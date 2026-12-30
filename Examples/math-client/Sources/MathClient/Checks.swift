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
}
