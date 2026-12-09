#!/usr/bin/env python3
"""Compare finite vertical lastnodetype observations with original pdfTeX."""
import argparse
import json
from pathlib import Path

from compare_tex_document import ROOT
from verify_expl_quarks import verify

FIXTURES = ROOT / "Tests/Fixtures/last-node-type"
BOUNDARIES = {
    "17-boundary-horizontal.tex": "Lastnodetype in horizontal or unmodeled vertical material is unsupported",
    "18-boundary-hbox.tex": "Lastnodetype in horizontal mode is unsupported",
    "19-boundary-math.tex": "Lastnodetype in math mode is unsupported",
    "20-boundary-custom-output.tex": "Lastnodetype in the custom output page builder is unsupported",
}

if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--cli", required=True, type=Path)
    parser.add_argument("--texmf-dist", required=True, type=Path)
    parser.add_argument("--wasm", type=Path)
    parser.add_argument("--keep", type=Path)
    args = parser.parse_args()
    report = verify(
        args.cli.resolve(), args.texmf_dist.resolve(),
        args.wasm.resolve() if args.wasm else None,
        args.keep.resolve() if args.keep else None,
        fixtures=FIXTURES, boundary_reasons=BOUNDARIES, trace_prefix="NODE:",
        scope="Finite vertical-list lastnodetype: boxes, rules, glue, kerns, penalties, marks, insertions, "
              "whatsits, group state, copy/consume/removal, empty paragraphs and page transitions. "
              "Paragraph marks and insertions retain their line and migration order; ordinary whatsits remain boxed. "
              "Write expansion observes an empty list. Horizontal, math and custom-output "
              "builder queries remain explicit boundaries.",
    )
    print(json.dumps(report, indent=2))
    raise SystemExit(0 if report["allChecksPass"] else 1)
