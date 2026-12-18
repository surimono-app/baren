#!/usr/bin/env python3
"""Build a local display catalog from a pinned TeX Live tree. No files are installed."""
import argparse
import hashlib
import json
from pathlib import Path
import re

from fontTools.t1Lib import T1Font
from fontTools.tfmLib import TFM

from build_cm_glyph_assets import display_face
from build_newtx_metrics import ROOT, SOURCES
from build_psnfss_times import VirtualGlyph, encoding
from newtx_catalog import BYTE_COUNT, FORMAT, checked_catalog
from newtx_vf import virtual_slots


DISPLAY_INPUTS = ROOT / "Notices/NewTX-display.json"


def checked_sources(tree):
    result = {}
    for manifest in (SOURCES, DISPLAY_INPUTS):
        for relative, expected in json.loads(manifest.read_text(encoding="utf-8")).items():
            path = tree / relative
            if path.name in result or hashlib.sha256(path.read_bytes()).hexdigest() != expected:
                raise ValueError("Duplicate or mismatched display input " + relative)
            result[path.name] = path
    return result


def read_map(paths):
    # The pinned faces use either a bare Type 1 font or a single reencoding.
    # Reject any transformation we would otherwise fail to reproduce.
    lines = {}
    for key, path in paths.items():
        if key.endswith(".map"):
            for line in path.read_text("latin1").splitlines():
                if line and line[0].isalnum():
                    lines.setdefault(line.split()[0], set()).add(line)
    return lines


def physical_font(paths, lines, name):
    line, = lines[name]
    match = re.fullmatch(r'(\S+)\s+(\S+)(?:\s+"\s*\S+\s+ReEncodeFont\s*"\s+<\[?(\S+\.enc))?\s+<(\S+\.pfb)\s*', line)
    if not match:
        raise ValueError("Unsupported font map for " + name)
    font = T1Font(str(paths[match[4]]))
    if font["FontName"] != match[2]:
        raise ValueError("PostScript name mismatch for " + name)
    if list(font["FontMatrix"]) != [0.001, 0, 0, 0.001, 0, 0]:
        raise ValueError("Unsupported FontMatrix for " + name)
    vector = encoding(paths[match[3]]) if match[3] else font["Encoding"]
    info = font["FontInfo"]
    notice = " ".join(str(info[k]) for k in ("Copyright", "Notice") if k in info)
    # This particular PFB omits a notice in its FontInfo dictionary.
    if name == "txex-bar" and not notice:
        notice = "txex-bar.pfb (2023) by Michael Sharpe, from NewTX 1.756."
    if len(vector) != 256 or not notice:
        raise ValueError("Missing encoding or notice for " + name)
    return font.getGlyphSet(), vector, notice


def build(tree):
    paths = checked_sources(tree)
    lines = read_map(paths)
    physical = {}
    faces = {}
    for filename in sorted(key for key in paths if key.endswith(".tfm")):
        name = filename[:-4]
        metrics = TFM(str(paths[filename]))
        vf = paths.get(name + ".vf")
        selected = (virtual_slots(vf.read_bytes(), metrics) if vf else
                    {slot: (name, slot, 0) for slot in metrics.chars})
        glyphs, vector = {}, [".notdef"] * 256
        sources = {}
        for slot, (device, code, offset) in sorted(selected.items()):
            if device not in physical:
                physical[device] = physical_font(paths, lines, device)
            outlines, labels, notice = physical[device]
            sources[device] = notice
            label = labels[code]
            if label == ".notdef" or label not in outlines:
                raise ValueError(f"Missing outline for {name}/{slot} in {device}/{code}: {label}")
            key = label if label not in glyphs else f"{label}.slot{slot}"
            vector[slot] = key
            glyphs[key] = glyph = VirtualGlyph(metrics.chars[slot]["width"])
            glyph.parts.append((outlines[label], (1, 0, 0, 1, offset * 1000 / 2**20, 0)))
        family = None
        aliases = {}
        if name.endswith("-tlf-t1"):
            # Use the Cork glyph names. OT1 aliases would map several
            # punctuation and ligature slots to the wrong characters.
            encoding_name = "t1nt"
            aliases = {("t1nt", 23): ["\u200b"], ("t1nt", 26): ["\u0237"],
                       ("t1nt", 32): ["\u2423"], ("t1nt", 223): ["\u1e9e"]}
        elif name.startswith(("ntx-", "ntxth-", "rm-qhv")):
            encoding_name = "cmr"
        elif name.startswith("ntxmi1"):
            encoding_name, family = "cmmi", 1
        elif name in ("ntxsy", "ntxsy5", "ntxsy7"):
            encoding_name, family = "cmsy", 2
        elif name == "ntxexx":
            encoding_name, family = "cmex", 3
        else:
            encoding_name = name
        font_id = "BarenLocal" + name.replace("-", "")
        notice = "\n".join(dict.fromkeys(sources.values()))
        faces[name] = display_face(
            encoding_name, font_id, glyphs, vector, family, {}, {}, aliases,
            copyright_text=notice, license_text="Local conversion. See original notices.",
            license_url="https://ctan.org/pkg/newtx")
    notices = ["Local conversion of Type 1 outlines and VF positions for Baren.",
               "See Notices/NewTX.md and the original licenses before distributing any output."]
    notices += [name + " " + face[2] for name, face in sorted(physical.items())]
    return {"format": FORMAT, "faces": faces, "notice": "\n".join(notices)}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("texmf", type=Path)
    parser.add_argument("--output", type=Path, required=True)
    args = parser.parse_args()
    catalog = build(args.texmf)
    data = json.dumps(catalog, ensure_ascii=False, sort_keys=True, separators=(",", ":")).encode() + b"\n"
    if len(data) != BYTE_COUNT:
        raise ValueError("Unexpected size for current NewTX catalog")
    checked_catalog(data)
    with args.output.open("xb") as output:
        output.write(data)
    print(len(catalog["faces"]), len(data), hashlib.sha256(data).hexdigest())


if __name__ == "__main__":
    main()
