#!/usr/bin/env python3
"""Regenerate Baren Figure Outlines from the fixed TeX Gyre designs."""

from argparse import ArgumentParser
from hashlib import sha256
from io import BytesIO
from pathlib import Path
import re
from zipfile import ZipFile

from fontTools.agl import toUnicode
from fontTools.pens.recordingPen import RecordingPen
from fontTools.ttLib import TTFont


ROOT = Path(__file__).resolve().parents[1]
OUTPUT = ROOT / "Sources/BarenCore/PDFVectorFontData.swift"
HEROS = ROOT / "Notices/PSNFSS-Helvetica/tg_heros-TDS_distr-2_609-31_03_2026.zip"
OPERATIONS = {"moveTo": ("m", 1), "lineTo": ("l", 1), "curveTo": ("c", 3), "closePath": ("h", 0)}


def checked(data, expected):
    if sha256(data).hexdigest() != expected:
        raise ValueError("Unexpected outline or metric source")
    return data


def outline(font, char, code, advance=None):
    if font["head"].unitsPerEm != 1000:
        raise ValueError("Expected 1000 units per em")
    glyph = font.getBestCmap()[ord(char)]
    width = font["hmtx"][glyph][0]
    pen = RecordingPen()
    font.getGlyphSet()[glyph].draw(pen)
    fields = [str(code), str(advance or width), str(width)]
    for operator, args in pen.value:
        tag, arity = OPERATIONS[operator]
        if len(args) != arity:
            raise ValueError("Unexpected outline command")
        fields.append(tag)
        for pair in args:
            for x in pair:
                if int(x) != x:
                    raise ValueError("Non-integral design point")
                fields.append(str(int(x)))
    if (len(fields) == 3) != (code == 32) or width <= 0:
        raise ValueError("Empty or invalid design")
    return " ".join(fields)


def markers(texmf):
    # Baren's own simple paths in the standard character cells, not
    # digitized outlines. The Zapf slot determines both shape and advance.
    afm = checked((texmf / "fonts/afm/adobe/zapfding/pzdr.afm").read_bytes(),
                  "3328cb027cca61175005fa1fd56de4fe17f7d0cbea3a4a8bfff1b6da6439c70c")
    supported = {" ", "●", "■", "▲", "▼", "◆"}
    pattern = rb"^C (\d+) ; WX (\d+) ; N (\S+) ; B (-?\d+) (-?\d+) (-?\d+) (-?\d+) ;"
    for code, width, name, *bounds in re.findall(pattern, afm, re.M):
        char = toUnicode(name.decode("ascii"), isZapfDingbats=True)
        if char not in supported:
            continue
        supported.remove(char)
        x0, y0, x1, y1 = map(int, bounds)
        x, y = round((x0 + x1) / 2), round((y0 + y1) / 2)
        if char == "●":
            # Four cubic quarter arcs. Round only the final coordinates.
            k = 4 * (2 ** 0.5 - 1) / 3
            dx, dy = round(k * (x1 - x0) / 2), round(k * (y1 - y0) / 2)
            ops = ["m", x1, y, "c", x1, y + dy, x + dx, y1, x, y1,
                   "c", x - dx, y1, x0, y + dy, x0, y,
                   "c", x0, y - dy, x - dx, y0, x, y0,
                   "c", x + dx, y0, x1, y - dy, x1, y, "h"]
        else:
            ops = {
                " ": [],
                "■": ["m", x0, y0, "l", x1, y0, "l", x1, y1, "l", x0, y1, "h"],
                "▲": ["m", x0, y0, "l", x1, y0, "l", x, y1, "h"],
                "▼": ["m", x0, y1, "l", x, y0, "l", x1, y1, "h"],
                "◆": ["m", x0, y, "l", x, y0, "l", x1, y, "l", x, y1, "h"],
            }[char]
        yield " ".join(map(str, [int(code), int(width), int(width), *ops]))
    if supported:
        raise ValueError("Missing standard marker metrics")


