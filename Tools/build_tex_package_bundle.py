#!/usr/bin/env python3
"""Generate pinned LaTeX bundles with optional graphics and document packages, or verify a local bundle."""

from __future__ import annotations

import argparse
from hashlib import sha256
from io import BytesIO
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import tarfile
import tempfile
from zipfile import ZipFile


TOOLS = Path(__file__).resolve().parent
SOURCE_NAME = "latex2e-original-2024-11-01-PL2.zip"
SOURCE_HASH = "51a62e5a4f088d8f6ff83a0343ce8e575446493b27a3e6eecd92820d582197d3"
SOURCE_ROOT = "latex2e-release-2024-11-01-PL2"
SOURCE = TOOLS.parent / "Notices" / "LaTeX-base" / SOURCE_NAME
# Catalog names are logical package owners. TeX searches the generated TDS paths.
PACKAGES = {
    "latex-classes": ("base", ("unpack",)),
    "amsmath": ("required/amsmath", ("amsgen", "amsmath", "amstext", "amsbsy", "amsopn", "amscd", "amsxtra")),
}


PINS = TOOLS / "texlive-2024.json"
ARCHIVE_FOLDER = Path("Notices/texlive-2024")
RUNTIME = ("latex.tar.xz", "amsmath.tar.xz")
ORIGINALS = ("latex.source.tar.xz", "amsmath.source.tar.xz", "amsmath.doc.tar.xz")


GRAPHICS_PINS = TOOLS / "texlive-graphics-2024.json"
GRAPHICS = ("graphics", "graphics-cfg", "graphics-def")
GRAPHICS_PACKAGES = (*GRAPHICS, "ifthen")
GRAPHICS_RUNTIME = tuple(name + ".tar.xz" for name in GRAPHICS)
GRAPHICS_DOCS = tuple(name + ".doc.tar.xz" for name in GRAPHICS)


ESSENTIALS_PINS = TOOLS / "texlive-essentials-2024.json"
# Keep the allowlist smaller than the original archives. An original may
# include unrelated executables, documentation or files with other terms.
ESSENTIALS = {
    "amscls": ("amsthm",),
    "booktabs": ("booktabs",),
    "geometry": ("geometry",),
    "iftex": ("ifetex", "ifluatex", "ifpdf", "iftex", "ifvtex", "ifxetex"),
    "tools": ("array", "calc", "dcolumn", "delarray", "indentfirst", "longtable", "tabularx", "verbatim", "xspace"),
}
ESSENTIALS_RUNTIME = tuple(name + ".tar.xz" for name in ESSENTIALS)
ESSENTIALS_DOCS = tuple(name + ".doc.tar.xz" for name in ESSENTIALS)
ESSENTIALS_SOURCES = tuple(name + ".source.tar.xz" for name in ESSENTIALS if name != "iftex")
ESSENTIALS_NOTICES = (
    "doc/latex/amscls/00LICENSE.txt", "doc/latex/amscls/README", "doc/latex/amscls/manifest.txt",
    "doc/latex/booktabs/README", "doc/latex/geometry/README.md", "doc/latex/geometry/changes.txt",
    "doc/generic/iftex/README.md", "doc/latex/tools/README.md", "doc/latex/tools/manifest.txt",
)


PUBLICATION_PINS = TOOLS / "texlive-publications-2024.json"
# TeX inputs and the releases they depend on. Keep package identities
# separate from filenames (e.g. color.sty belongs to graphics).
PUBLICATIONS = {
    "amscls": ("amsart.cls amsbook.cls amsproc.cls amsthm.sty", "amsfonts amsmath"),
    "amsfonts": ("amsfonts.sty amssymb.sty ueuf.fd umsa.fd umsb.fd", ""),
    "colortbl": ("colortbl.sty", "graphics tools"),
    "epstopdf-pkg": ("epstopdf-base.sty", "graphics grfext infwarerr kvoptions latexconfig pdftexcmds"),
    "grfext": ("grfext.sty", "infwarerr kvdefinekeys"),
    "infwarerr": ("infwarerr.sty", ""),
    "kvdefinekeys": ("kvdefinekeys.sty", "ltxcmds"),
    "kvoptions": ("kvoptions-patch.sty kvoptions.sty", "graphics kvsetkeys ltxcmds"),
    "kvsetkeys": ("kvsetkeys.sty", "infwarerr"),
    "latexconfig": ("epstopdf-sys.cfg", ""),
    "ltxcmds": ("ltxcmds.sty", ""),
    "pdftexcmds": ("pdftexcmds.sty", "iftex infwarerr ltxcmds"),
    "xcolor": ("svgnam.def x11nam.def xcolor-2022-06-12.sty xcolor.sty", "graphics"),
}
PUBLICATION_GENERIC = {"infwarerr", "kvdefinekeys", "ltxcmds", "pdftexcmds"}
# The amscls archives are already present. latexconfig has no separate
# source or documentation archive in this distribution.
PUBLICATION_RUNTIME = tuple(p + ".tar.xz" for p in PUBLICATIONS if p != "amscls")
PUBLICATION_DOCS = tuple(p + ".doc.tar.xz" for p in PUBLICATIONS if p not in {"amscls", "latexconfig"})
PUBLICATION_SOURCES = tuple(p.replace(".doc.", ".source.") for p in PUBLICATION_DOCS)
PUBLICATION_NOTICES = (
    "doc/fonts/amsfonts/OFL-FAQ.txt",
    "doc/fonts/amsfonts/OFL.txt",
    "doc/fonts/amsfonts/README",
    "doc/latex/colortbl/README.txt",
    "doc/latex/epstopdf-pkg/README.md",
    "doc/latex/grfext/README.md",
    "doc/latex/infwarerr/README.md",
    "doc/latex/kvdefinekeys/README.md",
    "doc/latex/kvoptions/README.md",
    "doc/latex/kvsetkeys/README.md",
    "doc/generic/ltxcmds/README.md",
    "doc/generic/pdftexcmds/README.md",
    "doc/latex/xcolor/README.md",
)

