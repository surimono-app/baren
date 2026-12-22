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


def plan(*, texlive: bool, graphics: bool, essentials: bool = False) -> tuple[dict[Path, bytes], dict[str, tuple[str, int]]]:
    """Select a complete local inventory. The existing two releases keep their identities."""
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
        for source in sources:
            supplement = source.read_bytes()
            extra = json.loads(supplement)
            if any(original[key] != extra[key] for key in ("distribution", "databaseSHA256")):
                raise ValueError("Mixed TeX Live distributions")
            if source == GRAPHICS_PINS:
                validate_graphics(extra, original["archives"]["latex.tar.xz"]["revision"])
                graphics_info = extra
            else:
                validate_essentials(extra, graphics_info)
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
        if owner == "ifthen":
            source = "base"
        else:
            source = owner if owner in GRAPHICS or owner in ESSENTIALS else PACKAGES[owner][0]
        pattern = r"[a-z0-9][a-z0-9-]*\.(sty|def|ltx|cfg)" if owner in GRAPHICS else r"[a-z0-9]+\.(cls|clo|sty)"
        for item in release["files"]:
            name = item["path"]
            if not re.fullmatch(pattern, name) or name in names:
                raise ValueError(f"Invalid or duplicate TeX input {name}")
            names.add(name)
            tree = "generic" if owner == "iftex" else "latex"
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
    return expected


def checked_file(path: Path, digest: str, limit: int) -> bytes:
    if path.is_symlink() or not path.is_file() or path.stat().st_size > limit:
        raise ValueError(f"Expected a regular file within the size limit at {path}")
    data = path.read_bytes()
    if sha256(data).hexdigest() != digest:
        raise ValueError(f"SHA-256 mismatch for {path}")
    return data


def verify(directory: Path, *, texlive: bool = False, graphics: bool = False,
           essentials: bool = False) -> bytes:
    # Never trust a catalog supplied by the bundle being checked.
    meta, pins = plan(texlive=texlive, graphics=graphics, essentials=essentials)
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
    for name in selected:
        prefix = ARCHIVE_FOLDER if name.endswith(".doc.tar.xz") else Path("texmf")
        with tarfile.open(fileobj=BytesIO(files[ARCHIVE_FOLDER / name]), mode="r:xz") as archive:
            for member in archive:
                path = prefix / member.name
                if path not in expected:
                    continue
                # LaTeX's base classes and ifthen share the latex archive.
                owner = "latex" if path.parent.name == "base" else path.parent.name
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
           essentials: bool = False) -> bytes:
    if directory.exists() or directory.is_symlink():
        raise FileExistsError(f"Choose a new directory for the bundle. Already present at {directory}")
    if not directory.parent.is_dir():
        raise NotADirectoryError(f"Choose an existing parent folder for {directory}")
    files, pins = plan(texlive=archives is not None, graphics=graphics, essentials=essentials)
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
    return verify(directory, texlive=archives is not None, graphics=graphics, essentials=essentials)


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
    parser.add_argument("directory", type=Path, help="Bundle directory in an existing parent folder")
    args = parser.parse_args()
    try:
        if args.check or args.check_texlive:
            catalog = verify(args.directory, texlive=args.check_texlive, graphics=args.with_graphics,
                             essentials=args.with_essentials)
        else:
            catalog = build(args.directory, archives=args.from_texlive, graphics=args.with_graphics,
                             essentials=args.with_essentials)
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
