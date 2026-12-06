#!/usr/bin/env python3
"""Install the pinned jlreq JFMs and check the browser's horizontal VF packet coverage."""
import argparse
from hashlib import sha256
from pathlib import Path
import struct
import tempfile

from build_japanese_display import TABLES, direct_shift, virtual_packets

ROOT = TABLES.parents[2]
METRICS = ("ujlreq", "ujlreq-v", "ujlreq-jidori", "ujlreq-v-jidori")


def generate(tree, dest, manifest):
    inputs = {}
    def read(path):
        data = path.read_bytes()
        inputs[path.relative_to(tree).as_posix()] = sha256(data).hexdigest()
        return data
    for name in METRICS:
        path = tree/"fonts/tfm/public/jlreq"
        data = read(path/(name+".tfm"))
        if read(path/(name.replace("ujlreq", "ujlreqg")+".tfm")) != data:
            raise ValueError(f"Gothic and Mincho metrics diverged for {name}")
        (dest/(name+".tfm")).write_bytes(data)

    coverage = {}
    for first, last, shift in struct.iter_unpack(">HHi", (TABLES/"display.dat").read_bytes()):
        for code in range(first,last+1):
            coverage[code] = shift
    for name, physical in (("ujlreq", b"uprml-h"), ("ujlreqg", b"upgbm-h"),
                           ("ujlreq-jidori", b"uprml-h"), ("ujlreqg-jidori", b"upgbm-h")):
        vf = read(tree/"fonts/vf/public/jlreq"/(name+".vf"))
        packets = dict(virtual_packets(vf, physical))
        # The font subsets shipped with Baren define the audited selector range.
        # Every packet in that range must select the same Unicode glyph.
        shifts = {code:direct_shift(packets[code],code) for code in coverage}
        differences = {code:new for code,new in shifts.items() if new != coverage[code]}
        if differences != {0x2010:-393216}:
            raise ValueError(f"Unexpected horizontal ink shifts in {name}: {differences}")
    manifest.write_text("".join(f"{digest}  {key}\n" for key,digest in sorted(inputs.items())))
    return len(coverage)


if __name__ == "__main__":
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("--japanese-dist",type=Path,required=True)
    p.add_argument("--check",action="store_true")
    args = p.parse_args()
    manifest = ROOT/"Notices/jlreq-font-sources.sha256"
    if args.check:
        with tempfile.TemporaryDirectory() as temp:
            dest = Path(temp)
            count = generate(args.japanese_dist,dest,dest/manifest.name)
            for name in [v+".tfm" for v in METRICS]:
                if (dest/name).read_bytes() != (TABLES/name).read_bytes():
                    raise SystemExit("Bundled JFM differs: "+name)
            if manifest.read_bytes() != (dest/manifest.name).read_bytes():
                raise SystemExit("Reference JFM or VF input differs")
    else:
        count = generate(args.japanese_dist,TABLES,manifest)
    print(f"{len(METRICS)*2} physical JFMs, 4 horizontal VFs, {count} covered code points per VF")