BIBLIOGRAPHY_PINS = TOOLS / "texlive-bibliography-2024.json"
BIBLIOGRAPHY = {
    "bibtex": ("abbrv.bst", "alpha.bst", "plain.bst", "unsrt.bst"),
    "natbib": ("abbrvnat.bst", "natbib.sty", "plainnat.bst", "unsrtnat.bst"),
}
BIBLIOGRAPHY_RUNTIME = ("bibtex.tar.xz", "natbib.tar.xz")
BIBLIOGRAPHY_DOCS = ("bibtex.doc.tar.xz", "natbib.doc.tar.xz")
BIBLIOGRAPHY_NOTICES = ("doc/bibtex/base/README", "doc/latex/natbib/README.1st", "doc/latex/natbib/README.v831b")


DOCUMENT_PINS = TOOLS / "texlive-documents-2024.json"
DOCUMENTS = {
    "caption": ("caption-ams-smf.sto caption.sty caption3.sty ltcaption.sty subcaption.sty", "graphics"),
    "fancyhdr": ("fancyhdr.sty", ""),
    "jsclasses": ("jsarticle.cls jsbook.cls jslogo.sty jsreport.cls", "type1cm"),
    "listings": ("listings.cfg listings.sty lstlang1.sty lstlang2.sty lstlang3.sty lstmisc.sty lstpatch.sty", "graphics"),
    "tools": ("array.sty calc.sty dcolumn.sty delarray.sty indentfirst.sty longtable.sty multicol.sty "
              "tabularx.sty verbatim.sty xspace.sty", ""),
    "type1cm": ("type1cm.sty", ""),
}
# The full tools archives (including multicol) already belong to the essentials tier.
DOCUMENT_PACKAGES = tuple(name for name in DOCUMENTS if name != "tools")
DOCUMENT_RUNTIME = tuple(name + ".tar.xz" for name in DOCUMENT_PACKAGES)
DOCUMENT_DOCS = tuple(name + ".doc.tar.xz" for name in DOCUMENT_PACKAGES)
DOCUMENT_SOURCES = tuple(name + ".source.tar.xz" for name in DOCUMENT_PACKAGES)
DOCUMENT_NOTICES = (
    "doc/latex/caption/README", "doc/latex/fancyhdr/README", "doc/latex/listings/README",
    "doc/latex/type1cm/type1cm.txt", "doc/platex/jsclasses/LICENSE", "doc/platex/jsclasses/README.md",
)


EXTRA_CLASS_PINS = TOOLS / "texlive-classes-2024.json"
EXTRA_CLASSES = {
    "exam": ("exam.cls", "ifthen latex-classes"),
    "koma-script": ("scrartcl.cls scrbase.sty scrbook.cls scrkbase.sty scrlfile-hook.sty scrlfile.sty scrlogo.sty "
                    "scrreprt.cls scrsize10pt.clo scrsize11pt.clo scrsize12pt.clo tocbasic.sty typearea.sty", "graphics"),
}
# The KOMA-Script archive also contains its documentation and sources.
EXTRA_CLASS_ARCHIVES = ("exam.tar.xz", "exam.doc.tar.xz", "koma-script.tar.xz")
EXTRA_CLASS_NOTICES = (
    "doc/latex/exam/README", "doc/latex/koma-script/MANIFEST.md", "doc/latex/koma-script/README.md",
    "doc/latex/koma-script/lppl-de.txt", "doc/latex/koma-script/lppl.txt",
)


ACADEMIC_PINS = TOOLS / "texlive-academic-2024.json"
# Only the name-reference support from hyperref is supplied in this tier.
# The base utilities come from the archive already checked for the classes.
ACADEMIC = {
    "latex-base": ("atbegshi-ltx.sty atveryend-ltx.sty fontenc.sty inputenc.sty latin1.def latin9.def "
                   "shortvrb.sty t1cmr.fd t1cmss.fd t1cmtt.fd t1enc.def utf8.def", ""),
    "carlisle": ("remreset.sty", ""),
    "etoolbox": ("etoolbox.def etoolbox.sty", ""),
    "gettitlestring": ("gettitlestring.sty", "kvoptions"),
    "hyperref": ("nameref.sty", "gettitlestring refcount"),
    "l3backend": ("l3backend-dvipdfmx.def l3backend-dvips.def l3backend-pdftex.def", ""),
    "l3kernel": ("expl3.sty", "l3backend"),
    "l3packages": ("xparse-2018-04-12.sty xparse-2020-10-01.sty xparse-generic.tex xparse.sty", "l3kernel"),
    "oberdiek": ("aliascnt.sty", "carlisle"),
    "refcount": ("refcount.sty", "infwarerr ltxcmds"),
    "textcase": ("textcase.sty", ""),
    "xpatch": ("xpatch.sty", "etoolbox l3packages"),
    "elsarticle": ("elsarticle.cls", "etoolbox graphics l3packages latex-base latex-classes natbib"),
    "llncs": ("llncs.cls", "latex-classes oberdiek tools"),
    # Let the file lookup bind nameref.sty. An exact edge to the partial hyperref
    # would reject a complete release explicitly chosen by the host.
    "memoir": ("mem10.clo mem11.clo mem12.clo mem14.clo mem17.clo mem20.clo mem25.clo mem30.clo mem36.clo "
               "mem48.clo mem60.clo mem9.clo memhfixc.sty memoir.cls",
               "booktabs iftex latex-base textcase tools xpatch"),
}
# Names from the same archive that must never be offered as bundled inputs.
HYPERREF_PROJECT_MEMBERS = (
    "backref.sty hdvipdfm.def hdvips.def hdvipson.def hdviwind.def hluatex.def hpdftex.def htex4ht.cfg "
    "htex4ht.def htexture.def hvtex.def hvtexhtm.def hvtexmrk.def hxetex.def hyperref-patches.sty "
    "hyperref.sty hypertex.def minitoc-hyper.sty nohyperref.sty ntheorem-hyper.sty pd1enc.def "
    "pdfmark.def psdextra.def puarenc.def puenc-extra.def puenc.def puvnenc.def xr-hyper.sty"
).split()
ACADEMIC_PACKAGES = tuple(name for name in ACADEMIC if name != "latex-base")
ACADEMIC_RUNTIME = tuple(name + ".tar.xz" for name in ACADEMIC_PACKAGES)
ACADEMIC_DOCS = tuple(name + ".doc.tar.xz" for name in ACADEMIC_PACKAGES)
ACADEMIC_SOURCES = tuple(name + ".source.tar.xz" for name in ACADEMIC_PACKAGES
                         if name not in {"etoolbox", "llncs"})
