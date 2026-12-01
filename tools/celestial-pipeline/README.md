# celestial-pipeline

Builds Odyssey's read-only `celestial.sqlite` (docs/PLAN.md §5–§6).

```
uv run celestial build            # 100 h, ~25 s; fetch pinned sources → courses → out/celestial.sqlite, report.md, ATTRIBUTION.md
uv run celestial validate         # §6.4 gates on an existing DB (CI)
uv run celestial gaia-queries     # write tube ADQL along each course to queries/gaia/
uv run pytest
```

## Inputs
| Source | Pin | Licence |
|---|---|---|
| AT-HYG v3.2, V < 11 subset (Tycho-2 + HYG 4.1 + Gaia DR3 distances, IAU names), ~850k stars | astronexus/ATHYG-Database @ `650346e`, sha256 in `sources.py` | CC BY-SA 4.0; contains Gaia data (CC BY-NC 3.0 IGO) |
| OpenNGC NGC + addendum | `v20260501` | CC BY-SA 4.0 |
| `curated/objects.yaml`, `curated/courses.yaml` | this repo | ours (DB ships CC BY-SA 4.0) |
| Gaia DR3 direct tube queries + Bailer-Jones 2021 (optional, `--with-gaia`, for P8 depth) | saved ADQL in `queries/gaia/`, results in `data/gaia/` | CC BY-NC 3.0 IGO |

Gaia results are fetched with `python3 scripts/gaia_fetch.py queries/gaia data/gaia` (stdlib only) on a machine
that can reach `gea.esac.esa.int`; the cloud sandbox cannot.

## Slot numbering (matches OdysseyCore `WaypointSchedule`)
- Tour: `tour.seq` 0..8 = Moon, Mercury, Venus, Mars, Jupiter, Saturn, Uranus, Neptune, Pluto at whole minutes (5..30 min).
- Grid: `waypoint.slot` k at 30 min + 5 min·k. Slot 0 is `SOL-PLUTO` in every course, so app ordinal = 8 + k.
- `region.start_slot` uses grid slots; the tour is implicitly `SOLAR SYSTEM`.
- `object.kind` and `object.dist_src` enums: `catalog.py` (`Kind`, `DistSrc`). Never renumber.
- `meta["spline.<course>"]`: JSON `[[t_sec, s_ly], …]`, a smoothed odometer for the renderer.

## How a course is built (§5.5)
The path is a direction field u(r) over distance from Earth: a Catmull-Rom spline through the milestone
directions with log10 r as knot parameter. Each object maps to the path point at its own distance, so
the odometer rises with distance and the view stays coherent. Candidates are objects within a tube
half-angle that narrows from "anywhere" near the Sun to 8° beyond 1,000 ly (`course.TUBE`). Each leg
between pinned milestones gets its fixed slot count, filled at the quantiles of
½·uniform(log r) + ½·candidate count, choosing the most interesting object near each quantile.
