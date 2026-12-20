#!/usr/bin/env python3
"""Bundle the Swift/Wasm editor, worker, real reference pages and font into one HTML."""
import argparse
import base64
import gzip
import hashlib
import json
from pathlib import Path
from compiler_source import manifest_files, source_archive
from render_pages import stock_display
import re
import tempfile

ROOT = Path(__file__).resolve().parents[1]
WEB = ROOT / "Web"
RES = ROOT / "Sources" / "BarenCore" / "Resources"


def read(path):
    return path.read_text(encoding="utf-8")


def source_version(cli):
    """Identify this editor's source tree, independent of any user-loaded Wasm."""
    versions = re.findall(r'^private let version = "([0-9]+\.[0-9]+\.[0-9]+(?:-[0-9A-Za-z.-]+)?)"$',
                          cli, flags=re.MULTILINE)
    if len(versions) != 1:
        raise ValueError("Expected one Baren CLI version declaration")
    return versions[0]


def project(name):
    folder = ROOT / "Examples" / name
    names = sorted((file for file in folder.iterdir() if file.suffix in {".tex", ".cls", ".clo", ".sty", ".fd", ".bib", ".bst"}),
                   key=lambda file: (file.name != "main.tex", file.suffix != ".cls", file.name))
    return {file.name: read(file) for file in names}


REQUIRED_NOTICES = (
    "LICENSE",
    "THIRD_PARTY_NOTICES.md",
    "Sources/BarenCore/Resources/CMU-Fonts-OFL.txt",
    "Sources/BarenCore/Resources/BarenLatinModern-License.txt",
    "Examples/japanese-chapters/LICENSE-jsclasses.txt",
)


def is_notice(name):
    if name in REQUIRED_NOTICES:
        return True
    if name.startswith("Notices/"):
        return True
    return (name.startswith(("Sources/BarenCore/Resources/", "Sources/BarenCore/JapaneseTables/"))
            and name.lower().endswith(("-license.txt", "-ofl.txt")))


def offline_notices():
    # Display exact text, including "--" that cannot be preserved in an HTML comment.
    # Identical copies share a body but retain every source path.
    texts = {}
    archives = []
    entries = {name: raw for name, raw, _ in manifest_files(ROOT, include=is_notice)}
    for name in REQUIRED_NOTICES:
        if name not in entries:
            raise ValueError("Missing required notice: " + name)
        texts.setdefault(entries.pop(name), []).append(name)
    for name, raw in entries.items():
        if name.endswith(".zip"):
            filename = Path(name).name
            label = "Original EC font distribution and license (ZIP)" if filename == "ec-original.zip" else filename
            archives.append({"filename": filename, "label": label, "source": name,
                             "sha256": hashlib.sha256(raw).hexdigest(),
                             "base64": base64.b64encode(raw).decode("ascii")})
        else:
            texts.setdefault(raw, []).append(name)
    sections = ["Baren"]
    for raw, paths in texts.items():
        sections.append("\n".join(paths) + "\n\n" + raw.decode("utf-8"))
    for item in archives:
        sections.append(item["source"] + "\nThe complete original archive is included. Use the download button above to save it.")
    return "\n\n".join(sections), archives


