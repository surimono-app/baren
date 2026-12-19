#!/usr/bin/env python3
"""Build mathptmx display data locally from the pinned reference TeX tree."""
import argparse
from hashlib import sha256
from io import BytesIO
import json
from pathlib import Path

from psnfss_f0 import Missing, operator_recipes
from psnfss_f0_local import _evaluate_type1, _glyph_ink, _times_vector
from psnfss_f1 import LetterFace, letter_recipes
from psnfss_f23 import ONE, Symbol, SymbolPiece, symbol_recipes
from psnfss_vf import VFBindingError
from psnfss_vpl import VirtualGlyph
from psnfss_math_catalog import FORMAT, checked_catalog

MANIFEST = Path(__file__).resolve().parents[1] / "Notices/PSNFSS-Times/math-display.json"
FAMILIES = ("cmr", "cmmi", "cmsy", "cmex")
# Exact map rows in the reference subset. Only psyro uses SlantFont.
SOURCES = {
    "cmr10": ("CMR10", "cmr10"),
    "cmmi10": ("CMMI10", "cmmi10"),
    "cmsy10": ("CMSY10", "cmsy10"),
    "cmex10": ("CMEX10", "cmex10"),
    "rsfs10": ("rsfs10", "rsfs10"),
    "psyr": ("StandardSymL", "usyr"),
    "psyro": ("StandardSymL", "usyr"),
    "ptmr8r": ("NimbusRomNo9L-Regu", "utmr8a"),
    "ptmri8r": ("NimbusRomNo9L-ReguItal", "utmri8a"),
}


def check_mapping(data):
    # Inspect only the required declarations. Never execute a map program.
    found = set()
    for line in data.decode("latin1").splitlines():
        fields = line.split()
        if not fields or fields[0] not in SOURCES:
            continue
        key = fields[0]
        name, pfb = SOURCES[key]
        extra = ""
        if key == "psyro":
            extra = '".167 SlantFont" '
        elif key.endswith("8r"):
            extra = '"TeXBase1Encoding ReEncodeFont" <8r.enc '
        # The reference and updmap differ in whitespace inside quotes.
        actual = [part.split() for part in line.split('"')]
        expected = [part.split() for part in f"{key} {name} {extra}<{pfb}.pfb".split('"')]
        if key in found or actual != expected:
            raise VFBindingError("Unexpected PSNFSS math map entry: " + key)
        found.add(key)
    if found != SOURCES.keys():
        raise VFBindingError("Incomplete PSNFSS math map")


def checked_sources(tree, pdftex_map=None):
    # Keep the verified bytes. Never reopen a file by name after checking it.
    files = {}
    for relative, expected in json.loads(MANIFEST.read_text(encoding="utf-8")).items():
        name = Path(relative).name
        if name == "pdftex.map" and pdftex_map is not None:
            check_mapping(pdftex_map.read_bytes())
            continue
        data = (tree / relative).read_bytes()
        if name in files or sha256(data).hexdigest() != expected:
            raise VFBindingError("Mismatched PSNFSS display input: " + name)
        files[name] = data
    if pdftex_map is None:
        check_mapping(files["pdftex.map"])
    return files


def recipes(files, name):
    tfm, vf = files[name + ".tfm"], files[name + ".vf"]
    mapping = files["psnfss.map"]
    if name == "zptmcm7t":
        result = operator_recipes(tfm, vf, psnfss_map=mapping, psyr=files["psyr.tfm"],
                                  ptmr8r=files["ptmr8r.tfm"], cmr10=files["cmr10.tfm"])
        return {n: r if isinstance(r, Missing) else Symbol(r.virtual_advance, tuple(
            SymbolPiece(p.role.value, ONE, p.slot, p.x) for p in r.pieces)) for n, r in result.items()}
    if name == "zptmcm7m":
        result = letter_recipes(tfm, vf, psnfss_map=mapping, psyro=files["psyro.tfm"],
                                cmmi10=files["cmmi10.tfm"], ptmri8r=files["ptmri8r.tfm"])
        return {n: r if isinstance(r, Missing) else Symbol(r.virtual_advance, (
            SymbolPiece(r.face.value, ONE, r.slot, r.x),)) for n, r in result.items()}
    if name not in ("zptmcm7y", "zptmcm7v"):
        raise VFBindingError("Unknown PSNFSS math role")
    physical = {k[:-4]: v for k, v in files.items() if k.endswith(".tfm")}
    return symbol_recipes(tfm, vf, physical, large=name == "zptmcm7v")


