#!/usr/bin/env python3
"""Generate the pinned LaTeX classes and AMS inputs, or verify a local bundle."""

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


def inputs(catalog: bytes) -> dict[Path, tuple[Path, str]]:
    """Map each output to a generated input and the trusted digest."""
    result = {}
    names = set()
    for release in json.loads(catalog)["releases"]:
        source, _ = PACKAGES[release["id"]["package"]]
        for item in release["files"]:
            name = item["path"]
            if not re.fullmatch(r"[a-z0-9]+\.(cls|clo|sty)", name) or name in names:
                raise ValueError(f"Invalid or duplicate TeX input {name}")
            names.add(name)
            path = Path("texmf/tex/latex") / Path(source).name / name
            result[path] = (Path(source) / name, item["sha256"])
    return result


def checked_file(path: Path, digest: str, limit: int) -> bytes:
    if path.is_symlink() or not path.is_file() or path.stat().st_size > limit:
        raise ValueError(f"Expected a regular file within the size limit at {path}")
    data = path.read_bytes()
    if sha256(data).hexdigest() != digest:
        raise ValueError(f"SHA-256 mismatch for {path}")
    return data


def verify(directory: Path) -> None:
    # Never trust a catalog supplied by the bundle being checked.
    meta = metadata()
    expected = {name: (sha256(data).hexdigest(), len(data)) for name, data in meta.items()}
    for name, (_, digest) in inputs(meta[Path("catalog.json")]).items():
        expected[name] = (digest, 1 << 20)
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


def build(directory: Path) -> None:
    if directory.exists() or directory.is_symlink():
        raise FileExistsError(f"Choose a new directory for the bundle. Already present at {directory}")
    if not directory.parent.is_dir():
        raise NotADirectoryError(f"Choose an existing parent folder for {directory}")
    pdftex = shutil.which("pdftex")
    if not pdftex:
        raise ValueError("Building a bundle requires pdftex. Checking an existing bundle works without it.")
    files = metadata()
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
    verify(directory)


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--check", action="store_true", help="Verify an existing bundle without running TeX")
    parser.add_argument("directory", type=Path, help="Bundle directory in an existing parent folder")
    args = parser.parse_args()
    try:
        (verify if args.check else build)(args.directory)
    except KeyError as exc:
        parser.error(f"Unexpected package or missing release metadata for {exc}")
    except (OSError, ValueError, subprocess.TimeoutExpired) as exc:
        parser.error(str(exc))
    print(f"Verified {SOURCE_ROOT} in {args.directory}")


if __name__ == "__main__":
    main()