def build(wasm):
    notices, archives = offline_notices()
    version = source_version(read(ROOT / "Sources/BarenCLI/main.swift"))
    assets = {
        "sourceVersion": version,
        "swift": project("fieldnote"),
        "bibliography": project("bibliography"),
        "readerTimes": project("psnfss-times"),
        "readerCode": project("reader-code"),
        "japaneseChapters": {**project("japanese-chapters"), "LICENSE-jsclasses.txt":
                             read(ROOT / "Examples/japanese-chapters/LICENSE-jsclasses.txt")},
        "readerExample": {"main.tex": read(ROOT/"Examples/reader-layout/playground.tex"),
                          "reading-note.tex": read(ROOT/"Examples/reader-layout/reading-note.tex")},
        "readerColumns": {"main.tex": read(ROOT/"Examples/reader-layout/playground-two-columns.tex"),
                          "reading-note.tex": read(ROOT/"Examples/reader-layout/reading-note.tex")},
        "compactHandout": json.loads(read(ROOT/"Examples/reader-layout/compact-platex-handout.json")),
        "readerDefaults": json.loads(read(ROOT/"Examples/reader-layout/a6.json")),
        "options": project("dispatch"),
        "japaneseBoxes": project("japanese-boxes"),
        "japaneseParagraphs": project("japanese-paragraphs"),
        "japaneseInlineMath": project("japanese-inline-math"),
        "typeproof": project("typeproof"),
        "displayglue": project("displayglue"),
        "references": project("references"),
        "linebreaks": project("linebreaks"),
        "contentsLab": project("contents-lab"),
        "computerModern": project("computer-modern"),
        "latinModern": project("latin-modern"),
        "reference": project("reference"),
        "proofs": {v: json.loads(read(ROOT / "Examples" / "compiled" / (v + ".json"))) for v in "AB"},
        "worker": read(WEB / "wasi-host.js") + "\n" + read(WEB / "worker.js"),
        "notices": notices,
        "noticeArchives": archives,
        "wasm": None,
    }
    # Two engine declarations share upstream jsreport and its license. Each
    # editor gets just its own entry text and the exact same class inputs.
    chapter = assets["japaneseChapters"]
    platex = chapter.pop("platex.tex")
    assets["platexChapters"] = {**chapter, "main.tex": platex}
    if wasm:
        raw = wasm.read_bytes()
        if raw[:8] != b"\0asm\x01\0\0\0":
            raise ValueError("Expected a WebAssembly 1 module")
        if len(raw) > 128 * 1024 * 1024:
            raise ValueError("Expected a module at most 128 MiB")
        assets["wasm"] = base64.b64encode(gzip.compress(raw, compresslevel=6, mtime=0)).decode("ascii")
        assets["wasmSHA256"] = hashlib.sha256(raw).hexdigest()
    stock_fonts, stock_notice = stock_display(RES)
    # Only inflate the Latin Modern designs actually used in the document.
    assets["latinModernFonts"] = {}
    for name in list(stock_fonts):
        if name.startswith(("lm", "rm-lm")):
            face = json.dumps(stock_fonts.pop(name), separators=(",", ":")).encode()
            packed = gzip.compress(face, compresslevel=6, mtime=0)
            assets["latinModernFonts"][name] = base64.b64encode(packed).decode("ascii")
    values = {
        "__BAREN_VERSION__": version,
        "__BAREN_JP_FONT__": base64.b64encode((RES / "BarenJPMincho.woff2").read_bytes()).decode("ascii"),
        "__BAREN_JP_GOTHIC__": base64.b64encode((RES / "BarenJPGothic.woff2").read_bytes()).decode("ascii"),
        "__SLANTED_FONT__": base64.b64encode((RES / "cmunsl.ttf").read_bytes()).decode("ascii"),
        "__BOLD_FONT__": base64.b64encode((RES / "cmunbx.ttf").read_bytes()).decode("ascii"),
        "__FONT__": base64.b64encode((RES / "cmunrm.otf").read_bytes()).decode("ascii"),
        "__BAREN_CM_DISPLAY__": json.dumps(stock_fonts, separators=(",", ":")).replace("<", r"\u003c"),
        "__FONT_LICENSE__": (read(RES / "CMU-Fonts-OFL.txt") + "\n" +
                             stock_notice).replace("--", "- -"),
        "__SOURCE_ZIP__": base64.b64encode(source_archive(ROOT)).decode("ascii") if wasm else "",
        "__ASSETS__": json.dumps(assets, separators=(",", ":"), ensure_ascii=False).replace("<", "\\u003c"),
        "__RENDERER__": read(RES / "render.js"),
        "__APP__": read(WEB / "app.js"),
    }
    return re.sub("|".join(map(re.escape,values)), lambda token: values[token[0]], read(WEB / "editor.html"))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--wasm", type=Path, help="Embed the compiled WASI command. If omitted, the page accepts a local .wasm.")
    parser.add_argument("-o", "--output", type=Path, default=ROOT / ".build/browser/Baren-Playground.html")
    args = parser.parse_args()
    html = build(args.wasm)
    args.output.parent.mkdir(parents=True,exist_ok=True)
    with tempfile.NamedTemporaryFile(mode="w", dir=args.output.parent, suffix=".tmp", encoding="utf-8", delete=False) as stream:
        temporary = Path(stream.name)
        try:
            stream.write(html)
        except BaseException:
            temporary.unlink(missing_ok=True)
            raise
    try:
        temporary.chmod(0o644)
        temporary.replace(args.output)
    finally:
        temporary.unlink(missing_ok=True)
    print(args.output, args.output.stat().st_size, "bytes")


if __name__ == "__main__":
    main()
