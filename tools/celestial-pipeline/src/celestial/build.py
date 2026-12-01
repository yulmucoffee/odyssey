"""Write celestial.sqlite (PLAN §6.3) and the attribution manifest."""
from __future__ import annotations

import hashlib
import json
import math
import sqlite3
from pathlib import Path

from . import SCHEMA_VERSION
from .catalog import Obj
from .course import TOUR, CourseBuild, minutes_for_slot

SCHEMA = """
CREATE TABLE meta (key TEXT PRIMARY KEY, value TEXT);
CREATE TABLE object (
  id INTEGER PRIMARY KEY,
  key TEXT NOT NULL UNIQUE,
  kind INTEGER NOT NULL,
  name_key TEXT,
  ra REAL, dec REAL, dist_ly REAL, dist_src INTEGER, dist_err REAL,
  vmag REAL, bv REAL, teff REAL, radius_rsun REAL,
  maj_arcmin REAL, min_arcmin REAL, pa_deg REAL, hubble TEXT,
  famous INTEGER DEFAULT 0,
  asset TEXT
);
CREATE TABLE course (id INTEGER PRIMARY KEY, key TEXT UNIQUE, max_slot INTEGER, sort INTEGER);
CREATE TABLE waypoint (
  course_id INTEGER, slot INTEGER, object_id INTEGER,
  s_ly REAL, off_x REAL, off_y REAL,
  PRIMARY KEY (course_id, slot)
) WITHOUT ROWID;
CREATE TABLE tour (seq INTEGER PRIMARY KEY, t_sec INTEGER, object_id INTEGER);
CREATE TABLE region (course_id INTEGER, start_slot INTEGER, region_key TEXT, PRIMARY KEY (course_id, start_slot));
CREATE TABLE name_i18n (name_key TEXT, lang TEXT, name TEXT, PRIMARY KEY (name_key, lang));
CREATE TABLE description_i18n (object_id INTEGER, lang TEXT, text TEXT, PRIMARY KEY (object_id, lang));
"""


def _r(v: float | None, nd: int) -> float | None:
    """Round for storage: keeps the DB small and the build hash stable across platforms."""
    if v is None or not math.isfinite(v):
        return None
    return float(f"{v:.{nd}g}")


def smoothed_knots(cb: CourseBuild, every: int = 12) -> list[list[float]]:
    """Knots of a smoothed log-odometer s(t) for the renderer: [t_sec, s_ly] about hourly + milestones."""
    wps = cb.waypoints
    ls = [math.log10(w.s_ly) for w in wps]
    sm = []
    for i in range(len(ls)):
        lo, hi = max(0, i - 6), min(len(ls), i + 7)
        sm.append(sum(ls[lo:hi]) / (hi - lo))
    for i in range(1, len(sm)):  # keep monotone
        sm[i] = max(sm[i], sm[i - 1] + 1e-9)
    keep = {0, len(wps) - 1} | {i for i, w in enumerate(wps) if w.milestone} | set(range(0, len(wps), every))
    return [[minutes_for_slot(wps[i].slot) * 60, _r(10 ** sm[i], 6)] for i in sorted(keep)]


def write_db(path: Path, cat: dict[str, Obj], courses: list[CourseBuild], course_specs: list[dict],
             meta: dict[str, str]) -> str:
    """Write the DB and return its content hash (independent of SQLite page layout)."""
    if path.exists():
        path.unlink()
    db = sqlite3.connect(path)
    db.executescript(SCHEMA)
    used = {w.obj.key for cb in courses for w in cb.waypoints} | {k for k, _ in TOUR}
    used |= {"SOL-CHARON"} & set(cat)
    # also ship every curated object, so descriptions and nicknames resolve even if unvisited
    used |= {k for k, o in cat.items() if "curated" in o.sources}
    keys = sorted(used)
    ids = {k: i + 1 for i, k in enumerate(keys)}
    for k in keys:
        o = cat[k]
        name_key = k if o.names else None
        db.execute(
            "INSERT INTO object VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)",
            (ids[k], k, int(o.kind), name_key, _r(o.ra, 9), _r(o.dec, 9), _r(o.dist_ly, 6),
             int(o.dist_src), _r(o.dist_err, 3), _r(o.vmag, 4), _r(o.bv, 4), _r(o.teff, 4),
             _r(o.radius_rsun, 4), _r(o.maj_arcmin, 4), _r(o.min_arcmin, 4), _r(o.pa_deg, 4),
             o.hubble, o.famous, o.asset))
        for lang, n in sorted(o.names.items()):
            db.execute("INSERT INTO name_i18n VALUES (?,?,?)", (k, lang, n))
        for lang, t in sorted(o.desc.items()):
            db.execute("INSERT INTO description_i18n VALUES (?,?,?)", (ids[k], lang, t.strip()))
    for seq, (k, t) in enumerate(TOUR):
        db.execute("INSERT INTO tour VALUES (?,?,?)", (seq, t, ids[k]))
    spec_by_key = {s["key"]: s for s in course_specs}
    for ci, cb in enumerate(courses, start=1):
        spec = spec_by_key[cb.key]
        db.execute("INSERT INTO course VALUES (?,?,?,?)", (ci, cb.key, cb.max_slot, int(spec["sort"])))
        for w in cb.waypoints:
            db.execute("INSERT INTO waypoint VALUES (?,?,?,?,?,?)",
                       (ci, w.slot, ids[w.obj.key], _r(w.s_ly, 9), _r(w.off_x, 5), _r(w.off_y, 5)))
        for reg in spec.get("regions", []):
            t = int(reg["from_min"])
            start = 0 if t <= 30 else (t - 30) // 5
            if start <= cb.max_slot:
                db.execute("INSERT OR REPLACE INTO region VALUES (?,?,?)", (ci, start, reg["key"]))
        for lang, n in (spec.get("name") or {}).items():
            db.execute("INSERT INTO name_i18n VALUES (?,?,?)", (f"course:{cb.key}", lang, n))
        meta[f"spline.{cb.key}"] = json.dumps(smoothed_knots(cb), separators=(",", ":"))
    meta["schema_version"] = str(SCHEMA_VERSION)
    h = content_hash(db, meta)
    meta["build_hash"] = h
    for k, v in sorted(meta.items()):
        db.execute("INSERT INTO meta VALUES (?,?)", (k, v))
    db.commit()
    db.execute("VACUUM")
    db.close()
    return h


