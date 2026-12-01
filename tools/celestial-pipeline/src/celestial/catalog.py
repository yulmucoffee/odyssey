"""Load AT-HYG, OpenNGC, curated YAML (and optionally cached Gaia) into one keyed catalogue."""
from __future__ import annotations

import csv
import math
import re
from dataclasses import dataclass, field
from enum import IntEnum
from pathlib import Path

import yaml

LY_PER_PC = 3.261563777
LY_PER_AU = 1.0 / 63241.077


class Kind(IntEnum):
    """Stored as `object.kind`. Mirror this in OdysseyCelestial; never renumber."""
    PLANET = 0
    MOON = 1
    DWARF = 2
    SPACECRAFT = 3
    STAR = 4
    OPEN_CLUSTER = 5
    GLOBULAR_CLUSTER = 6
    EMISSION_NEBULA = 7
    REFLECTION_NEBULA = 8
    PLANETARY_NEBULA = 9
    SNR = 10
    GALAXY = 11
    QUASAR = 12
    BLACK_HOLE = 13
    DARK_NEBULA = 14


class DistSrc(IntEnum):
    CURATED = 0
    HIPPARCOS = 1  # Hipparcos/Gliese via AT-HYG
    GAIA_BJ = 2  # Bailer-Jones (2021) geometric
    OPENNGC_PAX = 3
    EPHEMERIS = 4  # solar-system body: dist_ly is a mean heliocentric distance
    GAIA_DR3 = 5  # Gaia DR3 parallax via AT-HYG
    GAIA_DR2 = 6  # Gaia DR2 parallax via AT-HYG


@dataclass
class Obj:
    key: str
    kind: Kind
    ra: float | None = None
    dec: float | None = None
    dist_ly: float | None = None
    dist_src: DistSrc = DistSrc.CURATED
    dist_err: float | None = None
    vmag: float | None = None
    absmag: float | None = None
    bv: float | None = None
    teff: float | None = None
    radius_rsun: float | None = None
    maj_arcmin: float | None = None
    min_arcmin: float | None = None
    pa_deg: float | None = None
    hubble: str | None = None
    famous: int = 0
    names: dict[str, str] = field(default_factory=dict)
    desc: dict[str, str] = field(default_factory=dict)
    sources: set[str] = field(default_factory=set)
    asset: str | None = None


def bv_to_teff(bv: float) -> float:
    """Ballesteros (2012) blackbody approximation."""
    return 4600.0 * (1.0 / (0.92 * bv + 1.7) + 1.0 / (0.92 * bv + 0.62))


def _f(s: str) -> float | None:
    s = s.strip()
    if not s:
        return None
    try:
        v = float(s)
    except ValueError:
        return None
    return v if math.isfinite(v) else None


# ---------------------------------------------------------------- AT-HYG

ATHYG_DIST_SRC = {"G_R3": DistSrc.GAIA_DR3, "G_R2": DistSrc.GAIA_DR2, "HIP": DistSrc.HIPPARCOS,
                  "GJ": DistSrc.HIPPARCOS}


def load_athyg(path: Path) -> dict[str, Obj]:
    """AT-HYG v3.2: Tycho-2 + HYG with Gaia DR3 distances for most stars (CC BY-SA 4.0, Gaia-derived)."""
    import gzip
    out: dict[str, Obj] = {}
    with gzip.open(path, "rt", newline="", encoding="utf-8") as f:
        for r in csv.DictReader(f):
            src = ATHYG_DIST_SRC.get(r["dist_src"])
            dist_pc = _f(r["dist"])
            if src is None or dist_pc is None or dist_pc <= 0 or r["proper"] == "Sol":
                continue
            if r["hip"]:
                key = f"HIP {int(r['hip'])}"
            elif r["hd"]:
                key = f"HD {int(r['hd'])}"
            elif r["gl"].strip():
                key = r["gl"].strip()
            elif r["gaia"]:
                key = f"Gaia DR3 {r['gaia']}" if src != DistSrc.GAIA_DR2 else f"Gaia DR2 {r['gaia']}"
            elif r["tyc"]:
                key = f"TYC {r['tyc']}"
            else:
                continue
            if key in out:
                continue
            bv = _f(r["ci"])
            o = Obj(
                key=key, kind=Kind.STAR,
                ra=float(r["ra"]) * 15.0, dec=float(r["dec"]),
                dist_ly=dist_pc * LY_PER_PC, dist_src=src,
                vmag=_f(r["mag"]), absmag=_f(r["absmag"]), bv=bv,
                teff=bv_to_teff(bv) if bv is not None and -0.4 < bv < 2.5 else None,
                sources={"athyg"},
            )
            if r["proper"].strip():
                o.names["en"] = r["proper"].strip()
                o.famous = 1
            out[key] = o
    return out


# ---------------------------------------------------------------- OpenNGC

NGC_KIND = {
    "OCl": Kind.OPEN_CLUSTER, "GCl": Kind.GLOBULAR_CLUSTER, "PN": Kind.PLANETARY_NEBULA,
    "HII": Kind.EMISSION_NEBULA, "EmN": Kind.EMISSION_NEBULA, "Neb": Kind.EMISSION_NEBULA,
    "Cl+N": Kind.EMISSION_NEBULA, "RfN": Kind.REFLECTION_NEBULA, "SNR": Kind.SNR,
    "G": Kind.GALAXY, "DrkN": Kind.DARK_NEBULA,
}

