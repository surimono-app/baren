#!/usr/bin/env python3
"""Measure ragged-right first-line indentation with pdfTeX and the bundled TFM."""
import json
import os
from pathlib import Path
import shutil
import subprocess
import tempfile

from dvi_import import read_document

ROOT = Path(__file__).resolve().parents[1]


def positions():
    fonts = ROOT / "Sources/BarenCore/Resources"
    fixtures = ROOT / "Tests/Fixtures/paragraph-indent"
    with tempfile.TemporaryDirectory(prefix="baren-indent-") as tmp:
        work = Path(tmp)
        for name in ["body.tex", "reference.tex"]:
            shutil.copyfile(fixtures / name, work / name)
        tex = shutil.which("pdftex")
        if tex is None:
            raise RuntimeError("pdfTeX is required to measure paragraph indentation")
        env = dict(os.environ, TFMFONTS=str(fonts), MKTEXTFM="0", MKTEXPK="0")
        subprocess.run([tex, "-ini", "-no-shell-escape", "-no-parse-first-line", "-halt-on-error",
                        "-interaction=nonstopmode", "reference.tex"], cwd=work, env=env, check=True,
                       stdout=subprocess.PIPE, stderr=subprocess.STDOUT, timeout=20)
        doc = read_document(work / "reference.dvi", fonts, (360*65536, 220*65536), origin=(0,0))
        runs = doc["pages"][0]["runs"]
        return [[r["xSP"], r["ySP"] - runs[0]["ySP"]] for r in runs]


if __name__ == "__main__":
    print(json.dumps(positions()))
