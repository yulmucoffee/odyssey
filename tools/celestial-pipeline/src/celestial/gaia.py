"""Optional Gaia DR3 source (off by default: Gaia is CC BY-NC 3.0 IGO, see ATTRIBUTION).

Queries are tube queries along each course path (PLAN §6.2): one cone per distance shell, joined to
Bailer-Jones (2021) geometric distances and the Hipparcos cross-match. The ADQL text is saved under
`queries/gaia/` and results are cached under `data/gaia/` so builds stay deterministic and offline.
`scripts/gaia_fetch.py` (stdlib only) runs the saved queries against the ESA archive.
"""
from __future__ import annotations

import csv
import gzip
import math
from pathlib import Path

import numpy as np

from .catalog import LY_PER_PC, DistSrc, Kind, Obj, bv_to_teff
from .course import Path as CoursePath, tube_deg

SHELLS_LY = [800, 1100, 1500, 2000, 2700, 3600, 4800, 6500]
G_LIMIT = 12.0
TOP = 6000

QUERY = """SELECT TOP {top} g.source_id, g.ra, g.dec, g.phot_g_mean_mag, g.bp_rp, g.teff_gspphot,
  d.r_med_geo, d.r_lo_geo, d.r_hi_geo, h.original_ext_source_id AS hip
FROM gaiadr3.gaia_source AS g
JOIN external.gaiaedr3_distance AS d ON d.source_id = g.source_id
LEFT OUTER JOIN gaiadr3.hipparcos2_best_neighbour AS h ON h.source_id = g.source_id
WHERE 1 = CONTAINS(POINT('ICRS', g.ra, g.dec), CIRCLE('ICRS', {ra:.4f}, {dec:.4f}, {rad:.3f}))
  AND d.r_med_geo BETWEEN {r1:.1f} AND {r2:.1f}
  AND g.phot_g_mean_mag < {glim}
  AND g.parallax_over_error > 5
  AND g.ruwe < 1.4
ORDER BY g.phot_g_mean_mag ASC, g.source_id ASC"""


def queries_for(course_key: str, path: CoursePath) -> list[tuple[str, str]]:
    out = []
    for i, (a, b) in enumerate(zip(SHELLS_LY, SHELLS_LY[1:])):
        rs = np.geomspace(a, b, 9)
        dirs = path.dir(rs)
        mid = dirs[4]
        drift = float(np.degrees(np.max(np.arccos(np.clip(dirs @ mid, -1, 1)))))
        ra = math.degrees(math.atan2(mid[1], mid[0])) % 360
        dec = math.degrees(math.asin(mid[2]))
        rad = float(np.max(tube_deg(rs))) + drift + 0.5
        q = QUERY.format(top=TOP, ra=ra, dec=dec, rad=rad, r1=a / LY_PER_PC, r2=b / LY_PER_PC, glim=G_LIMIT)
        out.append((f"{course_key}_{i:02d}_{a}-{b}ly", q))
    return out


def write_queries(qdir: Path, course_paths: dict[str, CoursePath]) -> list[Path]:
    qdir.mkdir(parents=True, exist_ok=True)
    files = []
    for ck, p in course_paths.items():
        for name, q in queries_for(ck, p):
            f = qdir / f"{name}.adql"
            f.write_text(q + "\n")
            files.append(f)
    return files


def _f(s: str):
    try:
        v = float(s)
        return v if math.isfinite(v) else None
    except ValueError:
        return None


def load_cached(ddir: Path) -> dict[str, Obj]:
    out: dict[str, Obj] = {}
    for f in sorted(ddir.glob("*.csv.gz")):
        with gzip.open(f, "rt", newline="") as fh:
            for r in csv.DictReader(fh):
                hip = r.get("hip", "").strip()
                key = f"HIP {int(float(hip))}" if hip else f"Gaia DR3 {r['source_id']}"
                if key in out:
                    continue
                rmed = _f(r["r_med_geo"])
                if rmed is None:
                    continue
                lo, hi = _f(r["r_lo_geo"]), _f(r["r_hi_geo"])
                bprp = _f(r["bp_rp"])
                g = _f(r["phot_g_mean_mag"])
                bv = None if bprp is None else 0.0 + 0.85 * bprp - 0.13  # rough BP-RP → B-V
                dist_ly = rmed * LY_PER_PC
                o = Obj(key=key, kind=Kind.STAR, ra=float(r["ra"]), dec=float(r["dec"]),
                        dist_ly=dist_ly, dist_src=DistSrc.GAIA_BJ,
                        dist_err=None if lo is None or hi is None else (hi - lo) / 2 * LY_PER_PC,
                        vmag=g, bv=bv, teff=_f(r.get("teff_gspphot", "")) or (bv_to_teff(bv) if bv is not None else None),
                        absmag=None if g is None else g - 5 * math.log10(rmed / 10), sources={"gaia"})
                out[key] = o
    return out
