# Standalone math in Swift

[Back to Baren](../../README.md) · [Compatibility](../../Tools/COMPATIBILITY.md)

This separate [Swift package](Package.swift) depends on BarenCore.
From the repository root, run

```console
swift run --package-path Examples/math-client MathClient
```

The [client](Sources/MathClient/main.swift) runs [API checks](Sources/MathClient/Checks.swift)
and builds a fraction with two
scripts, an indexed radical and an accent, all inside angle brackets.
It prints the dimensions, each glyph and rule in paint order, then
the placement tree.
No TeX document, class file or installed fonts are required to get
these positions. Drawing the glyphs requires the corresponding fonts.

## Build a list

```swift
import BarenCore

let formula = MathFormula([
    .scripts(.character("x"), upper: .character("2")),
    .character("+"), .symbol("alpha")
])
let display = try formula.typeset()
let inline = try formula.typeset(.init(style: .text))
```

**Experimental.** Inspect the input through `formula.items`. One
`Item` represents a math field or a list instruction. Use a group
to put a list in one field. Pass a fraction two lists. Use a character
for a literal ASCII letter, digit, operator or delimiter. For a named
symbol, accent or large operator, omit the backslash, as in `alpha`,
`hat` and `sum`. For a stretching delimiter use its literal character
or name, such as `(` or `langle`. A dot selects a null delimiter.
The lists are already semantic fields. No document macros, file
access, mutable font assignments or line breaking are involved.

The initial style is display, with a size of 10 pt. Settings select
the initial style, cramping, base size, script space, null delimiter
space and the three math spacing widths. Choose a size from
`MathFormula.supportedSizesSP`. The engine resolves Computer Modern
metrics and script sizes from embedded data. One point is 65536 sp.
One math unit is 65536 in the scaled math spacing fields.

## Read a layout

Use the reported width, ascent and descent to place the formula.
The baseline starts at (0, 0). The y axis points down. The initial
math axis normally has a negative y coordinate. Read `paint` in order.
For a glyph, draw its TFM slot in its font at its baseline position.
Use its text for extraction only. An extensible symbol can have
several parts with just one text label. Rules start at their top left.
The logical width includes spacing and can be negative.

`typeset` checks the structure, item count and names in every branch
of a choice. It resolves glyphs and measures only the selected branch.
The top-level list must be nonempty. At most 4096 items and 32 levels
of nesting are accepted. Names use 1 to 64 printable ASCII bytes
without spaces. Unknown names, invalid fields, unavailable glyphs and
out-of-range settings throw. The operation observes task cancellation
and an enclosing `Baren.withTimeLimit`.

## Inspect or change a formula

Start with the body of an ASCII math expression. Read its fields
and create a new value to change just one of them.

```swift
let source = try MathFormula(parsing: #"\frac{x_i}{2}"#)
if case .fraction(let top, _) = source.items.first {
    let updated = MathFormula([.fraction(numerator: top, denominator: [.character("3")])])
    let result = try updated.typeset()
    print(result.widthSP)
}
```

This parser uses Baren's standalone math grammar. Omit math mode
delimiters. It recognizes literal characters, standard named symbols,
groups, scripts, four styles, `\mathchoice`, named math spaces, large
operators and limits, `\frac`, `\over`, accents, bars, square and indexed
roots, and paired `\left` and `\right` delimiters. Names of equivalent
symbols can change. For example, `\leq` and `\le` give the same item.
The resulting list is semantic, so whitespace and spelling are not
preserved. This API does not expand document macros or open files.
Commands that have no list representation, such as `\penalty`, fail
even in unselected branches. Use the document compiler for packages,
custom fonts, explicit glue and box commands.

Write literal delimiters such as `<` and `>` without a backslash.
Use `\:` for a medium space. The control symbols `\<`, `\>`, `\/` and `\.`
are unsupported. To put a script immediately after a choice, supply
its empty base explicitly, as in `\mathchoice{a}{b}{c}{d}{}^2`.

Source input is limited to 4096 bytes. The list limits also apply
after parsing, including implicit fields such as an empty nucleus
before a leading script.

## Inspect the boxes

```swift
let result = try formula.typeset()
for box in result.root.children {
    let marks = result.paint[box.paintRange]
    print(box.role, box.xSP, box.ySP, marks.count)
}
```

Each child has a role within its parent. For example, the fraction
stack contains a numerator, a rule when visible and a denominator.
The tree follows the actual placement operations. It includes empty
boxes for null delimiters, individual pieces of extensible delimiters
and the spacing attached to scripts. A rule box has its baseline at
the bottom of the rule. Its paint operation gives the top left.
All box origins and half-open paint ranges refer to the whole formula.
Children partition their parent's paint range in order.

For an atom, `itemRange` indexes the input list it came from. A
numerator starts its own list. A ligature can span consecutive items.
Atoms inserted by a choice refer to that choice in the surrounding
list. TeX can remove a group around a single accent. Changes of style
and spacing instructions do not create boxes. These ranges refer to
list items, not byte offsets in a TeX file. The sample prints each box
as depth, role, baseline x and y, width, ascent, descent, paint range
and item range. Two minus ones indicate no item range.

## Compare with LaTeX

The [comparison tool](../../Tools/verify_external_math.py) compiles
the same expression with a local `latex` and uses `kpsewhich` to
check that the font metrics match. Run it from the repository root.

```sh
swift build -c release --package-path Examples/math-client
bin=$(swift build -c release --package-path Examples/math-client --show-bin-path)
python3 -B Tools/verify_external_math.py "$bin/MathClient"
```

To include WASI, use the Swift SDK from the
[Wasm build](../../Tools/build_wasm.sh) and Node.js.

```sh
sdk=swift-6.4.3-RELEASE_wasm
swift build -c release --package-path Examples/math-client --swift-sdk "$sdk" \
  -Xswiftc -Osize -Xswiftc -no-whole-module-optimization \
  -Xlinker -z -Xlinker stack-size=4194304 -Xlinker --max-memory=268435456
wbin=$(swift build -c release --package-path Examples/math-client --swift-sdk "$sdk" --show-bin-path)
python3 -B Tools/verify_external_math.py "$bin/MathClient" --wasm "$wbin/MathClient.wasm"
```

The tool checks the original box dimensions, axis, TFM slots, scales,
advances, glyph positions, rules and paint order. It checks that the
tree accounts for this ink and maps the example's parts to the expected
ranges. DVI does not supply a semantic tree or Unicode extraction text.
The optional WASI run compares all client output, including the tree and
extraction labels, byte for byte with the native run.
