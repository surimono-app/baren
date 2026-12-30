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
    printTree(layout.root, depth: 0)
}

func printTree(_ node: MathFormula.Box, depth: Int) {
    print("part", depth, node.role.rawValue, node.xSP, node.ySP, node.widthSP, node.ascentSP, node.descentSP,
          node.paintRange.lowerBound, node.paintRange.upperBound,
          node.itemRange?.lowerBound ?? -1, node.itemRange?.upperBound ?? -1)
    for child in node.children { printTree(child, depth: depth + 1) }
}

try checkAPI()
let original = try formula.typeset()
let parsed = try MathFormula(parsing: #"\left\langle\frac{x^2_i}{\alpha+1}=\sqrt[3]{\hat x}\right\rangle"#)
let restored = try parsed.typeset()
precondition(restored == original)
printLayout(original)
