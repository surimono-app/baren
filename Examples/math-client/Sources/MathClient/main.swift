import BarenCore

// One fraction and an indexed root. This package uses only public API.
typealias Item = MathFormula.Item
let x = Item.character("x")
let fraction = Item.fraction(
    numerator: [.scripts(x, upper: .character("2"), lower: .character("i"))],
    denominator: [.symbol("alpha"), .character("+"), .character("1")]
)
let root = Item.radical(index: [.character("3")], body: .group([.accent("hat", x)]))
let formula = MathFormula([.delimited("langle", [fraction, .character("="), root], "rangle")])

func printLayout(_ layout: MathFormula.Layout) {
    print("box", layout.widthSP, layout.ascentSP, layout.descentSP, layout.axisYSP)
    for operation in layout.paint {
        switch operation {
        case .glyph(let g):
            print("glyph", g.font, g.slot, g.sizeSP, g.xSP, g.ySP, g.advanceSP, g.text.debugDescription)
        case .rule(let r):
            print("rule", r.xSP, r.ySP, r.widthSP, r.heightSP)
        @unknown default:
            fatalError("Update the sample for the new paint operation")
        }
    }
}

try checkAPI()
printLayout(try formula.typeset())
