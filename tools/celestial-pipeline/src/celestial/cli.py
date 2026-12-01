"""`uv run celestial build|validate|gaia-queries` — see README.md."""
from __future__ import annotations

import argparse
import json
import sys
from collections import Counter
from pathlib import Path

import yaml

from . import gaia
from .build import write_attribution, write_db
from .catalog import load_curated, load_hyg, load_openngc, merge
from .course import Path as CoursePath, build_course, course_milestones, max_slot_for_hours, minutes_for_slot
from .sources import OPENNGC_TAG, SOURCES, fetch_all
from .validate import validate

ROOT = Path(__file__).resolve().parents[2]
import os
CURATED = Path(os.environ.get("CELESTIAL_CURATED", ROOT / "curated"))
OUT = Path(os.environ.get("CELESTIAL_OUT", ROOT / "out"))


def load_courses() -> list[dict]:
    with open(CURATED / "courses.yaml", encoding="utf-8") as f:
        return yaml.safe_load(f)["courses"]


def load_catalogue(with_gaia: bool):
    paths = fetch_all()
    hyg = load_hyg(paths["hyg"])
    ngc, alias = load_openngc([paths["openngc"], paths["openngc_addendum"]])
    g = gaia.load_cached(ROOT / "data" / "gaia") if with_gaia else None
    return merge(hyg, ngc, alias, load_curated(CURATED / "objects.yaml"), g)


def fmt_t(slot: int) -> str:
    m = minutes_for_slot(slot)
    return f"{m // 60}:{m % 60:02d}"


def report(path: Path, builds, res, cat, h: str, with_gaia: bool) -> None:
    L = ["# Celestial DB build report", "",
         f"- build hash `{h}`", f"- size {res.size_bytes / 1e6:.2f} MB",
         f"- Gaia: {'on' if with_gaia else 'off (licence: CC BY-NC 3.0 IGO)'}",
         f"- waypoint lookup {res.lookup_ms * 1000:.1f} µs", f"- validator: {'PASS' if res.ok else 'FAIL'}", ""]
    for e in res.errors:
        L.append(f"  - ✗ {e}")
    for cb in builds:
        st = res.stats.get(cb.key, {})
        L += [f"## {cb.key}", "", "| stat | value |", "|---|---|"]
        L += [f"| {k} | {v} |" for k, v in st.items()]
        L += ["", "| leg | slots | t | r (ly) | needed | candidates | ok |", "|---|---|---|---|---|---|---|"]
        for lg in cb.legs:
            L.append(f"| {lg.from_key} → {lg.to_key} | {lg.slot_a}–{lg.slot_b} | {fmt_t(lg.slot_a)}–{fmt_t(lg.slot_b)} "
                     f"| {lg.r_a:.3g}–{lg.r_b:.4g} | {lg.needed} | {lg.candidates} | {'✓' if lg.feasible else '✗'} |")
        kinds = Counter(w.obj.kind.name.lower() for w in cb.waypoints)
        L += ["", "Kinds: " + ", ".join(f"{k} {v}" for k, v in kinds.most_common()), ""]
        L += ["Sample (every 4 h):", "", "| t | slot | object | name | dist (ly) |", "|---|---|---|---|---|"]
        for w in cb.waypoints:
            if w.milestone or w.slot % 48 == 0:
                L.append(f"| {fmt_t(w.slot)} | {w.slot} | {w.obj.key}{' ★' if w.milestone else ''} "
                         f"| {w.obj.names.get('ko') or w.obj.names.get('en', '')} | {w.obj.dist_ly:.4g} |")
        L.append("")
    path.write_text("\n".join(L))


def cmd_build(a) -> int:
    cat = load_catalogue(a.with_gaia)
    specs = load_courses()
    max_slot = max_slot_for_hours(a.hours)
    builds, used = [], Counter()
    for spec in sorted(specs, key=lambda s: s["sort"]):
        cb = build_course(spec, cat, max_slot, dict(used))
        used.update(w.obj.key for w in cb.waypoints)
        builds.append(cb)
    OUT.mkdir(exist_ok=True)
    srcs = {s for o in cat.values() for s in o.sources} & {"hyg", "openngc", "curated", "gaia"}
    if not a.with_gaia:
        srcs.discard("gaia")
    meta = {"sources": ",".join(sorted(srcs)),
            "source_sha256": json.dumps({k: v.sha256 for k, v in SOURCES.items()}, sort_keys=True),
            "max_hours": str(a.hours)}
    db = OUT / "celestial.sqlite"
    h = write_db(db, cat, builds, specs, meta)
    write_attribution(OUT / "ATTRIBUTION.md", srcs, {"hyg": "v4.1 @ " + SOURCES["hyg"].url.split("/")[5][:12],
                                                     "openngc": OPENNGC_TAG})
    res = validate(db, specs, OUT / "ATTRIBUTION.md")
    report(OUT / "report.md", builds, res, cat, h, a.with_gaia)
    print(f"{db}  {res.size_bytes / 1e6:.2f} MB  hash {h[:16]}  lookup {res.lookup_ms * 1000:.1f} µs")
    for k, st in res.stats.items():
        print(f"  {k}: {st}")
    for e in res.errors:
        print("  ✗", e)
    return 0 if res.ok else 1


def cmd_validate(a) -> int:
    res = validate(Path(a.db), load_courses(), OUT / "ATTRIBUTION.md")
    for e in res.errors:
        print("✗", e)
    print("PASS" if res.ok else "FAIL")
    return 0 if res.ok else 1


def cmd_gaia_queries(a) -> int:
    cat = load_catalogue(False)
    paths = {s["key"]: CoursePath(course_milestones(s, cat)) for s in load_courses()}
    files = gaia.write_queries(ROOT / "queries" / "gaia", paths)
    print(f"wrote {len(files)} queries to queries/gaia/")
    return 0


def main(argv=None) -> int:
    p = argparse.ArgumentParser(prog="celestial")
    sub = p.add_subparsers(dest="cmd", required=True)
    b = sub.add_parser("build")
    b.add_argument("--hours", type=float, default=24.0, help="24 until a commercial-use source exists for 24–100 h (see docs/S3-spike.md)")
    b.add_argument("--with-gaia", action="store_true", help="include cached Gaia rows (non-commercial licence)")
    b.set_defaults(fn=cmd_build)
    v = sub.add_parser("validate")
    v.add_argument("db", nargs="?", default=str(OUT / "celestial.sqlite"))
    v.set_defaults(fn=cmd_validate)
    g = sub.add_parser("gaia-queries")
    g.set_defaults(fn=cmd_gaia_queries)
    a = p.parse_args(argv)
    return a.fn(a)


if __name__ == "__main__":
    sys.exit(main())