ACADEMIC_NOTICES = (
    "doc/latex/carlisle/README.txt",
    "doc/latex/elsarticle/README",
    "doc/latex/elsarticle/manifest.txt",
    "doc/latex/etoolbox/README.md",
    "doc/latex/gettitlestring/README.md",
    "doc/latex/hyperref/README.md",
    "doc/latex/hyperref/manifest.txt",
    "doc/latex/l3backend/README.md",
    "doc/latex/l3kernel/README.md",
    "doc/latex/l3packages/README.md",
    "doc/latex/llncs/README.md",
    "doc/latex/memoir/README",
    "doc/latex/oberdiek/README.md",
    "doc/latex/refcount/README.md",
    "doc/latex/textcase/README",
    "doc/latex/xpatch/README",
)
# TDS paths and package identities are independent. Pin the exceptions in
# code so a manifest cannot choose an arbitrary output directory.
ACADEMIC_TDS = {
    "latex-base": "latex/base",
    "gettitlestring": "generic/gettitlestring",
    "l3packages": "latex/l3packages/xparse",
}


# The full original stays in Notices. Only text packages and the OT1,
# T1 and TS1 definitions for these three families enter the search path.
PSNFSS_PINS = TOOLS / "texlive-psnfss-2024.json"
PSNFSS_ORIGINAL = Path("Notices/PSNFSS-Times/psnfss-original.zip")
PSNFSS_SHA256 = "c289f1e38254201e4d16a2782814cb4d41c5ce8beed5cd193164493c72adbe71"
PSNFSS_RUNTIME = ("psnfss.tar.xz", "psnfss.doc.tar.xz")
PSNFSS_NOTICES = ("doc/latex/psnfss/README", "doc/latex/psnfss/manifest.txt")
PSNFSS = {
    "psnfss": (
        "courier.sty helvet.sty ot1pcr.fd ot1phv.fd ot1ptm.fd t1pcr.fd t1phv.fd t1ptm.fd times.sty "
        "ts1pcr.fd ts1phv.fd ts1ptm.fd", ""),
}
# Other members still belong to this release when a project supplies them.
PSNFSS_PROJECT_MEMBERS = (
    "8rbch.fd 8rpag.fd 8rpbk.fd 8rpcr.fd 8rphv.fd 8rpnc.fd 8rppl.fd 8rptm.fd 8rput.fd 8rpzc.fd "
    "avant.sty bookman.sty chancery.sty charter.sty mathpazo.sty mathpple.sty mathptm.sty "
    "mathptmx.sty newcent.sty omlbch.fd omlpag.fd omlpbk.fd omlpcr.fd omlphv.fd omlpnc.fd omlppl.fd "
    "omlptm.fd omlptmcm.fd omlput.fd omlpzc.fd omlzplm.fd omlzpple.fd omlztmcm.fd omsbch.fd "
    "omspag.fd omspbk.fd omspcr.fd omsphv.fd omspnc.fd omsppl.fd omsptm.fd omsput.fd omspzc.fd "
    "omspzccm.fd omszplm.fd omszpple.fd omsztmcm.fd omxpsycm.fd omxzplm.fd omxzpple.fd omxztmcm.fd "
    "ot1bch.fd ot1pag.fd ot1pbk.fd ot1pnc.fd ot1ppl.fd ot1pplj.fd ot1pplx.fd ot1ptmcm.fd ot1put.fd "
    "ot1pzc.fd ot1zplm.fd ot1zpple.fd ot1ztmcm.fd palatino.sty pifont.sty t1bch.fd t1pag.fd "
    "t1pbk.fd t1pnc.fd t1ppl.fd t1pplj.fd t1pplx.fd t1put.fd t1pzc.fd ts1bch.fd ts1pag.fd ts1pbk.fd "
    "ts1pnc.fd ts1ppl.fd ts1pplj.fd ts1pplx.fd ts1put.fd ts1pzc.fd ufplm.fd ufplmbb.fd upsy.fd "
    "upzd.fd utopia.sty"
).split()


def texlive_pins() -> tuple[bytes, dict[str, tuple[str, int]]]:
    """Only the inventory shipped with this checkout can authorize inputs."""
    inventory = PINS.read_bytes()
    entries = json.loads(inventory)["archives"]
    if set(entries) != set(RUNTIME + ORIGINALS):
        raise ValueError("Unexpected TeX Live archive list")
    return inventory, {name: (entry["sha256"], entry["bytes"]) for name, entry in entries.items()}


def metadata() -> dict[Path, bytes]:
    # Keep the original release notices stable when the usage guide changes.
    snapshot = checked_file(SOURCE, SOURCE_HASH, 12 << 20)
    result = {
        Path("catalog.json"): (TOOLS / "tex-package-catalog.json").read_bytes(),
        Path("Notices") / SOURCE_NAME: snapshot,
    }
    with ZipFile(BytesIO(snapshot)) as archive:
        for path in ("base/legal.txt", "base/lppl.txt", "base/manifest.txt",
                     "required/amsmath/README.md", "required/amsmath/manifest.txt"):
            result[Path("Notices") / path] = archive.read(SOURCE_ROOT + "/" + path)
    return result


