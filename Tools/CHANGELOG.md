# Baren changelog

[Back to the README](../README.md) · [Architecture](ARCHITECTURE.md)

## Unreleased features

The Experimental Japanese paragraph helper can find American English
hyphenation points in runs of ASCII capitals. It uses the bundled
patterns and the exceptions for the selected profile. The caller
still supplies the glyphs and advances. The existing paragraph
layout function uses only the candidates passed to it. The classic
`TeXHyphenator` interface keeps its 63-byte word limit.

When a primitive `\halign` looks for a new row, `\everycr` and
other expandable input see the first entry's group. A name created
by `\csname` during this lookahead remains local to that entry,
including any spans. Documents that branch on the group level or
such names may select different content and change line or page
breaks.

An assignment to `\prevgraf` now sets the line count of the nearest
vertical list. An ordinary group does not restore it, and a nested
vertical box starts its own count. Starting a paragraph resets the
count before `\everypar` runs. An assignment inside the paragraph
changes the line offset used by `\parshape` and hanging indentation.
A display adds three lines when the paragraph resumes. Without display
skips, the compact layout keeps its previous line measures unless
an assignment is active in the current paragraph. An assignment
made before the paragraph starts does not change those measures.
Negative assignments and line counts above 2,147,483,647 report an error.

Reads of `\prevgraf` also change in a few cases. An inline formula at
paragraph entry sees the reset count. A primitive `\halign` inside a
vertical box and a compact `array` or `tabular` start at zero and keep
their own count across cells. A read just after a display includes
the preceding lines and the display's three lines, even in a boxed
paragraph or a class without display skips. The compact class counts
the implied initial line without adding a physical line. These
corrections can change a branch that tests the count.

An Experimental, package-only TFM operation shapes a horizontal run
of font slots. It follows all eight standard ligature instructions and
TeX's fallback for other ligature bytes. It tracks source slots and
boundary marks for each glyph and reports kerns in scaled points.
Existing text layout and the public pair lookup keep their previous behavior.

The Experimental `shape-text --luahbtex-positions` mode rounds glyph
widths, adjustments and offsets for horizontal Harf runs. A caller with
TeX spacing information can pass a signed difference per space using
`--glue-adjust-sp`. The default and XeTeX positioning modes retain their
existing rounding.

The Experimental native `shape-article` command reads a limited set of
article and fontspec commands. It shapes multilingual text with explicitly
bound fonts, breaks paragraphs into lines and writes XeTeX v7 XDV.
The [two-page example](../Examples/native-article/river.tex) uses the
bundled CMU Serif. Existing document commands keep their line and page breaks.

An explicitly selected TeX distribution can now supply `.ini` files,
including language data read through TeX input streams. Project files
still take priority. Studio opens these portable projects and preserves
which files came from the distribution in Swift / Wasm and Local reference
mode. The reference comparison tool stages project `.ini` files and
records the locale sources used by TeX.

The Experimental `--wrap-sp` option of `shape-text` fits a bidirectional
paragraph into lines with fixed word spaces and baseline distance.
It uses FriBidi for paragraph levels and ICU for grapheme boundaries.
It preserves original UTF-8 ranges and supports ordered fallback fonts.
The default output and the document compiler's line and page breaks
are unchanged.

The Experimental `--fallback-font PATH` option of `shape-text` accepts an
ordered list of fallback fonts. It uses ICU to keep each grapheme in one
font and reports which parts of the input have no full nominal coverage.

With its Experimental `--direction auto` and `--xetex-positions` options,
`shape-text` can place mixed left-to-right and right-to-left text in one
XDV run. It uses ICU to find visual runs and preserves the original text
and UTF-8 cluster offsets. Explicit directions and the default output
remain unchanged.

The optional `shape-text` helper accepts an Experimental
`--xetex-positions` flag. It rounds the accumulated positions and width
of a single directional run using XeTeX's design-unit conversion. The
default shaping mode and document layout are unchanged.

The dvips route can import line and scatter plots from two additional
graphics-only Gnuplot EPS profiles. It preserves pen widths, explicit
colors, dashed lines and marker centers as paths. These profiles do not
accept embedded label programs or arbitrary PostScript.

A single-page PDF figure can supply a page-local or inherited MediaBox,
an inline or indirect Resources dictionary, and an indirect integer for
the content length. Page and resource dictionary order no longer affects
these imports. Duplicate fields, dangling references, and unsupported
resources still stop the import.

Vector figures with a classic PDF 1.3–1.7 cross-reference table can use
different trailer key orders, optional file IDs, and LF, CRLF, or CR line
endings. A figure without an information dictionary consumes one fewer
object on import. Scanning a supported figure newer than the configured
output version reports a warning. Compressed cross-reference streams,
encryption, and incremental revisions still stop the import.

Imported vector PDF figures support Helvetica-Bold, Helvetica-Oblique,
and Helvetica-BoldOblique with the same verified Latin encoding as
Helvetica. ZapfDingbats circles, squares, triangles, and diamonds use
geometric paths with the standard advances. Other marker slots still
produce a diagnostic. See [figure outlines](../Notices/PDFVector.md).

Imported vector PDF figures can fill, stroke, or fill and stroke
supported Type 1 glyphs with `Tr` modes 0, 1, and 2. The mode persists
across text objects and follows graphics state saves and restores.
An outlined text run uses one stroke to preserve text knockout.
Invisible text, text clipping, and translucent fill-and-stroke text
with multiple drawn glyphs produce diagnostics.

