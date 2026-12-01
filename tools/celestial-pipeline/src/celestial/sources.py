"""Pinned input sources. Bump a pin deliberately; the checksum is part of the build hash."""
from __future__ import annotations

import hashlib
import urllib.request
from dataclasses import dataclass
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
CACHE = ROOT / ".cache"

HYG_COMMIT = "c7f7f883fe678cc7680169a50ccd7dcc49b060ce"  # astronexus/HYG-Database, HYG v4.1
OPENNGC_TAG = "v20260501"  # mattiaverga/OpenNGC
OPENNGC_COMMIT = "36cb178a0f69dba8bfc03a99c10512831edf1c6b"


@dataclass(frozen=True)
class Source:
    name: str
    url: str
    sha256: str
    filename: str


SOURCES = {
    "hyg": Source(
        "HYG v4.1",
        f"https://raw.githubusercontent.com/astronexus/HYG-Database/{HYG_COMMIT}/hyg/CURRENT/hygdata_v41.csv",
        "d9f69fd86bbf90a4e4d52b4c5c53eacfa6dfc0bfdef85bfd94f095e0bebe4ebd",
        "hygdata_v41.csv",
    ),
    "openngc": Source(
        f"OpenNGC {OPENNGC_TAG}",
        f"https://raw.githubusercontent.com/mattiaverga/OpenNGC/{OPENNGC_COMMIT}/database_files/NGC.csv",
        "840fe0c9ee1332e551b2e722a0e92726cd7b157914a3d2177602832aadd3aa9e",
        "NGC.csv",
    ),
    "openngc_addendum": Source(
        f"OpenNGC {OPENNGC_TAG} addendum",
        f"https://raw.githubusercontent.com/mattiaverga/OpenNGC/{OPENNGC_COMMIT}/database_files/addendum.csv",
        "1d8f0914e643ada325a5a94d88d8fefad6a4937a2f77cc34f21483af22b11983",
        "addendum.csv",
    ),
}


def sha256(path: Path) -> str:
    h = hashlib.sha256()
    with open(path, "rb") as f:
        for chunk in iter(lambda: f.read(1 << 20), b""):
            h.update(chunk)
    return h.hexdigest()


def fetch(key: str) -> Path:
    """Return the cached file for a source, downloading and verifying it if needed."""
    src = SOURCES[key]
    CACHE.mkdir(exist_ok=True)
    path = CACHE / src.filename
    if not path.exists() or sha256(path) != src.sha256:
        tmp = path.with_suffix(".part")
        urllib.request.urlretrieve(src.url, tmp)
        got = sha256(tmp)
        if got != src.sha256:
            tmp.unlink()
            raise RuntimeError(f"{src.name}: checksum mismatch {got}")
        tmp.replace(path)
    return path


def fetch_all() -> dict[str, Path]:
    return {k: fetch(k) for k in SOURCES}