def validate_graphics(extra: dict, latex_revision: int) -> None:
    """Keep each driver, notice and release tied to one pinned revision."""
    archives = extra["archives"]
    if set(archives) != {*GRAPHICS_RUNTIME, *GRAPHICS_DOCS, "graphics.source.tar.xz"}:
        raise ValueError("Unexpected graphics archive list")
    versions = {name: f"2024-r{archives[name + '.tar.xz']['revision']}" for name in GRAPHICS}
    for filename, entry in archives.items():
        if versions[filename.split(".")[0]] != f"2024-r{entry['revision']}":
            raise ValueError(f"Mixed graphics archive revisions for {filename}")
    # rotating.sty needs ifthen.sty from the already pinned LaTeX archive.
    # Give it its own identity so existing class locks remain valid.
    versions["ifthen"] = f"2024-r{latex_revision}"
    releases = {r["id"]["package"]: r for r in extra["releases"]}
    if len(extra["releases"]) != len(GRAPHICS_PACKAGES) or releases.keys() != set(GRAPHICS_PACKAGES):
        raise ValueError("Unexpected graphics releases")
    for name, release in releases.items():
        expected = {"package": name, "version": versions[name], "origin": "bundled",
                    "location": "texlive-" + versions[name]}
        dependencies = ([{"package": dep, "version": versions[dep]} for dep in GRAPHICS_PACKAGES[1:]]
                        if name == "graphics" else [])
        if release["id"] != expected or release["dependencies"] != dependencies:
            raise ValueError(f"Unexpected graphics release or dependency for {name}")


def validate_essentials(extra: dict, graphics: dict) -> None:
    """Check the extension against the graphics release and the original archives."""
    archives = extra["archives"]
    if set(archives) != set(ESSENTIALS_RUNTIME + ESSENTIALS_DOCS + ESSENTIALS_SOURCES):
        raise ValueError("Unexpected essentials archive list")
    if set(extra["notices"]) != set(ESSENTIALS_NOTICES):
        raise ValueError("Unexpected essentials notices")
    revisions = {owner: archives[owner + ".tar.xz"]["revision"] for owner in ESSENTIALS}
    for filename, entry in archives.items():
        if entry["revision"] != revisions[filename.split(".")[0]]:
            raise ValueError(f"Mixed essentials archive revisions for {filename}")

    releases = {r["id"]["package"]: r for r in extra["releases"]}
    if len(extra["releases"]) != len(ESSENTIALS) or releases.keys() != ESSENTIALS.keys():
        raise ValueError("Unexpected essentials releases")
    # Preserve the exact version strings of the corresponding installable releases.
    versions = {name: f"2024-r{rev}" for name, rev in revisions.items()}
    versions.update(booktabs="1.61803398", iftex="1.0g")
    graphics_version = f"2024-r{graphics['archives']['graphics.tar.xz']['revision']}"
    for name, release in releases.items():
        expected = {"package": name, "version": versions[name], "origin": "bundled",
                    "location": f"texlive-2024-r{revisions[name]}"}
        dependencies = [{"package": "graphics", "version": graphics_version},
                        {"package": "iftex", "version": versions["iftex"]}] if name == "geometry" else []
        if release["id"] != expected or release["dependencies"] != dependencies:
            raise ValueError(f"Unexpected essentials release or dependency for {name}")
        if [item["path"] for item in release["files"]] != [stem + ".sty" for stem in ESSENTIALS[name]]:
            raise ValueError(f"Unexpected essentials files for {name}")


def extend_releases(extra: dict, catalog: dict, *, label: str, packages: dict, required: tuple,
                    notices: tuple, existing: str | None = None, suffix: str = "",
                    inherited: dict[str, int] | None = None, versions_by_name: dict[str, str] | None = None) -> None:
    """Validate a supplement and any extension of an existing release, preserving its files."""
    archives = extra["archives"]
    if set(archives) != set(required):
        raise ValueError(f"Unexpected {label} archive list")
    if set(extra["notices"]) != set(notices):
        raise ValueError(f"Unexpected {label} notices")
    revisions = dict(inherited or {})
    for name in packages:
        if name != existing and name not in revisions:
            revisions[name] = archives[name + ".tar.xz"]["revision"]
    for filename, entry in archives.items():
        if entry["revision"] != revisions[filename.split(".")[0]]:
            raise ValueError(f"Mixed {label} archive revisions for {filename}")
    current = {r["id"]["package"]: r for r in catalog["releases"]}
    added = {r["id"]["package"]: r for r in extra["releases"]}
    overlap = {existing} if existing is not None else set()
    if (len(added) != len(extra["releases"]) or set(added) != set(packages)
            or current.keys() & added.keys() != overlap):
        raise ValueError(f"Unexpected {label} releases")
    versions = {name: r["id"]["version"] for name, r in current.items()}
    versions.update({name: f"2024-r{revision}" for name, revision in revisions.items()})
    # etoolbox can also be an explicitly selected external release. Its
    # upstream version is shared, its location still records the revision.
    versions.update(versions_by_name or {})
    for name, (paths, dependencies) in packages.items():
        release = added[name]
        # A lock on the previous subset must not silently accept a larger file set.
        location = ("texlive-" + versions[name] + suffix if name == existing
                    else f"texlive-2024-r{revisions[name]}")
        expected = {"package": name, "version": versions[name], "origin": "bundled", "location": location}
        deps = [{"package": dep, "version": versions[dep]} for dep in dependencies.split()]
        if release["id"] != expected or release["dependencies"] != deps:
            raise ValueError(f"Unexpected {label} release or dependency for {name}")
        if [item["path"] for item in release["files"]] != paths.split():
            raise ValueError(f"Unexpected {label} files for {name}")
    if existing is None:
        return
    if any(item not in added[existing]["files"] for item in current[existing]["files"]):
        raise ValueError(f"The {existing} extension would replace an existing input")
    catalog["releases"].remove(current[existing])


