#!/usr/bin/env python3
"""Build the display fonts from the original AMS Type 1 outlines in TeX Live."""
import argparse
import base64
from io import BytesIO
from fontTools import agl
import hashlib
import json
import re
import subprocess
import tempfile
import unicodedata
from pathlib import Path

from fontTools.feaLib.builder import addOpenTypeFeaturesFromString
from fontTools.fontBuilder import FontBuilder
from fontTools.pens.boundsPen import BoundsPen
from fontTools.pens.svgPathPen import SVGPathPen
from fontTools.pens.t2CharStringPen import T2CharStringPen
from fontTools.t1Lib import T1Font
from fontTools.tfmLib import TFM

ROOT = Path(__file__).resolve().parents[1]
RES = ROOT / "Sources/BarenCore/Resources"
COPYRIGHT = "Copyright (c) 1997, 2009 American Mathematical Society."
LICENSE = "SIL Open Font License, Version 1.1"


def source(name, folder):
    if folder:
        return folder / (name + ".pfb")
    return Path(subprocess.check_output(["kpsewhich", name + ".pfb"], text=True).strip())


def build_font(family, shapes, cmap, features, target, *, glyph_set=None,
               copyright_text=COPYRIGHT, license_text=LICENSE, license_url="https://openfontlicense.org/"):
    order = list(shapes)
    chars, metrics = {}, {}
    for name, shape in shapes.items():
        bounds = BoundsPen(glyph_set)
        width = 333 if name == "space" else 0
        if shape is not None:
            shape.draw(bounds)
            width = round(shape.width)
        # A Type 1 glyph exposes its advance after drawing. Store that same
        # rounded advance inside the CFF CharString and the OpenType hmtx.
        outline = T2CharStringPen(width, glyph_set)
        if shape is not None:
            shape.draw(outline)
        chars[name] = outline.getCharString(optimize=False)
        metrics[name] = width, int(bounds.bounds[0] // 1) if bounds.bounds else 0
    fb = FontBuilder(1000, isTTF=False)
    fb.setupGlyphOrder(order)
    fb.setupCharacterMap(cmap)
    postscript = family.replace(" ", "")
    fb.setupCFF(postscript, {"FullName":family, "FamilyName":family, "Weight":"Regular",
                             "Notice":copyright_text + " " + license_text}, chars, {})
    fb.setupHorizontalMetrics(metrics)
    fb.setupHorizontalHeader(ascent=800, descent=-200)
    fb.setupNameTable({"familyName":family, "styleName":"Regular", "psName":postscript,
                       "fullName":family, "uniqueFontIdentifier":"Baren/1/" + postscript,
                       "version":"Version 1.0", "copyright":copyright_text,
                       "licenseDescription":license_text, "licenseInfoURL":license_url})
    fb.setupOS2(sTypoAscender=800, sTypoDescender=-200, usWinAscent=1000, usWinDescent=3000)
    fb.setupPost()
    if features:
        addOpenTypeFeaturesFromString(fb.font, features)
    fb.font["head"].created = fb.font["head"].modified = 2082844800
    fb.font.recalcTimestamp = False
    fb.save(target)


def names(prefix, sizes):
    return [prefix + str(size) for size in sizes]


FONTS = (names("cmr", (5, 6, 7, 8, 9, 10, 12, 17)) +
         names("cmbx", (5, 6, 7, 8, 9, 10, 12)) + names("cmsl", (8, 9, 10, 12)) +
         names("cmmi", (5, 7, 10)) + names("cmsy", (5, 7, 10)) + ["cmex10", "cmti10", "cmcsc10"] + names("cmti", (7, 8, 9, 12)) +
         names("cmmi", (6, 8, 9, 12)) + names("cmsy", (6, 8, 9)) + [prefix + str(n) for prefix in ("msam", "msbm", "eufm", "eufb") for n in (5, 7, 10)] +
         names("cmmib", (5, 6, 7, 8, 9, 10)) + names("cmbsy", (5, 6, 7, 8, 9, 10)) + names("cmss", (8, 9, 10, 12, 17)) + names("cmtt", (8, 9, 10, 12)) + ["cmbxti10", "cmssbx10"] + names("cmex", (7, 8, 9)) + names("cmssi", (8, 9, 10, 12, 17)) + ["cmssdc10"] + [prefix + str(n) for prefix in ("eurm", "eurb") for n in (5, 7, 10)])
# Append new faces to preserve every existing display ID and font program.
FONTS += ["cmitt10", "cmsltt10"]
DELIMITERS = {"parenleft":"(", "parenright":")", "bracketleft":"[", "bracketright":"]",
              "floorleft":"⌊", "floorright":"⌋", "ceilingleft":"⌈", "ceilingright":"⌉",
              "braceleft":"{", "braceright":"}", "angbracketleft":"⟨", "angbracketright":"⟩",
              "backslash":"∖", "slash":"/", "vextendsingle":"|", "vextenddouble":"‖",
              "radical":"√", "bardbl":"‖"}
OPERATORS = {"summation":"∑", "product":"∏", "coproduct":"∐", "integral":"∫",
             "contintegral":"∮", "logicalor":"⋁", "logicaland":"⋀", "unionmulti":"⨄",
             "intersection":"⋂", "union":"⋃", "circlemultiply":"⨂", "circleplus":"⨁",
             "circledot":"⨀", "unionsq":"⨆"}
# These zero-advance Unicode glyphs carry logical combining marks. The actual
# TeX math accent is painted at its own independent size and coordinate.
MARKS = (0x0300, 0x0301, 0x0302, 0x0303, 0x0304, 0x0306, 0x0307, 0x0308, 0x030A, 0x030B, 0x030C, 0x0327, 0x20D7)
LIGATURES = ("ff", "fi", "fl", "ffi", "ffl")


def characters(name, number, original):
    # Each variant group is both one Unicode scalar per glyph and one glyph
    # per Unicode scalar. This retains an unambiguous PDF ToUnicode map when
    # WebKit exports a font subset by glyph ID.
    options = []
    if name.startswith(("cmr", "cmbx", "cmsl", "cmti", "cmcsc", "cmss", "cmtt", "cmitt")):
        if 33 <= number < 127:
            options.append(chr(number))
        if original in LIGATURES:
            options.append(chr(0xFB00 + LIGATURES.index(original)))
    if name.startswith(("cmsy", "cmex")):
        options += [char for prefix, char in DELIMITERS.items() if original.startswith(prefix)]
        for suffix in ("text", "display"):
            base = original.removesuffix(suffix)
            if base != original and base in OPERATORS:
                options.append(OPERATORS[base])
        if original == "minus":
            options.append("-")
    unicode_value = agl.toUnicode(original)
    if len(unicode_value) == 1:
        options.append(unicode_value)
    if name.startswith(("eurm", "eurb")):
        # AGL Omega (U+2126) is canonically equivalent to U+03A9. Swift's
        # JSON dictionaries compare those keys as equal; one canonical name
        # prevents loss of the selectable glyph during HTML serialization.
        options = [unicodedata.normalize("NFC", value) for value in options]
    return list(dict.fromkeys(options))


def part_characters(metrics_file):
    return part_aliases(TFM(str(metrics_file)).chars)


def part_aliases(chars):
    symbols = ("(", ")", "[", "]", "⌊", "⌋", "⌈", "⌉", "{", "}", "⟨", "⟩",
               "|", "‖", "/", "∖")
    aliases = {}
    for first, symbol in [*enumerate(symbols), (112, "√")]:
        slot = first
        while "nextlarger" in chars[slot]:
            slot = chars[slot]["nextlarger"]
        for part in chars[slot].get("varchar", {}).values():
            aliases.setdefault(part, []).append(symbol)
    return aliases


def math_symbol_aliases():
    # The Swift table is the engine's authoritative (family, slot, Unicode)
    # inventory. Read its literal declarations so new symbols also get a cmap.
    swift = (ROOT / "Sources/BarenCore/MathSymbols.swift").read_text()
    result = {}
    for code, symbol in re.findall(r'\("[^"]+",\s*0x([0-9A-Fa-f]+),\s*"([^"]+)"\)', swift):
        value = int(code, 16)
        result.setdefault(((value >> 8) & 15, value & 255), []).append(symbol)
    if not result:
        raise ValueError("No encoded math symbols found")
    return result


def display_face(name, font_id, glyphs, encoding, family, parts, math_symbols, ams_aliases, **license_info):
    """Convert a physical TeX encoding and its Type 1 outlines to the shared Page IR display format."""
    groups, slots, paths = [], [], []
    pairs = []
    for n, original in enumerate(encoding):
        slots.append({})
        if original == ".notdef":
            paths.append(None)
            continue
        svg = SVGPathPen(glyphs)
        glyphs[original].draw(svg)
        paths.append(svg.getCommands())
        aliases = characters(name, n, original) + parts.get(n, []) + math_symbols.get((family, n), [])
        aliases += ams_aliases.get((name[:4], n), [])
        if name.startswith(("eurm", "eurb")):
            aliases += {1: ["Δ"], 10: ["Ω"], 15: ["ϵ"], 22: ["μ"], 36: ["ϖ"], 96: ["ℓ"], 124: ["ȷ"]}.get(n, [])
        if name.startswith(("cmr", "cmbx", "cmti", "cmsl", "cmcsc", "cmss", "cmtt", "cmitt")) and n == 17:
            aliases.append("ȷ")  # OT1 dotless j, modern Unicode in addition to the historical AGL value
        if family == 2 and n in (102, 103, 106, 110):
            aliases.append({102: "{", 103: "}", 106: "|", 110: "\\"}[n])
        if family == 1 and n < 11:
            aliases += ["ΓΔΘΛΞΠΣΥΦΨΩ"[n]]
        if family == 1 and 48 <= n <= 122:
            aliases.append(chr(n))  # uncatalogued numeric mathchar in the letter family
        pairs.extend((n, char) for char in dict.fromkeys(aliases))
    # Plain SVG words in the legacy profile select variant zero. Reserve its
    # ASCII map before admitting alternate Unicode names for the same slots.
    if name.startswith(("cmr", "cmbx", "cmsl", "cmti", "cmcsc", "cmss", "cmtt", "cmitt")):
        pairs.sort(key=lambda pair: not (33 <= pair[0] <= 126 and ord(pair[1]) == pair[0]))
    for n, char in pairs:
        for group_index, group in enumerate(groups):
            if char not in group and n not in group.values():
                break
        else:
            group_index = len(groups)
            group = {}
            groups.append(group)
        group[char] = n
        slots[n][char] = group_index
    encoded = []
    for i, group in enumerate(groups):
        keys = {n:f"slot{n}" for n in group.values()}
        shapes = {".notdef":None, "space":None}
        shapes.update({key:glyphs[encoding[n]] for n, key in keys.items()})
        cmap = {ord(char):keys[n] for char, n in group.items()}
        cmap[32] = "space"
        for mark in MARKS:
            key = f"combining{mark:x}"
            shapes[key] = None
            cmap[mark] = key
        binary = BytesIO()
        features = []
        # A group that contains an ffi form and its component glyphs can
        # accept the source string directly. The cmap also identifies the
        # substitution output as U+FB03 for PDF text extraction.
        for j in [3, 4, 0, 1, 2]:
            text = LIGATURES[j]
            presentation = chr(0xFB00 + j)
            if presentation in group and all(c in group for c in text):
                features.append("sub " + " ".join(keys[group[c]] for c in text) +
                                " by " + keys[group[presentation]] + ";")
                slots[group[presentation]][text] = i
        features = "feature liga {\n" + "\n".join(features) + "\n} liga;" if features else ""
        build_font(font_id + "v" + str(i), shapes, cmap, features, binary, glyph_set=glyphs, **license_info)
        encoded.append(base64.b64encode(binary.getvalue()).decode("ascii"))
    return {"id": font_id, "fonts": encoded, "slots": slots, "paths": paths}


def build(folder, target):
    target.mkdir(parents=True, exist_ok=True)
    resources, inputs = {}, {}
    math_symbols = math_symbol_aliases()
    ams_swift = (ROOT / "Sources/BarenCore/AMSMathFonts.swift").read_text()
    ams_aliases = {(name, int(code, 16)): [char] for name, code, char in
                   re.findall(r'\("(msam|msbm)", 0x([0-9A-F]+), "(.)"\)', ams_swift)}
    for number, name in enumerate(FONTS):
        file = source(name, folder)
        inputs[name] = hashlib.sha256(file.read_bytes()).hexdigest()
        font = T1Font(str(file))
        glyphs = font.getGlyphSet()
        encoding = font["Encoding"][:128]
        font_id = f"BarenForms{number}"
        family = next((i for i, prefix in enumerate(("cmr", "cmmi", "cmsy", "cmex")) if name.startswith(prefix)), None)
        if name.startswith("cmbsy"):
            family = 2
        parts = part_characters(RES / (name + ".tfm")) if name.startswith("cmex") else {}
        resources[name] = display_face(name, font_id, glyphs, encoding, family, parts, math_symbols, ams_aliases)
        # Keep the source Type 1 encoding names separately from Unicode aliases.
        # The generated CFF programs deliberately use slotN glyph names; PDF
        # text mappings need the original names (for example A or fi) instead.
        # Only this catalog has this source-name contract: virtual and bitmap
        # display catalogs require their own original-encoding provenance.
        resources[name]["glyphNames"] = list(encoding)
    (target / "cm-display.json").write_text(json.dumps(resources, separators=(",", ":"), ensure_ascii=True) + "\n")
    return inputs


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--source", type=Path, help="Directory containing the AMS Type 1 .pfb files")
    parser.add_argument("--output", type=Path, default=RES)
    parser.add_argument("--check", action="store_true", help="Validate original source digests and rebuild the bundled data")
    args = parser.parse_args()
    if args.check:
        with tempfile.TemporaryDirectory() as tmp:
            out = Path(tmp)
            actual = build(args.source, out)
            manifest = ROOT / "Notices/AMS-Type1-sources.sha256"
            recorded = {filename.removesuffix(".pfb"):sha for sha, filename in
                        (line.split() for line in manifest.read_text().splitlines())}
            if actual != recorded:
                raise SystemExit("The original AMS Type 1 files differ from the pinned inputs")
            if (out / "cm-display.json").read_bytes() != (args.output / "cm-display.json").read_bytes():
                raise SystemExit("The rebuilt Computer Modern assets differ")
            print(f"{len(actual)} original fonts and the rebuilt display assets match")
    else:
        for name, sha in build(args.source, args.output).items():
            print(sha, name + ".pfb")
