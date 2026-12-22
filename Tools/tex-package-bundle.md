# LaTeX classes and offline document packages for Baren

This local bundle uses the [LaTeX2e 2024-11-01 PL2 tag](https://github.com/latex3/latex2e/tree/release-2024-11-01-PL2).
The default bundle contains 19 generated TeX inputs in a texmf tree and a version 1 package
catalog. The catalog records the SHA-256 of each unmodified file. Versions
identify the source release. Individual class and package dates in the files
can differ from the date of that release.

## Create and check a bundle

From a Baren source checkout with Python 3 and pdfTeX available, choose a
new directory under an existing parent. The generator uses iniTeX with shell
escape disabled. It extracts the original release into a temporary directory,
runs the base and AMS installers and checks every generated file before
writing the new directory. It never downloads anything.

```sh
python3 -B Tools/build_tex_package_bundle.py ./latex-inputs
python3 -B Tools/build_tex_package_bundle.py --check ./latex-inputs
```

Checking uses Python, the source archive and trusted catalog in the Baren checkout. It works
without pdfTeX. It rejects missing, altered, linked or extra files. Keep the
directory read-only during use. To update it, build into a different directory
and review the documents using the previous version before switching them.
If a write is interrupted, discard the unfinished copy or choose a fresh
directory. The verifier checks the entire directory, including the notices.

## Build without a local TeX installation

The [TeX Live 2024 final archive](https://ftp.math.utah.edu/pub/tex/historic/systems/texlive/2024/tlnet-final/archive/)
contains byte-identical copies of all 19 generated files. To prepare an
offline build, put the following five unmodified archives from that
directory in `./archives`. [The pinned list](texlive-2024.json) records
the exact byte counts, revisions and SHA-256 values. At pin time we verified the SHA-512 of each archive against the corresponding
container checksum in the
[TeX Live database](https://ftp.math.utah.edu/pub/tex/historic/systems/texlive/2024/tlnet-final/tlpkg/texlive.tlpdb.xz).
The inventory records those values as `containerSHA512`. To audit a pin,
verify the compressed database against `databaseSHA256`, look up `latex`
and `amsmath`, and compare `containerchecksum`, `srccontainerchecksum` and
`doccontainerchecksum` for the corresponding archive types. The offline
builder uses the pinned SHA-256 values. It does not need the database.

- `latex.tar.xz` and `latex.source.tar.xz` (revision 73643)
- `amsmath.tar.xz`, `amsmath.source.tar.xz` and `amsmath.doc.tar.xz` (revision 72779)

```sh
python3 -B Tools/build_tex_package_bundle.py --from-texlive ./archives ./latex-inputs
python3 -B Tools/build_tex_package_bundle.py --check-texlive ./latex-inputs
```

This path needs Python with LZMA support. It runs no external tools and
performs no downloads. After checking all five archives it scans both runtime
archives, extracts only catalogued entries, checks each against
the same catalog as the DocStrip build and copies the five original
archives and pinned list into `Notices/texlive-2024/`. The source tag and
its extracted notices are present in both builds. Use `--check-texlive`
for this layout even on machines with pdfTeX installed. It requires the
six supplementary files. The default `--check` rejects extra files.

The supplemental archives include the generated `ltxdoc.cfg` and the
AMS documentation PDFs listed in the upstream manifests. The base
manifest names `lttemplate.dtx` where the original source tree contains
`lttemplates.dtx`. The AMS manifest lists `README.txt` while the
distribution supplies `README.md`. Both manifests are retained as shipped.
This check establishes the identity of the files. Review the distribution
terms and the actual contents of any application package before release.

To exercise the archive path in the unit tests, set
`BAREN_TEXLIVE_ARCHIVES` to the directory with the five archives.
When set, a missing file, a changed digest or an unexpected layout fails
the test. The tests never fetch files.

## Add the TeX Live graphics files

To add graphics, keep the five archives above and supply the seven additional files
in [the graphics inventory](texlive-graphics-2024.json). They come from the same
[TeX Live 2024 distribution](https://ftp.math.utah.edu/pub/tex/historic/systems/texlive/2024/tlnet-final/).
The builder uses only the supplied local files.

| Package | TeX Live revision | Required archives | Input files |
| --- | ---: | --- | ---: |
| graphics | 72739 | `graphics.tar.xz`, `graphics.source.tar.xz`, `graphics.doc.tar.xz` | 21 |
| graphics-cfg | 41448 | `graphics-cfg.tar.xz`, `graphics-cfg.doc.tar.xz` | 2 |
| graphics-def | 70970 | `graphics-def.tar.xz`, `graphics-def.doc.tar.xz` | 6 |

```sh
python3 -B Tools/build_tex_package_bundle.py --from-texlive ./archives --with-graphics ./latex-graphics
python3 -B Tools/build_tex_package_bundle.py --check-texlive --with-graphics ./latex-graphics
```

The new bundle contains 49 TeX inputs. In addition to the files above, the
builder reads `ifthen.sty` from the same `latex.tar.xz` (revision 73643)
used for the classes. This supplies the conditional commands needed by
`rotating.sty`. The unmodified input has a separate `ifthen` package ID.
Its source is in `latex.source.tar.xz` and the LaTeX2e source ZIP.

The two original releases retain their
identities and file digests. Each additional version records the TeX Live year
and package revision. The graphics release names exact revisions of the
configuration, driver and ifthen packages. A document locked to a different revision
still needs that revision. Use a fresh bundle directory for any update.

The builder keeps all seven original archives under `Notices/texlive-2024`.
It also copies the three upstream READMEs into `doc/latex` there. See the
[graphics bundle](https://github.com/latex3/latex2e/tree/release-2024-11-01-PL2/required/graphics)
and [driver terms](https://github.com/latex3/graphics-def/blob/1aa87abfcca05cc5c4255c84a9721dd7dcb221df/README.md)
under the [LaTeX Project Public License](https://www.latex-project.org/lppl/lppl-1-3c/)
and the [configuration files under CC0](https://github.com/latex3/graphics-cfg/blob/19d1238af17df376cd46333b229579b0f7f3a41f/README.md).
Preserve the archives, notices and license text alongside these files.

Use `BAREN_TEXLIVE_GRAPHICS_ARCHIVES` to run the integration test on all twelve archives.
The default build, the original five-archive build and their verification commands
keep their previous behavior. Both graphics commands require the flag. Checking
a graphics bundle as a five-archive bundle fails on the unexpected files.

The inventory includes all upstream drivers for these packages. Baren still
checks the engine and rendering operations it supports. A driver file alone
does not add another engine. For example, the fixtures check quarter turns
and positive uniform scaling. A 45-degree turn still produces a diagnostic.
The coloured table in `Tests/Fixtures/graphics-scale/column-span.tex` also needs
`xcolor.sty`, `colortbl.sty` and the Tools bundle's `array.sty`. These three
inputs are outside this inventory. Supply compatible versions in the project
to run that fixture.

## Add page layout, theorem and table packages

Start with the twelve archives for graphics and add the fourteen in
[the document package inventory](texlive-essentials-2024.json). Use the
same [TeX Live 2024 snapshot](https://ftp.math.utah.edu/pub/tex/historic/systems/texlive/2024/tlnet-final/)
for all 26. The catalog now exposes 67 inputs. Both flags are required
because `geometry` uses `keyval.sty` from the graphics bundle.

```sh
python3 Tools/build_tex_package_bundle.py --from-texlive ./archives \
  --with-graphics --with-essentials ./document-inputs
python3 Tools/build_tex_package_bundle.py --check-texlive \
  --with-graphics --with-essentials ./document-inputs
baren lookup-package geometry.sty --catalog ./document-inputs/catalog.json
```

| Archive owner | Revision | Files exposed to TeX |
| --- | ---: | --- |
| [amscls](https://ctan.org/pkg/amscls) | 55378 | `amsthm.sty` |
| [booktabs](https://ctan.org/pkg/booktabs) | 53402 | `booktabs.sty` |
| [geometry](https://ctan.org/pkg/geometry) | 61719 | `geometry.sty` |
| [iftex](https://ctan.org/pkg/iftex) | 73115 | `iftex` and the `ifetex`, `ifluatex`, `ifpdf`, `ifvtex` and `ifxetex` wrappers |
| [tools](https://ctan.org/pkg/latex-tools) | 72739 | `array`, `calc`, `dcolumn`, `delarray`, `indentfirst`, `longtable`, `tabularx`, `verbatim` and `xspace` |

Each additional group has a runtime and a documentation archive. Four
also have a source archive. The `iftex` sources are the runtime files.
Use `texmf/tex/generic/iftex/` for that package and `texmf/tex/latex/<owner>/`
for the other additions. The versions of `booktabs` and `iftex` match
the corresponding standalone packages. Keep the origin as part of the
identity when a document has pinned an installed copy.

The resolver keeps the tools files together, including `tabularx` and
`array`. The catalog also binds `geometry` to the exact graphics and
`iftex` releases. Additional options may require more files. For example,
`geometry` can request `atbegshi` for crop or frame marks.
Add the publication option below for `xcolor` and `colortbl`.

The nine additional notices are copied under `Notices/texlive-2024/doc`.
Keep the complete original archives, including the AMS license notice,
the Tools manifest and the statement in the original `multicol` files.
`multicol.sty` is not exposed to TeX. Review the upstream notices and
the completeness of each work before distribution. Set
`BAREN_TEXLIVE_ESSENTIALS_ARCHIVES` to the local archive directory to
include this inventory in the integration tests.

## Add AMS classes, color and graphics support

The publication option adds 23 files to the 67 above. It uses the
[publication inventory](texlive-publications-2024.json) and 34 additional
archives from the same TeX Live 2024 snapshot, for 60 archives in total.
Put them in the same local directory. No package manager, network access
or TeX executable is needed to generate or check this bundle.

```sh
python3 Tools/build_tex_package_bundle.py --from-texlive ./archives \
  --with-graphics --with-essentials --with-publications ./paper-inputs
python3 Tools/build_tex_package_bundle.py --check-texlive \
  --with-graphics --with-essentials --with-publications ./paper-inputs
baren lookup-package amsart.cls --catalog ./paper-inputs/catalog.json
```

| Package | Files exposed to TeX |
| --- | --- |
| [amscls](https://ctan.org/pkg/amscls) | `amsart.cls`, `amsbook.cls`, `amsproc.cls` and the same `amsthm.sty` |
| [amsfonts](https://ctan.org/pkg/amsfonts) | `amsfonts.sty`, `amssymb.sty`, `ueuf.fd`, `umsa.fd`, `umsb.fd` |
| [xcolor](https://ctan.org/pkg/xcolor), [colortbl](https://ctan.org/pkg/colortbl) | `xcolor.sty`, its 2022 compatibility file, `svgnam.def`, `x11nam.def` and `colortbl.sty` |
| [epstopdf-pkg](https://ctan.org/pkg/epstopdf-pkg), latexconfig | `epstopdf-base.sty` and `epstopdf-sys.cfg` |
| Supporting macros | `grfext`, `infwarerr`, `kvdefinekeys`, `kvoptions` and its patch, `kvsetkeys`, `ltxcmds`, `pdftexcmds` |

The three AMS classes and the theorem package share one release. Its
location is `texlive-2024-r55378-classes`, distinct from the smaller
theorem-only manifest. A host must keep the previous bundle available
for an existing lock or ask the user to review the changed file set.
The other ten earlier releases retain their identifiers and contents.
The catalog records dependencies for the selected paths. Extra options,
fonts and drivers can require additional files. A lookup alone does not
verify that a command, font or converter can run.

Only the selected TeX files enter the search path. The two epstopdf files
supply driver definitions. They grant no permission to start a shell or
an EPS converter. No Lua program or font binary is added to the search path.
Keep the complete original archives with the notices, including
`xcolor.source.tar.xz` with `xcolor.dtx`, the AMS class license and
manifest, and the AMS font documentation, OFL and FAQ. In this snapshot
`latexconfig` has a runtime archive only. There is no separate source
or documentation archive for it. Use the original
terms for each file when assessing distribution or embedding. A local
build does not settle those decisions. To run the real archive tests,
set `BAREN_TEXLIVE_PUBLICATION_ARCHIVES` to the archive directory.
Set `BAREN_BUNDLE_CLI` to the path of a built Baren executable to also
check the Euler Fraktur glyph in an `amsart` formula.

## Add standard bibliography styles and natbib

Use the [bibliography inventory](texlive-bibliography-2024.json) to add
five more archives from the same pinned TeX Live 2024 installation media.
With this option the generator checks 65 archives and exposes 98 files in
`texmf`. The smaller bundles and their package identities stay unchanged.

```sh
python3 Tools/build_tex_package_bundle.py --from-texlive ./archives \
  --with-graphics --with-essentials --with-publications --with-bibliography ./references
python3 Tools/build_tex_package_bundle.py --check-texlive \
  --with-graphics --with-essentials --with-publications --with-bibliography ./references
baren lookup-package plainnat.bst --catalog ./references/catalog.json
baren build paper/main.tex --texmf ./references/texmf --latex-engine pdflatex \
  --font-profile computer-modern --bibtex --emit json -o ./paper-output
```

Supply your own `paper/main.tex` and the `.bib` files it references.
The CLI uses Baren's built-in BibTeX implementation. The `bibtex` release
contains data files. It installs no executable. `--bibtex` requests generation
between passes. Leave it off when building from an existing `.bbl`.

| Release | Search path | Files |
| --- | --- | --- |
| [BibTeX](https://ctan.org/pkg/bibtex) 2024-r70015 | `bibtex/bst/base` | `abbrv.bst`, `alpha.bst`, `plain.bst`, `unsrt.bst` |
| [natbib](https://ctan.org/pkg/natbib) 2024-r20668 | `bibtex/bst/natbib` | `abbrvnat.bst`, `plainnat.bst`, `unsrtnat.bst` |
| natbib 2024-r20668 | `tex/latex/natbib` | `natbib.sty` |

Keep the four standard styles unchanged with their copyright notices.
The natbib files are covered by the LaTeX Project Public License version 1
or later. Keep the matching `natbib.source.tar.xz` containing `natbib.dtx`
with the generated files, runtime archive, documentation and notices.
Only the listed files enter the search tree. Sample databases and other
styles in the original archives stay outside it. Journal-specific styles
such as `apsrev4-2.bst` must be supplied separately.

To test the real archives, set `BAREN_TEXLIVE_BIBLIOGRAPHY_ARCHIVES` to the
archive directory. Set `BAREN_BUNDLE_CLI` to the Baren executable to test the
seven styles with a small bibliography.

## Add Japanese classes, captions, listings, headers and multicol

For offline evaluation, the optional document set extends the reference
bundle with 19 inputs. It checks 80 original archives and makes 117 files
available from 30 packages. Existing options keep their inventories.

```sh
python3 Tools/build_tex_package_bundle.py --from-texlive ./archives \
  --with-graphics --with-essentials --with-publications --with-bibliography \
  --with-documents ./documents
python3 Tools/build_tex_package_bundle.py --check-texlive \
  --with-graphics --with-essentials --with-publications --with-bibliography \
  --with-documents ./documents
```

The [document inventory](texlive-documents-2024.json) pins the TeX Live
2024 revisions below. Retain each original runtime, source and documentation
archive, including the files outside the runtime selection. The generator
copies only the selected inputs into the search tree.

| Package | Additional inputs and requirements |
| --- | --- |
| [jsclasses](https://ctan.org/pkg/jsclasses) r66093 | `jsarticle.cls`, `jsbook.cls`, `jsreport.cls` and `jslogo.sty` under `tex/platex/jsclasses`. Keep the BSD notice, conditions and disclaimer in `doc/platex/jsclasses/LICENSE`. |
| [type1cm](https://ctan.org/pkg/type1cm) r21820 | `type1cm.sty` for font selection in Japanese classes. Keep `type1cm.fdd` and the license in `type1cm.txt`. |
| [caption](https://ctan.org/pkg/caption) r68425 | `caption.sty`, `caption3.sty`, `subcaption.sty`, `ltcaption.sty` and `caption-ams-smf.sto`. Uses `keyval.sty` from graphics. |
| [listings](https://ctan.org/pkg/listings) r72368 | `listings.sty`, `listings.cfg`, `lstlang1.sty` through `lstlang3.sty`, `lstmisc.sty` and `lstpatch.sty`. Uses the same graphics release. |
| [fancyhdr](https://ctan.org/pkg/fancyhdr) r73790 | `fancyhdr.sty` for headers and footers. |
| [tools](https://ctan.org/pkg/tools) r72739 | `multicol.sty` from the existing archives. The expanded release uses the separate location `texlive-2024-r72739-columns`. |

A document pinned to the nine-file tools release must keep that selection
or explicitly update its lock. The two sets have the same upstream revision
and distinct identities. Keep the complete [Tools Bundle](https://github.com/latex3/latex2e/blob/release-2024-11-01-PL2/required/tools/manifest.txt)
and preserve the additional statement in [multicol](https://github.com/latex3/latex2e/blob/release-2024-11-01-PL2/required/tools/multicol.dtx).
Review its commercial-use request, the applicable [LPPL](https://www.latex-project.org/lppl/lppl-1-3c/)
terms and the exact artifacts before distributing a product.

Availability in the search tree does not imply support for every layout.
The current engine reports unsupported cases including default running heads
in `jsbook`, a top-skip reset with some floating AMS captions and a list entry
in an AMS caption inside a minipage. Inline and here-placed AMS captions,
`jsarticle` and `jsreport` at 10pt and 11pt with `nomag*`, and `jsbook` with
an explicit `\pagestyle{plain}` are tested separately. Other class-specific caption adapters,
listings profiles and optional fonts may require further local files.
Select the appropriate TeX engine for each document.
Set `BAREN_TEXLIVE_DOCUMENT_ARCHIVES` to the archive directory to run the
inventory, original-source, notice and tampering checks. Also set
`BAREN_BUNDLE_CLI` to an executable Baren CLI to typeset the Japanese
samples with `uplatex` and the caption, listing and column samples with
`pdflatex`. The tests check both the loaded inputs and the rendered text.

## Additional document classes

For local verification, add `--with-extra-classes` after `--with-documents`.
The [additional inventory](texlive-classes-2024.json) extends the search tree
by 14 files. It preserves all 30 earlier package records. The complete set
uses 83 archives and exposes 131 inputs from 32 packages.

```sh
python3 Tools/build_tex_package_bundle.py --from-texlive ./archives \
  --with-graphics --with-essentials --with-publications --with-bibliography \
  --with-documents --with-extra-classes ./classes
python3 Tools/build_tex_package_bundle.py --check-texlive \
  --with-graphics --with-essentials --with-publications --with-bibliography \
  --with-documents --with-extra-classes ./classes
```

- [exam](https://ctan.org/pkg/exam) 2.704, r67600, loads `ifthen` and
  `article`. Keep `exam.tar.xz` and `exam.doc.tar.xz` together. The latter
  contains the user guide source `examdoc.tex`, part of the work identified
  in `exam.cls` under LPPL 1.3 or later.
- [KOMA-Script](https://ctan.org/pkg/koma-script) 3.43, r72643, uses
  `keyval` from graphics. The selection includes `scrartcl`, `scrreprt`,
  `scrbook`, their common support files and the 10, 11 and 12 point sizes.
  Other options can request additional inputs. Retain the complete
  `koma-script.tar.xz` with the sources, manuals, manifest and license
  texts (LPPL 1.3c). Keep the original archive unchanged.

Before shipping, review the exact distribution against the upstream
manifest. In 3.43 the installer names `scrkernel-pseudolengths.dtx` while
the manifest uses the singular. The manifest also lists two
`scrjura-example-*.tex` files that [TeX Live removed](https://tug.org/pipermail/tex-live-commits/2024-October/031165.html)
when [scrjura changed](https://sourceforge.net/p/koma-script/wiki-en/Release%203.43/).
This tool keeps the entire pinned distribution and never fills those entries
with material from a different release.

Set `BAREN_TEXLIVE_CLASS_ARCHIVES` to the archive directory and
`BAREN_BUNDLE_CLI` to a Baren executable to exercise all four classes.
The tests check the original containers, the selected files, package versions,
and the text and inputs of the resulting pages. The `scrreprt` and `scrbook`
examples check both the contents entries and the headings. A section in
`scrartcl` works by itself. Adding `\tableofcontents` immediately before it
can stop at an unsupported removal of vertical glue in `tocbasic.sty`.

## Academic classes and name references

Add `--with-academic` to the previous command to build a local test bundle
with `memoir`, `llncs`, `elsarticle` and selected dependencies. The
[academic inventory](texlive-academic-2024.json) adds 40 original archives
from the same TeX Live 2024 collection. The complete selection uses 123
archives and exposes 176 input files in 47 catalog entries. The smaller
selections keep their previous locations, hashes and dependencies.

```sh
python3 -B Tools/build_tex_package_bundle.py --from-texlive ./archives \
  --with-graphics --with-essentials --with-publications --with-bibliography \
  --with-documents --with-extra-classes --with-academic ./academic
python3 -B Tools/build_tex_package_bundle.py --check-texlive \
  --with-graphics --with-essentials --with-publications --with-bibliography \
  --with-documents --with-extra-classes --with-academic ./academic
```

The base utilities come from the same `latex.tar.xz` as the document
classes. The `xparse` inputs retain their directory inside `l3packages`.
For `etoolbox` the catalog uses the upstream version `2.5l` and identifies
the bundled release by its origin and TeX Live revision 73895. A document
pinned to a separately installed release keeps that choice.

This selection covers the `nameref.sty` part of `hyperref`. Documents that
load `hyperref.sty` still need an appropriate full package and its
dependencies. Select that complete release explicitly before resolving any
inputs. The resolver binds `nameref.sty` when the class reads it, so an
explicit selection supplies both files. Mixing releases is rejected.

The academic bundle uses catalog version 2. It records 28 unsupplied
members of the pinned hyperref runtime directory in `projectMembers`.
For instance, a project with its own `hyperref.sty` must also supply its
own `nameref.sty`, choose a complete release or explicitly designate a
project replacement. A probe for an absent `hyperref.sty` still fails.
This change updates the partial hyperref manifest digest. Review locks
that used the previous subset before updating them. Earlier bundle tiers
still use version 1.

The checks cover titles, authors and abstracts in LLNCS and elsarticle,
and a memoir abstract. The `3p` option of elsarticle also exercises
`geometry` on demand. Selecting the class alone does not pin optional
layouts. The `5p` example and the memoir title page and some front matter
options still stop with diagnostics. Classes may also require optional fonts and
bibliography styles outside this selection.

For a local check, set `BAREN_TEXLIVE_ACADEMIC_ARCHIVES` to the archive
directory. Set `BAREN_BUNDLE_CLI` to a built executable to include document
tests. These tests use the local archives and make no network requests.

The [LLNCS class](https://ctan.org/pkg/llncs) is by Springer,
copyright 1996–2025. The pinned 2.26 distribution identifies
[CC BY 4.0 or later](https://creativecommons.org/licenses/by/4.0/) in its
README. The local builder copies the class unchanged and preserves that
notice, the upstream archive and the accompanying documentation. Review
the full notices and contents of any product that will ship these files.

## Times, Helvetica and Courier text definitions

Add `--with-psnfss` to a TeX Live build with `--with-graphics`. The
[PSNFSS inventory](texlive-psnfss-2024.json) requires the runtime, source
and documentation archives for revision 54694. The option works with the
graphics selection alone and with the larger selections above.

```sh
python3 -B Tools/build_tex_package_bundle.py --from-texlive ./archives \
  --with-graphics --with-psnfss ./text-faces
python3 -B Tools/build_tex_package_bundle.py --check-texlive \
  --with-graphics --with-psnfss ./text-faces
```

The search path gains `times.sty`, `helvet.sty`, `courier.sty` and the
OT1, T1 and TS1 definitions of the `ptm`, `phv` and `pcr` families.
With all the options above this makes 188 inputs from 48 catalog
entries and 126 TeX Live archives. The bundle preserves the existing
release identities. The 89 other TeX filenames from the same directory
appear only as `projectMembers` in catalog version 2. The resolver checks
them when a project supplies files. For example, a project copy of
`mathptmx.sty` must not silently pick up a different release's
`ot1ptm.fd`. These 89 names do not supply files or request downloads.

`helvet.sty` loads `keyval.sty` from graphics on demand. A document using
just the Times definitions can use its own graphics files. For T1 via
`fontenc`, include the academic selection or supply the matching LaTeX
base files. The definitions describe TeX font choices. Baren still needs
the appropriate metrics and glyphs to render a requested shape. This
option does not install fonts or enable all PostScript or math fonts.
Times and Courier support selected TS1 symbols. A Helvetica TS1
request such as `\textsf{\texteuro{}}` reports an unavailable companion
font because Baren lacks the `phvr8c` metrics. The `scaled` option of
`helvet` can also stop with a fixed-size NFSS diagnostic.

Keep the [original PSNFSS 9.3 distribution](../Notices/PSNFSS-Times/Original-PSNFSS.md)
with these files. The builder checks the complete, unmodified archive in
`Notices/PSNFSS-Times/psnfss-original.zip` and carries it into the bundle.
It contains both original font definition archives, the source, manifest
and notices. The three styles retain the upstream definitions from
`psfonts.dtx`. The nine font definition files retain the TeX Live bytes
and match the upstream text after CRLF normalization. The
[PSNFSS terms](https://ctan.org/pkg/psnfss) apply to the original
distribution. Check the final product's contents before distributing it.

Set `BAREN_TEXLIVE_PSNFSS_ARCHIVES` to the archive directory for the
local integrity checks. For the OT1 and T1 document checks, supply the
archives through the academic selection and set `BAREN_BUNDLE_CLI` to
a built Baren executable.

## Use it offline

With the verified directory and a Baren CLI, try a self-contained document
in a new project folder. These commands require no TeX installation.

```sh
baren list-packages --catalog ./latex-inputs/catalog.json
baren lookup-package amsmath.sty --catalog ./latex-inputs/catalog.json
mkdir paper && printf '%s\n' '\documentclass[11pt]{article}' '\usepackage{amsmath}' \
  '\begin{document}The sum is \(x+y\).\end{document}' > paper/main.tex
baren build paper/main.tex --texmf ./latex-inputs/texmf --latex-engine latex \
  --font-profile computer-modern --emit json,dvi -o ./paper-output
```

The CLI `--texmf` option supplies a search tree. It does not enforce a
document lock or verify a catalog at compile time. Avoid conflicting local
files in that example. For a host that tracks exact sources and detects
mixed editions, decode `catalog.json` as a `TeXPackageCatalog` and use
`TeXPackageResolver`. Supply the corresponding file from
its pinned directory in the verified `texmf/tex` tree when the resolver
requests it. Preserve the user's approved project scope. For Wasm, pass
the decoded catalog to `BarenWASI.listPackages` or
`BarenWASI.lookupPackage` and supply approved input bytes separately.
Looking up a package never downloads or installs it.

## Scope and version selection

- `latex-classes` groups article, book, report, letter, the six size files,
  fleqn and leqno. The four classes share size or equation options.
- `amsmath` groups amsmath, amstext, amsbsy, amsopn, amsgen, amscd and
  amsxtra. The intra-package dependencies stay together.

Each group is a single edition. The built-in four-file article catalog
keeps its original identity. Continue to supply that catalog and its four
original files to documents locked against it. The larger catalog has its
own version, location and manifest digest. The built-in version follows
the article class date. The larger set follows the release of the entire
source tree. If both are registered, select the exact class ID for the
document. The resolver rejects an ambiguous choice, even for a file whose
bytes are identical. Never silently change a lock.

The catalog describes available files. Feature coverage still depends on
the compiler. A one-page style can now use a raised or lowered footer box,
including the standard `letter` class with `\location` and `\telephone`.
Both the bundled and Computer Modern profiles evaluate this field at
page output. Each retains its own font metrics. Use `computer-modern`
for coordinate comparisons with the stock TeX fonts.
In the outer inline formula of a horizontal box, box leaders
(`\leaders`, `\cleaders`, `\xleaders`) share the box's glue adjustment.
This covers the repeated shafts in `amscd` arrows. Leaders directly in
paragraph math, display math or nested math lists, and rule leaders in
math, still report an unsupported operation. Historical LaTeX rollback
versions, fonts, additional packages and a complete LaTeX format are
outside this bundle.

## Original work and notices

The full upstream source tag is preserved byte for byte in
`Notices/latex2e-original-2024-11-01-PL2.zip`. The tag resolves to
`08926fa6af2c978cbd19f14597252877619f6338` in the archive.
Its SHA-256 is `51a62e5a4f088d8f6ff83a0343ce8e575446493b27a3e6eecd92820d582197d3`.
The original copyright notices and [LPPL 1.3c or later](https://www.latex-project.org/lppl/lppl-1-3c/)
terms of the LaTeX Project, American Mathematical Society and individual
authors apply to their respective files. The generated headers retain their
specific terms and source references.

The archive includes `base/legal.txt`, `base/lppl.txt`, `base/manifest.txt`,
`required/amsmath/README.md` and `required/amsmath/manifest.txt`.
The generator also places unmodified copies of those five files in `Notices/`.
Keep the source archive and these notices with the generated files.
The source tag differs from a prepared CTAN distribution containing generated
manuals. This build is for local use. Verify distribution completeness,
including the LaTeX base system and the applicable manifests, before shipping.
