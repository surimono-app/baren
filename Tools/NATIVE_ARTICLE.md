# Native articles with explicit OpenType fonts

[Baren](../README.md) · [1.x compatibility](COMPATIBILITY.md)

The **Experimental** `shape-article` command sets paragraphs from one
UTF-8 source and writes a XeTeX v7 XDV file. It is available in the native
CLI. Baren reads the input, expands macros, computes line breaks and places
glyphs. Its Python helper measures the requested text in the supplied
fonts with ICU and HarfBuzz. No installed TeX distribution is required to
produce the XDV.

## Try the included article

Run these commands from the repository root. The example uses the copy
of CMU Serif shipped with Baren.

```sh
swift build -c release
.build/release/baren shape-article Examples/native-article/river.tex \
    --font cmunrm.otf Sources/BarenCore/Resources/cmunrm.otf -o river.xdv
.build/release/baren inspect-xdv river.xdv
```

The [source](../Examples/native-article/river.tex) has six paragraphs on two
A5 pages. Its field notes switch from Latin to Greek for νερό
and to Cyrillic for Волна. On success the command prints a JSON summary
with `pages`, `paragraphs`, `lines`, `runs`, `glyphs` and the list of
`messages` from `\typeout`. It writes the XDV only after successful layout.
Inspect the individual glyph IDs, positions and actual text in the second
command's output. A run is a group of glyphs with one font and origin.
An interword space advances the next origin. The line count includes
lines with no visible glyphs, for example an indented line of spaces.

The helper uses `/usr/bin/python3` by default. Set `BAREN_PYTHON` to the
absolute path of a Python 3 interpreter to choose another. Install the
shared libraries for HarfBuzz with OpenType support and ICU on the host.
The helper runs in an isolated environment with the system library
search path. It does not inherit custom library path variables.
The command uses one or more `--font FAMILY PATH` pairs. Quote names and
paths containing spaces. Match each family name exactly, including case
and Unicode spelling. Only these pairs supply file paths. Each path must
name a regular, single-face OpenType font. XDV records the resolved
**absolute paths**. Review them before sharing a file. A driver needs
access to the same fonts. An optional conversion with TeX Live is
`xdvipdfmx -o river.pdf river.xdv`.

## Supported source

Use `\documentclass[10pt]{article}`, `\usepackage{fontspec}`, a main font
and `\pagestyle{empty}`. The reader implements the commands below itself.
It does not load class or package source. Page breaking is manual. Use
`\newpage` before the text exceeds the available height. The page
limit permits up to 5pt of depth below the type area. A top-aligned
minipage contributes one box including the depth of its later lines.

- Use one column, one-sided pages and `letterpaper` (default), `a4paper`
  or `a5paper`. In the preamble, `\setlength` can change text width and
  height, margins, offsets, head and foot dimensions, top skip, paragraph
  indent, paragraph skip, paper dimensions and baseline skip. The paper
  option selects the initial type area. Assignments to `\paperwidth`
  or `\paperheight` update these registers without recomputing the type
  area. To request a physical sheet from the driver, use the
  `shipout/background` hook in the example, with one `\put(0,0)` and one
  `papersize=W,H` special. Supported units are mm, cm, in, pt and bp.
- Give lengths as fixed dimensions, simple `em` values such as `8.25em`,
  or a register such as `\textwidth` or `.5\baselineskip`. One em is the
  selected point size. You can read the page lengths listed above and
  `\linewidth`, `\columnwidth`, `\hsize`, `\lineskip`, `\normalbaselineskip`
  and `\maxdepth`. Size changes update the baseline skip at font selection.
  The profile excludes `ex`, other registers and dimension expressions.
- Declare the regular faces with `\setmainfont`, `\setsansfont`,
  `\setmonofont`, `\newfontfamily` and `\newfontface`. Select them by the
  declared command or by `\rmfamily`, `\sffamily`, `\ttfamily`,
  `\normalfont` or `\fontspec`. Use `\fontsize{size}{baseline}\selectfont`
  or `\normalsize`. A family selection also applies a pending size.
  The `\fontspec` command ignores following spaces, including `\space`.
  Use a control space or put `{}` before the space to keep it.
  At the start of the document the reader selects the main family at
  10pt with a 12pt baseline skip, including after preamble changes.
  The typewriter family uses fixed spaces even after punctuation. It
  disables automatic hyphenation and also prevents a break at an
  ASCII hyphen. A literal en or em dash still allows a break.
