import XCTest
@testable import BarenCore

final class MathFormulaParserTests: XCTestCase {
    typealias Item = MathFormula.Item

    func testInspectEditAndTypesetWithoutReparsing() throws {
        let input = try MathFormula(parsing: #"\frac{x_i}{\alpha+1}"#)
        let item = try XCTUnwrap(input.items.first)
        guard case .fraction(let top, let bottom) = item else { return XCTFail("Missing fraction") }
        XCTAssertEqual(top, [.scripts(.character("x"), lower: .character("i"))])
        XCTAssertEqual(bottom, [.symbol("alpha"), .character("+"), .character("1")])
        let changed = MathFormula([.fraction(numerator: top, denominator: bottom + [.character("2")])])
        XCTAssertEqual(try changed.typeset(), try MathFormula(parsing: #"\frac{x_i}{\alpha+12}"#).typeset())
        XCTAssertNotEqual(try input.typeset(), try changed.typeset())
        XCTAssertEqual(input.items, [item])
    }

    func testNamedSymbolsAndAllLiteralBytesKeepTheirFields() throws {
        for name in MathSymbol.named.keys.sorted() {
            let a = try MathFormula(parsing: "\\" + name)
            let b = MathFormula([.symbol(name)])
            XCTAssertEqual(try a.typeset(), try b.typeset(), name)
        }
        for byte in UInt8(0)...127 where MathParser.isLiteral(byte) {
            let c = Character(UnicodeScalar(byte))
            let parsed = try MathFormula(parsing: String(c))
            XCTAssertEqual(parsed.items, [.character(c)], String(c))
        }
        XCTAssertEqual(try MathFormula(parsing: #"\leq\geq"#).items, try MathFormula(parsing: #"\le\ge"#).items)
        XCTAssertNotEqual(try MathFormula(parsing: #"\mid"#).items, try MathFormula(parsing: #"\vert"#).items)
        XCTAssertEqual(try MathFormula(parsing: #"\mathchar"010B"#).items, [.symbol("alpha")])
    }

    func testNumericLookupHasUnambiguousExtractionText() {
        // Numeric math characters are decoded by family and slot before
        // the class is applied. Dictionary order must not affect the text.
        let symbols = Dictionary(grouping: MathSymbol.named.values, by: { $0.code & 0xfff })
        for (slot, aliases) in symbols {
            XCTAssertEqual(Set(aliases.map { Array($0.text.utf8) }).count, 1, String(slot))
        }
        for (slot, aliases) in Dictionary(grouping: LargeMathOperator.named.values, by: { $0.slot }) {
            XCTAssertEqual(Set(aliases.map { Array($0.symbol.utf8) }).count, 1, String(slot))
        }
    }

    func testOperatorsAccentsAndDelimiterAliases() throws {
        let x = Item.character("x")
        for name in LargeMathOperator.named.keys.sorted() {
            for style in [MathFormula.Style.text, .display] {
                let settings = MathFormula.Settings(style: style)
                let list = MathFormula([.scripts(.largeOperator(name), upper: x)])
                XCTAssertEqual(try MathFormula(parsing: "\\" + name + "^x").typeset(settings),
                               try list.typeset(settings), name)
            }
        }
        for name in MathAccent.named.keys.sorted() {
            XCTAssertEqual(try MathFormula(parsing: "\\" + name + " x").typeset(),
                           try MathFormula([.accent(name, x)]).typeset(), name)
        }
        for name in MathDelimiterCode.named.keys.sorted() {
            let spelling = name.count == 1 && !["{", "}"].contains(name) ? name : "\\" + name
            let fromSource = try MathFormula(parsing: "\\left" + spelling + " x\\right.")
            XCTAssertEqual(try fromSource.typeset(), try MathFormula([.delimited(name, [x], ".")]).typeset(), name)
        }
        XCTAssertEqual(try MathFormula(parsing: #"\left\|x\right\|"#).typeset(),
                       try MathFormula([.delimited("Vert", [x], "Vert")]).typeset())
    }

    func testGroupsChoicesSpacingAndLeadingScript() throws {
        let source = #"\mathchoice{a}{b}{c}{d}\,\!\:\;\quad\qquad"#
        let items: [Item] = [
            .choice(display: [.character("a")], text: [.character("b")],
                    script: [.character("c")], scriptscript: [.character("d")]),
            .space(.thin), .space(.negativeThin), .space(.medium), .space(.thick), .space(.quad), .space(.doubleQuad)
        ]
        XCTAssertEqual(try MathFormula(parsing: source).items, items)
        XCTAssertEqual(try MathFormula(parsing: #"\mathchoice{a}{b}{c}{d}{}^2"#).items,
                       [items[0], .scripts(.group([]), upper: .character("2"))])
        XCTAssertEqual(try MathFormula(parsing: "^a_b").items, [.scripts(.group([]), upper: .character("a"), lower: .character("b"))])
        XCTAssertEqual(try MathFormula(parsing: #"a\over b"#).items, try MathFormula(parsing: #"\frac{a}{b}"#).items)
        XCTAssertEqual(try MathFormula(parsing: #"\root 3\of x"#).items, try MathFormula(parsing: #"\sqrt[3]x"#).items)
        XCTAssertEqual(try MathFormula(parsing: #"\displaystyle\textstyle\scriptstyle\scriptscriptstyle"#).items,
                       [.style(.display), .style(.text), .style(.script), .style(.scriptscript)])
    }

    func testRejectPartialProjectionAndMalformedSource() {
        for source in [
            "", " ", "é", "x日本語", "$x$", #"\(x\)"#, #"\[x\]"#, #"\begin{math}x\end{math}"#,
            #"\<"#, #"\>"#, #"\/"#, #"\."#, #"\left\<x\right\>"#, #"\mathchoice{a}{b}{c}{d}^2"#,
            #"\frac{x}"#, #"\left(x"#, #"x^1^2"#, #"x^\quad"#, #"\mathchoice{x}{}{}{\penalty0}"#,
            #"\kern1pt x"#, #"\mskip1mu x"#, #"\smash{x}"#, #"\mathop{x}"#, #"\mathrel{x}"#,
            #"x\overwithdelims()y"#, #"x\atop y"#, #"\radical0 x"#, #"\mathchar"0FFF"#,
            #"\mathaccent"0FFF x"#, #"\left\delimiter"0FFFFF x\right."#,
            #"\vrule width1pt height1pt depth0pt"#, #"\barenbox0"#, #"\barenio0"#, #"\barenarray0"#,
            #"\input{other}"#, #"\def\a{x}\a"#
        ] {
            XCTAssertThrowsError(try MathFormula(parsing: source), source) { XCTAssertTrue($0 is BarenError) }
        }
    }

    func testSourceAndMaterializedListHaveSeparateLimits() throws {
        XCTAssertEqual(try MathFormula(parsing: String(repeating: "x", count: 4096)).items.count, 4096)
        XCTAssertThrowsError(try MathFormula(parsing: String(repeating: "x", count: 4097)))
        let nested = String(repeating: "{", count: 32) + "x" + String(repeating: "}", count: 32)
        XCTAssertNoThrow(try MathFormula(parsing: nested))
        XCTAssertThrowsError(try MathFormula(parsing: "{" + nested + "}"))
        // Each leading script or separator can create implicit fields.
        let scripted = String(repeating: "x^y", count: 1365)
        XCTAssertNoThrow(try MathFormula(parsing: scripted))
        XCTAssertThrowsError(try MathFormula(parsing: "^y" + String(repeating: "x", count: 4094)))
    }
}