The experimental `encodedFigureDVI(images:)` API writes DVI v2 for
dvipdfmx from a figure-only XDV inspection.
Native fonts and glyphs require XDV. See [Figure DVI](COMPATIBILITY.md#figure-dvi).

The experimental XDV driver now keeps link boundaries across lines,
nested boxes and pages. Reinspect older positioned data before writing
a range link. See [XDV links](COMPATIBILITY.md#positioned-xdv-links).

The experimental xdvipdfmx profile preserves explicit link rectangles,
URI actions and named destinations, including forward references. It
diagnoses unresolved targets. See [XDV links](COMPATIBILITY.md#positioned-xdv-links).

The experimental XDV writer can retain XeTeX image specials for
xdvipdfmx when a caller supplies the allowed image names and page counts.
See [driver resources](COMPATIBILITY.md#xdv-driver-resources).
The existing writer without a driver still rejects external images.

The experimental [BibliographyOrder API](../Examples/bibliography-client/README.md)
orders prepared Unicode fields in six language profiles. It returns the
original row indices, preserving duplicate entries. The existing BibTeX
and upBibTeX style programs keep their previous sorting rules.

Roman paragraphs using margin protrusion or font expansion now accept
manual hyphens (`\-`) inside words. The line breaker scores the extra
glyph only when it tests a break at that point, including on the first
pass. These paragraphs previously stopped with an unsupported-material
diagnostic. General replacement lists remain outside this profile.

The same profile also handles adjacent manual hyphens and those at
paragraph boundaries or immediately before glue, including a space
followed by a forbidden penalty. Breaking at the space leaves the
hyphen unprinted. A forced break at a terminal
hyphen keeps the final empty line. The existing diagnostic for an
indeterminate glue setting still applies when a nonzero expansion
request rounds to zero and could move visible glyphs.

The experimental [MathFormula API](../Examples/math-client/README.md)
in BarenCore sets a math list without a document. It reports the
baseline, axis, dimensions and ordered glyphs and rules in scaled
points. A placement tree connects the parts of the formula to their
input lists and paint ranges. `MathFormula(parsing:)` also reads
standalone ASCII math into an inspectable list. The API uses the
embedded Computer Modern metrics. It does not
expand macros or change document layout.

An experimental, internal XeTeX reader now decodes physical input
lines. It counts substitutions and records the first affected byte
offset on each line. It supports the built-in UTF-8 and UTF-16
forms, raw bytes and a limited set of mapped encodings. Optional
line normalization follows the
[reference input rules](../Notices/Unicode/README.md#canonical-normalization).
The reader can track input limits and warnings across nested files.
It reserves the larger of the original byte count and the size of
any decoded text supplied by the host. If the reader's own decoding
needs more space, it charges the extra bytes to the same job.
A line that exceeds a limit or is cancelled leaves the file position
and warning counts unchanged.
The internal reader can now scan one decoded line at a time. It
handles XeTeX superscript escapes and keeps distinct control sequence
names separate unless input normalization has made them identical.
An incomplete hexadecimal escape that could use leftover input beyond
the line is reported at the first marker.
The experimental XeTeX reader can now supply physical lines to a
compiler job. Each open input file and each data stream retains its
own decoder. A change to the current file's encoding takes effect
on its next line. The default encoding applies when a file opens.
The job reads the normalization setting at the start of each line.
Control sequence names from this input keep their Unicode scalar
order, including names created with `\csname`. A job using this reader
cannot resume a saved preamble that lacks the decoder state.
Rescanning tokens keeps the job's control sequence names and respects
line boundaries. A pseudo-file reports an error if its separator would
split a UTF-16 surrogate pair. An expansion used for output inherits
the token rules without taking ownership of an open file.

This internal job now reports the XeTeX 0.999998 version and revision,
tests primitive identity with `\ifprimitive`, and compares expanded
strings in UTF-16 order with `\strcmp`. Its expl3 engine and backend
checks distinguish XeTeX from direct pdfTeX. The selected driver still
needs a compatible definition file.

The internal job also reads and assigns `\XeTeXcharclass`. The plain
and LaTeX initial classes follow their respective formats. A global
assignment of either the class or `\sfcode` preserves the current
value of the other field across groups.

The same job can assign, copy and read `\XeTeXinterchartoks`. The plain
format supplies its initial spacing lists. Class 4095 denotes a boundary.
The ignored character class 4096 is rejected as a pair operand. A scope
can hold up to 4,096 nonempty pairs. Positive values of
`\XeTeXinterchartokenstate` enable insertion while executing text. The
tokens run before the next character and can affect its interpretation.

The internal job supports `\newXeTeXintercharclass`. The first class
allocated is 4 for plain and 1 for LaTeX. Both reserve 4095 for the
boundary between a character run and other material. In the plain XeTeX
job, the four expl3 scratch integers use counts 29–32 and the mapping
depth uses count 35. This keeps them separate from the class counter.

Existing engines keep their current input paths. A selectable XeTeX
profile and XeLaTeX document support are still in development.

For 1.1, class-7 math characters and accents now use the current `\fam`
when it is in range. The pTeX and upTeX profiles recognize families
16 through 255 for this purpose. Extracted text keeps combining
marks for OT1 accents in bold, slanted, and small caps fonts. The
letter or accent can now use a different physical font. For example,
with Computer Modern Typewriter assigned to `\textfont0`, the dot in
`\mathbf{\dot{x}}` comes from the bold font. This restores the dot
both on the page and when copying the letter. A fixed family-0
accent still uses the assigned operators font.

A math alphabet can select a bundled Computer Modern OT1 text face
under a document-defined family name with a direct size rule such as
`<->cmsl10` and empty setup and adjustment programs. For instance,
`\sample{\hat{\alpha}}` uses that face for the hat when `\sample` is
the corresponding alphabet. The pTeX and upTeX profiles used the
operators font for the hat, and the DVI profile could reject the
alphabet. Formulas that used a different accent width or now select
a different letter design can change size.

In T1 fonts, slots 94 and 126 retain the combining circumflex and
tilde in extracted text. Slots 18, 22, 95 and 127 no longer add OT1
combining marks.
For example, `\mathaccent"7012 a` in a T1 math alphabet gives `a`
instead of `à` when copied. Changing the selected family can change
the printed glyph and its advance.

In Euler Fraktur, the circumflex at slot 94 retains its combining
mark. This mapping does not apply to slots 18, 19 and 127. These
contain quotation marks and an alternate digit one, so the extracted
text no longer adds an OT1 grave, acute or diaeresis for those slots.

A declared Courier, Helvetica or Palatino math alphabet can supply
an accent over a fixed-family symbol. For example, in OT1 Helvetica,
`\sample{\hat{\alpha}}` uses Helvetica for the hat and keeps the
Greek letter in the math italic font. Letters in these alphabets
still require separate support. An Euler Roman accent at slot 127
uses the font's zero-width ghost, which has no ink or copied text.

A missing letter in a virtual font can have an explicit rule in its
place. For example, in a complete PSNFSS Times math setup with the
bold text alphabet in family 4, `{\fam4\mathaccent"7011 \mathchar"0041 }`
can now finish. It draws the original rule over A and reports
`Missing glyph dotlessj in ptmb7t` when the page is shipped. Slot 32
in this font similarly reports `lslashslash`. This also applies to
the corresponding Times italic alphabet. In T1 Helvetica or Palatino,
`\sample{\mathaccent"708D \mathchar"0041 }` can now finish with a
rule and a warning for `Eng`. Slot 173 in the upright face warns for
`eng`. The same accents in OT1 Courier or Helvetica can request
positions absent from the font metrics. Baren then keeps the base
letter and follows the missing accent rules below.

The virtual font warning also applies to a text box in a formula.
For example, `$\hbox{\usefont{OT1}{pcr}{m}{n}\j}$` with Courier
installed now reports `Missing glyph dotlessj in pcrr7t` on output.
The substitute rule is unchanged. A discarded box does not warn.

Each `array` cell starts a new inline formula. For example, in
`\mathbf{\begin{array}{c}A\end{array}}` the cell's default family
applies to `A`. Documents that relied on an outer family in an array
may see different glyph widths and line or page breaks. A character or
accent needs a defined family when its formula is built. For example, an array
cell containing `\mathaccent"0F16 g` requires family 15 even inside
the discarded display branch of an inline `\mathchoice`. A direct
reference in an unused branch outside such a cell is harmless.
An undefined character family or a missing accent with
`\tracinglostchars` set to 3 can therefore stop a job that used to
finish. A declared face that Baren cannot draw, such as
RSFS with `mathrsfs` installed, stops the job only if its array is
selected. The same applies to a math leader, an unavailable delimiter
font, or a paint limit in a cell. Baren stops adding ink at the limit
and still checks the remaining items for errors and warnings. An
undefined delimiter family in a selected array can still fail where
TeX would try another size or use a null delimiter. Assigning arbitrary
fonts to these families remains unsupported.

A known difference remains for missing ordinary glyphs. In a discarded
array, Baren can skip the missing character without the diagnostic or
the strict-mode error that TeX would issue. The missing accent rules
below apply only to accents.

A missing accent in a selected math font used to stop compilation. For
example, with `\DeclareMathAlphabet{\markfont}{U}{euf}{m}{n}`,
`$\markfont{\bar{g}}_2$` now produces the base letter and its subscript
without the bar. With `\tracinglostchars` set to 1 or 2, Baren reports
`Missing math accent in <font> at slot <number>` when it builds the
formula, including in an output box, a running header or footer, or
an array cell. Replaying a packed column preserves the warnings from
its output routine. Array cells are built first, followed by the
equation number and then the remaining display body. After 100 such
warnings, Baren reports that it has suppressed further warnings.
A value of 0 is silent. Values of 3 or higher stop compilation. This
change requires a minor release.

The four expl3 scratch integers and four scratch dimensions now use
the same numbered registers as in the reference formats. Named
value variants can read these registers. The format also provides
five saved primitives for token registers, escape characters,
lowercase conversion, lowercase codes and math character definitions.

These scratch names are already defined in the reference formats.
If a document used `\int_new:N` or `\dim_new:N` to supply a missing
scratch register such as `\l_tmpa_int` or `\l_tmpa_dim`, remove that
declaration or guard it with `\cs_if_exist:NF`. Redeclaring the name
now reports an error.

All 16 expl3 character categories now have both a character form
and a numeric form. For example, `\char_set_catcode_letter:n{61+2}`
lets subsequent question marks be part of a control word in the
current group.

The expl3 `nopar` constructors can define functions that reject
paragraphs in their arguments. Both protected and ordinary functions
support explicit parameter text and inferred signatures. The new
`\cs_split_function:N` helper separates the name and signature at
the first colon. The existing long forms are unchanged.

## Unreleased experiments

The package-only Experimental Japanese paragraph layout now accepts
caller-supplied hyphenation points between ASCII capitals. It replaces
the advance across a selected break and reports the inserted glyph
separately from the input. With no points supplied, the original
line and page choices are unchanged.

The [upLaTeX comparison tool](UPLATEX.md) checks the layout of ten
horizontal jlreq documents and measures two pinned TeX Live releases
on x86-64 Linux. The report includes the raw trial times, changes in
the DVI encoding and instructions for repeating the comparison offline.

The internal XeTeX input job now expands `\Uchar` and `\Ucharcat`.
Each produces one token, including for supplementary Unicode scalars.
Undelimited macro arguments preserve spacers whose code differs from
U+0020. The job reports invalid categories and refuses surrogate values
that cannot be represented in its Unicode output. This does not enable
a selectable XeTeX engine.
In the same internal job, `\chardef` accepts a Unicode scalar and
`\lccode` and `\uccode` accept scalar indices and replacements.
These assignments preserve the original token category during case
conversion. A wide character cannot silently select an eight-bit
font slot. It gives a diagnostic, including the usual lost-character
handling in `\nullfont`. The internal job limits explicit case overrides
above U+00FF to 4,096 distinct character indices in a scope. Lowercase
and uppercase assignments to one index share an entry.
Hyphenation exceptions still require eight-bit lowercase codes. An
exception cannot use a canonically equivalent spelling with a different
sequence of character numbers. Automatic hyphenation retains the
existing ASCII pattern range.

The internal XeTeX job now starts with the character categories, case
codes and space factors of plain XeTeX. Tests can also select XeLaTeX's
initial codes. The two formats differ for control characters, the
hyphen and the soft hyphen. Unicode letters and marks can form control
words across input files. These settings do not load a full format,
provide Unicode fonts or change the engines available to callers.

A [Swift interpreter for a subset of Lua 5.3.6](ExperimentalLua.md) runs
as a separate package target for tests. The owner can now keep globals
and closures between calls in one document. The default still starts
each call with an empty environment. Shared documents charge 128 bytes
per parsed chunk and identify the defining chunk in function errors.
LuaLaTeX documents remain unsupported.

The experimental Lua interpreter accepts named operations from the
document owner. Each call uses the current handler and exchanges
only scalar values. No operations are enabled by default.

The experimental [Lua bridge](ExperimentalLua.md#lua-access-to-tex-registers-and-token-queries)
can run braced `\directlua` in an in-memory TeX test job. It supports
numbered count and dimension registers, queries for control sequences and
macro replacement text, and optional node name and ID lookups. The targets
are package-internal. The CLI, library products and Wasm keep their existing
profiles.

The Experimental in-memory Lua bridge can also filter physical input
lines and run a restricted token register synchronously. Each option
must be [enabled explicitly](ExperimentalLua.md#physical-line-callbacks).
Saved callback functions keep their identity when replaced. Nested Lua
chunks share the job's registers and globals and have their own locals.

The Experimental package-only [Lua font bridge](ExperimentalLua.md#explicit-font-definitions)
recognizes a limited form of `luaotfload.define_font`. Each job can read
nominal glyph IDs and widths from explicitly supplied static OpenType
faces. This does not select a font or enable LuaLaTeX documents.

An Experimental, package-only [Japanese paragraph operation](ExperimentalLua.md#horizontal-japanese-paragraphs)
accepts text and shaped advances for two 10 pt horizontal profiles.
It reports line breaks, glyph positions and A4 body baselines. The
existing document commands keep their line and page breaks.

## Unreleased fixes

In a displayed alignment, changing the display indent moves rows and
bare rules. Boxes inserted between rows now keep their own horizontal
position, including copies of boxes stored in registers.

At the end of a LaTeX class or package, `\futurelet` can now
inspect the first command that restores file information. Previously
Baren stopped at the end of the file. This also lets `\@ifnextchar`
choose its branch there. A continuation can inspect the file hooks
and process options before the final package checks. Option bodies
keep their existing boundary.

An internal vertical list no longer reads or sets the `\spacefactor`
of an enclosing horizontal box. As in TeX, using `\spacefactor` there
reports an error. A paragraph or a horizontal box nested inside the
vertical list still has its own space factor.

When inspecting the next entry after `&` in a primitive horizontal
alignment, Baren now uses a fresh horizontal list. This can change the
result of a mode test at the start of a cell. Reading `\prevdepth`
there reports an error. The last glue, kern and penalty are those of
the new list. A group-level test during this lookahead sees the new
cell's group. A control sequence first created there by `\csname`
is local to that group. A spanned entry continues to use the same
list and group.

A primitive `\halign` after text in a vertical box ends the paragraph
before TeX reads the alignment preamble. An inserted `\par` uses its
current definition and can read or redefine the pending control sequence,
including an alias of `\halign`. An empty, parameterless `\par` leaves
the alignment unsupported, as before.

In a primitive `\halign`, a spanning entry now rounds each internal
`\tabskip` separately, as in TeX. The entry width accounts for large
opposing glue movements before positioning its contents. The row keeps
its cumulative rounding and its usual limit on output positions. If the
corrected width would exceed the TeX dimension range, an existing
representable span keeps its previous width.

In a primitive `\halign`, an entry can span up to 256 columns even
when it starts partway through a row. A row with separate entries can
also extend past column 256. Such wide tables have a total budget of
8,192 column slots across their rows, including the slots covered by
spans. Tables with rows of at most 256 columns retain their 65,536-slot
budget. Template length and material limits still apply.

A protected LaTeX document command can now leave an `\outer` macro
untouched after checking for an optional argument or a delimiter.
For example, a command with the specification `s o` followed by an
outer macro can finish before the macro runs. Baren previously
stopped during the lookahead. Ordinary argument scans and matched
delimiters still reject an outer macro. The 1.x behavior of tokens
already marked by `\noexpand` is preserved, including a marked outer
delimiter that Baren accepts where standard LaTeX reports an error.

For the next minor release, protected LaTeX document commands now
recognize character aliases in `s` and `t` tests. Active delimiters use
their current meaning. A control sequence used as a delimiter still
requires the same name. On a mismatch, an implicit space is restored
as an ordinary space, which a following optional argument can skip.
A delimiter that itself means a space is skipped and does not match.
Documents passing `\let` aliases at these positions or using active
delimiters may select a different branch, consume different arguments
and change their text, line breaks or page breaks. For example, after
`\let\asterisk=*`, an `s m` command now reads `\asterisk{word}` as a
star followed by the argument `word`.

The experimental Lua test bridge now omits paragraph tokens that remain
in an expanded `\directlua` argument. A blank line inside Lua source no
longer stops the job. The ordinary TeX profiles are unchanged.

References now honor local and global changes to label records, field
selectors and the LaTeX reference dispatcher. Keys expand in control
sequence name context when reading `\newlabel` and looking up a key.
A key that tests `\ifincsname` can therefore select a different record
or become unresolved. Label writes keep their original expansion.
Looking up a missing label locally
defines its name as `\relax`. The unmodified reader keeps surplus
fields out of the paragraph, as in 1.0. A replacement dispatcher
receives the entire record, including any material after the fifth
field. A field that inspects the active conditionals
can see the dispatcher's branch in `\currentiflevel`, `\currentiftype`
and `\currentifbranch`. An empty replacement for a label now counts as
unresolved with the standard reader. Documents that change keys
or redefine these commands may show different
reference text and line or page breaks. A nonempty `\everyhbox` or a
redefinition of `\null`, `\hbox` or `\@empty` can also make the trailing
box visible or reset sentence spacing, even if the hook adds no text.
With the standard definitions
and no such hook, ordinary loaded labels keep their 1.x text spacing,
including Japanese references inside boxes and capital letters before
a period. A custom dispatcher can change the visible output for a
missing label. The key still appears in `auxiliary.unresolved`.
An incomplete auxiliary record with no readable pair of fields
continues to produce `??` even with a custom dispatcher.
These corrections are scheduled for the next minor release.

Studio now opens portable projects that contain `.rtx` journal substyles
or `.sto` caption substyles. Both file types can also be added directly.
Local reference mode accepts these substyles as UTF-8 text.

Stock Computer Modern TS1 symbols on earlier pages now reserve
one PDF font per physical design before a later image scan. This
allows previously rejected scans without changing the numbering
of virtual PSNFSS symbols or the breaks of accepted documents.

A plain LaTeX label on a page that has already shipped no longer blocks
a later PDF image scan. Labels keep their reader positions without
reserving PDF destination objects. In a document with both labels and
named PDF destinations, only the latter count at shipout. Ambiguous
origins, built-in text links and targets, and logical labels combined
with hyperref page wrappers still stop with a diagnostic. The mixed
lookup keeps up to 8,192 names and 1 MiB of UTF-8 name bytes. This change
affects previously rejected scans and leaves line and page breaks of
accepted inputs intact.

Paragraphs inside a vertical box can now start with a character
defined by `\chardef` or pTeX's `\kchardef`, or with an alias for a
character or a math shift. These inputs previously stopped at the
first token. The paragraph entry hook sees the original command and
can redefine it before use. A Japanese character constant also runs
that hook when it starts a paragraph in the main vertical list. This
may affect line and page breaks in documents that add material there.

The internal XeTeX input path keeps each Unicode scalar in `\jobname`
and expl3 file names as a single token. An unbraced argument previously
consumed only the first UTF-8 byte of a non-ASCII character. File lookup
and the token rules of the existing profiles are unchanged.

LaTeX's `\RawParEnd`, `\para_raw_end:` and `\tex_par:D` now invoke the
saved TeX paragraph primitive. Unlike the format's `\par`, that primitive
does not remove the last horizontal glue before line breaking. This can
add a line or change a page break in documents using the saved primitive.
A lone leader at the end of a vertical box also retains an empty line
when the box closes without a format paragraph command.
The public `\par` now has a protected macro meaning, so a primitive test
or a comparison with a saved alias can select a different branch. This
does not implement arbitrary paragraph hooks.

LaTeX vertical boxes now accept `\ExplSyntaxOn` and `\ExplSyntaxOff`
between paragraphs. The switches use the same local category codes
and end-of-line setting as outside a box. These inputs previously
stopped with an unsupported-material diagnostic.

Loading a LaTeX class or package now calls the current `\ExplSyntaxOff`
before reading the file and restores the caller's syntax with the
current switch after returning. Packages that save or wrap these
commands can now affect how spaces and control names are read, and
therefore where lines or pages break. Ordinary `\input` continues to
share the caller's syntax.

Saving `\ExplSyntaxOff` with `\let` now captures the category codes and
end-of-line character from that activation. When saved outside expl3
syntax the command stays empty. A later call through the saved name
can therefore change how subsequent input is read, including whether
spaces contribute to the line width and where lines or pages break.
When active, the first restoration assignment also consumes a
pending global prefix or assignment hook, as in the LaTeX kernel.

Inside vertical boxes, ending a paragraph with a vertical command
such as `\vskip` now executes the current `\par` before reading that
command again. A redefinition can add text, change the command,
or consume it as an argument. This can affect line and page breaks.
Invalid definitions now produce their normal errors or reach the
existing expansion and execution limits.

In a paragraph, `\lastbox` can now retrieve a zero-width indent
when it is the last item in the list. It returns a real empty
horizontal box once, with the width set at paragraph entry.
Documents that test for a void box in this situation can select
a different branch, which may affect line and page breaks.

Inside a LaTeX vertical box, an unindented paragraph containing
only a skip no longer adds an empty line when ended by `\par` or
by a vertical command such as `\vskip`. Closing the box directly
still leaves the line, following the 2024-11-01 PL2 reference format.
The 2025-11-01 LaTeX format instead inserts a paragraph command
at that boundary. A zero-width indent also preserves its line
when the following skip is removed, inside and outside a box.
These cases can change box heights and subsequent page breaks.

In horizontal pTeX and upTeX paragraphs, automatic spacing between
adjacent Japanese characters still affects line fitting. The preceding
line's width for a displayed formula now excludes that implicit space.
Explicit spaces, spacing across boxes and spacing between Japanese and
Latin text retain their previous treatment. With 10 pt min10, a 90 pt
measure, no indent and an 8 pt `\kanjiskip`, `日本$$x$$Z` now uses the
short display skips. With 12 pt normal skips and 0 pt and 7 pt short
skips, the change saves 17 pt and can move a page break. A negative
`\kanjiskip` can have the opposite effect. When the implicit space has
`fil` or higher stretch, pTeX's independent rounding can also move a
glyph by a scaled point per gap. Opposite line-break penalties that
sum to zero still separate adjacent characters. The space there now
shares the line's running rounding adjustment even for finite stretch.

A displayed formula now uses the position of the last visible node on
the preceding line when choosing the space above and below it. This
also applies when the line has no margin adjustment. A trailing kern,
unpainted glue or the italic correction after a bare math character
still advances the pen. The display measurement stops before that
space. A packed box, a rule and glue carrying leaders count at their
full width. This includes a box supplied by a discretionary replacement
or by the text that starts the next line after a discretionary break.
Even a zero-width indent counts. When glue before the last visible
node participates in stretching or shrinking, TeX uses the normal skips
regardless of the final painted position.

For example, set an unindented paragraph in 10 pt cmr10, with a 12 pt
baseline skip, zero paragraph skip and a text height of 43 or 49 pt.
Use 12 pt above and below a display, with short skips of 0 and 7 pt.
At a 65 pt measure, `A\kern5pt$$x$$Z`, `A\hskip5pt\penalty100$$x$$Z`
and `$A\kern5pt$$$x$$Z` now use the short skips. The line with `Z`
moves up by 17 pt, so each example fits on one page instead of two.
At a 59 pt measure, `A\kern-5pt$$x$$Z` now uses the normal skips.
The line with `Z` moves down by 17 pt onto a second page.

With the same skips and a 3 pt math surround, the effect accumulates
over seven unindented paragraphs. At a 64 pt measure, repeat
`A\kern3pt$$x$$Z`, `\hbox{A}\kern3pt$$x$$Z` or `$x\kern3pt$$$x$$Z`. At
text heights of 110 or 140 pt, the example takes three pages instead
of four. At 180 pt, it takes two instead of three. For seven copies of
`A\kern-2pt$$x$$Z` at a 60 pt measure, the page counts change in
the opposite direction at those heights.

When `\endinput` runs before `\input` on the same line, TeX reads
one line of the newly opened file and then returns to the caller.
Baren now stops at that same point and continues with the caller's
next line. A `\scantokens` input checks for the pending stop before
its first line. A forced stop skips `\everyeof` in either case.
A package end hook can still open and read an entire file.

On lines where the last visible character has a nonzero right
boundary kern, Baren now uses that character to choose the skips
around a following display even when an unpacked `\hbox` ends in
inline math containing only spaces, kerns, glue without leaders,
penalties or other nonprinting material. An empty box, a zero-sized
rule or a leader still sets a new edge. A box kept intact still
contributes its full width.

The fix also affects inline math written directly in the paragraph
when it contains only nonprinting whatsits such as `\special{}` or
`\write16{ABC}`, or just an empty `\discretionary{}{}{}` in pTeX
and upTeX.

For example, set seven unindented paragraphs of
`\setbox2=\hbox{''$ $}\unhbox2$$x$$Z` in 10 pt ecrm1000, with a
53 pt measure, 12 pt baseline skip and zero paragraph skip. The
display now uses the short skips (0 pt above, 7 pt below) in place
of 12 pt on each side. This moves the next line up by 17 pt and
reduces the page count from four to three at text heights of 110
or 140 pt, and from three to two at 180 pt. The same change applies
with `\unhcopy2`, with `$\penalty0$` in the unpacked box, or when
the paragraph starts directly with `''$\special{}$$$x$$Z`.

For text fonts with a trailing boundary kern, Baren now excludes
that kern when measuring the last visible character before a displayed
formula. The kern still advances the pen and counts toward box width.
Breakpoints, pTeX displacement nodes and the boundaries of an empty
inline formula do not count as visible material. A packed box contributes its full width, even if it ends with a kern.

In 10 pt ecrm1000, a line ending in `''` at a measure of 53 pt can
now use the short display skips. With 12 pt above and below and short
skips of 0 pt and 7 pt, the next line moves up by 17 pt. For example,
seven unindented paragraphs of `''$$x$$Z` on a page with a 110 pt text
height, 12 pt baseline skip and zero paragraph skip take three pages
instead of four. In the other direction, with a 200 pt measure and
`\parfillskip=0pt plus10fil`, the stretch before the quote in `\hfil ''`
now calls for the normal skips. The next line moves down by 17 pt with
the same skip values. Both changes can move page breaks.

A line break at a space or `\hskip` after a box now keeps the final
kern inside that box. For example, with 10 pt cmr10 and a 14 pt line,
`\noindent\hfill\hbox{A\kern3pt} B\par` puts A three points farther
left. The first line previously lost the kern along with the space.
A negative kern moves A in the opposite direction. A kern after the
box or exposed by `\unhbox` still disappears at the break.

Paragraphs with such a box before a break can wrap and paginate
differently because the line now includes the full width of the box.
For example, with 10 pt cmr10, `\hsize=19pt\rightskip=0pt plus1fil`
and `\noindent X \hbox{A\kern3pt} B\par`, X, A and B now occupy
three lines instead of two. With a 550 pt text height, 12 pt baselines
and no space between paragraphs, 16 repetitions now fill two pages
instead of one. The same correction can keep text together when the
kern is negative. Paragraphs using font expansion or margin protrusion
can now use these boxes without the previous unsupported-material error.

Documents that load an external LaTeX class on the standard, DVI or
pdfTeX profile now inherit the format's display skips. Classes that
set only some of these lengths retain the other defaults. Explicit
values, including zero, take precedence. A custom column output
routine can now receive a display from an external class that leaves
these lengths unset. Previously this could stop the job with an
`Unspaced display` diagnostic.

The outer class determines these defaults. Plain input and a direct
`\documentclass{baren}` keep their existing spacing. A wrapper class
containing `\LoadClass{baren}` gets the external class defaults. With
the bundled fonts, default page geometry and `\pagestyle{empty}`,
three paragraphs of `\noindent A\[x\]Z.\par` in this wrapper now fit
on one page instead of two. The short display skips replace the
built-in spacing. With seven such paragraphs, both font profiles now
use two pages instead of three. In that example the fourth display
now reports `Overfull display math`. The bundled fonts previously
gave this warning on the sixth display, and Computer Modern on
the fourth and seventh.

A separate two-column example uses the same paragraph text in a
minimal external class with 10 pt type on a 12 pt baseline,
`\parskip=0pt plus1pt`, a 345 pt text width and a 10 pt column gap.
With the bundled fonts and `\twocolumn\flushbottom`, the short skips
change how many paragraphs start on each page. At a text height of
110 pt, seven paragraphs now start in groups of 5 and 2 (previously
4 and 3), and twelve in groups of 5, 5 and 2 (previously 4 on each
page). At 80 pt, five now split 4 and 1 (previously 3 and 2).

The defaults take effect at class loading. An earlier assignment
that reads an unset register, such as
`\advance\abovedisplayskip by 1pt` before `\documentclass`, still
starts from zero.

If all four skips were unset, starting a display in vertical mode
now adds a line for the implicit paragraph above the formula. In a
minimal one-column class with a 345 pt line width, 10 pt type on a
12 pt baseline and `\parskip=0pt plus1pt`, the baseline of x in
`A\par\[x\]B` and `A\par$$x$$B` is now 24 pt below A. With the
bundled fonts, B is 19 pt below x in both cases. The Computer Modern
profile follows pdfTeX and leaves 24 pt for `\[` and 19 pt for `$$`.

In a minimal class that selects 10 pt type on a 12 pt baseline and
leaves all four skips unset, the paragraph `A A A A A A-` followed
by `$$B$$` in a 62 pt box with no indent now has 12 pt of space
above and below the display. The box is 24 pt taller. The extra
space can move a display or a following line to the next page.
When the short skips apply, they instead contribute 0 pt above and
7 pt below, before stretching or shrinking. Display centering in
these documents can also move by one scaled point because the
format rounds a half scaled point up.

When a formula uses a different OT1 or T1 font for operators, copied text now
follows the actual accent glyph in that font. This applies both to a
local `\textfont0=\font` and to declarations using `\SetSymbolFont`.
For example, `\dot{x}` uses slot 95. Computer Modern Typewriter and
T1 Courier put an underscore there, so copying gives `x` without a
combining dot. OT1 Courier has a dot accent and keeps it. T1 punctuation
no longer adds unrelated OT1 accents. The circumflex and tilde retain
their combining marks.

Text extracted from math alphabets now includes letters in Computer
Modern slanted roman, small caps, italic typewriter, and slanted
typewriter. For example, `\hat{y}` in one of these alphabets keeps
both the letter and the combining mark. The glyphs and their positions
are unchanged. Literal math quotes in a reassigned operator family
have the same restrictions as before.

In two-column output, LaTeX temporarily redefines `\topmark` and
`\firstmark` for the sheet when the left column has a nonempty first
mark. Saved aliases of the primitives, `\topmarks0` and `\firstmarks0`
now retain the TeX values from the right column. Running heads and
deferred writes can read both values. The temporary definitions
preserve literal parameter tokens and can be changed by shipout
hooks. In two-column mode, a one-page style may override the names
for the running head without changing deferred writes unless it
assigns globally. Its `\aftergroup` tokens run after shipout and
before the page number advances. The fields inherit the paragraph
reset even inside a vertical box. A delayed `\write` from these tokens
waits for the next body column, even if a float page intervenes
or the document switches back to one column. An empty right column
that completes a sheet counts as a body column. The write alone
does not start a page. The style observes a vertical box group inside
the paragraph reset. No body line or page breaks changed in the
comparison documents.

When you open two projects in quick succession, the Web editor now
keeps your latest choice even if the first file finishes loading first.
An earlier read error no longer replaces the status of a newer project
or edit. When two file additions overlap, a failure in the later
addition remains visible even if the earlier one finishes last.

Variants created by `\cs_generate_variant:Nn` for register and
definition commands now stay intact in `\edef`. This also applies
to many other unexpandable commands, including `\vcenter` and
`\interactionmode`. The wrapper still looks up its base when it runs.
Some format commands implemented directly by Baren, including
`\AddToHook`, still differ in how their variants expand.
Margin kern commands also retain their expansion behavior in variants
and compare like other expandable commands under `\noexpand`.

The expl3 setter `\cs_set_nopar:cpe` now stays intact inside
`\edef`. A saved call constructs the name and uses the current
setter when it runs. Previously, just saving the setter could cause
an unexpected end of group.

The expl3 argument-count generator now reports the function name and the
evaluated count for values outside 0 through 9. Previously it reported
an unknown kernel message. Baren uses its existing package error prefix
and does not display the extended help text.

In the experimental Lua interpreter, a limit reached when entering
an empty block now points to its closing token or the end of the chunk.
Nonempty blocks still use the first statement. This does not affect TeX
input, line breaks or page breaks.

Large macro replacements can reuse more of their existing input when they
repeat short arguments. This avoids charging the expansion budget for copies
that are no longer made. The [large integer loop](../Tests/Fixtures/expl-integer-functions/unsupported/large-iteration.tex)
now stops at the execution limit as intended. Some shorter jobs that previously
exhausted the expansion budget can finish. Replacements that now share storage
keep the verified read boundaries of the flat buffers they replace. Neither
limit has changed.

With the `computer-modern` profile, `\iffontchar` can now inspect saved
identifiers for built-in math fonts such as `cmmi7` and `cmsy10`. It recognizes
characters with zero advance as present. This does not change which family
registers can produce a saved identifier or which fonts can be selected
for ordinary text.

With the `computer-modern` font profile, the `standard`, `pdftex` and `dvi`
engines now report a character's height, depth and italic correction through
`\fontcharht`, `\fontchardp` and `\fontcharic`. These read the same font and
character code as `\fontcharwd`. Like e-TeX, they read signed dimensions
from any slot in the font's range, even when its width index marks the
glyph as absent. Slots outside that range return zero. Each available
query and `\iffontchar` also has its LaTeX3 `\tex_…:D` alias.

Baren now rejects out-of-range ligature program and extensible recipe indices
in TFM character records, as well as out-of-range or cyclic links to larger
characters. These checks also apply to slots with a zero width index.

The `uptex` profile now exposes the same six pTeX and upTeX version
primitives as `ptex`. In particular, `ifptex` now detects upTeX 1.30 instead
of falling back to 1.22. A document that tests the engine version can now
take the same branch as the reference e-upTeX format. If that branch
changes the text or layout, line and page breaks may also change.
A newly selected branch may also require features Baren does not yet support.

The `ptex` and `uptex` profiles now save LaTeX3 aliases for all six version
primitives before reading the document. For example, `\tex_uptexversion:D`
keeps the original integer meaning if the document redefines `\uptexversion`.

LaTeX's `\@latex@error` now passes all four arguments to a replacement
`\GenericError`. If a package calls `\@latex@warning{continued: #2}` from
that handler, `\@latex@error{Demo}{Help}` now produces a warning containing
`continued: LaTeX Error: Demo` and processing continues. Earlier builds
stopped at the error. This change in accepted input requires a minor release.

A handler that calls a saved copy of `\GenericError` reports a document
error. Its input stack points back to the caller. The wrapper cannot request
an image search retry. Restoring the original handler restores the normal
Unicode and image diagnostics.

For `acmart` documents with `\title` after `\begin{document}`, the document
and instance identifiers generated by `hyperxmp` can both change from the
values produced by earlier versions. PDF string conversion now discards the
error help for the unset title and avoids two spurious warnings. The printed
title and page layout are unchanged.

For Baren 1.1, LaTeX gives `\MessageBreak` the meaning of `\relax`
outside messages. Baren used to insert an extra space there, including in
section titles written to the table of contents. In a narrow paragraph
that just fits `ABCD`, `AB\MessageBreak CD` now stays on one line. An
explicit space in `AB CD` still permits a break. Documents that relied on
the extra space may have different line and page breaks.

Warnings and errors use their own line breaks. Outside those messages,
`\typeout`, `\write` and `\message` can show the control sequence itself.
It can also appear in `.aux` and `.toc` files. As in LaTeX, the initial
meaning passes `\@ifundefined` and permits `\newcommand\MessageBreak`.
Use that command to supply a definition. An initial
`\renewcommand\MessageBreak` now reports an undefined command.

Built-in `baren` headings, headers and link labels now accept `\relax`
and its aliases, including the typesetting meaning of `\protect` when a
robust command expands to text. These tokens separate ligatures and
kerning pairs without inserting a space. Names and paths still require text.

Previously, `\MessageBreak` could become a space in names and paths.
Baren now reports an error in text-only arguments such as the name in
`\hypertarget{A\MessageBreak B}{X}`. Use literal text in these arguments.

Package and class labels printed in diagnostics use message expansion.
For example, a saved alias of `\MessageBreak` keeps its spelling there.
Using `\MessageBreak` itself in the label makes the continuation prefix
refer to itself and can exhaust the expansion limit.

In a built-in `\barenheader`, each nonempty segment after the first
adds a drawing run. Layout allows 250,000 such additional runs in total
across page constructions. An unbroken header uses none of this allowance.

## Development candidate: 0.43.0

This branch extends the sealed 0.42 prototype. Command-definition key properties delegate to the original expandable or protected, local or global helpers and preserve the distinction between declaration time and assignment time. Its release validation is tracked separately from the published 0.42 distribution. Changes from pull request #507 onward are listed [at the end](#changes-from-507-to-791).


T1 Palatino text now supports the eight PSNFSS `ppl` faces and the original `bx` to `b` substitutions at requested font sizes. The original TFM metrics and supported VF slots determine character placement. Self-contained HTML uses separately named outlines derived from TeX Gyre Pagella 2.501; these are not claimed to be the original Adobe or URW outlines. Missing original VF slots, OT1/TS1 Palatino, arbitrary physical fonts and unverified mathematical families remain explicit boundaries. Text declarations call the current public font selector and ring-accent helper, including saved aliases and local replacements.

The standard page-output adapter executes the current `@outputpage` wrapper, shipout hooks, delayed body writes and page-counter actions in their verified order and scopes. It applies the supported kernel paragraph, list, language and active-character resets, restores local state before aftergroup callbacks, and preserves the observed global list-state restoration. Packages may retain the original action or append state-only code. Capturing one expansion of `clearpage` no longer creates self-recursion after a package wraps that command, and document termination invokes the current command. The physical-page adapter does not reproduce the full original kernel macro bodies. Its guarded shipout and page-frame helpers cannot replace, suppress, or repeat a selected physical page. Unsupported painting hooks and unmodeled assignment continuations report diagnostics. The unchanged `wrapfig` load-only input is covered by the current paragraph-restoration path. This does not establish general `wrapfig` layout support. Hook ordering is reused until its code or rules change, and diagnostics respect the transcript budget.

The output adapter executes the current `@arrayparboxrestore` and `stepcounter{page}` definitions inside their original output groups. A page action must perform exactly one global increment by one; omitted, repeated, local, or different increments remain explicit boundaries. Guarded dimensions, glue registers, and omitted wrapper helpers retain both their values and their control-sequence meanings. A replacement that would alter the next page's layout is diagnosed even when its current numeric value is unchanged.

Nonpainting foreground and background hooks preserve the original four box groups and four color groups, their mode and group observations, immediate effects, aftergroup callbacks, and next-use behavior. The temporary shipout box uses the original reserved slot and does not consume a public box allocation. Twenty fixed PGF 3.1.10 setup declarations are accepted only as exact original payloads. They remain box material until shipped, so discarded boxes and unplaced leaders contribute nothing, while copied boxes retain declaration order and duplicates. Classic DVI emits these document prologs on its first page; it does not reproduce each original special's byte offset or page placement. Unknown PostScript, painting overlays, shading, and transparency remain outside this interface.

Before omitting the original output routine's font-reset stages, the adapter checks the current size-command bodies, font helpers and observable hook effects. This also catches callbacks installed while a class is loading. The verified stock-page cases preserve local count-only font hooks whose changes cannot affect the output; hooks that can change a page counter, running head or another callback remain explicit boundaries. Pending size updates are checked for baseline overflow, while unused baseline fields do not themselves cause rejection. Next-use font hooks, font-hook ordering rules, unrecognized helper replacements and unsupported live font sizes receive diagnostics. Explicit changes to a per-size NFSS font cache also receive a diagnostic before output; both the live-size reset and the normal-size reset are checked. Ordinary cache reuse, bare name lookups, local restoration and reader scaling remain supported. These checks do not establish general compatibility with custom font-selection programs.

Internal vertical boxes retain direct saved-position and delayed stream-operation nodes through copying, unboxing and vertical splitting. Such nodes do not change box dimensions or the surrounding previous depth, and unused boxes do not execute their operations. `unhcopy` and `unhbox` can start a packed paragraph, including from empty or void boxes. They run `everypar` before reading the source register and preserve breakable material, font state and delayed operations. Post-line `vadjust` material is supported inside these paragraphs, including nested and multiple adjustments and adjustments following hyphenated words. Outer single-column paragraphs also migrate penalties and plain vertical glue after their actual containing lines. See [the adjustment fixtures](../Tests/Fixtures/outer-paragraph-adjustments/README.md) for the supported cases. Restricted horizontal boxes, other outer adjustment material and unimplemented standard special-output penalties receive explicit diagnostics.

Custom records actually written to the document's main or included-part auxiliary file participate in the existing bounded recompilation loop. The compiler detects stable contents, cycles and the pass limit, including a cycle in which a later pass stops writing a record. Unshipped writes, unrelated output files and unused built-in labels do not by themselves enable extra passes. The generic LaTeX `@newl@bel` reader retains namespaced global definitions, unexpanded payloads, duplicate warnings and its preamble-only restriction.

The unchanged single-note and three-page two-sided `marginnote` fixtures now converge and match the original DVI drawing at exact integer coordinates. Their `newmarginnote` records also match the original DVI/PDF runs byte for byte; auxiliary format boilerplate is outside that record comparison. This verifies those inputs, not arbitrary margin-note options, surrounding packages or output routines. Original PDF-mode observations do not establish fresh Baren PDF rendering or text-extraction acceptance for these additions or the new Palatino display catalog.

The additional expl3 character-category helpers and ordinary glue initialization wrappers preserve current helper lookup, saved primitive meanings, grouping, assignment callbacks and reserved register values. These additions do not change the existing token-allocation or execution limits for large package initializations.

Ordinary macro replacements can share a constant body, one scanned argument, or a single argument with fixed tokens before and after it. The last case uses one input frame over three existing slices. Scanners, ligature formation and delimiter matching see the same continuous token sequence, with source positions, categories and protection flags preserved. Repeated parameters and other composite replacements retain their materialized path. Argument validation and execution, allocation, frame, deadline and cancellation limits remain enabled. The allocation counter measures its existing token-input charges, not total memory or runtime.

The literal append pattern `\expandafter\def\expandafter\target\expandafter{\target <tail>}` can copy an eligible stored body without dispatching all of its tokens again. It uses current primitive and target meanings, the ordinary tail scanner and assignment rules. Observable prefixes, assignment callbacks and other ineligible contexts retain the ordinary path. Repeated appends still copy and validate growing arrays; this optimization does not make them linear.

The live three-argument macro shape `\storedtoks{#1}\edef#3{\the\storedtoks}` can assign an eligible token list and definition without replaying generated copies of the payload. It checks the current macro body, register and primitive meanings, preserves token categories, source positions and literal parameter characters, and retains the original path for observable prefixes, assignment callbacks and other excluded contexts. The [token-list-definition fixtures](../Tests/Fixtures/token-list-definition/README.md) cover the finite semantic interface. The execution, allocation, frame and cancellation limits remain unchanged; this optimization does not establish completion of resource-limited PGF manuscripts or a general runtime speedup.

An otherwise empty `clearpage` now executes a supported custom output callback, including delegation to the saved kernel routine. The callback observes the original output group, box, penalty and page state. Prior delayed writes, saved positions, color declarations and supported PGF object declarations move into its box and take effect only when that material is shipped. Fixed inputs include loading unchanged `lineno`; they do not establish line-numbered paragraph support. Nonempty native pages and returned material use the separate interfaces described below. Float ownership and unmodeled helper replacements retain explicit diagnostics.

The supported page builder exposes `pagegoal`, `pagetotal` and `pageshrink` at contribution and output boundaries. Direct goal/shrink assignments survive groups as in TeX; output callbacks observe the captured builder state, while physical packing continues to use the actual node glue. Paragraph-start glue is retained at its original contribution time. A paragraph command in outer vertical mode contributes the preceding skips even when it produces no line. A final kern waits for the next node. The [spacing tests](../Tests/Fixtures/page-contribution-timing/README.md) check both register reads and the page breaks they control. The [page-state fixtures](../Tests/Fixtures/page-state-primitives/README.md) define the finite assignments, aliases, timing, resets and rejection cases in the standard and explicit DVI profiles. Inside the existing single-column explicit output context, `shipout` can place an already packed box or copy at the backend origin without adding class heads or incrementing the live page counter. Copied and consumed boxes retain their delayed operations. Arbitrary outer shipout, nonempty shipout hooks, changed backend origins and Reader overrides for this direct path remain explicit boundaries.

For the native single-column LaTeX class profile, a changed `@makefcolumn` or `@tryfcolumn` can also execute when the clear-page tail is actually empty. An initial `everyvbox` callback runs there even before either helper changes, including in a document that produces no physical pages. The original kernel token list receives a real box 255; helper code can distinguish a void register from an empty vbox, save or copy real box material, and preserve deferred writes until physical output. The [native empty-clearpage fixtures](../Tests/Fixtures/native-empty-clearpage/README.md) compare these effects with the original engine. A separate [deferred-float path](../Tests/Fixtures/deferred-float-output/README.md) transfers the original top, bottom and deferred single-column vboxes to live registers. Its selection and packing loops can split a queue over several pages. A custom helper can save, replace or rotate the packed column before physical output. Nonempty single-column pages use the separate returned-column path described below. The built-in compact `baren` class retains its native flush for a genuinely empty single-column page: stored, unshipped boxes and an unused vbox hook do not create a LaTeX column box. Pending page nodes, actual physical output with a vbox callback, and native two-sided `cleardoublepage` callbacks remain explicit boundaries.

The [deferred destination cases](../Tests/Fixtures/deferred-float-destinations/README.md) check the position and page of a label after the float has been selected. A saved box can supply a destination when it actually ships. Discarding the box leaves no invisible link target. Copying the same target onto the page twice is rejected. Arbitrary output programs and the raw hyperref PostScript protocol remain separate boundaries.

A nonempty native single-column page retains its actual line boxes, natural glue, kerns, penalties, marks and deferred operations. A changed `@makecol` or `@combinefloats`, or an output-entry assignment callback, receives a real box255 in the same compilation job. The returned box replaces the selected body, and the output group remains alive through shipout hooks, delayed writes and page-counter actions. Its height and depth determine the body baseline and plain folio position. A helper-local maximum depth remains visible during shipout, while following columns use the restored value; global assignments persist. Each copied write is shipped with its own box; discarded body writes do not run. Material after the original page cut is saved before replacement, including color-only prefixes. Direct outer hboxes retain their original dimensions and raw horizontal material. The [native-column fixtures](../Tests/Fixtures/native-column-handoff/README.md) compare complete traces, physical pages, drawing order and exact DVI positions, together with Native/Wasm document and auxiliary equality. Float and footnote ownership, returned depths at or below TeX’s -1000pt ignore-depth sentinel, shifted outer boxes and lines, unsupported vertical specials and persistent layout changes outside this finite interface remain explicit boundaries. Built-in compact pages and two-column output retain their existing paths and helper checks.

Stored hboxes, vboxes and vtops contributed among native paragraphs now retain their original node kind, child list and per-occurrence dimensions through output. A later register assignment cannot change an earlier contribution. `lastbox` and `vsplit` inspect the original children; copying or discarding the output preserves delayed-write ownership. Empty boxes remain distinct from void registers, rules remain rule nodes, and natural page carry preserves the original material. The [typed outer-box fixtures](../Tests/Fixtures/native-outer-box/README.md) define this finite scope and its exact original-DVI comparisons.

Packed vboxes and vtops preserve `moveright` and `moveleft` as placement offsets on their child boxes. Width calculation, nested packing, copying, consumption and vertical splitting retain those offsets. Removing the last box clears its placement without changing its intrinsic dimensions. Delayed writes and color changes stay with each occurrence. The [packed horizontal-shift fixtures](../Tests/Fixtures/packed-horizontal-shift/README.md) define the supported grammar, exact original DVI geometry and explicit outer-list boundaries.

A custom native output routine can return boxes, fixed-width rules, glue, kerns, penalties, marks and supported nonpainting operations to the outer contribution list. Returned material precedes the already composed suffix and any unprocessed earlier return. Original line and box nodes carry their pending operations through the handoff, so the suffix is not typeset again and each write runs only at its physical shipout. Reentry uses the page-output loop and preserves the existing dead-cycle, material and deadline limits. The [returned-output fixtures](../Tests/Fixtures/native-returned-output/README.md) cover source boxes, copies, glue and penalty breaks, composed suffixes, marks, color and saved positions. Float and footnote ownership, unrepresented destinations, running-width rules and unimplemented outer-list inspections remain explicit feature boundaries.

Custom page styles in the native single-column external-class profile can execute their actual header and footer programs in the live output group. Each physical page resolves the current odd/even field definitions, packs the fields with the kernel's header and footer line settings, and ships deferred operations in header, body, footer order. The [running-page fixtures](../Tests/Fixtures/running-page-material/README.md) cover ordinary boxes, page counters, field redefinitions, immediate and delayed writes, and a one-page empty override. Persistent box or layout changes, changed NFSS acquisition, output reentry and group observations outside the represented wrapper remain explicit boundaries; this interface does not establish arbitrary output-routine or page-style compatibility.

The e-TeX integer `lastnodetype` observes the supported internal and outer vertical lists using their original node kinds. Box copying, consumption, unboxing and dimension edits preserve the observed kind; previous-depth records and register assignments do not become nodes. Expansion inside a write observes TeX's temporary empty list. An isolated text run in a horizontal box reports its final character, ligature or boundary kern once the run has closed. Other horizontal material, math lists and the custom output page builder retain explicit diagnostics. The [fixed node-observation cases](../Tests/Fixtures/last-node-type/README.md) define this finite interface; it is not a general inspection API for arbitrary TeX material.

[Uniform graphics scaling](../Tests/Fixtures/graphics-scale/README.md) supports positive decimal `\scalebox` and proportional `\resizebox` operations from the live dvips driver in `latex` and default `pdflatex`. The package determines the box dimensions. Each copy scales its own glyphs, rules, paths, clips and destinations around the physical box origin, including nested quarter turns. The resolver checks matching reciprocal operations and rejects unequal axes, mirroring, arithmetic overflow and physical font sizes outside the TFM range. Reader scaling applies to the resolved integer page.

Finite `graphics` and `graphicx` rotations from the live DVI driver preserve the live macros' box dimensions and origins for exact multiples of 90 degrees. Typed driver nodes follow saved-box copying, discarding and nesting; the final page retains glyph orientation and transforms rule corners, vector paths, clips and navigation anchors. HTML/SVG and classic DVI preserve the glyph direction. Fixed original-engine fixtures cover standard, centered and explicit origins and compare exact DVI geometry. General angles and crossing driver scopes are diagnosed. The returned-column adapter executes the tested `lscape` body transformations with `latex`, default `pdflatex` and opt-in `pdflatex` + `pdftex`. Default `pdflatex` accepts the typed rotation pair emitted by its selected `dvips.def` graphics driver. Raw rotation specials and explicit dvips requests still require `latex`. It composes the folio after rotating the column. For a separate landscape manuscript, all three profiles match the original DVI body and folio positions in the tested Reader frames. This comparison uses integer page coordinates and does not establish PDF-coordinate equality. A float-only landscape page also runs the live float helper before rotation. The [rotation fixture notes](../Tests/Fixtures/graphics-rotation/README.md) retain the separate verification boundary, including an observed one-device-dot PDF position difference and the WebKit print gate.

The explicit DVI profile preserves finite DOCVIEW settings through shipped boxes, page JSON, HTML, classic DVI and PDF post-processing. Supported settings are `UseNone`, `UseOutlines`, `UseThumbs`, and numbered-page `Fit`, `FitH`, `FitV` or `XYZ` destinations. Copied and discarded boxes, shipout order, nullable operands and PostScript real-number rounding follow fixed original-engine observations. Numeric input permits six significant decimal digits and nonzero binary32 magnitudes from 0.0001 to 999,999; smaller nonzero values and longer precision receive diagnostics because the reference driver has additional rounding behavior there. Underflow to zero remains supported. DVI output reconstructs the accepted typed declaration. Unknown PostScript, actions, nonempty Catalog dictionaries and unsupported field combinations receive diagnostics. The direct PDF profile follows the original behavior of ignoring supported raw PostScript declarations. Catalog/OpenAction checks on actual DVI-derived and post-processed PDFs are separate from fresh WebKit printing and application acceptance.

Inside a suspended PGF text box, the dvips driver can clear the stroke and fill procedures with `ps: /pgfsc{}def/pgffc{}def`. This leaves the text ink unchanged. Nested pictures inherit the cleared procedures until `pgfr` restores the saved ones. The [text-box checks](../Tests/BarenCoreTests/PGFTextBoxTests.swift) cover copies, discarded boxes, both color definitions, and invalid positions or payloads. This support is limited to the exact paired reset in a text box. Rotated PGF text remains unsupported.

The `latex` entry point exports resolved Page IR paths as isolated dvips specials at their exact paint steps. The [path writer](../Sources/BarenCore/DVIPathEncoding.swift) emits integer sp operands for segments, clipping paths and stroke dimensions. It retains fill rules, stroke styles and the original numeric ink. Every path must occur once in an explicit paint order. The writer accepts typed data only. It never copies a manuscript's PostScript program into the path special. Use dvips to render these DVI files. The [export checks](dvi_paths.py) compare the bytes with Page IR, separately from the original-driver comparison.

The finite empty Catalog update `ps:SDict begin [ {Catalog}<<>> /PUT pdfmark end` also remains typed box material until shipout. Unused or overwritten boxes contribute no declaration; copied and consumed boxes retain the observed event count and physical page order. Page JSON records those page numbers in `dviEmptyCatalogPuts`, and classic DVI reconstructs the fixed payload at the start of each corresponding page. Original DVI-derived PDFs establish that the empty update preserves existing Catalog settings, including preceding and following DOCVIEW updates. This interface permits ASCII whitespace and literal delimiter variations, with a 4096-byte payload limit and at most 1024 shipped declarations. Other objects, nonempty dictionaries, actions, unknown PUT names and extra PostScript operations receive diagnostics. The [fixed Catalog PUT cases](../Tests/Fixtures/empty-catalog-put/README.md) separate original observations, emitted DVI and actual PDF checks; exact original special byte offsets are not retained.

The standard `obeyspaces` command retains the original active-space definition and its robust public wrapper. Fixed reference tests cover helper replacement, saved aliases, grouping, assignment callbacks, prefixes, previously tokenized spaces, line and comment handling, space factors, and line breaking. This command is distinct from the nonbreaking spaces used by the stock verbatim environment.

Meta keys can forward values to a different key module with `.meta:nn`. Key declarations and assignments use the original key-value parser, and generated key actions remain ordinary protected control sequences. The verified paths preserve current code constructors and existence checks, saved aliases, local restoration, defaults, nested forwarding, and typed, token-list, choice, and boolean actions. The key adapter still diagnoses the recorded assignment-hook and nonzero `globaldefs` contexts; this bounded interface does not establish support for an entire package that uses meta keys.

Short macro-heavy documents now have a baseline allowance of four million interpreter steps, so a fixed list of 2,500 key assignments can execute the original helpers. The absolute allowance remains capped at eight million steps, including credit for distinct input bytes. Cancellation is still checked every 1,024 steps, and token-allocation, stack and output limits are unchanged. This is a bounded compatibility allowance, not a claim that key execution is faster; inputs that reach the allowance can consume more CPU before stopping.

An unexpanded append to an argument-free macro can [share immutable prefixes](../Tests/Fixtures/segmented-macro-append/README.md) with earlier definitions. Groups, saved meanings and active input frames retain their own values. The allocation limit counts new suffixes, copied tails and any contiguous copy required later. No macro name selects this optimization.

During conditional skipping, a validated constant replacement can advance over one fixed run of 4–64 ordinary ASCII characters in one step. The definition validator records up to 64 runs in bodies of at most 8,192 tokens. Any parameter marker (including `##`) excludes the entire body. Longer runs and observable scanner contexts retain ordinary reads. All arguments are scanned. The jump checks cancellation and the step budget, updates the source position, and reads no intermediate tokens. The [conditional skip checks](verify_branch_literals.py) compare native and Wasm outputs and require the full expected diagnostics for boundary and sustained-work stops.

Math-glue variables support construction, constants, local/global assignments, value copies, addition, subtraction, evaluation, and existence tests. Reserved register identities, allocation order, and assignment callbacks are compared with the original format. Floating-point variables also support finite scalar literal assignment and decimal conversion. Decimal rounding retains sixteen significant digits with ties-to-even, signed zero and scientific notation. The bounded interface preserves the tested current parser, setter and decimal-helper definitions, saved aliases, grouping and assignment callbacks. General arithmetic, functions, nonfinite values, tuples and configurable overflow/underflow handling remain unsupported.

Meaning-copy operations and constructors retain the original distinction between saved primitive aliases and current helper definitions. Existence predicates remain independent when another predicate is replaced. The kernel's free-name check follows the current availability predicate and message handler, including recoverable handlers and assignment callbacks.

Template type, interface and code declarations retain their argument counts, key types, unexpanded defaults and declaration order. Instances keep their saved values and use the current named template code; copying a template retains its code meaning. Assignment lists follow the tested grouping, nesting, current constructors and setters, and explicit or implicit `AssignTemplateKeys` behavior. Returned-key collection follows the original parser, relative paths, unknown-key representation and context restoration. General regex and token replacement, inherited implicit defaults, arbitrary floating-point expressions and the recorded assignment-hook adapter contexts remain explicit boundaries. These tests do not establish complete `xfrac` formula rendering.

Saved-position primitives record the location reached at physical page output, including deferred-write order, copied boxes, visible leaders, text and math material, floats, footnotes and two columns. The getters expose TeX integer coordinates and reset for each compilation job. Nonpainting position nodes are removed from public page output. The host's text scale and four physical margins also transform saved positions. The returned-output fixtures separately verify saved positions in supported custom-output material. Automatic output height, saved positions in unimplemented running-head contexts and non-default TeX magnification remain outside the verified interface.

Math-alphabet declarations distinguish independent alphabets from bindings to shared symbol fonts. The tested rebinding paths preserve existing public wrappers, update already-used independent font families and keep other shared alphabets unchanged. The unchanged `euscript[mathscr]` then `mathrsfs` package declaration sequence completes in a fixed text-only document. Applying `SetMathAlphabet` directly to a shared symbol-font alphabet remains unsupported, and this package-load test does not establish RSFS glyph rendering.

The preloaded OT1/cmtt family retains its original shape declarations and size substitutions. Physical font instances retain their hyphen-character state across aliases and selections. Italic and small-cap typewriter outlines remain an explicit unsupported boundary where the corresponding physical font is unavailable.

The supported comma-list operations and key queries are used while packages process their options. Clearing, normalization, concatenation, left/right insertion, empty tests, and simple-item removal retain the tested grouping and assignment order. Control-sequence equality uses the saved primitive meaning comparison. Removing an empty, comma-containing, fully grouped, or space-edged item remains explicitly unsupported.

Key queries distinguish literal arguments from expanded variants. Deleting a key removes that key's action, default, and validation metadata while preserving independent child keys. Generated choices and boolean children remain separately addressable, including after their parent is removed. Pending assignment callbacks and nonzero `globaldefs` remain explicit unsupported boundaries in the modeled key parser.

Package options are compared against the unmodified `l3keys2e` package, including class/local ordering, package-only processing, default values, existing unknown handlers, and rejected unknown local options. Boolean constructors and child setters use their current definitions; choice values retain their unexpanded tokens and can contain path separators. Empty-module root keys and leading-slash keys remain distinct.

Paragraph expansion supports integer value-copy assignments, minimum/maximum selection, comparisons and bounded ascending/descending iteration; string value-copy assignments; lazy boolean conjunction and disjunction; missing optional-argument predicates; and protected variable-value extraction. Numeric scanners consume control sequences that are aliases of spaces. A zero step and arithmetic overflow produce diagnostics, and long iterations remain subject to the existing execution budget. Protected value helpers may be saved, locally replaced, and restored; `exp_not:v` remains independent of the current `exp_not:V`. A replacement of `exp_not:V` retained into document hook initialization or later first-page callback registration is explicitly unsupported because the native hook adapter does not execute the original hook compiler.

The bounded expl3 error, warning, and informational interfaces stringify literal message arguments and expand the specified variants before interpolation. Errors stop compilation; warnings retain canonical message text and allow compilation to continue; informational messages retain their canonical log payload. Message redirection, terminal-width formatting, and warnings under a pending assignment callback remain outside this interface.

A fixed, unchanged article containing `\lipsum[1]` now completes with the original `lipsum` package and paragraph data. Its dedicated comparison checks all paragraph letters and classic DVI fields against the original engine, as well as input identity, auxiliary completion, and native/Wasm equality. This one document does not establish support for other paragraph ranges, sentence selection, or arbitrary package options.

Package initialization also supports quark and scan-marker creation, non-expanding comparisons and recursion delimiters, named variable constructors, immediate `use:e` expansion, and argument helpers. These operations preserve the tested assignment order, grouping, saved primitive identities, and current base definitions.

Output streams support `iow_new:N`, `iow_open:Nn`, `iow_close:N`, and their supported name/value variants. A new stream starts at the terminal destination, receives a numbered slot when opened, and returns that slot to the reusable pool when closed. Immediate output retains separate file, terminal, and log destinations. Unicode filenames, repeated opening and closing, assignment callbacks, and slot exhaustion have fixed reference tests. All file access remains inside the compiler's virtual project.

Token-list keys support local and global assignments through `N` and `c` targets. Named targets are resolved when declared, while constructors and setters use their current definitions. Pending assignment callbacks and nonzero `globaldefs` remain explicit unsupported boundaries in the modeled key parser. The immediate and expanded helpers also include `exp_last_unbraced:No` and `tl_gset:Nx`.

Package initialization also supports global integer zeroing and incrementing, creating or clearing a global token list, and setting a token list by name. Integer overflow still reports Baren's explicit arithmetic diagnostic; it is not silently wrapped.

The supported expl3 file operations resolve names inside the virtual project, maintain the current file context across nested inputs, and record loaded files. They include default `.tex` suffix lookup for package data such as `lipsum.ltd.tex`. This is a bounded implementation of TeX file lookup. It does not provide an unrestricted host filesystem or the complete Kpathsea search language. Canonically equivalent Unicode filenames with different UTF-8 spellings are explicitly rejected when they would alias a known virtual path.

The `f` argument variants expand the front of an argument until the original TeX stopping rule leaves its remaining tokens unchanged. They preserve current function and adapter lookup, saved aliases, and the distinction between predefined adapters and protection helpers captured when a new adapter is generated. Mixed `c/e/o/x/V/f` arguments use the original f continuation; a full expansion is not substituted for it. Protected `x` argument variants remain available. Captured argument parameters and group delimiters are validated before an adapter is installed. Converting a ninth argument, or generating an `f` or `x` variant under a pending assignment hook or nonzero `globaldefs`, remains explicitly unsupported. Successful small fixtures and accepted package initialization do not imply that an entire package or manuscript is supported.

The original engine accepts some assignment-prefix combinations that this prototype still rejects, including a global prefix passing through `use:e` and `relax`. Verification reports distinguish original-valid unsupported inputs from inputs rejected by both engines.

Explicit `pdfglyphtounicode` registrations are retained per compiler job in optional `PageDocument` metadata. The metadata survives page JSON and dynamic HTML output. `explicitPDFGlyphUnicodeMapping(for:texFont:)` resolves explicit font-specific overrides and suppressions without inferring missing entries. Registrations made during the supported final auxiliary-file replay survive that replay; a failed replay does not publish partial changes.

The Linux WebKitGTK bridge applies supported registrations to PDF ToUnicode maps using verified original glyph names in the Computer Modern/AMS display catalog. It preserves painted page streams, glyph programs, advances, and coordinates. Font-specific mappings take precedence, multiple-character and supplementary Unicode destinations are supported, and each used registered glyph must be found across all matching PDF font subsets. Suppression removes the selected ToUnicode entry; a PDF reader may still infer text from another font table.

The final `pdfgentounicode` value is retained as optional `pdfGenerateUnicode` metadata, with the format default of 1 omitted. Positive values enable the bounded registration bridge. Disabling all ToUnicode generation with a nonpositive value is explicitly unsupported by the WebKit backend, including documents without explicit registrations. An affected font outside the verified catalog, a path-only glyph, or a destination that is not valid UTF-16BE also produces a diagnostic. Static prerender still removes the input metadata after producing the unchanged drawing and does not apply these registrations. Saved-PDF regression tests validate post-processing separately from a fresh WebKit print operation.

The preloaded LaTeX backend callback follows document-start hook order. The standard dvips `l3backend-dvips.pro` dependency is retained in `PageDocument.dviHeaderFiles` and emitted on the first classic DVI page. Other header files and executable first-page hook operations remain unsupported.

Core font metrics and Japanese mapping data use generated, lazily decoded Base64 resources. The original source assets and their licenses remain in the source tree. Run `python3 Tools/generate_packed_resources.py --check` to verify their fixed byte identities and generated representation.

Class-based Computer Modern documents in the pdfTeX profiles use the kernel alignment templates for `tabular` and `tabular*`. Paragraph columns, nested tables, multicolumn spans, partial rules and stretchable column gaps share the primitive alignment and box code. See the [original-engine comparisons and boundaries](../Tests/Fixtures/text-tabular-template/README.md).

### Changes after #791

- **Swift API, incompatible.** The public API is reduced to what 1.x can keep. `TeXEngine.evaluate` and the types used only by it, `DisplayMath`, `MathBox`, `Baren.compileMeasured`, `JapaneseFontMetrics`, the types of single font families such as `PSNFSSTimesFace`, and the font metric and glue names of `BarenCore` are no longer public. `BarenFontFace` is a struct with a string instead of an enum, and its `init(rawValue:)` accepts any name. Fourteen enums are marked `@nonexhaustive`, so a `switch` outside the package needs `@unknown default`. Some declarations are now [experimental](COMPATIBILITY.md#experimental-declarations). See [how to move to 1.0](COMPATIBILITY.md#moving-to-10).
- A page file with an unknown `fontFace` name can be opened. The name is kept in JSON, and `Baren.html` and `classicDVI()` reject the document. Before, most such names made the whole file fail to open. A saved page that uses a bundled Latin Modern math font such as `lmmi10` for text can also be opened again. An unknown field in a page label row is ignored in the same way as other unknown fields.
- `BarenTimeLimitError` reports an expired time limit. The wording is unchanged. A time limit or a cancellation is no longer reported as a mistake in the document while Baren reads the `hyperref` specials of the dvips route or checks a redefined math delimiter.
- `render.js` puts consecutive paths that use the same clip into one `<g clip-path>`, but only when each path clearly overlaps the clip. The drawing stays the same. CSS or scripts that expect one group for every path can be affected. A document with many clipped paths prints faster in WebKit and uses less memory (#793).
- Direct PDF output accepts the page labels that `hyperref` writes when the page numbers are not simply 1, 2, 3. Before, a `book` with `\frontmatter`, a cover without a page number or a document that starts on page 4 stopped with `Unsupported or duplicate PDF catalog entry`. The dvips route now also accepts a label prefix, such as `A-1`. The printed PDF keeps the labels on both routes (#794).
- `PageDocument.pdfPageLabels` and the type `PDFPageLabel` are new. The page JSON has the field only if direct PDF output declares labels. On the dvips route the labels stay with the shipped special and gain an optional `prefixHex` (#794).
- With direct PDF output, a `report` with `\maketitle` no longer stops with `Empty or duplicate anchor on shipped page 2: page.1`. `hyperref` names a destination after the printed number of each page, and a title page and the page after it can both be page 1. Baren keeps the first destination and adds the pdfTeX warning to the compilation messages, up to five and then a count. A link to a repeated name goes to the first page. A duplicate that the manuscript itself makes still stops (#795).
- In a PDF printed by WebKit on macOS 26, letters with a separate accent, such as `é` in `cmr10` or `\hat x`, no longer have spaces around the accent when the text is extracted, so a search for the word finds it. For a base of one character, `render.js` gives each combining mark its own horizontal origin at the end of the advance, so the `x` attribute of such a `tspan` has one value for the letter and one for each mark. An accent over a ligature keeps the single origin, because more origins would break the ligature. The drawing stays the same (#798).
- BibTeX databases and styles can contain characters outside ASCII in names, titles, keys and comments. Before, one such character anywhere in a `.bib` or `.bst` file stopped the document with `expected an ASCII BibTeX input of at most 1 MiB`. They are now read without a warning. `pdflatex` and `latex` documents and `baren bibtex` follow BibTeX: only ASCII letters change case, and lengths count bytes. `platex` and `uplatex` documents follow upBibTeX, which also knows accented, Greek and Cyrillic letters, Japanese full stops, and names separated by `、` or `，`. `substring$` widens a cut to whole characters like upBibTeX there, and `int.to.chr$` accepts every Unicode scalar value. In the other documents a cut also keeps whole characters. BibTeX writes half of `É` there, and LaTeX rejects the result. A label can therefore differ from BibTeX: `alpha` makes `[Å99]` instead of `[Ån99]` for a single author Ångström. The limit of 1 MiB is unchanged. Input that is not UTF-8 or contains a null byte still stops (#799).
- `\cite` and `\nocite` accept keys with accented letters or an underscore, such as `clé1` and `smith_2020`, in documents with an external class such as `article`. Before, they stopped with `Expected text, found _` or `Expected text, found \OT1\'`. With `\usepackage[T1]{fontenc}` an accented key was typeset, but it was wrongly listed as an undefined citation. A key that LaTeX cannot read either still stops, such as one that starts with an accented letter, or kanji with `pdflatex` (#799).

### Changes from #507 to #791

These entries cover 19 to 24 December 2026. Numbers refer to pull requests. The list was compiled afterwards from the pull requests and checked against the source. The outputs were not compared again, so [some differences may be missing](#what-this-list-leaves-out).

#### Output that can change for documents that already compiled

Line breaks, page breaks, line numbers or running heads can change in the following cases.

- The first paragraph after a heading returns to the `\clubpenalty` that the class and preamble had set, instead of a later value (#555).
- Hyphenation skips leading nonletters such as an opening quotation mark or a digit to reach the first letter of a word (#665). A word that starts or ends at a PDF link boundary can also be hyphenated, and its link stays on the correct pieces (#650, #651).
- With font expansion, line breaking accounts for ligatures formed at the edges of a line (#556).
- When a page break ends a `lineno` paragraph, its lines are numbered before the page is shipped. The first line could lose its number before (#523).
- `\fontsize` sets `\f@size` and the scratch register `\@tempdimb` before it reads the line spacing, as in LaTeX. A line spacing computed from either value can change, also in documents without column strips (#786).
- `\@documentclasshook` runs after an external document class has loaded. `fancyhdr` then uses the class's own normal size for running heads (#628).

Positions can change around displayed mathematics.

- A vertical box keeps the displays in its paragraphs, with their equation numbers and surrounding space. They were lost before (#656). Multiline displays in a box keep their line spacing (#658).
- A display opened in vertical mode uses the spacing of the command that actually ran, including redefined and aliased forms of `\[` (#657, #681).
- Text after a display no longer inherits the space factor and last skip of the text before it (#677).
- `\unskip` in a formula removes trailing explicit glue (#660). Text that was already expanded keeps its horizontal scale when its box moves into a formula (#678).

References, links and metadata can change as follows.

- Counter names keep their category codes in reset lists, anchors and standard headings. `cleveref` can then find the parent counter and no longer merges references from different sections into one range (#684, #686).
- `\alph` and `\Alph` are ordinary macros, as in LaTeX, so `hyperref` recognizes them when it names appendix destinations. A value outside 0 to 26 still stops, now with LaTeX's `Counter too large` error (#637, #682).
- Link destinations are compared by their exact UTF-8 bytes. A link could reach a destination whose name only looked the same, such as one with U+212A KELVIN SIGN instead of `K` (#790).
- A theorem sets its link destination once, before the label separator (#636).
- `\fmtname` is defined, so packages that test for LaTeX2e take that branch (#630).
- Direct PDF output keeps the bookmarks of the `bookmark` package when the document does not open a table of contents (#674). A bookmark title written as UTF-16BE keeps that encoding, even if it contains only ASCII letters (#675).
- The dvips route no longer adds a default `DOCINFO` when the document declares none (#671).
- When WebKit prints an RGBA PNG whose pixels are all opaque, the renderer's image check can no longer add a soft mask to the PDF (#787).

#### Documents that can now compile

Each entry covers the tested cases. Input outside them still stops with a diagnostic.

- **Missing link destinations.** A link or bookmark to a name that does not exist no longer stops the document. Baren marks the item and adds a warning. This applies to `hyperref` through dvips (#664), direct PDF links and bookmarks, and text links, including a link with an empty target such as `\href{#}{…}` (#790). On the dvips route, a bookmark or a standalone special without a destination still stops. Duplicate and invalid names still stop, except that direct PDF output warns and keeps the first destination when a duplicate in a `\mathchoice` branch has already been shipped (#615).
- **Full-width strips and final columns.** `cuted` 2.0 strips can start in either column, inside a paragraph or near the end of a page, and can continue on the next page (#655, #659, #786). `flushend` 4.0 balances ordinary final columns (#667). See the [supported cases and limits](../Notices/Column-strips.md).
- **Links across pages.** A direct PDF link in one column can continue from the end of one page to the start of the next, including the part in the running foot and head (#629, #631).
- **Pages and running heads.** Two-column running heads and title pages run the class's own commands (#654). Pages containing only floats keep their marks, running heads and delayed writes in one and two columns (#663, #734, #735). A color driver can run in the running heads of a custom output routine (#736), and the default profile accepts standard DVI color commands in two columns (#780). A `\thispagestyle` footer can start with `\raisebox`, as in `letter` (#752, #754). A footnote rule can contain a fixed `\vskip` (#652).
- **Protrusion and font expansion.** More paragraphs can use them, including those with hyphenated words, explicit kerns and penalties, PDF links, delayed writes, inline formulas, operators, accents, delimiters and figures (mainly #508 to #611, and #633). `\leftmarginkern` and `\rightmarginkern` read the resulting margins (#508).
- **Fonts.** T1 Times and Palatino accept bold and italic in either order (#513). Running heads can select these families, including small caps and italic (#529, #530, #532). T1 Courier can switch between regular and bold (#573). Upright medium BBM has metrics and outlines at eight design sizes (#569). An undefined italic small-caps shape or upright U-encoded shape uses the declared LaTeX substitute with a warning (#607, #610). Built-in headings resolve their OT1 size through the font declarations, so a 13 pt request selects 12 pt (#705).
- **Commands, tables and boxes.** `\RawNoindent` (#507), the `para/begin` and `cmd/item/before` hooks (#634, #635), `\box_move_up:nn` (#632), and `\leaders`, `\cleaders` and `\xleaders` in formulas inside horizontal boxes (#753) are supported. Formulas can rescan token lists, define functions and iterate over expl3 lists (#536). An `array` row can end in an empty cell (#585), and nested alignments keep their own column separators (#599). Float types need not be powers of two (#603). A float whose box holds several delayed writes no longer fails intermittently (#602). An environment whose end macro opens the matching group closes correctly (#768).
- **Japanese classes.** Ten horizontal upLaTeX fixtures compile with the October 2024 `jlreq` (#695). The July 2026 `jlreq` is not supported. `jsarticle` and `jsreport` no longer stop at the first page when their size setup clears the font selection once (#774).
- **Images.** RGB and RGBA PNG files can carry the standard sRGB gamma, text, a modification time (#533), a background color, Exif data that only repeats the image size (#625), or a supported RGB display profile (#626). An image can follow a page that uses Times or Courier TS1 symbols (#546). Direct PDF output can import [a subset of single-page PDF 1.4 plots](../README.md#output-and-driver-details) (#649). The dvips route can read a subset of Gnuplot 4.6 and 5.2 EPS plots (#661).
- **dvips color and document settings.** Named colors from an `xcolor` prologue written by the same job (#669), the document language and title display (#670), and the XMP packet written by `hyperxmp` 5.13 (#672) are kept.
- **Reader layout.** A class can finish its margin calculations at the start of the document (#730). The `pdftex` profile accepts protrusion and declared fonts in Reader (#731, #732).

The interpreter still stops after at most 8 million steps. Many operations now use fewer steps, so a long document that reached the limit before can finish, for example after #737.

#### Swift API and page data

These changes removed no public declaration. [Later changes](#changes-after-791) do. Most additions do not affect existing calls.

- `OutputParameterAssignment` had four new cases for strips (#659, #786). The type is no longer public.
- `EngineDiagnostic.missingInput` and `MissingTeXInput` identify a required TeX file that was not found (#738).
- `TeXPackageCatalog`, `TeXPackageResolver`, `TeXPackageLock` and `TeXPackageResolutionError` identify package releases, keep one release per package and record what a document used (#739 to #742, #744, #746). `projectMembers` and `projectOwners(for:)` prevent bundled files from mixing with a different local copy (#778). Unmodified project copies can be completed from the same release (#784). See [the package guide](../README.md#look-up-a-missing-tex-file).
- `unresolved` was added to `DVIHyperrefLink` (#664), and to `PDFLinkAnnotation` and `PDFOutline` (#790). `GlyphRun` has `unresolvedLink` (#790).
- `PDFOutline.titleUTF16BE` records the title encoding (#675). `PageDocument.dviCatalogPuts` and `dviMetadataPage` hold the dvips document settings and the page that wrote the XMP packet (#670, #672).
- `PagePath.opacity` and `knockoutFill` describe transparent drawings (#638). Classic DVI export rejects them.

The new page fields are optional and use the same names in page JSON. The format stays at version 1. An older version ignores them, so it can draw a transparent shape as opaque. It can also reject a page file that contains a link or bookmark to a missing destination.

#### Commands, Wasm and Studio

- `baren check --diagnostic-json` writes a failure to standard error as JSON (#738). `baren lookup-package` and `baren list-packages` print package information (#739, #746).
- The Wasm command accepts `lookupPackage` and `listPackages`, and can include `missingInput` in an error response when a request sets `includeMissingInput` (#738, #739, #746).
- The Wasm command rejects an unknown `operation` and any `protocolVersion` other than 1. It typeset an unknown operation as an ordinary document before. The JavaScript helpers also reject a page document that is not version 1 in `sp` (#701).
- A Wasm request can be up to 24 MiB, increased from 12 MiB. PNG files have their own 8 MiB budget, separate from the 8 MiB for other inputs. The separate budget also applies to Swift callers and to `baren project` (#627).
- Studio prints and saves output only for a current build without unresolved references or links. Other pages remain visible as a preview (#706, #790).
- `BarenCompilationCache` checks the spelling of virtual output names before it reuses a result. A new input whose name differs only in Unicode normalization now reports the conflict (#710).

#### What this list leaves out

Speed and memory changes, development tools and changes available only through `package` access are omitted. Changes to diagnostic wording are also omitted. The entry on protrusion and font expansion summarizes many small steps and does not list every accepted combination. Some corrections to single constructs may be missing. To check a particular document, [compile it with both versions and compare the pages](COMPATIBILITY.md#changing-versions).
