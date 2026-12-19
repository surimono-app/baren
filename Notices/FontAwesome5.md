# Font Awesome 5 Free circle

The two external TeX fonts are from [fontawesome5](https://ctan.org/pkg/fontawesome5)
5.15.4, TeX Live revision 63207. TeX uses slot 187 of the first free
encoding for the circle. The regular and solid fonts have different ink
and slightly different TFM heights. The physical font name, checksum,
design size and slot in the DVI refer to the external font, as usual.

Baren includes numerical measurements and its own geometric drawings.
It does not include a package file, font program, encoding vector or original
outline from this distribution. Installing the original package remains
necessary to use its commands. No other icon is enabled for typesetting.
A character availability test must report what the original font contains,
including slots without a drawing. A request to print such a slot stops.

## Measuring the two fonts

Use the following files, identified by SHA-256.

- `fa5free0regular.tfm` `d5a3958d7919790420f7a2e00767760aa5e5aa0db6ca8e4cb4056e09a60fc246`
- `fa5free0solid.tfm` `149c127ada5df9868540ebbdc98bd06b252188b56c36a8df5f36885b8a4b228e`
- `FontAwesome5Free-Regular.pfb` `b41265db7592aa1bbb49930593dc9195082e0248a17c67637afcf32c22cca833`
- `FontAwesome5Free-Solid.pfb` `0114b058c76f383d27452105d5031147f809453167e8b8593502d8600ff39f5a`

Save this plain pdfTeX input as `measure.tex`. A fix_word unit at
16 pt is exactly one scaled point. Both fonts have a design size of 10 pt
and no ligatures or pair kerns. Use `tftopl` to confirm the design sizes
and octal checksums 27633762122 (regular) and 32454607147 (solid).

```tex
\newcount\slot
\def\run#1{\font\test=#1 at 16pt\test
\immediate\write16{FACE=#1}
\slot=0
\loop
 \iffontchar\test\slot
  \immediate\write16{GLYPH=\number\slot,\number\fontcharwd\test\slot,\number\fontcharht\test\slot,\number\fontchardp\test\slot,\number\fontcharic\test\slot}%
 \fi
 \advance\slot by 1
\ifnum\slot<256\repeat
\slot=0
\loop\advance\slot by1
 \immediate\write16{PARAM=\number\fontdimen\slot\test}
\ifnum\slot<7\repeat}
\run{fa5free0regular}
\run{fa5free0solid}
\bye
```

```sh
pdftex -no-shell-escape -halt-on-error measure.tex
python3 Tools/measure_fontawesome.py measure.log --check
python3 Tools/generate_packed_resources.py --check
```

The measurements cover 37 regular and 256 solid slots. To rebuild both
records omit the first `--check`, verify the hashes and lengths in
`Notices/MANIFEST-CoreResources.json` and regenerate the packed resources.
The byte records use a two-word TFM header and a full 256-entry directory.
No character names or font metadata strings are required.

## Display geometry

Both outer circles have center (500, 375) and radius 484 in a 1000-unit em.
The regular face has a concentric opening with radius 391. These radii use
the measured extrema of the Type 1 glyphs. The SVG uses circular arcs.
This does not imply that the original curves or raster output are identical.