def validate_bibliography(extra: dict, catalog: dict) -> None:
    archives = extra["archives"]
    required = BIBLIOGRAPHY_RUNTIME + BIBLIOGRAPHY_DOCS + ("natbib.source.tar.xz",)
    if set(archives) != set(required):
        raise ValueError("Unexpected bibliography archive list")
    if set(extra["notices"]) != set(BIBLIOGRAPHY_NOTICES):
        raise ValueError("Unexpected bibliography notices")
    releases = {r["id"]["package"]: r for r in extra["releases"]}
    if (len(releases) != len(extra["releases"]) or set(releases) != set(BIBLIOGRAPHY)
            or any(r["id"]["package"] in releases for r in catalog["releases"])):
        raise ValueError("Unexpected bibliography releases")
    for owner, paths in BIBLIOGRAPHY.items():
        revision = archives[owner + ".tar.xz"]["revision"]
        if any(a["revision"] != revision for name, a in archives.items() if name.startswith(owner + ".")):
            raise ValueError(f"Mixed bibliography archive revisions for {owner}")
        version = f"2024-r{revision}"
        expected = {"package": owner, "version": version, "origin": "bundled", "location": "texlive-" + version}
        release = releases[owner]
        if release["id"] != expected or release["dependencies"] != []:
            raise ValueError(f"Unexpected bibliography release or dependency for {owner}")
        if tuple(item["path"] for item in release["files"]) != paths:
            raise ValueError(f"Unexpected bibliography files for {owner}")


def plan(*, texlive: bool, graphics: bool, essentials: bool = False,
         publications: bool = False, bibliography: bool = False,
         documents: bool = False, extra_classes: bool = False,
         academic: bool = False, psnfss: bool = False) -> tuple[dict[Path, bytes], dict[str, tuple[str, int]]]:
    """Select a complete local inventory. The existing two releases keep their identities."""
    if psnfss and not graphics:
        raise ValueError("PSNFSS inputs require --with-graphics for keyval")
    if academic and not extra_classes:
        raise ValueError("Academic inputs require --with-extra-classes")
    if extra_classes and not documents:
        raise ValueError("Additional classes require --with-documents")
    if documents and not bibliography:
        raise ValueError("Document inputs require --with-bibliography")
    if bibliography and not publications:
        raise ValueError("Bibliography inputs require --with-publications")
    if publications and not essentials:
        raise ValueError("Publication inputs require --with-essentials")
    if essentials and not graphics:
        raise ValueError("Document essentials require --with-graphics for keyval")
    if graphics and not texlive:
        raise ValueError("Graphics inputs require the local TeX Live archive set")
    files = metadata()
    if not texlive:
        return files, {}
    index, pins = texlive_pins()
    files[ARCHIVE_FOLDER / PINS.name] = index
    if graphics:
        original = json.loads(index)
        catalog = json.loads(files[Path("catalog.json")])
        sources = (GRAPHICS_PINS, ESSENTIALS_PINS) if essentials else (GRAPHICS_PINS,)
        if publications:
            sources += (PUBLICATION_PINS,)
        if bibliography:
            sources += (BIBLIOGRAPHY_PINS,)
        if documents:
            sources += (DOCUMENT_PINS,)
        if extra_classes:
            sources += (EXTRA_CLASS_PINS,)
        if academic:
            sources += (ACADEMIC_PINS,)
        if psnfss:
            sources += (PSNFSS_PINS,)
            files[PSNFSS_ORIGINAL] = checked_file(TOOLS.parent / PSNFSS_ORIGINAL, PSNFSS_SHA256, 2 << 20)
        for source in sources:
            supplement = source.read_bytes()
            extra = json.loads(supplement)
            if any(original[key] != extra[key] for key in ("distribution", "databaseSHA256")):
                raise ValueError("Mixed TeX Live distributions")
            if source == GRAPHICS_PINS:
                validate_graphics(extra, original["archives"]["latex.tar.xz"]["revision"])
                graphics_info = extra
            elif source == ESSENTIALS_PINS:
                validate_essentials(extra, graphics_info)
            elif source == PUBLICATION_PINS:
                extend_releases(extra, catalog, label="publication", packages=PUBLICATIONS,
                                required=PUBLICATION_RUNTIME + PUBLICATION_DOCS + PUBLICATION_SOURCES,
                                notices=PUBLICATION_NOTICES, existing="amscls", suffix="-classes")
            elif source == BIBLIOGRAPHY_PINS:
                validate_bibliography(extra, catalog)
            elif source == DOCUMENT_PINS:
                extend_releases(extra, catalog, label="document", packages=DOCUMENTS,
                                required=DOCUMENT_RUNTIME + DOCUMENT_DOCS + DOCUMENT_SOURCES,
                                notices=DOCUMENT_NOTICES, existing="tools", suffix="-columns")
            elif source == EXTRA_CLASS_PINS:
                extend_releases(extra, catalog, label="extra class", packages=EXTRA_CLASSES,
                                required=EXTRA_CLASS_ARCHIVES, notices=EXTRA_CLASS_NOTICES)
            elif source == ACADEMIC_PINS:
                extend_releases(extra, catalog, label="academic", packages=ACADEMIC,
                                required=ACADEMIC_RUNTIME + ACADEMIC_DOCS + ACADEMIC_SOURCES,
                                notices=ACADEMIC_NOTICES,
                                inherited={"latex-base": original["archives"]["latex.tar.xz"]["revision"]},
                                versions_by_name={"etoolbox": "2.5l"})
                for release in extra["releases"]:
                    if release["id"]["package"] == "hyperref":
                        if release.get("projectMembers") != HYPERREF_PROJECT_MEMBERS:
                            raise ValueError("Unexpected hyperref project members")
                    elif "projectMembers" in release:
                        raise ValueError("Unexpected academic project members")
                catalog["formatVersion"] = 2
            elif source == PSNFSS_PINS:
                extend_releases(extra, catalog, label="PSNFSS", packages=PSNFSS,
                                required=PSNFSS_RUNTIME + ("psnfss.source.tar.xz",), notices=PSNFSS_NOTICES)
                if extra["releases"][0].get("projectMembers") != PSNFSS_PROJECT_MEMBERS:
                    raise ValueError("Unexpected PSNFSS project members")
                catalog["formatVersion"] = 2
            for name, entry in extra["archives"].items():
                if name in pins:
                    raise ValueError(f"Duplicate TeX Live archive {name}")
                pins[name] = entry["sha256"], entry["bytes"]
            files[ARCHIVE_FOLDER / source.name] = supplement
            catalog["releases"].extend(extra["releases"])
        catalog["releases"].sort(key=lambda release: release["id"]["package"])
        files[Path("catalog.json")] = (json.dumps(catalog, indent=2) + "\n").encode()
    return files, pins


