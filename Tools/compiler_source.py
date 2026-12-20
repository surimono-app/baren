"""Archive exactly the reviewed public source manifest, including without Git."""
from __future__ import annotations

import argparse
import hashlib
from io import BytesIO
import json
from pathlib import Path, PurePosixPath
import subprocess
from zipfile import ZIP_DEFLATED, ZipFile, ZipInfo


MANIFEST = "Tools/source-manifest.json"
ROOT_FILES = {"Package.swift", "LICENSE", "README.md", "THIRD_PARTY_NOTICES.md", ".gitignore", ".gitattributes"}
SOURCE_DIRECTORIES = {"Sources", "Tests", "Notices", "Tools", "Web", "Examples"}


def source_path(root: Path, name: str) -> Path:
    """Validate a manifest path without following symbolic links."""
    value = PurePosixPath(name)
    parts = value.parts
    if not parts or value.is_absolute() or ".." in parts or str(value) != name or "\\" in name:
        raise ValueError("Invalid public source path: " + name)
    if name not in ROOT_FILES and (len(parts) < 2 or parts[0] not in SOURCE_DIRECTORIES
                                   or any(part.startswith(".") or part == "__pycache__" for part in parts)):
        raise ValueError("Path is outside the public source roots: " + name)
    current = root
    for part in parts:
        current = current / part
        if current.is_symlink():
            raise ValueError("Source paths must not contain symbolic links: " + name)
    if not current.is_file() or not current.resolve().is_relative_to(root.resolve()):
        raise ValueError("Missing public source file: " + name)
    return current


def manifest_files(root: Path, *, include=None):
    """Verify every selected entry, even for builds that omit the source ZIP."""
    raw = source_path(root, MANIFEST).read_bytes()
    value = json.loads(raw)
    if value.get("schema") != 1 or not isinstance(value.get("files"), list):
        raise ValueError("Unsupported public source manifest")
    names = [row["path"] for row in value["files"]]
    if names != sorted(set(names)) or MANIFEST in names:
        raise ValueError("The source manifest must contain sorted unique paths")
    files = []
    for row in value["files"]:
        if include is not None and not include(row["path"]):
            continue
        path = source_path(root, row["path"])
        data = path.read_bytes()
        if len(data) != row["bytes"] or hashlib.sha256(data).hexdigest() != row["sha256"]:
            raise ValueError("Public source changed; review and refresh the manifest: " + row["path"])
        if row["mode"] not in ("100644", "100755"):
            raise ValueError("Unsupported source file mode: " + row["path"])
        files.append((row["path"], data, row["mode"]))
    if include is None or include(MANIFEST):
        files.append((MANIFEST, raw, "100644"))
    return sorted(files)


def source_archive(root: Path) -> bytes:
    """Include only listed, byte-verified files; never walk the workspace."""
    stream = BytesIO()
    with ZipFile(stream, "w", compression=ZIP_DEFLATED, compresslevel=6) as archive:
        for name, data, mode in manifest_files(root):
            item = ZipInfo("Baren/" + name, date_time=(1980, 1, 1, 0, 0, 0))
            item.create_system = 3
            item.external_attr = int(mode, 8) << 16
            archive.writestr(item, data, compress_type=ZIP_DEFLATED, compresslevel=6)
    return stream.getvalue()


def refresh_manifest(root: Path):
    """Pin reviewed tracked inputs; stage new public files before refreshing."""
    unstaged = subprocess.run(["git", "-C", str(root), "diff", "--name-only", "-z"],
                              capture_output=True, check=True).stdout.decode("utf-8").split("\0")
    if any(name and name != MANIFEST for name in unstaged):
        raise ValueError("Stage reviewed source edits before refreshing the public manifest")
    output = subprocess.run(["git", "-C", str(root), "ls-files", "--stage", "-z"],
                            capture_output=True, check=True).stdout
    rows = []
    for entry in output.split(b"\0"):
        if not entry:
            continue
        metadata, raw_name = entry.split(b"\t", 1)
        mode, _, stage = metadata.decode("ascii").split()
        name = raw_name.decode("utf-8")
        if name == MANIFEST:
            continue
        if stage != "0" or mode not in ("100644", "100755"):
            raise ValueError("Only resolved regular source files can be archived: " + name)
        data = source_path(root, name).read_bytes()
        rows.append({"path": name, "bytes": len(data), "sha256": hashlib.sha256(data).hexdigest(), "mode": mode})
    if not rows:
        raise ValueError("No tracked public sources found")
    document = {"schema": 1, "description": "Reviewed public source files. This manifest is included in its own archive without a recursive self-hash.",
                "files": sorted(rows, key=lambda row: row["path"])}
    (root / MANIFEST).write_text(json.dumps(document, indent=2) + "\n", encoding="utf-8")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--root", type=Path, default=Path(__file__).resolve().parents[1])
    action = parser.add_mutually_exclusive_group(required=True)
    action.add_argument("--check", action="store_true", help="Verify all manifest bytes without changing files")
    action.add_argument("--refresh-manifest", action="store_true", help="Record reviewed tracked files after source changes")
    args = parser.parse_args()
    root = args.root.resolve()
    if args.refresh_manifest:
        refresh_manifest(root)
    else:
        print("Verified", len(manifest_files(root)), "public source files")


if __name__ == "__main__":
    main()