def content_hash(db: sqlite3.Connection, meta: dict[str, str]) -> str:
    h = hashlib.sha256()
    for t in ("object", "course", "waypoint", "tour", "region", "name_i18n", "description_i18n"):
        for row in db.execute(f"SELECT * FROM {t} ORDER BY 1, 2"):
            h.update(repr(row).encode())
    for k, v in sorted(meta.items()):
        if k != "build_hash":
            h.update(f"{k}={v}".encode())
    return h.hexdigest()


ATTRIBUTION = {
    "athyg": ("AT-HYG v3.2 (Augmented Tycho-HYG)", "David Nash / astronexus, https://codeberg.org/astronexus/athyg",
              "CC BY-SA 4.0",
              "Built from Hipparcos and Tycho-2 (ESA, 1997, ESA SP-1200), Gaia DR3, Yale Bright Star and "
              "Gliese-Jahreiss catalogues; star names from the IAU WGSN. This work has made use of data from the "
              "European Space Agency (ESA) mission Gaia (https://www.cosmos.esa.int/gaia), processed by the Gaia "
              "Data Processing and Analysis Consortium (DPAC, https://www.cosmos.esa.int/web/gaia/dpac/consortium). "
              "Funding for the DPAC has been provided by national institutions, in particular the institutions "
              "participating in the Gaia Multilateral Agreement. Gaia data: CC BY-NC 3.0 IGO; commercial use needs "
              "prior ESA authorisation (data.licences@esa.int)."),
    "openngc": ("OpenNGC", "Mattia Verga, https://github.com/mattiaverga/OpenNGC", "CC BY-SA 4.0",
                "NGC/IC/addendum objects: type, position, size, position angle, parallax."),
    "curated": ("Odyssey curated objects", "Odyssey project (tools/celestial-pipeline/curated)",
                "CC BY-SA 4.0 (as part of the DB)",
                "Hand-checked names, distances and descriptions; distances follow the cited literature."),
    "gaia": ("Gaia DR3 + Bailer-Jones et al. (2021) distances", "ESA/Gaia/DPAC", "CC BY-NC 3.0 IGO",
             "This work has made use of data from the European Space Agency (ESA) mission Gaia "
             "(https://www.cosmos.esa.int/gaia), processed by the Gaia Data Processing and Analysis "
             "Consortium (DPAC, https://www.cosmos.esa.int/web/gaia/dpac/consortium). Funding for the DPAC "
             "has been provided by national institutions, in particular the institutions participating in "
             "the Gaia Multilateral Agreement. Commercial use needs prior ESA authorisation "
             "(data.licences@esa.int)."),
}


def write_attribution(path: Path, used_sources: set[str], versions: dict[str, str]) -> None:
    lines = ["# Celestial DB attribution", "",
             "`celestial.sqlite` is a derived database. Because it adapts CC BY-SA 4.0 data, the database "
             "is distributed under **CC BY-SA 4.0**; the app's code is a separate work and is not affected. "
             "It contains Gaia-derived distances (CC BY-NC 3.0 IGO): commercial distribution needs ESA authorisation.",
             ""]
    for key in ("athyg", "openngc", "curated", "gaia"):
        if key not in used_sources:
            continue
        title, who, lic, note = ATTRIBUTION[key]
        lines += [f"## {title}", f"- Source: {who}", f"- Licence: {lic}"]
        if key in versions:
            lines.append(f"- Version: {versions[key]}")
        lines += [f"- {note}", ""]
    path.write_text("\n".join(lines))
