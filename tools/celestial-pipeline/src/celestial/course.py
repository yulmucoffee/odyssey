"""Course paths and slot allocation (PLAN §5.5).

Slot numbering matches OdysseyCore's WaypointSchedule:
  grid slot k sits at t_k = 30 min + 5 min · k (k = 0 is Pluto, shared by every course);
  the app's ordinal is 0..8 for the tour (Moon..Pluto) and 8 + k for grid slot k.

The path is a direction field u(r) over distance from Earth r, a Catmull-Rom spline through the
milestone directions with log10(r) as the knot parameter. A path point is p(r) = r · u(r), so every
object maps to the path point at its own distance; its offset ρ is |p_obj − p(r_obj)|. Because r is
monotonic along the path, the odometer s(r) (arc length of p) increases strictly with r.
"""
from __future__ import annotations

import math
from dataclasses import dataclass, field

import numpy as np

from .catalog import Kind, Obj, unit_vector

TOUR = [  # (key, t_sec) — PLAN §5.2, whole minutes (D3)
    ("SOL-MOON", 300), ("SOL-MERCURY", 420), ("SOL-VENUS", 540), ("SOL-MARS", 660),
    ("SOL-JUPITER", 840), ("SOL-SATURN", 1080), ("SOL-URANUS", 1320), ("SOL-NEPTUNE", 1560),
    ("SOL-PLUTO", 1800),
]
GRID_START_MIN = 30
GRID_STEP_MIN = 5
PLUTO_AU = 39.5


def slot_for_minutes(t_min: int) -> int:
    if t_min < GRID_START_MIN or (t_min - GRID_START_MIN) % GRID_STEP_MIN:
        raise ValueError(f"{t_min} min is not on the 5-minute grid")
    return (t_min - GRID_START_MIN) // GRID_STEP_MIN


def minutes_for_slot(k: int) -> int:
    return GRID_START_MIN + GRID_STEP_MIN * k


def max_slot_for_hours(h: float) -> int:
    return slot_for_minutes(int(h * 60))


# Tube half-angle by distance (deg); log-interpolated. Near the Sun everything is "ahead".
TUBE = [(1e-3, 180.0), (0.1, 120.0), (5.0, 90.0), (30.0, 60.0), (150.0, 30.0), (600.0, 18.0), (1500.0, 12.0)]


def tube_deg(r: np.ndarray | float) -> np.ndarray:
    xs = np.log10([a for a, _ in TUBE])
    ys = np.array([b for _, b in TUBE])
    return np.interp(np.log10(np.maximum(r, 1e-9)), xs, ys)


@dataclass
class Milestone:
    key: str
    slot: int
    r: float
    u: np.ndarray


class Path:
    def __init__(self, milestones: list[Milestone]):
        ms = sorted(milestones, key=lambda m: m.r)
        self.x = np.log10([m.r for m in ms])
        self.u = np.array([m.u for m in ms])
        if np.any(np.diff(self.x) <= 0):
            raise ValueError("milestone distances must strictly increase")
        # dense odometer table
        self._r = np.logspace(-6, max(self.x[-1] + 1, 5), 40000)
        p = self._r[:, None] * self.dir(self._r)
        seg = np.linalg.norm(np.diff(p, axis=0), axis=1)
        self._s = np.concatenate([[self._r[0]], self._r[0] + np.cumsum(seg)])

    def dir(self, r: np.ndarray | float) -> np.ndarray:
        """Unit direction of the path at distance r (vectorised)."""
        r = np.atleast_1d(np.asarray(r, dtype=float))
        x = np.log10(np.maximum(r, 1e-12))
        n = len(self.x)
        if n == 1:
            return np.repeat(self.u[:1], len(r), axis=0)
        xc = np.clip(x, self.x[0], self.x[-1])
        i = np.clip(np.searchsorted(self.x, xc, side="right") - 1, 0, n - 2)
        # non-uniform Catmull-Rom (Barry–Goldman) with knots = log r; clamp the ends
        i0, i1, i2, i3 = np.maximum(i - 1, 0), i, i + 1, np.minimum(i + 2, n - 1)
        t0, t1, t2, t3 = self.x[i0], self.x[i1], self.x[i2], self.x[i3]
        t0 = np.where(i0 == i1, t1 - (t2 - t1), t0)
        t3 = np.where(i3 == i2, t2 + (t2 - t1), t3)
        P0, P1, P2, P3 = self.u[i0], self.u[i1], self.u[i2], self.u[i3]
        P0 = np.where((i0 == i1)[:, None], 2 * P1 - P2, P0)
        P3 = np.where((i3 == i2)[:, None], 2 * P2 - P1, P3)
        t = xc[:, None]
        t0, t1, t2, t3 = (v[:, None] for v in (t0, t1, t2, t3))
        A1 = (t1 - t) / (t1 - t0) * P0 + (t - t0) / (t1 - t0) * P1
        A2 = (t2 - t) / (t2 - t1) * P1 + (t - t1) / (t2 - t1) * P2
        A3 = (t3 - t) / (t3 - t2) * P2 + (t - t2) / (t3 - t2) * P3
        B1 = (t2 - t) / (t2 - t0) * A1 + (t - t0) / (t2 - t0) * A2
        B2 = (t3 - t) / (t3 - t1) * A2 + (t - t1) / (t3 - t1) * A3
        C = (t2 - t) / (t2 - t1) * B1 + (t - t1) / (t2 - t1) * B2
        return C / np.linalg.norm(C, axis=1, keepdims=True)

    def point(self, r):
        r = np.atleast_1d(np.asarray(r, dtype=float))
        return r[:, None] * self.dir(r)

    def odometer(self, r):
        return np.interp(np.asarray(r, dtype=float), self._r, self._s)

    def frame(self, r: float) -> tuple[np.ndarray, np.ndarray, np.ndarray]:
        """Tangent, 'up' (towards the celestial north pole) and 'right' at distance r."""
        h = r * 1e-4
        T = (self.point(r + h) - self.point(max(r - h, 1e-12)))[0]
        T /= np.linalg.norm(T)
        z = np.array([0.0, 0.0, 1.0])
        N = z - z.dot(T) * T
        if np.linalg.norm(N) < 1e-6:
            N = np.array([1.0, 0.0, 0.0]) - T[0] * T
        N /= np.linalg.norm(N)
        return T, N, np.cross(T, N)


