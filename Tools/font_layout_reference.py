#!/usr/bin/env python3
"""Read the integer-sp DVI positions of the bundled, scaled TFM reference specimen."""
import argparse
import json
import os
from pathlib import Path
import shutil
import subprocess
import tempfile

from dvi_import import read_document

ROOT = Path(__file__).resolve().parents[1]


def reference_document(filename):
    tex = shutil.which("pdftex")
    if tex is None:
        raise RuntimeError("pdfTeX is required for the font-layout reference")
    fonts = ROOT / "Sources/BarenCore/Resources"
    fixture = ROOT / "Tests/Fixtures/font-layout" / filename
    with tempfile.TemporaryDirectory(prefix="baren-font-dvi-") as folder:
        work = Path(folder)
        shutil.copyfile(fixture, work / "reference.tex")
        env = dict(os.environ, TFMFONTS=str(fonts), MKTEXTFM="0", MKTEXPK="0")
        subprocess.run([tex,"-ini","-no-shell-escape","-no-parse-first-line","-halt-on-error",
                        "-interaction=nonstopmode","reference.tex"], cwd=work, env=env, check=True,
                       stdout=subprocess.PIPE, stderr=subprocess.STDOUT, timeout=20)
        return read_document(work / "reference.dvi", fonts, (360*65536,220*65536), origin=(0,0))


def positions():
    doc = reference_document("reference.tex")
    if len(doc["pages"]) != 1:
        raise ValueError("Expected a single-page reference")
    runs = doc["pages"][0]["runs"]
    x0, y0 = runs[0]["xSP"], runs[0]["ySP"]
    return [dict(text=r["text"], xSP=r["xSP"]-x0, ySP=r["ySP"]-y0,
                 advanceSP=r["advanceSP"], sizeSP=r["sizeSP"]) for r in runs]


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--vertical", action="store_true", help="Print the per-page absolute baselines in the vertical specimen")
    if parser.parse_args().vertical:
        doc = reference_document("vertical-reference.tex")
        result = [[r["ySP"] for r in page["runs"]] for page in doc["pages"]]
    else:
        result = positions()
    print(json.dumps(result, indent=2))
