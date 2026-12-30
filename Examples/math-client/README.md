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
It prints the dimensions, then each glyph and rule in paint order.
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

`typeset` checks the entire input, including unselected choice branches.
The top-level list must be nonempty. At most 4096 items and 32 levels
of nesting are accepted. Names use 1 to 64 printable ASCII bytes
without spaces. Unknown names, invalid fields, unavailable glyphs and
out-of-range settings throw. The operation observes task cancellation
and an enclosing `Baren.withTimeLimit`.
