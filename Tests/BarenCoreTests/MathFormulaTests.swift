import XCTest
@testable import BarenCore

final class MathFormulaTests: XCTestCase {
    typealias Item = MathFormula.Item

    // Compare against the independent string parser, not another projection
    // of the public list. Include negative depths and zero-text pieces.
    private func compare(_ items: [Item], _ source: String,
                         _ settings: MathFormula.Settings = .init(),
                         file: StaticString = #filePath, line: UInt = #line) throws {
        let actual = try MathFormula(items).typeset(settings)
        let parsed = try MathFormula(parsing: source)
        XCTAssertEqual(try parsed.typeset(settings), actual, file: file, line: line)
        let parameters = MathParameters(nullDelimiterSpaceSP: settings.nullDelimiterSpaceSP,
                                        scriptSpaceSP: settings.scriptSpaceSP, usesComputerModern: true,
                                        thinMu: settings.thinMu, mediumMu: settings.mediumMu, thickMu: settings.thickMu)
        let expected = try DisplayMath.typeset(source, sizeSP: settings.sizeSP,
                                               metrics: TeXFontMetrics(data: Baren.resource("barenroman", "tfm")),
                                               presentation: settings.style == .display ? .display : .inline,
                                               parameters: parameters)
        XCTAssertEqual(actual.widthSP, expected.widthSP, file: file, line: line)
        XCTAssertEqual(actual.ascentSP, expected.ascentSP, file: file, line: line)
        XCTAssertEqual(actual.descentSP, expected.descentSP, file: file, line: line)
        XCTAssertEqual(actual.paint.count, expected.paintOrder.count, file: file, line: line)
        for (ink, step) in zip(actual.paint, expected.paintOrder) {
            switch (ink, step.kind) {
            case (.glyph(let g), "run"):
                let r = expected.runs[step.index]
                XCTAssertEqual(g.font, r.texFont, file: file, line: line)
                XCTAssertEqual(g.slot, r.texSlot, file: file, line: line)
                XCTAssertEqual(g.text, r.text, file: file, line: line)
                XCTAssertEqual([g.sizeSP, g.advanceSP, g.xSP, g.ySP], [r.sizeSP, r.advanceSP, r.xSP, r.ySP], file: file, line: line)
            case (.rule(let g), "rule"):
                let r = expected.rules[step.index]
                XCTAssertEqual([g.xSP, g.ySP, g.widthSP, g.heightSP], [r.xSP, r.ySP, r.widthSP, r.heightSP], file: file, line: line)
            default: XCTFail("Paint order diverged", file: file, line: line)
            }
        }
    }

    func testNestedFieldsMatchStandaloneParser() throws {
        let x = Item.character("x"), two = Item.character("2")
        let fraction = Item.fraction(numerator: [.scripts(x, upper: two, lower: .character("i"))],
                                     denominator: [.symbol("alpha"), .character("+"), .character("1")])
        let root = Item.radical(index: [.character("3")], body: .group([.accent("hat", x)]))
        let items: [Item] = [.delimited("langle", [fraction, .character("="), root], "rangle")]
        let source = #"\left\langle\frac{x^2_i}{\alpha+1}=\sqrt[3]{\hat x}\right\rangle"#
        for size in MathFormula.supportedSizesSP {
            try compare(items, source, .init(sizeSP: size))
            try compare(items, source, .init(style: .text, sizeSP: size))
        }
    }

