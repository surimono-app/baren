"""Check the exact local mathptmx conversion before reading its display data."""
from hashlib import sha256
import json
from pathlib import Path

FORMAT = "baren-psnfss-math-display-v1"
BYTE_COUNT = 506183
SHA256 = "cfd59309772dc81445039ba621a50fb6f92de5d82cc2037cd59427601cc37856"


def checked_catalog(data):
    if len(data) != BYTE_COUNT or sha256(data).hexdigest() != SHA256:
        raise ValueError("Unexpected PSNFSS math display catalog. See Notices/PSNFSS-Times/Original-PSNFSS.md")
    return json.loads(data)


def load_catalog(path):
    with Path(path).open("rb") as source:
        return checked_catalog(source.read(BYTE_COUNT + 1))