def physical_faces(files):
    times = _times_vector(files["8r.enc"])
    result = {}
    for role, (name, pfb) in SOURCES.items():
        font, glyphs = _evaluate_type1(files[pfb + ".pfb"])
        vector = times if role.endswith("8r") else font["Encoding"]
        if (font["FontName"] != name or font["FontType"] != 1 or font["PaintType"] != 0
                or tuple(font["FontMatrix"]) != (0.001, 0, 0, 0.001, 0, 0) or len(vector) != 256):
            raise VFBindingError("Wrong PSNFSS math outline metadata: " + role)
        result[role] = (vector, glyphs, font["FontInfo"]["Notice"])
    return result


def virtual_glyph(recipe, physical):
    glyph = VirtualGlyph(recipe.virtual_advance / ONE)
    for p in recipe.pieces:
        vector, outlines, _ = physical[p.font]
        label = vector[p.slot]
        if label == ".notdef" or label not in outlines:
            raise VFBindingError("Missing PSNFSS math outline: " + p.font)
        scale = p.scale / ONE
        skew = LetterFace.SLANTED_SYMBOL.map_slant_milli / 1000 if p.font == "psyro" else 0
        glyph.parts.append((_glyph_ink(outlines, label),
                            (scale, 0, skew * scale, scale, p.x * 1000 / ONE, 0)))
    return glyph


def logical_name(family, slot, recipe, logical, physical):
    if slot < 128:
        return logical[slot]
    # Only OT1 Lslash and lslash are encoded above slot 127.
    address = {138: 6, 170: 7}.get(slot)
    if family != 0 or address is None or recipe.pieces != (SymbolPiece("ptmr8r", ONE, address),):
        raise VFBindingError("Unexpected extended PSNFSS math slot")
    return physical["ptmr8r"][0][address]


def build(tree, pdftex_map=None):
    from fontTools.tfmLib import TFM
    from build_cm_glyph_assets import display_face, math_symbol_aliases, part_aliases

    files = checked_sources(tree, pdftex_map)
    physical = physical_faces(files)
    symbols = math_symbol_aliases()
    faces = {}
    for family, suffix in enumerate("tmyv"):
        name = "zptmcm7" + suffix
        encoding = FAMILIES[family]
        # The logical encoding supplies Unicode aliases only. Every outline
        # and transform comes from the actual physical address in the VF.
        logical = physical[encoding + "10"][0]
        vector = [".notdef"] * 256
        glyphs = {}
        used = set()
        for slot, recipe in recipes(files, name).items():
            if isinstance(recipe, Missing):
                continue
            label = logical_name(family, slot, recipe, logical, physical)
            # Use U+03A9 once. Swift keys compare the AGL ohm sign and
            # uppercase omega as canonically equivalent.
            if label == "Omega":
                label = "uni03A9"
            if label == ".notdef" or label in glyphs:
                raise VFBindingError("Invalid PSNFSS math alias: " + name)
            vector[slot] = label
            glyphs[label] = virtual_glyph(recipe, physical)
            used.update(p.font for p in recipe.pieces)
        parts = part_aliases(TFM(BytesIO(files[name + ".tfm"])).chars) if family == 3 else {}
        notice = "\n".join(dict.fromkeys(physical[f][2] for f in sorted(used)))
        faces[name] = display_face(
            encoding, "BarenLocal" + name, glyphs, vector, family, parts, symbols, {},
            copyright_text=notice, license_text="Local conversion. See original notices.",
            license_url="https://ctan.org/pkg/psnfss")
    notices = ["Local conversion of PSNFSS virtual math fonts for Baren.",
               "See Notices/PSNFSS-Times/Original-PSNFSS.md and the original font licenses."]
    notices += [role + " " + face[2] for role, face in sorted(physical.items())]
    return {"format": FORMAT, "faces": faces, "notice": "\n".join(notices)}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("texmf", type=Path)
    parser.add_argument("--pdftex-map", type=Path, help="Explicit pdftex.map with all nine reference mappings")
    parser.add_argument("--output", type=Path, required=True)
    args = parser.parse_args()
    catalog = build(args.texmf, args.pdftex_map)
    data = json.dumps(catalog, ensure_ascii=False, sort_keys=True, separators=(",", ":")).encode() + b"\n"
    checked_catalog(data)
    with args.output.open("xb") as output:
        output.write(data)
    print(len(catalog["faces"]), len(data), sha256(data).hexdigest())


if __name__ == "__main__":
    main()
