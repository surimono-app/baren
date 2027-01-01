# Experimental Lua interpreter

`BarenLua` is a SwiftPM target for testing the language and its execution
limits in isolation. No library or executable product links it. The CLI,
Swift API and Wasm protocol still reject LuaLaTeX jobs. The package's tests
can opt into [Lua access to TeX registers](#lua-access-to-tex-registers-and-token-queries).

## What a document can do

The package uses the [version 1 scalar interface](../Sources/BarenLua/Document.swift).
One owner calls a document serially. It supplies a generation number, work
and allocation budgets, and a throwing checkpoint for cancellation, deadlines
and permission checks. The caller must provide an effective deadline when one
is required. A stale generation or an ordinary request for nested evaluation
is rejected before the program starts. The [explicit token run](#one-synchronous-token-run)
is the sole exception to the reentry rule. A checkpoint error reaches
the caller unchanged and invalidates the document. A final checkpoint
runs before returning a result.

Each call evaluates one text chunk. Chunks of the same document share
the remaining budgets. By default each chunk starts with a fresh
environment containing only the operations the owner lists. Passing
arguments does not add globals. The interpreter provides no host objects,
file paths, standard libraries, module loader, processes, network or clock.
Lua code cannot call the checkpoint.
Binary chunks and labels or `goto` statements report an unsupported feature.

Inputs and outputs are ordered arrays of nil, booleans, signed 64-bit
integers, binary64 numbers and byte strings. A zero in a string is data.
An empty result, a single nil, a trailing nil and false remain distinct.
Tables and closures live in an arena. They may refer to themselves or
each other through indexes. They cannot leave the arena, even as one
element of a longer result. By default the arena is released at the end
of each call, including on failure. There is no incremental collector.
The interface uses Swift values and has no native Lua ABI or extension loader.

## Sharing state within a document

The owner can request `lifetime: .document` when creating a document.
This keeps the global table, function definitions and captured variables
between calls. Every chunk gets a new local scope. Its initial `_ENV`
points to the same global table. Rebinding `_ENV` in one chunk affects
closures that capture it without redirecting later chunks. A closure
runs code from the chunk that defined it.

For a shared document, `LuaError.chunk` counts calls from 1 in the order
they start, including chunks started inside an enabled token run.
Rejected stale and reentrant requests do not count. Read `line` within
that chunk. If a function from chunk 1 fails in its body during chunk 3,
the error still names chunk 1. The default per-call mode has no chunk
number. Errors thrown by the host pass through unchanged.

Use `evaluate` to request scalar results. Use `execute` to run a chunk
for its effects with no arguments or returned values. A return statement
still evaluates all its expressions, including calls that can fail. The
results are discarded inside the arena, so even a table or function in
that list cannot escape.

In this mode any failure after a call starts invalidates the document.
A later call cannot see a partially updated table. Stale and reentrant
requests are refused before starting and leave the current job alone.
The arena retains allocations, including unreachable objects, until the
owner invalidates or releases the document. Invalidation during a call
takes effect at a checkpoint and releases the arena as the call unwinds.
A checkpoint that refers to its own document should capture it weakly.

## Explicit operations

An owner can list experimental [operations](../Sources/BarenLua/Operations.swift)
when creating a document. For example, listing library `state` and member
`read` lets the program call `state.read(7)`. The owner supplies a handler
to that execution of `evaluate` or `execute`. It receives the document
generation, the registered name pair and the ordered scalar arguments.
It returns an ordered list of scalars. The same value and size limits
apply in both directions. Calling a listed operation without a current
handler reports a permission error.

A document can list up to 256 distinct pairs. Each name contains 1 to 64
ASCII letters, digits or underscores and cannot begin with a digit. Use
bracket syntax for Lua keywords. A library named `_ENV` is a field of the
environment. For example, use `_ENV._ENV.read()` to call its `read` member.

The first call checks its inputs and parses the chunk before installing
operations. A syntax error can therefore precede a registration error.
Excess entries, invalid names or duplicates prevent the program from
running. Each new arena starts with the listed operations.

The tables are ordinary Lua tables. In a shared arena, replacing a member or
removing a library persists across calls. A saved operation still identifies
the original pair and uses the current handler. It cannot retain a previous
handler or cross the scalar boundary. A colon call such as `state:read()`
passes a table and is refused before dispatch.

The interpreter checks cancellation before and after each dispatch. The
owner must check the generation and authorization for every operation,
limit its own work and allocations, and honor cancellation during long
operations. Handlers run synchronously. They cannot reenter the document
through ordinary calls. The token-run handler can use its temporary
capability to execute inner chunks synchronously.
Once the generation and reentry checks pass, any failure closes a document
with listed operations. This includes input or syntax errors, even with
per-chunk arenas. A handler error propagates unchanged. No call is retried.
The owner is responsible for discarding any partial effects.

## Lua access to TeX registers and token queries

`BarenLuaBridge` is a package-only target used by its tests. Its owner
provides an in-memory TeX project, a Lua document generation, and a
checkpoint. One job shares one Lua document and its budgets. The job accepts
the braced form `\directlua{...}`. The opening brace scanner skips spaces
and `\relax` commands. TeX expands the balanced argument and
runs the chunk at expansion time. For example, `\edef` executes a chunk
while defining the macro, and `\noexpand` can delay it. This subset accepts
printable ASCII character tokens after expansion, with parameter markers
excluded. An exact `\par` token left after expansion, including one from a
blank line, contributes no bytes. An alias for that command remains an
unsupported control sequence. TeX catcodes and expansion still apply.
Use `\detokenize` for
literal ASCII text. An assignment prefix belongs to the following TeX
assignment. A chunk can run before an unterminated number has been
assigned. Use `\relax` to finish the number first. An arithmetic command
reads its destination after expanding the operand, including any Lua writes
to that same register. Numbered chunks and
alignment cells (including `tabular`) are outside this subset. Closed
child interpreters, such as a column-top expansion or the final replay
of auxiliary input, inherit the meaning of `\directlua` for name lookup.
Attempting to execute it there raises an unsupported-context diagnostic.
Only the original job can invoke the Lua function with its registers.

The register operations supplied by this job are `tex.getcount(index)`,
`tex.getdimen(index)`, `tex.setcount(index, value)` and
`tex.setdimen(index, value)`. A setter also accepts `"global"` as its
first argument. Getters return one integer, and setters return zero
results. Dimensions use scaled points. Values and indices accept Lua
integers or exactly integral numbers. The index range is 0 through 65535
for Lua. TeX's ordinary register scanners still use 0 through 32767.
The count range is ±2147483647, and the dimension range is ±1073741823
scaled points. The subset rejects names, internal parameters, dimension
strings, fractional numbers, narrowing conversions, additional arguments
and other scope specifiers.

The operations use the real job's register reads and assignments. A normal
Lua setter follows TeX grouping and `\globaldefs`. An explicit
`"global"` also survives a negative `\globaldefs`, as in the LuaTeX and
LuaHBTeX 1.18.0 register comparison.

During shipout a chunk may read the page number but cannot change the
active page counter (count 0). This includes deferred writes on a direct
shipout. Standard output actions also reject changes to dimensions that
require new layout events, including the text width, the column separator
rule and the offsets of a class that uses raw column geometry. In such
a class `\leftmargin` is a list register and may still be assigned.
During output the builder owns the column dimensions and the current
and next column's float counts, including the double-column slots.
Lua cannot set the column height, available space, float placement
dimensions or maximum depth during output. Inside the standard shipout
group it can set float counts locally, for example in a deferred write.
It cannot set them in the surrounding wrapper or routine. This includes
an `\aftergroup` action running after the shipout group closes, even if
a wrapper opened another group. A direct shipout opens no extra group.
A local float-count assignment in its deferred write therefore remains
visible to the rest of the calling output routine. In both paths global
float-count assignments during output fail. Body assignments, including
immediate writes, are unaffected. The format
register numbers are Baren's, and a LuaLaTeX format can allocate a different
number for the same named dimension. Use the document body to change
page geometry and numbering. Ordinary local
assignments in deferred writes share the output group and are restored
at its end. Immediate writes in the body use the current body scope.

Register access expires when the
chunk returns, including on failure. An unsuccessful TeX or Lua run
discards the job and releases the Lua document. No partial job result is
returned. All operations share a cap of 4096 calls per job.
Every call uses the Lua document's budgets. Register and token operations
also consume TeX execution steps. A global write charges a step per
active TeX save frame.

Pass `nodeMetadata: true` to opt into [node name and ID queries](ExperimentalLuaNodeMetadata.md).

### Read-only token queries

`token.is_defined(name)` returns one boolean. It reports the current binding
of an ordinary control sequence, including empty macros, aliases, register
names and commands provided by this Baren profile. `token.get_macro(name)`
returns one byte string for a macro, including an empty string for an empty
macro. It returns zero results for an undefined name or a meaning other
than a macro. A `\let` copy observes the meaning it captured. Group-local
definitions and `\csname`-created `\relax` meanings follow TeX grouping.
Queries read stored meanings without creating names, expanding replacement
text or running assignments. For example, a query for the single byte 126
checks the control symbol `\~`. The LaTeX profile supplies that accent even
before the user defines the active character `~`.

Pass a case-sensitive ASCII control sequence name as a byte string. A control
space uses `" "`. Numeric strings name control sequences, and the bridge
compares a leading backslash as a literal byte. Empty names, names containing
NUL or invalid UTF-8, and missing or non-string scalar arguments behave like
undefined names. Extra scalar arguments are ignored. Tables, functions and
other references fail at the common scalar boundary. A valid non-ASCII name
reports an unsupported-name error. The current TeX profile can merge
canonically equivalent Unicode names, so its definition table cannot supply
LuaTeX's distinct Unicode name bindings.

Macro results contain only the unexpanded replacement text stored by
Baren. Commands created by a document command parser can use different
internal wrappers in other formats. The interface does not reconstruct
those wrappers. This includes
braces, literal spaces, active character spellings, character bytes and
UTF-8 text. This job uses Unicode scalar input instead of the
active-byte input of an external pdfTeX class. It starts with the Unicode
LaTeX character categories used by Baren, including an active form feed
that expands to `\par` and an active soft hyphen that expands to `\-`.
The initial categories differ from those of INITEX. For example, NUL
and the control character produced by `^^E` are invalid by default. A
literal É is a letter, while `\readline` returns a character of category
12 for the same scalar. Preamble assignments can change the categories.
Character case and space-factor codes start from the shared Unicode
LaTeX tables. Both operands of `\lccode` and `\uccode` accept Unicode
scalars. As in LuaTeX 1.18.0, `\endlinechar` and `\newlinechar` accept negative values and
ASCII codes. Larger values are an error.
The format omits pdfTeX's active octet decoders. For example, changing
the category of É to active gives it no initial meaning. The bridge does
not install the XeTeX primitives or a complete LuaLaTeX format. Two, four or six
superscript characters followed by as many lowercase hexadecimal
digits can denote one scalar. For example, `^^e9` returns the two
bytes `C3 A9`. A physical or escaped scalar stays a single token in
`\readline` and when passed as an unbraced argument. Printed control
sequences use the current Unicode escape character. When a document
uses the underlying profile's PDF string and filename primitives, scalar
text is encoded as UTF-8. The PDF primitives are extensions of the host
profile. In the scalar bridge, `\pdfunescapehex` and `\pdflastmatch` decode
their result as UTF-8, with category 10 for space and 12 otherwise. The
regular expression still matches bytes and reports byte offsets. An invalid
UTF-8 result, including a partial scalar in a capture, raises a diagnostic.
Surrogates and values above U+10FFFF are rejected.
A NUL in a replacement terminates the result. A numbered placeholder
uses the marker from the last parameter declaration. A non-ASCII marker
for a numbered placeholder raises an unsupported-token diagnostic. Literal marker pairs use the second marker twice. The exact
`\par` token is omitted and a control sequence alias retains its own
spelling. Control names use the current `\escapechar` and take a following
space when they contain multiple characters or their single character
currently has category 11. A negative `\escapechar` suppresses the prefix.
An escape character of zero ends the returned string at the first printed
control sequence. Invalid Unicode escape characters, non-ASCII and empty
control names in the body, internal token kinds and reserved Baren controls
produce a diagnostic. The reserved names start with `baren@` or `baren:`,
or contain `__baren_`. The query rejects direct lookups of these names and
primitive aliases that point to them. Body results are capped at 1 MiB and serialization
checks cancellation while reading long bodies.

The registration stays in the explicit package bridge. A saved Lua query
uses the handler for its current chunk, whose generation and TeX handle are
checked before use. The handle expires when that chunk returns or throws.
The bridge supplies no token objects, token setters or live node handles.
Node name and ID queries require the separate metadata option.

Run `swift test --filter BarenLuaBridgeTests` to exercise this package
entry point. No product links the bridge.

## Language coverage

The language reference is Lua 5.3.6 as embedded in LuaTeX and LuaHBTeX
1.18.0. The interpreter supports expressions, assignments, local variables,
lexical closures, multiple results, varargs, tables, functions and methods,
conditionals, numeric and generic `for`, `while`, `repeat`, `break` and
`return`. A generic loop can use a Lua function or a registered
operation as its iterator.

This is a subset. Names use ASCII letters, digits and underscore. Built-in
functions, metatables, coroutines and tail-call elimination are absent.
A missing global evaluates to nil. Calling it fails. A string has no metatable here,
so indexing a string or calling a method such as `("a"):upper()` also fails,
even though the reference engines can do this in an empty environment.
String ordering uses byte order. For tables with holes, the length operator
counts the initial sequence up to the first missing positive integer key.
Lua permits multiple borders in that case. Each execution of a function definition creates a
fresh closure. Lua 5.3 may reuse a closure with identical upvalues, so identity
comparisons and table keys can differ for separately created functions.

Floating-point exponentiation uses the target's math library. An invalid
binary operation such as `0/0` produces a negative NaN, matching the
x86-64 Linux references. When a binary operation returns NaN with an existing
NaN operand, the first such operand supplies the sign. This keeps string
conversion independent of the processor's choice of a NaN sign.

The diagnostic examples compare the stage, line and a stable part of the
message. Wording, variable names and source attribution outside those cases
can differ from the reference engines. A syntax error stops scanning before
later invalid tokens. Unsupported features can also stop scanning early.

## Limits

The [budget](../Sources/BarenLua/Runtime.swift) charges work while reading
source, parsing and executing the program, including variable-size operations.
Allocation charges are cumulative estimates for interpreter data, separate
from process memory measurements. The owner may lower either document ceiling.

| Resource | Limit |
| --- | --- |
| Work per document | 8,000,000 units |
| Allocation charges per document | 16 MiB |
| Source per call | Less than 1 MiB |
| String value | 1 MiB |
| Identifier | 256 bytes |
| Numeral in source or string conversion | 1,024 bytes |
| Active locals per function, including loop temporaries | 200 |
| Captured outer variables (upvalues) per function | 255 |
| Slots for active locals and pending list values | 254 |
| Assignment targets at the top level | 199 |
| Syntax nesting / active evaluation frames | 48 / 48 |
| Runtime arguments or results after expansion | 4,096 |

A shared document charges 128 bytes per parsed chunk to track its code
and number. Functions defined together share that code. Each closure
costs 160 bytes in either mode.

Installing operations charges 129 work units and 384 bytes per pair,
plus one work unit and 368 bytes per distinct library. A shared document
pays this setup cost once. The default per-chunk mode pays it for every
new arena, even for chunks that never call an operation.

The frame limit counts expressions and blocks as well as calls. For example,
a recursive factorial with a base case at 1 and `return n * factorial(n - 1)`
can evaluate `factorial(15)` in a fresh document but reaches the limit at 16.
Each iteration of a numeric `for` charges 160 bytes for its loop variable,
even with an empty body. With the full allocation budget, a single empty
loop can run about 104,000 times. Earlier chunks consume part of the same
budget, regardless of whether their globals survive.

The source check counts values held while parsing a list. For example,
a chunk with no locals can return 254 constants. A call also needs a slot
for the function and a method needs one for the receiver. Tables flush
list fields in groups of 50. A final vararg can expand to more values at
runtime. Assignment target counts use the Lua-only test environment's
nesting limit. Each surrounding block or expression lowers that count.
With matching list lengths, the last value may go directly to its
destination. A function literal needs a slot when the closure is created.
A conditional expression may need a temporary even if its truth value
is known. A binary operator can hold its left operand in a temporary
while reading the right. Concatenation needs consecutive slots. Missing
results still need space for nil values.

The interpreter has no bytecode register allocator. Its checks approximate
the reference compiler's temporary storage. Even a unary or binary
operation can differ near these limits, for example if a constant does
not fit the instruction encoding or an indexed operand needs an extra
register. The tests also cover when a later function call can
change a local operand before the reference instruction reads it. Avoid
depending on such evaluation order in portable Lua code.

The allocation budget charges 608 bytes per token (including the end marker)
for tokens and syntax storage. Strings, names, conversions and runtime data
have additional charges. A long sequence of short tokens can exhaust the
budget well below the source size limit. During conversion to a number,
leading and trailing ASCII whitespace counts towards work but is excluded
from the numeral length. An overlong conversion reports a limit error.

A smaller budget or another limit may stop a program before it reaches any
one of these bounds. Runtime, syntax, unsupported feature, permission and
limit errors are separate outcomes. An unsuccessful evaluation returns no
partial values.

## Physical line callbacks

The in-memory test bridge offers two independent Experimental switches.
Both default to false. They use the same Lua document, budgets and
generation as the other operations. The CLI and Wasm profiles are unchanged.

Pass `inputBufferCallback: true` to install `callback.register` and
`callback.find` for `"process_input_buffer"`. Registration takes a Lua
function, `false` or `nil`. On success it returns the event number 28 from
LuaTeX and LuaHBTeX 1.18.0. Lookup returns the last registered value.
A saved function keeps its identity and captured variables across changes
to the registration. A fresh document starts with no registration.

A real read removes the line ending and trailing ASCII spaces before
calling the function. A trailing tab remains. The function receives one
byte string and must return one byte string. While a function is registered,
the argument and result must each be at most 1 MiB of ASCII without NUL,
CR or LF. A violation ends the job, even with an identity function.
A replacement can change the tokens of this line. A registration in the
line affects later reads, including input from another file. An empty file
produces no callback. With no registration or with `false` or `nil`, the
original line passes through, including non-ASCII UTF-8 text. The filter
has a fresh register handle during each call. The handle expires on both
success and failure.

### One synchronous token run

Pass `tokenRuns: true` to expose `tex.runtoks(index)`. An outer braced
`\directlua` in ordinary TeX execution can request a token register
numbered 0 through 32767. The operation runs the current list and returns
zero Lua results. It shares TeX grouping with the caller. For example,

```tex
\count500=10\relax
\toks600={\count500=21\relax
  \directlua{inside=tex.getcount(500)}
  \count500=25\relax}
\directlua{
  local copy=tex.getcount(500)
  tex.runtoks(600)
  if not (copy==10 and inside==21 and tex.getcount(500)==25) then bad() end
}
```

The list holds at most 4096 tokens and is scanned in isolation. The
supported commands are `\relax`, literal ASCII assignments to numbered
`\count` and `\dimen` registers terminated by `\relax`, and braced
`\directlua` with literal ASCII character tokens. Spaces between commands
have their ordinary effect, including interword glue in a horizontal box.
Aliases, other commands, macros and file input are outside
the subset. An empty list is valid. A pending assignment prefix or
`\afterassignment`, math, alignment, or a call encountered while scanning
an argument prevents token runs. They are also unavailable in output
routines, shipout and running page material.

Each inner chunk has fresh locals, a fresh register handle and access to
the document globals. It can call the same Lua function that requested
the token run, including a function found through `callback.find`.
Afterward the outer code resumes with its previous handler, local variables
and variable arguments. The current registration and register assignments
remain visible. Neither the inner chunk nor a physical line filter may
itself launch a token run. The 4096-operation cap includes each request
and all inner host operations. The interpreter also shares its call depth,
work and allocation limits. A failed inner call closes the document.

The package tests cover nested handler lifetimes, errors, replacement
while a callback is active and the return to the previous execution
frame. This profile has no mechanism for overlapping physical reads
from callbacks, a general TeX input stream, or arbitrary LuaTeX events.

## Explicit font definitions

The Experimental package method `LuaTeXRegisters.evaluateWithFonts` accepts
a `LuaFontInputs` value for the same document generation. The owner supplies
a dictionary of names and immutable bytes. The regular `evaluate` method
leaves all font operations unregistered. Neither path searches the system
or the TeX tree for fonts, loads modules or runs a font program.

This example assumes the owner supplied the static face `demo.ttf`.

```tex
\directlua{
  id = luaotfload.define_font(
    "[demo.ttf]:mode=harf;script=latn;language=dflt;+liga;+kern;+mark;+mkmk",
    655360)
  tex.setcount(500,id)
}
\message{Font ID: \the\count500}
```

The bridge implements the definition operation directly in Swift.
It accepts a bracketed resource name, a colon and a list of options
separated by semicolons. Use an exact, case-sensitive ASCII key of at most
128 bytes containing letters, digits, underscores, hyphens and dots.
Keys cannot start with a dot and must end in `.otf` or `.ttf`. The full
specification is limited to 512 printable ASCII bytes without spaces.
Supply each of these options explicitly.

- `mode=harf`
- `script=latn`, `script=arab` or `script=hebr`
- `language=dflt`, `language=ara` or `language=iwr`
- `liga`, `kern`, `mark` and `mkmk`, each preceded by `+` or `-`

The last setting of each signed feature wins. Repeating mode, script or
language is an error. The size is an integral number of scaled points
from 1 to 1073741823. Definitions with the same resource key, size,
script, language and final feature settings reuse one ID within the job.
Reordering the options has no effect on that ID. The first ID is 1.
`font.nextid()` reports the next number without reserving it.
`font.current()` stays at 0 (the null font). Defining a font does not
select it for typesetting.

Successful evaluation returns the engine result, generation and font
definitions in ID order. The owner can look up a nominal glyph by Unicode
scalar or by zero-based glyph ID. An absent scalar has no result. A
present glyph may have zero advance. ID 0 can be queried explicitly.
Widths use the evaluation order of luaotfload 3.29 in LuaHBTeX 1.18.0.
First divide the size by the units per em in binary64, then multiply by
the advance in design units. For the integer width, add 0.5 in binary64
and take the floor. Even the addition can round. For a 49-unit advance
at 1 sp with 98 units per em, 0.49999999999999994 becomes 1 sp.
These are nominal metrics. The feature settings
describe a shaping request and do not change those widths.

Only static single-face SFNT data with horizontal metrics is supported.
The reader uses `head`, `maxp`, `hhea`, `hmtx` and one `cmap` subtable.
Windows Symbol (3/0) takes priority even when a Unicode map is present.
Only format 4 is supported for Symbol. If it maps U+F041 but omits
U+0041, only U+F041 has nominal metrics. A shaper can still use that
glyph for U+0041 when rendering a run.

For faces without Symbol, the reader picks a record by its platform
and encoding IDs in this order (3/10, 0/6, 0/4, 3/1, 0/3). It then reads
the selected subtable. It supports segments (format 4), trimmed arrays
(6 and 10), consecutive groups (12) and constant groups (13). Each
grouped map may have up to 65,536 groups. An unsupported format in the
selected record is an error. A missing character stays missing even if
a lower-priority table lists it.

As in luaotfload's Harf mode, a singleton U+FFFF segment terminating a format 4 map does
not supply a character. A range starting earlier and a format 12 group
can still supply that code point. The reader checks the
metadata it reads. This does not validate the rest of a font for other
uses. Collections, variation tables, CFF2, font selection, loading the
luaotfload package itself and shaping text in the TeX job are outside
this experiment.

The owner may grant up to 16 inputs, 8 MiB each and 32 MiB in total.
Input bytes are accounted separately from Lua storage. A job can define
up to 256 distinct plans. Plans share the input data and parsed metrics
within the job. Font operations count toward the shared dispatch limit.
The reader polls the owner's checkpoint while checking mapping tables.
Failed or cancelled jobs do not publish definitions. Do not reuse a
returned font ID with another job.

## Horizontal Japanese paragraphs

The Experimental package type
[`LuaJapaneseParagraph`](../Sources/BarenLuaBridge/LuaJapaneseParagraph.swift)
models two fixed A4 body profiles. The reference is LuaHBTeX 1.18 with
LuaTeX-ja 2025-02-08, Harano Aji Mincho Regular and Latin Modern Roman at
10 pt. Paragraphs have no first-line indent. This operation works directly
on text and advances supplied by the caller. It runs no Lua or TeX code.

| Profile | Class version | One Japanese full cell (sp) | Default measure (sp) | Baseline skip (sp) |
| --- | --- | ---: | ---: | ---: |
| `ltjsarticle` | 2023-07-26 | 606,020 | 29,694,980 | 1,048,576 |
| `jlreq` | 2024-10-04 | 655,360 | 28,835,847 | 1,114,112 |

Call `layout` with a single paragraph, a profile and a positive measure
of at most 1,073,741,823 sp. A point contains 65,536 sp. Supply a nonzero
glyph ID for each Unicode scalar in source order. The caller owns the
glyph mapping. Use the profile's full cell as the Japanese advance,
including for punctuation. The layout applies the class-specific cell
width and offset. Roman advances include any pair adjustments from the
shaper and must be between 1 and 1,310,720 sp.

The supported input is a subset of Japanese text (U+3041–U+3093,
U+30A2–U+30F3, U+4E00–U+9FFF and the listed punctuation), ASCII capitals
and digits. The additional characters are `「」『』（）、。！？・ー々` and `ァ`.
The caller must supply the original scalars without spaces, commands,
variation selectors, combining marks or discretionary commands.
Unsupported text, missing glyphs and invalid sizes fail the operation.
The limit is 8,192 segments, including optional widths after punctuation.

By default a run of ASCII capitals and digits stays together. A caller
can supply an ordered array of automatic hyphenation opportunities in
`hyphens`. Each `Hyphen.after` counts input scalars from the start of
the paragraph. Positions must be strictly increasing and between two
ASCII capital letters. The caller supplies the positions for the
language and the shaping of the hyphenated fragment. This operation
does not load patterns or infer word boundaries. An omitted position
can change later lines whenever the first pass fails, even if the word
would fit on a line by itself.

For example, in `漢ROTATION字`, the position after `漢ROTA` is 5. The
input A has the advance appropriate before T. For a break there, use
`precedingAdvanceSP` for the advance of A before the hyphen, and
`glyph` for the inserted hyphen. Both advances must be in
1...1,310,720 sp and the glyph ID must be nonzero. The first pass
ignores these opportunities. Later passes use a penalty of 50. On a
selected break, the adjusted advance replaces the original one and the
hyphen ends the line. The optional `Line.hyphen` starts at
`setSP - hyphen.advanceSP`. It has no source scalar and is excluded
from the line's range and its array of source glyph origins. All other
boundaries retain their original advances.

For American English, the package helper `englishHyphens` can supply
the candidates for `layout`. Pass the same paragraph and profile to
both calls. The helper counts up to 8,192 input scalars and scans runs
of ASCII capitals. Japanese characters and digits separate words.
The caller supplies a shaping function that takes a paragraph offset
and returns the preceding advance and the inserted glyph. It runs
once per candidate, in order. The helper does not shape text or load
a TeX format.

The default minimum lengths are 2 on the left and 3 on the right.
Both must be in 1...63. Words shorter than their sum have no candidates.
A matching exception then supplies all its positions, even positions
outside those minima. The bundled exceptions apply to both profiles.
`ltjsarticle` adds five entries, including a break after the O of
`ADOBE`. With `useExceptions: false`, only the bundled patterns apply.
Pattern positions always respect both minima.

Set `uppercaseInitial` to `false` to suppress all candidates in this
input subset. The `lowercaseCodes` overrides map ASCII capitals to
ASCII lowercase letters for matching. A zero ends the word and
excludes that letter from the next word. Other codes are unsupported.
The separate `TeXHyphenator.positions(in:)` interface keeps its
63-byte limit and filters exception positions by both minima.

The two profiles use different intercharacter glue and penalties.
The line breaker scores the original glue before the final adjustment.
Each line records a half-open scalar range and the origins of its glyphs
relative to the left edge. An opening bracket can have a negative origin.
The natural width includes any chosen punctuation allowance. The set
width ends before paragraph fill. The final advance includes that fill
and may differ from the requested measure. LuaTeX stores the glue ratio
in single precision and limits the cumulative movement at output to
1,000,000,000 sp in either direction. An
extremely narrow paragraph can have an empty line if both breaks around
a discardable kern are taken.

Use a separate `Body` for each sequence of paragraphs in the same profile.
Each call to `place` returns a page number (starting at 1) and baseline
origin in sp from the lower-left corner for every line. The body uses
fixed baseline spacing and allows a baseline exactly on the bottom edge.
The optional gap models a nonnegative, fixed vertical skip between
paragraphs. It accepts up to 1,073,741,823 sp. A skip at the top of a page
or one that pushes a line past the bottom edge is discarded. A failed placement
leaves the previous cursor intact. An explicit page break on a fresh
body still starts the first paragraph on page 1.

These profiles cover only uniform horizontal body text. They do not load
a class, interpret arbitrary JFMs, run a TeX page builder, set headers or
footnotes, handle vertical text or enable a LuaLaTeX job. The
[paragraph tests](../Tests/BarenLuaBridgeTests/JapaneseParagraphTests.swift)
exercise the two sets of line and page boundaries with fixed advances.

## Checks

Run `swift test --filter BarenLuaTests` and `swift test --filter BarenLuaBridgeTests`
with the package toolchain. The [font tests](../Tests/BarenLuaBridgeTests/FontTests.swift)
use synthetic tables to check ID reuse, metric lookup, rounding, limits,
invalid inputs, cancellation and isolation between jobs. The
[language examples](../Tests/BarenLuaTests/LanguageExamples.swift) use short
programs evaluated in empty environments on both reference engines. They
compare byte strings, order, result counts, integer and floating-point values,
and selected diagnostics. The [document tests](../Tests/BarenLuaTests/DocumentTests.swift)
exercise permission changes, resource exhaustion, invalidation, cancellation,
reentry and cleanup across calls. The [lifetime tests](../Tests/BarenLuaTests/LifetimeTests.swift)
cover shared globals, closures, discarded results and interruptions between
updates. The [operation tests](../Tests/BarenLuaTests/OperationTests.swift)
check saved aliases, replacement, dispatch order, result limits, handler
lifetime and failures. These tests do not establish support for a LuaLaTeX
document or any particular TeX package.
