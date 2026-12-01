import math
import sqlite3
from pathlib import Path

import numpy as np
import pytest

from celestial import cli
from celestial.catalog import LY_PER_PC, norm_designation, unit_vector
from celestial.course import Candidate, Milestone, Path as CoursePath, allocate_leg, slot_for_minutes
from celestial.catalog import Kind, Obj

FIX = Path(__file__).parent / "fixtures"


def test_slot_numbering_matches_core():
    assert slot_for_minutes(30) == 0  # Pluto, ordinal 8
    assert slot_for_minutes(35) == 1
    assert slot_for_minutes(24 * 60) == 282
    assert slot_for_minutes(100 * 60) == 1194
    with pytest.raises(ValueError):
        slot_for_minutes(33)


def test_distance_conversion():
    assert LY_PER_PC == pytest.approx(3.26156, rel=1e-5)


def test_designations():
    assert norm_designation("NGC0224") == "NGC 224"
    assert norm_designation("IC0434") == "IC 434"
    assert norm_designation("Mel 025") == "Mel 25"
    assert norm_designation("Mel022") == "Mel 22"


def test_path_interpolates_directions_and_odometer_increases():
    ms = [Milestone("a", 0, 1e-3, np.array(unit_vector(0, 0))),
          Milestone("b", 10, 10.0, np.array(unit_vector(90, 0))),
          Milestone("c", 20, 1000.0, np.array(unit_vector(90, 60)))]
    p = CoursePath(ms)
    for m in ms:
        assert np.allclose(p.dir(m.r)[0], m.u, atol=1e-9)
    r = np.geomspace(1e-3, 1000, 500)
    assert np.all(np.diff(p.odometer(r)) > 0)
    assert np.all(p.odometer(r) >= r * (1 - 1e-6))


def _cand(i, r):
    return Candidate(Obj(key=f"X{i}", kind=Kind.STAR, ra=0, dec=0, dist_ly=r), r, 0.0, 8.0)


def test_allocation_is_ordered_unique_and_complete():
    cs = [_cand(i, 10 ** (1 + 2 * i / 300)) for i in range(300)]
    picks = allocate_leg(cs, 40, 10.0, 1000.0, False, {})
    assert len(picks) == 40
    rs = [c.r for c in picks]
    assert rs == sorted(rs) and len(set(rs)) == 40
    assert len({c.obj.key for c in picks}) == 40


def test_allocation_reports_shortfall():
    cs = [_cand(i, 20.0 + i) for i in range(5)]
    assert len(allocate_leg(cs, 10, 10.0, 1000.0, False, {})) == 5


@pytest.fixture(scope="module")
def built(tmp_path_factory, monkeypatch_module=None):
    out = tmp_path_factory.mktemp("out")
    cli.CURATED, cli.OUT = FIX, out
    cli.main(["build", "--hours", "6"])
    return out


def test_build_is_deterministic(built, tmp_path):
    h1 = dict(sqlite3.connect(built / "celestial.sqlite").execute("SELECT key, value FROM meta"))["build_hash"]
    cli.OUT = tmp_path
    cli.main(["build", "--hours", "6"])
    h2 = dict(sqlite3.connect(tmp_path / "celestial.sqlite").execute("SELECT key, value FROM meta"))["build_hash"]
    assert h1 == h2
    assert (built / "celestial.sqlite").read_bytes() == (tmp_path / "celestial.sqlite").read_bytes()


def test_schema_and_tour(built):
    db = sqlite3.connect(built / "celestial.sqlite")
    tour = db.execute("SELECT t_sec, o.key FROM tour JOIN object o ON o.id = tour.object_id ORDER BY seq").fetchall()
    assert [t for t, _ in tour] == [300, 420, 540, 660, 840, 1080, 1320, 1560, 1800]
    assert tour[-1][1] == "SOL-PLUTO"
    first = db.execute("SELECT o.key FROM waypoint w JOIN object o ON o.id=w.object_id WHERE slot=0").fetchall()
    assert all(k == "SOL-PLUTO" for (k,) in first)
    s = [r[0] for r in db.execute("SELECT s_ly FROM waypoint WHERE course_id=1 ORDER BY slot")]
    assert all(b > a for a, b in zip(s, s[1:]))
    assert db.execute("SELECT name FROM name_i18n WHERE name_key='HIP 70890' AND lang='ko'").fetchone()[0]