def inputs(catalog: bytes) -> dict[Path, tuple[Path, str]]:
    """Map each output to a generated input and the trusted digest."""
    result = {}
    names = set()
    for release in json.loads(catalog)["releases"]:
        owner = release["id"]["package"]
        if owner in BIBLIOGRAPHY:
            source = "base" if owner == "bibtex" else owner
        elif owner in ACADEMIC:
            source = ACADEMIC_TDS.get(owner, "latex/" + owner)
        elif owner in DOCUMENT_PACKAGES or owner in EXTRA_CLASSES or owner in PSNFSS:
            source = owner
        elif owner == "ifthen":
            source = "base"
        else:
            source = owner if owner in GRAPHICS or owner in ESSENTIALS or owner in PUBLICATIONS else PACKAGES[owner][0]
        pattern = r"[a-z0-9][a-z0-9-]*\.(sty|def|ltx|cfg)" if owner in GRAPHICS else r"[a-z0-9]+\.(cls|clo|sty)"
        if owner in PUBLICATIONS:
            pattern = r"[a-z0-9][a-z0-9-]*\.(cls|sty|cfg|def|fd)"
        for item in release["files"]:
            name = item["path"]
            if owner in BIBLIOGRAPHY:
                allowed = name in BIBLIOGRAPHY[owner]
            elif owner in DOCUMENT_PACKAGES:
                allowed = name in DOCUMENTS[owner][0].split()
            elif owner in EXTRA_CLASSES:
                allowed = name in EXTRA_CLASSES[owner][0].split()
            elif owner in ACADEMIC:
                allowed = name in ACADEMIC[owner][0].split()
            elif owner in PSNFSS:
                allowed = name in PSNFSS[owner][0].split()
            else:
                allowed = re.fullmatch(pattern, name)
            if not allowed or name in names:
                raise ValueError(f"Invalid or duplicate TeX input {name}")
            names.add(name)
            tree = "generic" if owner == "iftex" or owner in PUBLICATION_GENERIC else "latex"
            if owner == "jsclasses":
                tree = "platex"
            if owner in ACADEMIC:
                path = Path("texmf/tex") / source / name
            elif name.endswith(".bst"):
                path = Path("texmf/bibtex/bst") / source / name
            else:
                path = Path("texmf/tex") / tree / Path(source).name / name
            result[path] = (Path(source) / name, item["sha256"])
    return result


def members(files: dict[Path, bytes]) -> dict[Path, str]:
    expected = {name: digest for name, (_, digest) in inputs(files[Path("catalog.json")]).items()}
    graphics = files.get(ARCHIVE_FOLDER / GRAPHICS_PINS.name)
    if graphics is not None:
        digests = json.loads(graphics)["readmeSHA256"]
        for name in GRAPHICS:
            expected[ARCHIVE_FOLDER / "doc/latex" / name / "README.md"] = digests[name]
    essentials = files.get(ARCHIVE_FOLDER / ESSENTIALS_PINS.name)
    if essentials is not None:
        notices = json.loads(essentials)["notices"]
        for path in ESSENTIALS_NOTICES:
            expected[ARCHIVE_FOLDER / path] = notices[path]
    publications = files.get(ARCHIVE_FOLDER / PUBLICATION_PINS.name)
    if publications is not None:
        notices = json.loads(publications)["notices"]
        for path in PUBLICATION_NOTICES:
            expected[ARCHIVE_FOLDER / path] = notices[path]
    bibliography = files.get(ARCHIVE_FOLDER / BIBLIOGRAPHY_PINS.name)
    if bibliography is not None:
        notices = json.loads(bibliography)["notices"]
        for path in BIBLIOGRAPHY_NOTICES:
            expected[ARCHIVE_FOLDER / path] = notices[path]
    documents = files.get(ARCHIVE_FOLDER / DOCUMENT_PINS.name)
    if documents is not None:
        notices = json.loads(documents)["notices"]
        for path in DOCUMENT_NOTICES:
            expected[ARCHIVE_FOLDER / path] = notices[path]
    classes = files.get(ARCHIVE_FOLDER / EXTRA_CLASS_PINS.name)
    if classes is not None:
        notices = json.loads(classes)["notices"]
        for path in EXTRA_CLASS_NOTICES:
            expected[ARCHIVE_FOLDER / path] = notices[path]
    academic = files.get(ARCHIVE_FOLDER / ACADEMIC_PINS.name)
    if academic is not None:
        notices = json.loads(academic)["notices"]
        for path in ACADEMIC_NOTICES:
            expected[ARCHIVE_FOLDER / path] = notices[path]
    psnfss = files.get(ARCHIVE_FOLDER / PSNFSS_PINS.name)
    if psnfss:
        notices = json.loads(psnfss)["notices"]
        for path in PSNFSS_NOTICES:
            expected[ARCHIVE_FOLDER / path] = notices[path]
    return expected


