"""Validation gates (PLAN §6.4). Reads only the built DB plus courses.yaml, so CI can run it alone."""
from __future__ import annotations

import math
import sqlite3
import statistics
import time
from dataclasses import dataclass, field
from pathlib import Path

from .course import slot_for_minutes

MAX_DB_BYTES = 25 * 1024 * 1024
NAMED_WITHIN_24H = 30
SLOT_24H = slot_for_minutes(24 * 60)
MEDIAN_WINDOW = 25


@dataclass
class Result:
    errors: list[str] = field(default_factory=list)
    stats: dict[str, dict] = field(default_factory=dict)
    lookup_ms: float = 0.0
    size_bytes: int = 0

    @property
    def ok(self) -> bool:
        return not self.errors


def validate(db_path: Path, course_specs: list[dict], attribution: Path | None = None) -> Result:
    res = Result(size_bytes=db_path.stat().st_size)
    db = sqlite3.connect(db_path)
    if res.size_bytes > MAX_DB_BYTES:
        res.errors.append(f"DB is {res.size_bytes / 1e6:.1f} MB > 25 MB")
    keys = {r[0]: r[1] for r in db.execute("SELECT id, key FROM object")}
    tour = db.execute("SELECT seq, t_sec, object_id FROM tour ORDER BY seq").fetchall()
    if [keys[o] for _, _, o in tour][-1] != "SOL-PLUTO" or len(tour) != 9:
        res.errors.append("tour must be Moon..Pluto (9 bodies)")
    if any(b[1] <= a[1] for a, b in zip(tour, tour[1:])) or any(t % 60 for _, t, _ in tour):
        res.errors.append("tour times must increase on whole minutes")
    specs = {s["key"]: s for s in course_specs}
    for cid, ckey, max_slot in db.execute("SELECT id, key, max_slot FROM course ORDER BY sort"):
        st: dict = {}
        rows = db.execute(
            "SELECT w.slot, o.key, w.s_ly, o.dist_ly, o.famous, o.name_key IS NOT NULL "
            "FROM waypoint w JOIN object o ON o.id = w.object_id WHERE course_id=? ORDER BY slot",
            (cid,)).fetchall()
        slots = [r[0] for r in rows]
        if slots != list(range(max_slot + 1)):
            missing = sorted(set(range(max_slot + 1)) - set(slots))
            res.errors.append(f"{ckey}: {len(missing)} empty slots (first {missing[:5]})")
        objs = [r[1] for r in rows]
        if len(set(objs)) != len(objs):
            res.errors.append(f"{ckey}: an object appears twice")
        if rows and rows[0][1] != "SOL-PLUTO":
            res.errors.append(f"{ckey}: slot 0 must be SOL-PLUTO")
        by_slot = {r[0]: r[1] for r in rows}
        for m in specs[ckey]["milestones"]:
            k = slot_for_minutes(int(m["t_min"]))
            if k <= max_slot and by_slot.get(k) != m["object"]:
                res.errors.append(f"{ckey}: milestone {m['object']} not at slot {k}")
        s = [r[2] for r in rows]
        if any(b <= a for a, b in zip(s, s[1:])):
            res.errors.append(f"{ckey}: odometer not strictly increasing")
        d = [r[3] for r in rows]
        med = [statistics.median(d[max(0, i - MEDIAN_WINDOW // 2): i + MEDIAN_WINDOW // 2 + 1])
               for i in range(len(d))]
        drops = sum(1 for a, b in zip(med, med[1:]) if b < a * (1 - 1e-9))
        if drops:
            res.errors.append(f"{ckey}: rolling median distance decreases {drops}×")
        named24 = sum(1 for r in rows if r[0] <= SLOT_24H and r[5])
        if named24 < NAMED_WITHIN_24H:
            res.errors.append(f"{ckey}: only {named24} named objects within 24 h (< {NAMED_WITHIN_24H})")
        hops = [(math.log10(b / a), i) for i, (a, b) in enumerate(zip(s, s[1:]), start=1) if a > 0]
        dl = [h for h, _ in hops]
        big, at = max(hops) if hops else (0.0, 0)
        st.update(slots=len(rows), named_24h=named24,
                  named_total=sum(1 for r in rows if r[5]),
                  famous_total=sum(1 for r in rows if r[4] >= 2),
                  largest_hop_dex=round(big, 3), largest_hop_at=f"{objs[at - 1]} → {objs[at]}" if hops else "",
                  smoothness=round(statistics.pstdev([b - a for a, b in zip(dl, dl[1:])]), 4) if len(dl) > 2 else 0,
                  reach_ly=round(d[-1], 1) if d else 0)
        res.stats[ckey] = st
    # lookup latency: one primary-key lookup per picker change (§5.6)
    n = 2000
    t0 = time.perf_counter()
    for i in range(n):
        db.execute("SELECT o.key, o.dist_ly FROM waypoint w JOIN object o ON o.id=w.object_id "
                   "WHERE w.course_id=? AND w.slot=?", (1 + i % 4, (i * 37) % 1000)).fetchone()
    res.lookup_ms = (time.perf_counter() - t0) / n * 1000
    if res.lookup_ms > 1.0:
        res.errors.append(f"lookup {res.lookup_ms:.3f} ms > 1 ms")
    meta = dict(db.execute("SELECT key, value FROM meta"))
    if attribution is not None:
        text = attribution.read_text() if attribution.exists() else ""
        for src in meta.get("sources", "").split(","):
            title = {"athyg": "AT-HYG", "openngc": "OpenNGC", "curated": "curated", "gaia": "Gaia"}.get(src)
            if title and title not in text:
                res.errors.append(f"attribution manifest is missing {src}")
    db.close()
    return res