- Use simple comma-separated options. The renderer is OpenType.
  `Script` accepts Latin (default), Arabic, Hebrew, Greek or Cyrillic.
  `Language` accepts Default or Polish. `Ligatures` accepts Common, NoCommon
  or TeX. Main and sans families map TeX punctuation by default. A named
  face can request it with `Ligatures=TeX`. OpenType ligatures are a
  separate operation. A brace can interrupt a dash or quote substitution
  even when the letters on either side still form a ligature.
  A macro expansion such as `\empty`, `\lq` or `\rq` leaves adjacent
  punctuation together unless it introduces a boundary like a group.
- Use `\def`, `\newcommand`, `\renewcommand`, `\providecommand`,
  `\newenvironment`, groups and `\csname` to compose commands in this
  profile. Use `\par` or a blank line, `\noindent`, `\space`, control
  space, `\ignorespaces`, `\unskip` and nonnegative `\addvspace`.
  Ordinary spaces, including `\space`, are ignored before a paragraph
  starts. After `\noindent` they contribute to the first line and may
  stretch or shrink. A control space can start an indented paragraph.
  In that case TeX can break between the indent box and the space,
  even when the box has zero width.
  A standalone `\begin{minipage}[t]{WIDTH}` can contain one paragraph.
  Put a paragraph break after the box. Its baseline is the first line.
  Within the box, `\textwidth`, `\linewidth`, `\columnwidth` and `\hsize`
  all have the requested width, and the first line has no indent.
- For a right-to-left span set `\TeXXeTstate=1`, choose the matching script
  and enclose the words in `\beginR` and `\endR` on the same paragraph.
  Use an explicit font for each script. These spans cannot nest. ICU
  orders mixed text within a word. The outer paragraph runs left to right.
  A direction boundary followed by space can offer a line break. A space
  immediately before that boundary can remain on the preceding line.
  `\beginR` can start an indented paragraph. Both markers stop `\unskip`
  from reaching an earlier space. Even an empty pair separates runs and
  can occupy a line of its own. A direction marker immediately after
  a word suppresses automatic hyphenation of that word.
- Set `\XeTeXgenerateactualtext=1` to keep each shaped string in the XDV.
  The text reflects input normalization, punctuation mapping and any
  hyphens printed at line ends. To retain a particular Unicode spelling
  use `\XeTeXinputnormalization=0`. The helper stops at missing glyphs.

## Layout and limits

Baren uses TeX line breaking and justification with the chosen font's space
metrics. If the first pass fails, the reader tries American English patterns
for eligible words following glue in a single left-to-right run. The
fontspec script and language settings select font features. They do
not change the paragraph’s language for hyphenation. The reader skips
leading nonletters such as digits and quotes when
looking for that word, and omits automatic breaks in a word ending
in a hyphen, en dash or em dash. Letters outside the pattern alphabet
count toward the minimum lengths on either side of a break. They do
not match English patterns. The scan covers up to 63 UTF-16 units of
the letter sequence. On these later passes, leading and trailing
punctuation are measured separately from the letters even when no
pattern matches. This does not create breaks next to punctuation.
Mixed-style words, typewriter text and right-to-left spans have no
automatic patterns in this profile. An explicit hyphen, en dash or em
dash in left-to-right text can allow a break, including just before a
change of type size. This includes dashes produced by TeX ligatures.
Without that mapping, each ASCII hyphen can offer a break. A dash
at the end of a word offers a separate break from the following space
or paragraph end. An overfull line ending in a dash can consequently
leave an empty last line. XeTeX uses
separate fragment widths for line breaking and shapes the retained
text together on the finished line.
A long word can extend beyond a line. Baren also uses the
more permissive paragraph settings inside a minipage.

| Resource | Limit |
| --- | --- |
| Source and interpreter | 256 KiB and 262,144 interpreter steps |
| Document | 128 paragraphs, 65,535 text scalars, 8,192 text and space items |
| Paragraph | 1,024 words, 4,096 segments including style changes and potential breaks, 32 breakpoints per word |
| Fonts | 32 bindings, 64 font instances, 128 MiB for the distinct files used, 255 bytes per resolved path |
| Measurement | 8,192 distinct strings with their fonts, 512 KiB total UTF-8, 65,535 bytes per string |
| Measured glyphs | 262,144 across both passes, up to 65,535 per run |
| XDV output | 150,000 records across all pages (glyphs, runs and specials combined), 16 MiB |

The measurement limits include fragments and hyphenated spellings that
the line breaker considers, even when they do not appear in the output.

This profile excludes arbitrary packages, automatic font discovery, font
fallback, footnotes, math, figures, running heads and general page building.
Use the standard Baren document commands for their supported formats.
The article command does not change the Wasm request protocol or the layout
of an existing project.
