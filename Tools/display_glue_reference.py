#!/usr/bin/env python3
"""Measure natural display skip placement in the bundled specimen with pdfTeX INITEX."""
import argparse
import json
import os
from pathlib import Path
import shutil
import subprocess
import tempfile

from dvi_import import read_document

ROOT = Path(__file__).resolve().parents[1]
FONTS = ROOT / "Sources/BarenCore/Resources"


def relative_glyphs(document):
    """Split runs into glyph origins; only the repeated W can be a multi-glyph run."""
    if len(document["pages"]) != 1:
        raise ValueError("Expected a single page for the display glue specimen")
    runs = document["pages"][0]["runs"]
    x0, y0 = runs[0]["xSP"], runs[0]["ySP"]
    result = []
    for run in runs:
        text = run["text"]
        if not text or (len(text) > 1 and len(set(text)) != 1):
            raise ValueError(f"Unexpected run in fixed glyph specimen: {text!r}")
        step, remainder = divmod(run["advanceSP"], len(text))
        if remainder:
            raise ValueError(f"Indivisible advance for {text!r}")
        for i, char in enumerate(text):
            result.append(dict(text=char, xSP=run["xSP"]-x0+i*step, ySP=run["ySP"]-y0,
                               advanceSP=step))
    return result


def reference(measure_sp=None, parindent_sp=None):
    tex = shutil.which("pdftex")
    if tex is None:
        raise RuntimeError("pdfTeX is required to measure display glue")
    cm = Path(os.environ.get("TEXMFDIST", "/usr/share/texlive/texmf-dist")) / "fonts/tfm/public/cm"
    # A trailing search path separator keeps a working kpathsea installation's defaults.
    env = dict(os.environ, TFMFONTS=os.pathsep.join([str(FONTS), str(cm), ""]),
               MKTEXTFM="0", MKTEXPK="0")
    with tempfile.TemporaryDirectory(prefix="baren-display-") as folder:
        work = Path(folder)
        for file in (ROOT / "Examples/displayglue").iterdir():
            if file.suffix in [".tex", ".cls"]:
                shutil.copyfile(file, work / file.name)
        if measure_sp is not None:
            cls = work / "displayglue.cls"
            cls.write_text(cls.read_text().replace("{90pt}", f"{{{measure_sp}sp}}"))
        if parindent_sp is not None:
            with (work / "displayglue.cls").open("a") as cls:
                cls.write(f"\\parindent={parindent_sp}sp\n")
        shutil.copyfile(ROOT / "Tests/Fixtures/display-glue/reference.tex", work / "reference.tex")
        process = subprocess.run([tex, "-ini", "-no-shell-escape", "-no-parse-first-line", "-halt-on-error",
                                  "-interaction=nonstopmode", "reference.tex"], cwd=work, env=env,
                                 stdout=subprocess.PIPE, stderr=subprocess.STDOUT, timeout=20)
        if process.returncode:
            raise RuntimeError(process.stdout.decode(errors="replace"))
        dvi = read_document(work / "reference.dvi", FONTS, (160*65536, 400*65536), origin=(0,0))
        return relative_glyphs(dvi)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--measure-sp", type=int)
    parser.add_argument("--parindent-sp", type=int)
    parser.add_argument("--compare", type=Path, help="Require exact glyph placement equality with native or WASM pages.json")
    args = parser.parse_args()
    expected = reference(args.measure_sp, args.parindent_sp)
    if args.compare:
        observed = relative_glyphs(json.loads(args.compare.read_bytes()))
        if observed != expected:
            raise SystemExit(f"Glyph records differ\nreference {expected}\nobserved {observed}")
    print(json.dumps(expected, indent=2))