def checked_file(path: Path, digest: str, limit: int) -> bytes:
    if path.is_symlink() or not path.is_file() or path.stat().st_size > limit:
        raise ValueError(f"Expected a regular file within the size limit at {path}")
    data = path.read_bytes()
    if sha256(data).hexdigest() != digest:
        raise ValueError(f"SHA-256 mismatch for {path}")
    return data


def verify(directory: Path, *, texlive: bool = False, graphics: bool = False,
           essentials: bool = False, publications: bool = False, bibliography: bool = False,
           documents: bool = False, extra_classes: bool = False, academic: bool = False,
           psnfss: bool = False) -> bytes:
    # Never trust a catalog supplied by the bundle being checked.
    meta, pins = plan(texlive=texlive, graphics=graphics,
                       essentials=essentials, publications=publications, bibliography=bibliography,
                       documents=documents, extra_classes=extra_classes, academic=academic, psnfss=psnfss)
    expected = {name: (sha256(data).hexdigest(), len(data)) for name, data in meta.items()}
    expected.update({path: (digest, 1 << 20) for path, digest in members(meta).items()})
    expected.update({ARCHIVE_FOLDER / name: spec for name, spec in pins.items()})
    directories = {parent for path in expected for parent in path.parents}
    for folder in sorted(directories, key=lambda p: len(p.parts)):
        current = directory / folder
        if current.is_symlink() or not current.is_dir():
            raise ValueError(f"Missing or linked directory {current}")
        for child in current.iterdir():
            relative = folder / child.name
            if relative not in expected and relative not in directories:
                raise ValueError(f"Unexpected bundle member {relative}")
    for name, (digest, limit) in expected.items():
        checked_file(directory / name, digest, limit)
    return meta[Path("catalog.json")]


def unpack(source: Path, pdftex: str) -> None:
    for folder, jobs in PACKAGES.values():
        work = source / folder
        # Read DocStrip and the installers from this release, including when
        # the developer has a newer TeX installation or a personal texmf tree.
        env = {
            "PATH": os.environ.get("PATH", os.defpath),
            "HOME": str(source.parent),
            "TEXINPUTS": os.pathsep.join((".", os.path.relpath(source / "base", work))),
            "openin_any": "p",
            "openout_any": "p",
        }
        for job in jobs:
            command = [pdftex, "-ini", "-no-shell-escape", "-interaction=nonstopmode", "-halt-on-error",
                       r"\catcode9=10 \input " + job + ".ins"]
            run = subprocess.run(command, cwd=work, env=env, stdin=subprocess.DEVNULL,
                                 stdout=subprocess.PIPE, stderr=subprocess.STDOUT, timeout=120)
            if run.returncode:
                raise ValueError(f"Could not unpack {job}.ins\n" + run.stdout[-1024:].decode(errors="replace"))


def from_texlive(directory: Path, files: dict[Path, bytes], pins: dict[str, tuple[str, int]]) -> None:
    """Copy the selected inputs into TDS paths, keeping the originals separate."""
    if directory.is_symlink() or not directory.is_dir():
        raise ValueError(f"Expected a directory of TeX Live archives at {directory}")
    for name, (digest, limit) in pins.items():
        files[ARCHIVE_FOLDER / name] = checked_file(directory / name, digest, limit)

    # Check every archive before opening one. Read only the files named by
    # the pinned catalog, plus the upstream notices for the selected releases.
    expected = members(files)
    selected = RUNTIME
    if ARCHIVE_FOLDER / GRAPHICS_PINS.name in files:
        selected += GRAPHICS_RUNTIME + GRAPHICS_DOCS
    if ARCHIVE_FOLDER / ESSENTIALS_PINS.name in files:
        selected += ESSENTIALS_RUNTIME + ESSENTIALS_DOCS
    if ARCHIVE_FOLDER / PUBLICATION_PINS.name in files:
        selected += PUBLICATION_RUNTIME + PUBLICATION_DOCS
    if ARCHIVE_FOLDER / BIBLIOGRAPHY_PINS.name in files:
        selected += BIBLIOGRAPHY_RUNTIME + BIBLIOGRAPHY_DOCS
    if ARCHIVE_FOLDER / DOCUMENT_PINS.name in files:
        selected += DOCUMENT_RUNTIME + DOCUMENT_DOCS
    if ARCHIVE_FOLDER / EXTRA_CLASS_PINS.name in files:
        selected += EXTRA_CLASS_ARCHIVES
    if ARCHIVE_FOLDER / ACADEMIC_PINS.name in files:
        selected += ACADEMIC_RUNTIME + ACADEMIC_DOCS
    if ARCHIVE_FOLDER / PSNFSS_PINS.name in files:
        selected += PSNFSS_RUNTIME
    for name in selected:
        prefix = ARCHIVE_FOLDER if name.endswith(".doc.tar.xz") else Path("texmf")
        with tarfile.open(fileobj=BytesIO(files[ARCHIVE_FOLDER / name]), mode="r:xz") as archive:
            for member in archive:
                # The bibtex containers include a TDS root. Other packages use paths relative to it.
                relative = member.name.removeprefix("texmf-dist/") if name.startswith("bibtex.") else member.name
                # Only the pinned notices from this combined archive are exposed beside the original.
                if name == "koma-script.tar.xz" and relative.startswith("doc/"):
                    path = ARCHIVE_FOLDER / relative
                else:
                    path = prefix / relative
                if path not in expected:
                    continue
                owner = path.parent.name
                if owner == "base":
                    # The two base directories belong to different packages.
                    bib_dirs = (Path("texmf/bibtex/bst/base"), ARCHIVE_FOLDER / "doc/bibtex/base")
                    owner = "bibtex" if path.parent in bib_dirs else "latex"
                if path.parent == Path("texmf/tex/latex/l3packages/xparse"):
                    owner = "l3packages"
                if owner != name.split(".")[0]:
                    raise ValueError(f"Wrong archive for {member.name}")
                if path in files or not member.isfile() or member.size > 1 << 20:
                    raise ValueError(f"Unexpected TeX Live member {member.name}")
                stream = archive.extractfile(member)
                if stream is None:
                    raise ValueError(f"Missing TeX Live member {member.name}")
                with stream:
                    data = stream.read()
                if sha256(data).hexdigest() != expected[path]:
                    raise ValueError(f"SHA-256 mismatch for {member.name}")
                files[path] = data
    missing = expected.keys() - files.keys()
    if missing:
        raise ValueError(f"Missing TeX Live member {min(missing)}")


