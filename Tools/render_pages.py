"""Export a Baren PageDocument to self-contained HTML with the shared renderer."""
import argparse
import base64
import json
from pathlib import Path

ASSETS = Path(__file__).resolve().parents[1] / "Sources/BarenCore/Resources"

def font_archives(assets, names):
    """Distribute EC's complete unchanged source with standalone font output."""
    if not any(name.startswith(('ec', 'tc')) for name in names):
        return ''
    archive = base64.b64encode((assets/'EC-Original.zip').read_bytes()).decode('ascii')
    return ('<details class="screen-only"><summary>Font sources</summary><p>'
            '<a download="EC-Original.zip" href="data:application/zip;base64,' + archive + '">'
            'Original EC font distribution and license (ZIP)</a></p></details>')

def stock_display(assets, names=None):
    """Load just the display catalogs used by these physical TeX font names."""
    fonts, notices = {}, []
    if names is None or "txsy" in names:
        fonts["txsy"] = json.loads((assets / "BarenTXRing.json").read_text())
    def catalog(name):
        if name == "txsy":
            return None
        if name.startswith("ppl"):
            return "BarenPSNFSSPalatinoDisplay"
        if name.startswith("ptm"):
            return "BarenPSNFSSTimesDisplay"
        if name.startswith(("lm", "rm-lm")):
            return "BarenLatinModernDisplay"
        if name.startswith("ec"):
            return "BarenECDisplay"
        if name.startswith("tc"):
            return "BarenCompanionDisplay"
        return "cm-display"
    for database, license_name in [("cm-display", "AMS-Fonts-OFL.txt"),
                                   ("BarenCompanionDisplay", "EC-Fonts-License.txt"),
                                   ("BarenECDisplay", "EC-Fonts-License.txt"),
                                   ("BarenLatinModernDisplay", "BarenLatinModern-License.txt"),
                                   ("BarenPSNFSSTimesDisplay", "BarenPSNFSSTimes-License.txt"),
                                   ("BarenPSNFSSPalatinoDisplay", "BarenPSNFSSPalatino-License.txt")]:
        requested = None if names is None else [name for name in names if catalog(name) == database]
        if requested == []:
            continue
        data = json.loads((assets/(database+".json")).read_text())
        fonts.update(data if requested is None else {name: data[name] for name in requested})
        notices.append((assets/license_name).read_text())
    return fonts, "\n\n".join(notices)


def export(document, assets=ASSETS, *, bitmap_origin="metafont"):
    if document.get("version") != 1 or document.get("units") != "sp" or not document.get("pages"):
        raise ValueError("Unsupported or empty Baren PageDocument")
    if bitmap_origin not in ("metafont", "dvipdfmx"):
        raise ValueError("Unsupported bitmap origin")
    html = (assets / "page.html").read_text()
    if bitmap_origin != "metafont":
        html = html.replace('<script type="application/json" id="baren-document">',
                            '<script type="application/json" id="baren-document" data-bitmap-origin="' + bitmap_origin + '">')
    html = html.replace("__BAREN_FONT_DATA__", base64.b64encode((assets / "cmunrm.otf").read_bytes()).decode())
    faces = {run.get("fontFace") for page in document["pages"] for run in page["runs"]}
    for face, marker, filename in (("bold", "__BAREN_BOLD_FONT_DATA__", "cmunbx.ttf"),
                                   ("slanted", "__BAREN_SLANTED_FONT_DATA__", "cmunsl.ttf")):
        if face in faces:
            html = html.replace(marker, base64.b64encode((assets / filename).read_bytes()).decode())
        else:
            html = "".join(line for line in html.splitlines(keepends=True) if marker not in line)
    names = {run["texFont"] for page in document["pages"] for run in page["runs"] if run.get("texFont")}
    if "txsy" in names and any(run.get("texFont") == "txsy" and run.get("texSlot") != 13
                               for page in document["pages"] for run in page["runs"]):
        raise ValueError("Unavailable TX display slot")
    if "smallCaps" in faces:
        names.add("cmcsc10")
    if "italic" in faces:
        names.add("cmti10")
    notice = (assets / "CMU-Fonts-OFL.txt").read_text()
    cm = {}
    japanese_fonts = {run["japaneseFont"] for page in document["pages"] for run in page["runs"] if run.get("japaneseFont")}
    for metrics, family, marker in (({"jis", "min5", "min6", "min7", "min8", "min9", "min10", "upjisr-h","ujlreq","ujlreq-jidori"},"BarenJPMincho","__BAREN_JP_FONT__"),
                                    ({"jisg", "goth5", "goth6", "goth7", "goth8", "goth9", "goth10", "upjisg-h","ujlreqg","ujlreqg-jidori"},"BarenJPGothic","__BAREN_JP_GOTHIC__")):
        if metrics & japanese_fonts:
            html = html.replace(marker, base64.b64encode((assets / (family + ".woff2")).read_bytes()).decode())
        else:
            html = "".join(line for line in html.splitlines(keepends=True) if marker not in line)
    if japanese_fonts:
        notice += "\n\n" + (assets / "HaranoAji-OFL.txt").read_text()
    if names:
        cm, stock_notice = stock_display(assets, sorted(names))
        notice += "\n\n" + stock_notice
    html = html.replace("__BAREN_FONT_ARCHIVES__", font_archives(assets, names))
    html = html.replace("__BAREN_CM_DISPLAY__", json.dumps(cm, separators=(",", ":")).replace("<", r"\u003c"))
    html = html.replace("__BAREN_FONT_LICENSE__", notice.replace("--","- -"))
    html = html.replace("__BAREN_RENDERER__", (assets/"render.js").read_text())
    return html.replace("__BAREN_PAGE_JSON__", json.dumps(document, ensure_ascii=False, separators=(",",":")).replace("<",r"\u003c"))

if __name__ == "__main__":
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("input",type=Path); ap.add_argument("-o","--output",type=Path,required=True)
    ap.add_argument("--bitmap-origin", choices=("metafont", "dvipdfmx"), default="metafont")
    args = ap.parse_args()
    args.output.write_text(export(json.loads(args.input.read_text()), bitmap_origin=args.bitmap_origin), encoding="utf-8")
