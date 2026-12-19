#!/usr/bin/env python3
"""Reproduce the upright BBM designs from TeX Live's original METAFONT inputs."""
import argparse
import base64
import hashlib
import json
from pathlib import Path
from tempfile import TemporaryDirectory

from build_companion_assets import metric_record
from companion_display import font_from_gf, mf_environment, read_gf, run_mf

ROOT = Path(__file__).resolve().parents[1]
RESOURCES = ROOT / "Sources/BarenCore/Resources"
DESIGNS = (5, 6, 7, 8, 9, 10, 12, 17)
SLOTS = {i: chr(i) for i in (*range(65, 91), *range(97, 123), 49, 50, 40, 41, 91, 93)}
COPYRIGHT = "Copyright 1993 Gilles F. Robert."
NOTICE = "You may freely use, modify and/or distribute this file."
CREDIT = "Baren display derivative of the upright BBM METAFONT output."


def build(texmf, work):
    env = mf_environment(texmf)
    run_mf(["-ini", "plain; input modes; dump"], work, env)
    files, faces, inputs = {}, {}, set()
    for design in DESIGNS:
        name = f"bbm{design}"
        run_mf(["&plain", r"\mode:=ljfour; mode_setup; input " + name], work, env)
        metric = texmf / "fonts/tfm/public/bbm" / f"{name}.tfm"
        inputs.add(metric)
        data = metric.read_bytes()
        if (work / metric.name).read_bytes() != data:
            raise ValueError(f"Installed and compiled TFM differ for {name}")
        files[RESOURCES / metric.name] = data
        raw = (work / f"{name}.600gf").read_bytes()
        masks, size, hppp, vppp = read_gf(raw)
        if masks.keys() != SLOTS.keys():
            raise ValueError(f"Unexpected BBM slots for {name}")
        ident = f"BarenBBM{design}"
        slots, font = font_from_gf(raw, ident + "v0", SLOTS, metric_record(data),
                                   notice=NOTICE, copyright_text=COPYRIGHT, credit=CREDIT)
        faces[name] = dict(id=ident, format="woff2", fonts=[base64.b64encode(font).decode("ascii")],
                           slots=slots, paths=[None] * 256,
                           bitmapPixelSizeEM=[1 / (size * hppp), 1 / (size * vppp)])
    for log in work.glob("*.fls"):
        for line in log.read_text().splitlines():
            if line.startswith("INPUT ") and line.endswith(".mf"):
                source = Path(line[6:]).resolve()
                source.relative_to(texmf)
                inputs.add(source)
    if not any(p.name == "blbbase.mf" for p in inputs):
        raise ValueError("Missing BBM source provenance")
    pins = "".join(hashlib.sha256(p.read_bytes()).hexdigest() + "  " +
                   p.relative_to(texmf).as_posix() + "\n" for p in sorted(inputs))
    files[ROOT / "Notices/BBM-sources.sha256"] = pins.encode()
    files[RESOURCES / "BarenBBMDisplay.json"] = (json.dumps(faces, separators=(",", ":")) + "\n").encode()
    return files


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--texmf", type=Path, required=True)
    parser.add_argument("--check", action="store_true")
    args = parser.parse_args()
    with TemporaryDirectory() as work:
        outputs = build(args.texmf.resolve(), Path(work))
    for path, content in outputs.items():
        if args.check:
            if not path.is_file() or content != path.read_bytes():
                raise SystemExit(f"Stale BBM resource: {path.name}")
        else:
            path.write_bytes(content)
    print(f"BBM: {len(DESIGNS)} designs, {len(SLOTS)} slots each")


if __name__ == "__main__":
    main()