@dataclass
class Candidate:
    obj: Obj
    r: float
    angle_deg: float
    tube_deg: float


@dataclass
class Waypoint:
    slot: int
    obj: Obj
    s_ly: float
    off_x: float
    off_y: float
    milestone: bool = False


@dataclass
class LegStat:
    from_key: str
    to_key: str
    slot_a: int
    slot_b: int
    r_a: float
    r_b: float
    needed: int
    candidates: int

    @property
    def feasible(self) -> bool:
        return self.candidates >= self.needed


@dataclass
class CourseBuild:
    key: str
    max_slot: int
    path: Path
    milestones: list[Milestone]
    waypoints: list[Waypoint] = field(default_factory=list)
    legs: list[LegStat] = field(default_factory=list)


def interest(o: Obj) -> float:
    score = 10.0 * o.famous
    if o.names.get("en"):
        score += 3.0
    if o.kind == Kind.STAR:
        if o.absmag is not None:
            score += min(8.0, max(0.0, (2.0 - o.absmag) * 0.8))
    else:
        score += 4.0
    if o.desc:
        score += 2.0
    return score


def course_milestones(spec: dict, cat: dict[str, Obj]) -> list[Milestone]:
    pluto = cat["SOL-PLUTO"]
    out: list[Milestone] = []
    for m in spec["milestones"]:
        o = cat[m["object"]]
        if o.ra is None or o.dist_ly is None:
            raise ValueError(f"milestone {o.key} needs ra/dec and a distance")
        out.append(Milestone(o.key, slot_for_minutes(int(m["t_min"])), o.dist_ly,
                             np.array(unit_vector(o.ra, o.dec))))
    first = out[0]
    # anchor at Pluto's distance pointing the same way as the first milestone (pins slot 0)
    return [Milestone(pluto.key, 0, PLUTO_AU / 63241.077, first.u.copy())] + out


def candidates_for(path: Path, cat: dict[str, Obj], exclude: set[str]) -> list[Candidate]:
    objs = [o for o in cat.values()
            if o.ra is not None and o.dist_ly is not None and o.key not in exclude
            and o.kind not in (Kind.PLANET, Kind.MOON)]
    if not objs:
        return []
    r = np.array([o.dist_ly for o in objs])
    u = np.array([unit_vector(o.ra, o.dec) for o in objs])
    d = path.dir(r)
    ang = np.degrees(np.arccos(np.clip(np.sum(u * d, axis=1), -1, 1)))
    tube = tube_deg(r)
    keep = np.nonzero(ang <= tube)[0]
    return [Candidate(objs[i], float(r[i]), float(ang[i]), float(tube[i])) for i in keep]


