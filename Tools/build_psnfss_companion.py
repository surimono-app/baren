#!/usr/bin/env python3
"""Build the PSNFSS Times and Courier TS1 text companion catalogs."""
import argparse
from dataclasses import replace
import json
from pathlib import Path
from tempfile import TemporaryDirectory

from build_cm_glyph_assets import RES, ROOT
from build_psnfss_courier import COURIER
from build_psnfss_times import TIMES, build
from companion_display import symbol_inventory

DISPLAY = 'BarenPSNFSSCompanionDisplay.json'
MANIFEST = ROOT / 'Notices/MANIFEST-BarenPSNFSSCompanion.sha256'
# These symbols are taken from the family itself under the stock TS1
# subset. Other commands can select a different family even if a VF
# happens to include an outline at that slot.
SUPPORTED = {36, 39, 42, 47, 61, 132, 133, 134, 135, 136, 137, 140, 151, 162, 163, 164, 165, 166, 167,
             169, 170, 172, 174, 176, 177, 178, 179, 181, 182, 183, 185, 186, 188, 189, 190, 191, 214, 246}


def generate(texmf, termes, cursor, target):
    symbols = symbol_inventory(ROOT / 'Sources/BarenCore/TextCompanion.swift')
    selected = {slot: symbols[slot] for slot in sorted(SUPPORTED)}
    inputs, catalog = {}, {}
    for family, names, otf, declaration in [
        (TIMES, ('ptmr8c', 'ptmri8c', 'ptmro8c', 'ptmb8c', 'ptmbi8c', 'ptmbo8c'), termes, 'ts1ptm.fd'),
        (COURIER, ('pcrr8c', 'pcrro8c', 'pcrb8c', 'pcrbo8c'), cursor, 'ts1pcr.fd'),
    ]:
        plan = replace(family, names=names, definitions=(declaration,), display_file=DISPLAY)
        manifest = build(texmf, otf, target, plan, companion=selected)
        for line in manifest.splitlines():
            digest, path = line.split()
            if inputs.setdefault(path, digest) != digest:
                raise ValueError('Inconsistent input: ' + path)
        faces = json.loads((target / DISPLAY).read_bytes())
        if set(faces) != set(names) or set(faces) & set(catalog):
            raise ValueError('Inconsistent TS1 face set')
        catalog.update(faces)
    (target / DISPLAY).write_text(json.dumps(catalog, separators=(',', ':')) + '\n')
    return ''.join(f'{digest}  {name}\n' for name, digest in sorted(inputs.items()))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--texmf-dist', type=Path, required=True)
    parser.add_argument('--termes', type=Path, required=True)
    parser.add_argument('--cursor', type=Path, required=True)
    parser.add_argument('--output', type=Path, default=RES)
    parser.add_argument('--check', action='store_true')
    args = parser.parse_args()
    with TemporaryDirectory() as tmp:
        target = Path(tmp)
        manifest = generate(args.texmf_dist, args.termes, args.cursor, target)
        if args.check:
            if MANIFEST.read_text() != manifest:
                raise SystemExit('PSNFSS TS1 inputs differ from recorded digests')
            actual = {p.name for pattern in ('ptm*8c.tfm', 'pcr*8c.tfm', DISPLAY)
                      for p in args.output.glob(pattern)}
            if actual != {p.name for p in target.iterdir()}:
                raise SystemExit('Unexpected PSNFSS TS1 asset set')
            for path in target.iterdir():
                if path.read_bytes() != (args.output / path.name).read_bytes():
                    raise SystemExit('Rebuilt asset differs: ' + path.name)
            print('Ten original PSNFSS TS1 metrics and their companion outlines match.')
        else:
            for path in target.iterdir():
                (args.output / path.name).write_bytes(path.read_bytes())
            MANIFEST.write_text(manifest)


if __name__ == '__main__':
    main()