    func testOperatorLimitsQuotesAndPaintOrder() throws {
        let x = Item.character("x")
        let sum = Item.scripts(.largeOperator("sum"), upper: .symbol("infty"), lower: .character("0"))
        let integral = Item.scripts(.largeOperator("int"), upper: x)
        let items: [Item] = [.overline(.group([sum, .space(.thin), integral])), .space(.quad),
                            .underline(.accent("vec", x))]
        for style in [MathFormula.Style.display, .text] {
            try compare(items, #"\overline{\sum^\infty_0\,\int^x}\quad\underline\vec x"#, .init(style: style))
        }
        try compare([.scripts(.largeOperator("int", limits: .stacked), upper: x)], #"\int\limits^x"#)
        try compare([.scripts(.largeOperator("sum", limits: .side), lower: x)], #"\sum\nolimits_x"#)
        try compare(Array("\u{60}\u{60}A\"").map(Item.character), "\u{60}\u{60}A\"")
    }

    func testSingleAccentGroupTransfersExistingAndNewScripts() throws {
        let a = Item.accent("hat", .character("A")), two = Item.character("2"), i = Item.character("i")
        let superscript = Item.scripts(.group([a]), upper: two)
        try compare([superscript], #"{\hat A}^2"#)
        let grouped = try MathFormula([superscript]).typeset()
        XCTAssertEqual(grouped, try MathFormula([.scripts(a, upper: two)]).typeset())
        // In the original 10 pt LaTeX DVI, the superscript starts here.
        guard case .glyph(let last) = grouped.paint.last else { return XCTFail("Missing superscript") }
        XCTAssertEqual(last.ySP, -270593)
        let group = Item.group([.scripts(a, upper: two)])
        try compare([.scripts(group, lower: i)], #"{\hat A^2}_i"#)
        XCTAssertThrowsError(try MathFormula([.scripts(group, upper: i)]).typeset())
        try compare([.scripts(.group([a, i]), upper: two)], #"{\hat A i}^2"#)
    }

    func testNonpositiveRulesHaveNoPaint() throws {
        let body = Item.group([.space(.negativeThin)])
        for item in [Item.overline(body), .underline(body), .fraction(numerator: [body], denominator: [body])] {
            XCTAssertTrue(try MathFormula([item]).typeset().paint.isEmpty)
        }
    }

    func testStylesCrampingAndChoiceBranches() throws {
        let choice = Item.choice(display: [.character("d")], text: [.character("t")],
                                 script: [.character("s")], scriptscript: [.character("z")])
        for (style, letter) in [(MathFormula.Style.display, "d"), (.text, "t"), (.script, "s"), (.scriptscript, "z")] {
            let base = try MathFormula([choice]).typeset(.init(style: style))
            guard case .glyph(let glyph) = base.paint.first else { return XCTFail("Missing choice") }
            XCTAssertEqual(glyph.text, letter)
            XCTAssertLessThan(base.axisYSP, 0)
        }
        let script = MathFormula([.scripts(.character("a"), upper: .character("b"))])
        XCTAssertNotEqual(try script.typeset(), try script.typeset(.init(cramped: true)))
        try compare([.style(.script), choice, .style(.display), choice],
                    #"\scriptstyle\mathchoice{d}{t}{s}{z}\displaystyle\mathchoice{d}{t}{s}{z}"#)
        XCTAssertEqual(try MathFormula([.character("x")]).typeset().axisYSP, -163840)
    }

    func testSignedSpacingAndInvalidDimensions() throws {
        var settings = MathFormula.Settings()
        settings.nullDelimiterSpaceSP = -655360
        settings.scriptSpaceSP = 11111
        settings.thinMu = 0
        settings.mediumMu = 151511
        settings.thickMu = -30000
        try compare([.fraction(numerator: [.character("a")], denominator: []), .space(.thin), .character("="),
                     .scripts(.character("x"), lower: .character("i")), .character("+"), .character("b")],
                    #"\frac{a}{}\,=x_i+b"#, settings)
        let formula = MathFormula([.character("x")])
        for size in [Int64.min, -1, 0, 1, 655361, .max] {
            XCTAssertThrowsError(try formula.typeset(.init(sizeSP: size)))
        }
        for key in [\MathFormula.Settings.scriptSpaceSP, \.nullDelimiterSpaceSP, \.thinMu, \.mediumMu, \.thickMu] {
            for value in [Int64.min, -1073741824, 1073741824, .max] {
                var invalid = settings
                invalid[keyPath: key] = value
                XCTAssertThrowsError(try formula.typeset(invalid))
            }
        }
    }

    func testInvalidFieldsAreNotDropped() {
        let x = Item.character("x")
        let badLists: [[Item]] = [
            [], [.character("漢")], [.character("\\")], [.symbol("missing")], [.symbol(String(repeating: "a", count: 65))],
            [.largeOperator("alpha")], [.accent("sum", x)], [.delimited(".", [x], "fake")],
            [.scripts(x)], [.scripts(.scripts(x, upper: x), upper: x)],
            [.radical(body: .style(.display))], [.scripts(x, lower: .space(.thin))],
            [.choice(display: [x], text: [], script: [], scriptscript: [.symbol("missing")])]
        ]
        for items in badLists { XCTAssertThrowsError(try MathFormula(items).typeset()) { XCTAssertTrue($0 is BarenError) } }
    }

    func testSharedListCostAndDepth() throws {
        let row = [Item](repeating: .character("x"), count: 4096)
        XCTAssertEqual(try MathFormula(row).typeset().paint.count, row.count)
        XCTAssertThrowsError(try MathFormula([.group(row)]).typeset())
        XCTAssertThrowsError(try MathFormula([.choice(display: [], text: row, script: row, scriptscript: row)]).typeset())
        var item = Item.character("x")
        for _ in 0..<32 { item = .group([item]) }
        XCTAssertEqual(try MathFormula([item]).typeset().paint.count, 1)
        XCTAssertThrowsError(try MathFormula([.group([item])]).typeset())
    }

    func testCancellationBeforeBuildingList() async throws {
        let task = Task.detached {
            withUnsafeCurrentTask { $0?.cancel() }
            return try MathFormula([.character("x")]).typeset()
        }
        do {
            _ = try await task.value
            XCTFail("Returned a cancelled formula")
        } catch is CancellationError {}
    }
}
