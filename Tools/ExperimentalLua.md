# Experimental Lua interpreter

`BarenLua` is a SwiftPM target for testing the language and its execution
limits in isolation. No library or executable product links it. The CLI,
Swift API and Wasm protocol still reject LuaLaTeX jobs. There is no
`directlua` command, TeX object access or callback registration.

## What a document can do

The package uses the [version 1 scalar interface](../Sources/BarenLua/Document.swift).
One owner calls a document serially. It supplies a generation number, work
and allocation budgets, and a throwing checkpoint for cancellation, deadlines
and permission checks. The caller must provide an effective deadline when one
is required. A stale generation or a nested evaluation is rejected before
the program starts. A checkpoint error reaches the caller unchanged and
invalidates the document. A final checkpoint runs before returning a result.

Each call evaluates one text chunk with a fresh environment. Chunks of the
same document share the remaining budgets. The initial environment is an
empty table, including when the caller supplies arguments. No host object,
file path, standard library, module loader, process, network or clock is
available to the program. The checkpoint is an interpreter operation. Lua
code cannot call it. Binary chunks and labels or `goto` statements report
an unsupported feature.

Inputs and outputs are ordered arrays of nil, booleans, signed 64-bit
integers, binary64 numbers and byte strings. A zero in a string is data.
An empty result, a single nil, a trailing nil and false remain distinct.
Tables and closures live in an arena for one call. They may refer to
themselves or each other through indexes. They cannot leave the arena,
even as one element of a longer result. The entire arena is released at
the end of the call, including on failure. There is no incremental collector.
The interface uses Swift values and has no native Lua ABI or extension loader.

## Language coverage

The language reference is Lua 5.3.6 as embedded in LuaTeX and LuaHBTeX
1.18.0. The interpreter supports expressions, assignments, local variables,
lexical closures, multiple results, varargs, tables, functions and methods,
conditionals, numeric and generic `for`, `while`, `repeat`, `break` and
`return`. A generic loop needs a program-supplied iterator.

This is a subset. Names use ASCII letters, digits and underscore. Built-in
functions, metatables, coroutines and tail-call elimination are absent.
A missing global evaluates to nil. Calling it fails. String ordering uses
byte order. For tables with holes, the length operator counts the initial
sequence up to the first missing positive integer key. Lua permits multiple
borders in that case. Each execution of a function definition creates a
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

## Checks

Run `swift test --filter BarenLuaTests` with the package toolchain. The
[language examples](../Tests/BarenLuaTests/LanguageExamples.swift) use short
programs evaluated in empty environments on both reference engines. They
compare byte strings, order, result counts, integer and floating-point values,
and selected diagnostics. The [document tests](../Tests/BarenLuaTests/DocumentTests.swift)
exercise permission changes, resource exhaustion, invalidation, cancellation,
reentry and cleanup across calls. These tests do not establish support for a
LuaLaTeX document or any particular TeX package.
