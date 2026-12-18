#!/usr/bin/env python3
"""Exercise the optional NewTX catalog with Swift, Python and static HTML."""
import argparse
import hashlib
import json
from pathlib import Path
import re
import subprocess
from tempfile import TemporaryDirectory

from newtx_catalog import load_catalog
from render_pages import export


TOOLS = Path(__file__).resolve().parent
SOURCE = r"""\documentclass{baren}
\pagestyle{empty}
\DeclareFontFamily{OT1}{ntxtlf}{}
\DeclareFontShape{OT1}{ntxtlf}{m}{n}{<->s*[.9]ntx-Regular-tlf-ot1}{}
\DeclareFontFamily{TS1}{ntxtlf}{}
\DeclareFontShape{TS1}{ntxtlf}{m}{n}{<->s*[.8]ts1-qtmr}{}
\begin{document}
\noindent{\usefont{OT1}{ntxtlf}{m}{n}AVfi\textdagger}Z
\end{document}
"""


def verify(cli, path, root):
    def run(command, expected=None):
        proc = subprocess.run(command, cwd=root, capture_output=True, timeout=60)
        error = proc.stderr.decode("utf-8", "replace")
        if (expected is None and proc.returncode) or (expected and (not proc.returncode or expected not in error)):
            raise ValueError(f"Unexpected command result {proc.returncode}: {error[:160]}")

    catalog = load_catalog(path)
    t1 = "ntx-Regular-tlf-t1"
    with_t1 = t1 in catalog["faces"]
    expanded = SOURCE.replace(r"\end{document}", r"\font\demo=ntx-Regular-tlf-t1 at 10pt\demo fi\char196\end{document}")
    entry = root / "main.tex"
    entry.write_text(expanded if with_t1 else SOURCE, encoding="utf-8")
    build = [cli, "build", "main.tex", "--font-profile", "computer-modern", "-o", "build"]
    supplied = ["--newtx-catalog", path]
    run(build + supplied)
    output = root / "build"
    html = output / "index.html"
    pages = output / "pages.json"
    document = json.loads(pages.read_bytes())
    summary = [(r["texFont"], r["sizeSP"], r["texSlot"]) for p in document["pages"] for r in p["runs"]]
    expected = [("ntx-Regular-tlf-ot1", 589820, slot) for slot in (65, 86, 12)]
    expected += [("ts1-qtmr", 524290, 132), ("cmr10", 655360, 90)]
    if with_t1:
        expected += [(t1, 655360, slot) for slot in (28, 196)]
    if summary != expected:
        raise ValueError("Unexpected physical NewTX glyphs")
    saved = (html.read_bytes(), pages.read_bytes(), (output / "current").resolve())
    run(build, "catalog required")
    run(build + supplied + supplied, "Supply one")
    run(build + ["--newtx-catalog", pages], "Unexpected NewTX")
    if not with_t1:
        entry.write_text(expanded, encoding="utf-8")
        run(build + supplied, "Missing NewTX display face " + t1)
    if saved != (html.read_bytes(), pages.read_bytes(), (output / "current").resolve()):
        raise ValueError("Failed build changed the previous export")

    python_html = root / "python.html"
    python_html.write_text(export(document, newtx_catalog=path), encoding="utf-8")
    static = root / "static.html"
    results = []
    for source in (html, python_html):
        text = source.read_text(encoding="utf-8")
        match = re.search(r"<script>window.BarenCM=(.*?);</script>", text)
        if not match:
            raise ValueError("Missing display data")
        faces = json.loads(match[1])
        if set(faces) != {name for name, _, _ in expected}:
            raise ValueError("Unexpected embedded font set")
        for name, face in faces.items():
            if name != "cmr10" and face != catalog["faces"][name]:
                raise ValueError("Changed NewTX display data")
        render = ["node", TOOLS / "prerender.mjs", source, "-o", static]
        run(render + supplied)
        result = static.read_bytes()
        if b"<script" in result or result.count(b"data-tex-font=") != len(expected):
            raise ValueError("Incomplete static HTML")
        results.append(result)
        run(render, "catalog required")
        run(render + ["--newtx-catalog", pages], "Unexpected NewTX")
        if static.read_bytes() != result:
            raise ValueError("Failed prerender changed the previous export")
    if results[0] != results[1]:
        raise ValueError("Swift and Python inputs produced different static HTML")
    return {"glyphs": len(expected), "staticSHA256": hashlib.sha256(results[0]).hexdigest()}


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--cli", type=Path, required=True)
    parser.add_argument("--newtx-catalog", type=Path, required=True)
    args = parser.parse_args()
    with TemporaryDirectory() as folder:
        print(json.dumps(verify(args.cli.resolve(), args.newtx_catalog.resolve(), Path(folder))))