def generate(texmf):
    with ZipFile(HEROS) as archive:
        def heros(style, digest):
            path = f"fonts/opentype/public/tex-gyre/texgyreheros-{style}.otf"
            return TTFont(BytesIO(checked(archive.read(path), digest)))

        faces = [
            ("helvetica", heros("regular", "4e2bc789165e68f18215ea77c1531ad0bf3a4912e8d8671b8ff7dd5558a809b5")),
            ("helveticaBold", heros("bold", "6223c2d6135accaa7d11661fdb71ab21faf6b22279afa99dbc8346b2b84e5fe3")),
            ("helveticaOblique", heros("italic", "c79dc2e31067033fc707e6e8fad04778b7afc1a51bad347873b537ad58d1d1f3")),
            ("helveticaBoldOblique", heros("bolditalic", "5bf051e1e3ca9b1f5a17530089aff5e5317bcbc7912e80e67c7de3a6fc96481c")),
        ]
    serif = TTFont(BytesIO(checked(
        (texmf / "fonts/opentype/public/tex-gyre/texgyretermes-regular.otf").read_bytes(),
        "cc3fe7c707b81428d23d54df3eadd9228a2bf6a4d43125d94df56f5f63134659")))
    metrics = checked((texmf / "fonts/afm/adobe/symbol/psyr.afm").read_bytes(),
                      "232b7c6a31380764e6df8a018f6a4ab5cb487fd90f7ead39b2e41e7eaf29dd1a")
    latin = {}
    for key, filename, digest in (
            ("helvetica", "helvetic/phvr8a.afm", "2adf0a69189db6cf3d10120adbd5f62689835040f1beba1e689cff44d4e2eabe"),
            ("helveticaBold", "helvetic/phvb8a.afm", "340c783381e32fbbc034225b73eb64d38564a25f93d28697790dd3da1f9752f3"),
            ("helveticaOblique", "helvetic/phvro8a.afm", "dcaa8adde7a3891e21205054ca7b925ffe2531d1365764f9f31385f255fe7f07"),
            ("helveticaBoldOblique", "helvetic/phvbo8a.afm", "f1f90146627e49663662b060f1f1728c9cab269f1d690e893cee8bbe133cc4f2"),
            ("times", "times/ptmr8a.afm", "20472c59c9b32728c2c2482cc38a3a848326ce5c975209496adf6cd4f64d9c45")):
        afm = checked((texmf / "fonts/afm/adobe" / filename).read_bytes(), digest).decode("ascii")
        latin[key] = {name: int(width) for width, name in re.findall(r"WX (\d+) ; N (\S+) ;", afm)}
    lines = ["// Generated by Tools/build_pdf_vector_fonts.py. See Notices/PDFVector.md.",
             "// Code, advance, design width, then cubic outlines in 1000 units per em.",
             "enum PDFVectorFontData {"]
    for key, font in [*faces, ("times", serif), ("symbol", serif)]:
        lines.append('    static let ' + key + ' = """')
        if key == "symbol":
            for raw, width, name in re.findall(r"^C (\d+) ; WX (\d+) ; N (\S+) ;", metrics.decode("ascii"), re.M):
                code = int(raw)
                if not 32 <= code <= 126:
                    continue
                char = "Δ" if name == "Delta" else toUnicode(name)
                if len(char) == 1 and ord(char) in serif.getBestCmap():
                    lines.append("    " + outline(serif, char, code, int(width)))
        else:
            for code in range(32, 127):
                # WinAnsi 047 (octal) is quotesingle. Only 45 and 96 are
                # changed in the printable 7-bit range of the input PDF.
                char = {45: "−", 96: "‘"}.get(code, chr(code))
                glyph = font.getBestCmap()[ord(char)]
                if font["hmtx"][glyph][0] != latin[key][glyph]:
                    raise ValueError("Incompatible advance for " + glyph)
                lines.append("    " + outline(font, char, code))
        lines.append('    """')
    lines.append('    static let dingbats = """')
    lines.extend("    " + row for row in markers(texmf))
    lines.append('    """')
    return "\n".join([*lines, "}", ""])


if __name__ == "__main__":
    parser = ArgumentParser(description=__doc__)
    parser.add_argument("texmf_dist", type=Path)
    parser.add_argument("--check", action="store_true")
    options = parser.parse_args()
    result = generate(options.texmf_dist).encode("utf-8")
    if options.check:
        if OUTPUT.read_bytes() != result:
            raise SystemExit("Outdated PDF figure outlines")
    else:
        OUTPUT.write_bytes(result)
