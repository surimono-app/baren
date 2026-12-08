# Bounded raw PostScript black

The accepted payload consists of the three ASCII tokens `ps:`, `0`, and
`setgray`, separated by ASCII whitespace, with a maximum payload size of 128
bytes. Other gray values, alternate numeric spellings, appended programs,
comments and non-ASCII separators remain unsupported. No manuscript
PostScript is executed or copied into generated output.

The two supported engine profiles have deliberately different behavior:

- `latex` / DVI: the event changes the current physical ink to black. It does
  not change dvips' logical color stack. A subsequent `color push` or `color
  pop` uses that logical stack, and the next page starts with its preserved
  logical color rather than the preceding page's raw black.
- `pdflatex` / standard: original pdfTeX's direct PDF backend ignores this
  finite dvips instruction. Baren preserves that observed no-effect behavior
  with a typed inactive event. It does not apply the DVI color effect to this
  profile or silently accept arbitrary unknown specials.

The original observations cover glyphs, a rule, push/pop nesting, page setup,
and saved, copied, consumed and discarded boxes. They use explicit RGB color
specials so Ghostscript's named-CMYK color conversion is not confused with
this operation. `direct-pdf.tex` uses unmodified xcolor macros and checks that
the red text and rule remain red after the raw special.

`verify_postscript_black.py` checks the fixed input and original dependency
hashes, exact DVI integer geometry, physical glyph/rule colors, normalized DVI
re-export, HTML's embedded document and optional Native/Wasm document and
auxiliary equality. It independently prints the original and emitted DVI with
dvips/Ghostscript and compares painted colors. For the direct PDF case,
placement is compared with the original DVI while ink is compared with the
original direct PDF; the DVI raw-special ink effect is not used as the direct
PDF expectation. This does not establish fresh WebKit PDF or app acceptance.

The Swift tests also exercise packed vertical boxes, discarded material,
Reader scaling, the PGF path's inherited entry color and explicit boundaries.
An active DVI raw-black event inside a PGF drawing section, or on a page
containing graphics rotation, remains unsupported. The separately verified
[PGF text-box protocol](../pgf-text-box/README.md) accepts raw black while a
translation-only picture is suspended to paint ordinary text. Its `pgfr`
restore returns to the saved picture ink. The Japanese engine profiles remain
unsupported. Classic DVI's existing vector-path diagnostic is retained; this
change does not make that exporter accept PGF paths.

The original format embeds the absolute path of its input profile. These new
observations use the stable logical path `/tmp/baren-reference/039/profile`,
so a different checkout directory does not change its frozen format digest.
The following Linux command creates an isolated mount namespace. It exposes
the verified profile read-only at that path, without modifying the profile or
the host's `/tmp`. Choose an output directory outside `/tmp` and place the CLI
and its resource bundle outside `/tmp`, or add an explicit read-only bind for
their directory. `bwrap` and mount namespaces are required; a missing facility
is a verification failure, not a reason to relax the format check.

Run from the repository root, replacing the `/absolute/...` paths:

```sh
mkdir -p /absolute/comparison-output
bwrap --ro-bind / / --proc /proc --dev /dev --tmpfs /tmp --setenv TMPDIR /tmp \
  --ro-bind /absolute/reference/profile /tmp/baren-reference/039/profile \
  --bind /absolute/comparison-output /absolute/comparison-output \
  -- python3 Tools/verify_postscript_black.py --cli /absolute/distribution/baren \
  --texmf-dist /tmp/baren-reference/039/profile --driver-dist /absolute/driver/texmf-dist \
  --keep /absolute/comparison-output --wasm /absolute/distribution/baren.wasm
```

PyMuPDF supplies the independent PDF ink observations. The fixed expectations
record the original executable, format, package, font and driver hashes.
