"""Verification shared by the NewTX display builder and the static renderer."""
import hashlib
import json
from pathlib import Path


FORMAT = "baren-newtx-display-v1"
BYTE_COUNT = 3861655
SHA256 = "16abd3b07ded490b9af9abbad05fa4a0cd0b44ed1b47043580e050ad31945ddb"
CATALOGS = {
    BYTE_COUNT: SHA256,
    3136599: "b27011d8cfa9896ebddf21bef96951240d15e43581f7bc33f3f8b8801b2b802b",
}


def checked_catalog(data):
    # Check the exact artifact before decoding any HTML, SVG or OpenType data.
    if len(data) not in CATALOGS or hashlib.sha256(data).hexdigest() != CATALOGS[len(data)]:
        raise ValueError("Unexpected NewTX display catalog. See Notices/NewTX.md")
    return json.loads(data)


def load_catalog(path):
    with Path(path).open("rb") as source:
        return checked_catalog(source.read(BYTE_COUNT + 1))
