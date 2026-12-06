#!/usr/bin/env python3
"""Build Baren display assets from the EC text companion fonts in TeX Live."""
import argparse
import base64
import hashlib
import json
import tempfile
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
import struct

ROOT = Path(__file__).resolve().parents[1]
RES = ROOT / "Sources/BarenCore/Resources"
DESIGNS = ("0500", "0600", "0700", "0800", "0900", "1000", "1095", "1200", "1440", "1728", "2074", "2488")
FAMILIES = ("tcrm", "tcti", "tcsl", "tcbx")


def metric_record(data):
    """Pack all 256 original slots as width, height and depth fix_words."""
    table = bytearray()
    length, header, first, last, nw, nh = struct.unpack_from(">6H", data)
    if length * 4 > len(data) or last > 255:
        raise ValueError("Invalid TFM length or character range")
    char_base = (6 + header) * 4
    widths = char_base + (last - first + 1) * 4
    heights = widths + nw * 4
    depths = heights + nh * 4
    for slot in range(256):
        entry = char_base + 4 * (slot - first)
        if not first <= slot <= last or not data[entry]:
            table.extend(b"\x80\0\0\0" * 3)
            continue
        index, hd = data[entry:entry+2]
        for offset, n in [(widths, index), (heights, hd >> 4), (depths, hd & 15)]:
            table.extend(data[offset + n*4:offset + n*4 + 4])
    return table


def build_metrics(directory):
    """Read the original signed TFM fix_words without a floating-point conversion."""
    table = bytearray()
    digests = {}
    for family in FAMILIES:
        for design in DESIGNS:
            path = directory / (family + design + ".tfm")
            data = path.read_bytes()
            digests[path.name] = hashlib.sha256(data).hexdigest()
            table.extend(metric_record(data))
    return table, digests


def build_display(texmf, metrics, root, workers):
    from companion_display import font_from_gf, mf_environment, run_mf, symbol_inventory, read_gf
    env = mf_environment(texmf.resolve())
    inventory = symbol_inventory(ROOT / "Sources/BarenCore/TextCompanion.swift")
    run_mf(["-ini", "plain; input modes; dump"], root, env)
    names = [prefix + design for prefix in FAMILIES for design in DESIGNS]
    def build_one(item):
        i, name = item
        directory = root / name
        directory.mkdir()
        (directory / "plain.base").symlink_to(root / "plain.base")
        run_mf(["&plain", "\\mode:=ljfour; mode_setup; input " + name], directory, env)
        ident = "BarenCompanion" + str(i)
        raw = (directory / (name + ".600gf")).read_bytes()
        slots, data = font_from_gf(raw, ident + "v0", inventory, metrics[i*3072:(i+1)*3072])
        _, design, hppp, vppp = read_gf(raw)
        return name, {"id": ident, "format": "woff2", "fonts": [base64.b64encode(data).decode()],
                      "slots": slots, "paths": [None]*256,
                      "bitmapPixelSizeEM": [1 / (design * hppp), 1 / (design * vppp)]}
    with ThreadPoolExecutor(workers) as pool:
        fonts = dict(pool.map(build_one, enumerate(names)))
    sources = set()
    for logfile in root.rglob("*.fls"):
        for line in logfile.read_text().splitlines():
            if line.startswith("INPUT ") and line.endswith(".mf"):
                path = Path(line[6:]).resolve()
                if path.is_relative_to(texmf.resolve()):
                    sources.add(path)
    if not sources:
        raise ValueError("The METAFONT recorder did not report its source programs")
    source_pins = "".join(hashlib.sha256(p.read_bytes()).hexdigest() + " " +
                          str(p.relative_to(texmf.resolve())) + "\n" for p in sorted(sources))
    return fonts, source_pins


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--texmf", type=Path, required=True, help="TeX Live texmf-dist directory")
    parser.add_argument("--output", type=Path, default=RES)
    parser.add_argument("--metrics-only", action="store_true")
    parser.add_argument("--jobs", type=int, default=2)
    parser.add_argument("--check", action="store_true", help="Rebuild and verify source digests and output bytes")
    args = parser.parse_args()
    metrics, digests = build_metrics(args.texmf / "fonts/tfm/jknappen/ec")
    outputs = {"BarenCompanionMetrics.bin": metrics}
    manifest = "".join(digests[n] + " " + n + "\n" for n in sorted(digests))
    if not args.metrics_only:
        with tempfile.TemporaryDirectory() as tmp:
            database, source_pins = build_display(args.texmf, metrics, Path(tmp), args.jobs)
        outputs["BarenCompanionDisplay.json"] = (json.dumps(database, separators=(",", ":")) + "\n").encode()
    if not args.metrics_only:
        pin_file = ROOT / "Notices/EC-display-sources.sha256"
        if args.check:
            if pin_file.read_text() != source_pins:
                raise SystemExit("Original METAFONT source digests differ")
        else:
            pin_file.write_text(source_pins)
    if args.check:
        if (ROOT / "Notices/EC-metric-sources.sha256").read_text() != manifest:
            raise SystemExit("EC TFM digests differ from the pinned sources")
        for name, data in outputs.items():
            if (args.output/name).read_bytes() != data:
                raise SystemExit("Rebuilt data differs: " + name)
        print(f"{len(digests)} original metric digests and {len(outputs)} rebuilt assets match")
    else:
        for name, data in outputs.items():
            (args.output/name).write_bytes(data)
        print(manifest, end="")


if __name__ == "__main__":
    main()