def allocate_leg(cands: list[Candidate], n: int, r_a: float, r_b: float, end_leg: bool,
                 penalty: dict[str, float], lam: float = 6.0) -> list[Candidate]:
    """Pick n candidates in (r_a, r_b) following the blended CDF of §5.5 step 4."""
    if n <= 0:
        return []
    cs = sorted((c for c in cands if r_a < c.r < r_b), key=lambda c: (c.r, c.obj.key))
    m = len(cs)
    if m == 0:
        return []
    la, lb = math.log10(r_a), math.log10(r_b)
    F = np.array([0.5 * (math.log10(c.r) - la) / (lb - la) + 0.5 * (i + 0.5) / m
                  for i, c in enumerate(cs)])
    base = np.array([interest(c.obj) - lam * (c.angle_deg / max(c.tube_deg, 1e-6))
                     - penalty.get(c.obj.key, 0.0) for c in cs])
    picks: list[Candidate] = []
    prev = -1
    n_eff = min(n, m)
    half = 0.5 / (n_eff + (0 if end_leg else 1))
    prev_kind = None
    for j in range(1, n_eff + 1):
        q = j / n_eff if end_leg else j / (n_eff + 1)
        lo, hi = prev + 1, m - (n_eff - j)  # leave room for the remaining picks
        idx = [i for i in range(lo, hi) if abs(F[i] - q) <= half]
        if not idx:
            idx = [min(range(lo, hi), key=lambda i: abs(F[i] - q))]
        best = max(idx, key=lambda i: (base[i] + (1.5 if cs[i].obj.kind != prev_kind else 0.0),
                                       -abs(F[i] - q)))
        picks.append(cs[best])
        prev_kind = cs[best].obj.kind
        prev = best
    return picks


def build_course(spec: dict, cat: dict[str, Obj], max_slot: int,
                 used_elsewhere: dict[str, int]) -> CourseBuild:
    ms_all = course_milestones(spec, cat)
    path = Path(ms_all)
    cb = CourseBuild(spec["key"], max_slot, path, [m for m in ms_all if m.slot <= max_slot])
    pinned = cb.milestones
    beyond = [m for m in ms_all if m.slot > max_slot]
    exclude = {m.key for m in ms_all}
    cands = candidates_for(path, cat, exclude)
    penalty = {k: 3.0 for k, n in used_elsewhere.items() if n and cat[k].famous == 0}

    def wp(o: Obj, r: float, slot: int, milestone=False) -> Waypoint:
        T, N, B = path.frame(r)
        d = np.array(unit_vector(o.ra, o.dec)) * r - path.point(r)[0] if o.ra is not None else np.zeros(3)
        return Waypoint(slot, o, float(path.odometer(r)), float(d.dot(B)), float(d.dot(N)), milestone)

    pluto = cat["SOL-PLUTO"]
    cb.waypoints.append(Waypoint(0, pluto, float(path.odometer(pinned[0].r)), 0.0, 0.0, True))
    legs = list(zip(pinned, pinned[1:]))
    for a, b in legs:
        cb.legs.append(LegStat(a.key, b.key, a.slot, b.slot, a.r, b.r, b.slot - a.slot - 1,
                               sum(1 for c in cands if a.r < c.r < b.r)))
        for k, c in enumerate(allocate_leg(cands, b.slot - a.slot - 1, a.r, b.r, False, penalty), start=1):
            cb.waypoints.append(wp(c.obj, c.r, a.slot + k))
        cb.waypoints.append(wp(cat[b.key], b.r, b.slot, True))
    last = pinned[-1]
    if last.slot < max_slot:
        if not beyond:
            raise ValueError(f"{spec['key']}: needs a milestone beyond slot {max_slot}")
        nxt = beyond[0]
        frac = (max_slot - last.slot) / (nxt.slot - last.slot)
        r_end = 10 ** (math.log10(last.r) + frac * (math.log10(nxt.r) - math.log10(last.r)))
        n = max_slot - last.slot
        cb.legs.append(LegStat(last.key, f"(t={minutes_for_slot(max_slot)//60} h)", last.slot, max_slot,
                               last.r, r_end, n, sum(1 for c in cands if last.r < c.r <= r_end)))
        for k, c in enumerate(allocate_leg(cands, n, last.r, r_end * (1 + 1e-12), True, penalty), start=1):
            cb.waypoints.append(wp(c.obj, c.r, last.slot + k))
    cb.waypoints.sort(key=lambda w: w.slot)
    # catalogue distances are quantised, so equal r happens: nudge the odometer to stay strictly increasing
    for prev, w in zip(cb.waypoints, cb.waypoints[1:]):
        if w.s_ly <= prev.s_ly:
            w.s_ly = prev.s_ly * (1 + 1e-7)
    return cb
