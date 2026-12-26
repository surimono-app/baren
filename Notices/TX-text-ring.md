# TX text ring

Baren can select the OMS text circle in physical slot 13 of `txsy`.
The DVI refers to that external font. Swift, Node and Python use the same
`BarenTXRing.json` face for this slot. The HTML display uses an independent
drawing of a ring. It has two concentric ellipses centered at (431, 257)
with radii (414, 413) and (368, 367) in a 1000-unit em. The radii come
from measuring the outer and inner bounds. The display makes no claim
of exact outline equivalence.

The [TX fonts package](https://ctan.org/pkg/txfonts) is distributed separately.
Baren includes no TX font file, encoded character program or copied outline.
The comparison used the following TeX Live files identified by SHA-256.

- `txsy.tfm` `5b84009033419c5355505e9487c16b0d1cf40888e4391ceb034d65b8ce626c8f`
- `txsy.pfb` `2f85658e47126547ac5efbe9fc3d1f3818c7fd2c46e1caff3fa8adf6a21b31e3`

## Measurements

Run the following plain input with pdfTeX. The font is selected at 16 pt
so that a 12.20 metric unit is exactly one scaled point. The seven text
parameters include the size-independent slant in sp. The DVI font header
uses the checksum (octal 202620253) and design size (10 pt) reported by
`tftopl txsy.tfm`. Slot tests return true for characters 0 through 127.
Only the circle is available for text output. Other slots stop explicitly.

```tex
\font\test=txsy at 16pt\test
\setbox0=\hbox{\char13 }
\immediate\write16{BOX=\number\wd0,\number\ht0,\number\dp0}
\immediate\write16{IC=\number\fontcharic\test13}
\newcount\probe
\loop\advance\probe by1\relax
\immediate\write16{FD:\the\probe=\number\fontdimen\probe\test}
\ifnum\probe<7 \repeat
\probe=0
\loop\iffontchar\test\probe\relax\immediate\write16{S=\the\probe}\fi
\advance\probe by1\relax
\ifnum\probe<256 \repeat
\end
```

The measured width, height and depth in sp are 903873, 696778 and 162529.
The italic correction of slot 13 is 0 sp.
The seven font parameters are 18153, 0, 0, 0, 462422, 1048576 and 0.
The tests also exercise the physical font selector, NFSS, DVI and HTML.