_DESIG = re.compile(r"^([A-Za-z]+(?: [A-Za-z]+)?)\s*0*(\d+)\s*([A-Za-z]*)$")


def norm_designation(s: str) -> str:
    """'NGC0224' -> 'NGC 224', 'Mel 025' -> 'Mel 25', 'IC0434' -> 'IC 434'. Others unchanged."""
    s = s.strip()
    m = _DESIG.match(s)
    if not m:
        return s
    cat, num, suf = m.groups()
    return f"{cat} {int(num)}{suf}"


def _sexa(s: str, hours: bool) -> float | None:
    if not s.strip():
        return None
    sign = -1.0 if s.strip().startswith("-") else 1.0
    a, b, c = (abs(float(x)) for x in s.strip().lstrip("+-").split(":"))
    v = sign * (a + b / 60 + c / 3600)
    return v * 15.0 if hours else v


def load_openngc(paths: list[Path]) -> tuple[dict[str, Obj], dict[str, str]]:
    """Return objects keyed by canonical designation, plus an alias→key index."""
    out: dict[str, Obj] = {}
    alias: dict[str, str] = {}
    for path in paths:
        with open(path, newline="", encoding="utf-8") as f:
            for r in csv.DictReader(f, delimiter=";"):
                kind = NGC_KIND.get(r["Type"])
                if kind is None:
                    continue
                key = norm_designation(r["Name"])
                ra, dec = _sexa(r["RA"], True), _sexa(r["Dec"], False)
                if ra is None or dec is None:
                    continue
                pax = _f(r["Pax"])
                o = Obj(
                    key=key, kind=kind, ra=ra, dec=dec,
                    vmag=_f(r["V-Mag"]) or _f(r["B-Mag"]),
                    maj_arcmin=_f(r["MajAx"]), min_arcmin=_f(r["MinAx"]), pa_deg=_f(r["PosAng"]),
                    hubble=r["Hubble"].strip() or None, sources={"openngc"},
                )
                if pax and pax > 0.05:
                    o.dist_ly = 1000.0 / pax * LY_PER_PC
                    o.dist_src = DistSrc.OPENNGC_PAX
                common = [c.strip() for c in r["Common names"].split(",") if c.strip()]
                if common:
                    o.names["en"] = common[0]
                    o.famous = max(o.famous, 1)
                if r["M"].strip():
                    o.famous = max(o.famous, 2)
                out[key] = o
                names = [key]
                if r["M"].strip():
                    names.append(f"M {int(r['M'])}")
                names += [norm_designation(i) for i in r["Identifiers"].split(",") if i.strip()]
                if r["NGC"].strip():
                    names.append(f"NGC {int(re.sub(r'\D', '', r['NGC']) or 0)}")
                for n in names:
                    alias.setdefault(n, key)
    return out, alias


# ---------------------------------------------------------------- curated

def load_curated(path: Path) -> list[dict]:
    with open(path, encoding="utf-8") as f:
        return yaml.safe_load(f)["objects"]


def merge(stars: dict[str, Obj], ngc: dict[str, Obj], ngc_alias: dict[str, str],
          curated: list[dict], gaia: dict[str, Obj] | None = None) -> dict[str, Obj]:
    """Curated entries override catalogue fields; catalogue rows fill what curated leaves out."""
    cat: dict[str, Obj] = {}
    cat.update(stars)
    cat.update(ngc)
    if gaia:
        for k, o in gaia.items():
            if k in cat:  # HIP cross-match: take the better distance, keep catalogue photometry
                h = cat[k]
                h.dist_ly, h.dist_src, h.dist_err = o.dist_ly, o.dist_src, o.dist_err
                h.sources |= o.sources
            else:
                cat[k] = o
    for c in curated:
        key = c["key"]
        kind = Kind[c["kind"].upper()]
        base = cat.get(key)
        if base is None and key in ngc_alias:  # e.g. curated "M 45" == OpenNGC "Mel 22"
            base = cat.pop(ngc_alias[key])
        o = base or Obj(key=key, kind=kind)
        o.key, o.kind = key, kind
        o.sources.add("curated")
        for fld in ("ra", "dec", "vmag", "maj_arcmin"):
            if c.get(fld) is not None:
                setattr(o, fld, float(c[fld]))
        if c.get("dist_ly") is not None:
            o.dist_ly, o.dist_src = float(c["dist_ly"]), DistSrc.CURATED
        elif c.get("dist_au") is not None:
            o.dist_ly = float(c["dist_au"]) * LY_PER_AU
            o.dist_src = DistSrc.EPHEMERIS if o.ra is None else DistSrc.CURATED
        o.famous = max(o.famous, int(c.get("famous", 1)))
        o.names.update({k: v for k, v in (c.get("name") or {}).items() if v})
        o.desc.update({k: v for k, v in (c.get("desc") or {}).items() if v})
        cat[key] = o
    return cat


def unit_vector(ra_deg: float, dec_deg: float) -> tuple[float, float, float]:
    ra, dec = math.radians(ra_deg), math.radians(dec_deg)
    return (math.cos(dec) * math.cos(ra), math.cos(dec) * math.sin(ra), math.sin(dec))