def build(directory: Path, *, archives: Path | None = None, graphics: bool = False,
           essentials: bool = False, publications: bool = False, bibliography: bool = False,
           documents: bool = False, extra_classes: bool = False, academic: bool = False,
           psnfss: bool = False) -> bytes:
    if directory.exists() or directory.is_symlink():
        raise FileExistsError(f"Choose a new directory for the bundle. Already present at {directory}")
    if not directory.parent.is_dir():
        raise NotADirectoryError(f"Choose an existing parent folder for {directory}")
    files, pins = plan(texlive=archives is not None, graphics=graphics,
                       essentials=essentials, publications=publications, bibliography=bibliography,
                       documents=documents, extra_classes=extra_classes, academic=academic, psnfss=psnfss)
    if archives is not None:
        from_texlive(archives, files, pins)
    else:
        pdftex = shutil.which("pdftex")
        if not pdftex:
            raise ValueError("Building a bundle requires pdftex. Checking an existing bundle works without it.")
        snapshot = files[Path("Notices") / SOURCE_NAME]
        with tempfile.TemporaryDirectory() as temporary:
            # Only the exact upstream archive pinned above is eligible to run.
            with ZipFile(BytesIO(snapshot)) as archive:
                archive.extractall(temporary)
            root = Path(temporary) / SOURCE_ROOT
            unpack(root, pdftex)
            for name, (original, digest) in inputs(files[Path("catalog.json")]).items():
                files[name] = checked_file(root / original, digest, 1 << 20)

    # Claim a fresh directory after checking all inputs. Publish the index last.
    catalog = files.pop(Path("catalog.json"))
    directory.mkdir()
    for path, data in files.items():
        (directory / path).parent.mkdir(parents=True, exist_ok=True)
        with (directory / path).open("xb") as output:
            output.write(data)
    with (directory / "catalog.json").open("xb") as output:
        output.write(catalog)
    return verify(directory, texlive=archives is not None, graphics=graphics,
                       essentials=essentials, publications=publications, bibliography=bibliography,
                       documents=documents, extra_classes=extra_classes, academic=academic, psnfss=psnfss)


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--check", action="store_true", help="Check a bundle generated by pdftex")
    mode.add_argument("--from-texlive", type=Path, metavar="DIR",
                      help="Read pinned local TeX Live 2024 archives")
    mode.add_argument("--check-texlive", action="store_true",
                      help="Check a bundle including its TeX Live 2024 archives without running TeX")
    parser.add_argument("--with-graphics", action="store_true",
                        help="Include graphics, graphics-cfg, graphics-def and ifthen in TeX Live mode")
    parser.add_argument("--with-essentials", action="store_true",
                        help="Add amsthm, booktabs, geometry, iftex and selected tools (requires --with-graphics)")
    parser.add_argument("--with-publications", action="store_true",
                        help="Add AMS classes and color and graphics support (requires --with-essentials)")
    parser.add_argument("--with-bibliography", action="store_true",
                        help="Add standard BibTeX styles and natbib (requires --with-publications)")
    parser.add_argument("--with-documents", action="store_true",
                        help="Add Japanese classes, captions, listings, headers and multicol (requires --with-bibliography)")
    parser.add_argument("--with-extra-classes", action="store_true",
                        help="Add the exam and KOMA-Script classes (requires --with-documents)")
    parser.add_argument("--with-academic", action="store_true",
                        help="Add memoir, llncs, elsarticle and related files (requires --with-extra-classes)")
    parser.add_argument("--with-psnfss", action="store_true",
                        help="Add Times, Helvetica and Courier text support (requires --with-graphics)")
    parser.add_argument("directory", type=Path, help="Bundle directory in an existing parent folder")
    args = parser.parse_args()
    try:
        if args.check or args.check_texlive:
            catalog = verify(args.directory, texlive=args.check_texlive, graphics=args.with_graphics,
                             essentials=args.with_essentials, publications=args.with_publications,
                             bibliography=args.with_bibliography, documents=args.with_documents,
                             extra_classes=args.with_extra_classes, academic=args.with_academic,
                             psnfss=args.with_psnfss)
        else:
            catalog = build(args.directory, archives=args.from_texlive, graphics=args.with_graphics,
                             essentials=args.with_essentials, publications=args.with_publications,
                             bibliography=args.with_bibliography, documents=args.with_documents,
                             extra_classes=args.with_extra_classes, academic=args.with_academic,
                             psnfss=args.with_psnfss)
    except KeyError as exc:
        parser.error(f"Unknown package or missing catalog or archive metadata for {exc}")
    except (OSError, ValueError, tarfile.TarError, subprocess.TimeoutExpired) as exc:
        parser.error(str(exc))
    print(f"Verified {SOURCE_ROOT} in {args.directory}")
    if args.with_graphics:
        for release in json.loads(catalog)["releases"]:
            print(f"  {release['id']['package']} {release['id']['version']}")


if __name__ == "__main__":
    main()
