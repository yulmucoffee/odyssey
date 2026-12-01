# S3 spike: can commercial-use data fill the courses? (2026-12-01)

Rule from Yulmu (2026-12-01): every source must allow commercial use.

## Licences checked
| Source | Licence | Commercial use |
|---|---|---|
| HYG v4.1 | CC BY-SA 4.0 | yes (see Hipparcos note) |
| OpenNGC v20260501 | CC BY-SA 4.0 | yes |
| Curated YAML (ours) | ours | yes |
| Gaia DR3 + Bailer-Jones distances | **CC BY-NC 3.0 IGO** (cosmos.esa.int/web/gaia-users/license) | **no**, needs prior ESA authorisation via data.licences@esa.int (ESDC terms, clause 2) |
| AT-HYG v3.2 | labelled CC BY-SA 4.0, but its distances beyond ~1,500 ly are Gaia DR3 | same Gaia problem |

Hipparcos note: ESDC terms put "data hosted in the ESA Space Science Archives" under CC BY-NC 3.0 IGO. HYG
redistributes Hipparcos-derived values under CC BY-SA. A single ESA request should cover Hipparcos,
Tycho-2 and Gaia together. Flag for the P9 licence review.

## Candidate counts (tube = `course.TUBE`, 100 h = slot 1194)
Without Gaia (HYG + OpenNGC + 301 curated objects):

| Course | 0–24 h | 24–100 h: of 912 slots, filled |
|---|---|---|
| Centaurus | all legs feasible | 276 (30%) |
| Orion | all legs feasible | 286 (31%) |
| Sagittarius | all legs feasible | 504 (55%) |
| Andromeda | all legs feasible | 72 (8%) |

Adding the Gaia-distance stars from AT-HYG (V < 10, beyond 1,400 ly; a proxy for the Gaia tube queries):

| Course | 24–100 h legs |
|---|---|
| Centaurus | 306/2,978 ✓, 745/1,060 ✓ |
| Orion | 5/10 ✓, 719/3,686 ✓, 186/90 ✗ |
| Sagittarius | 527/3,750 ✓, 34/88 ✓, 209/370 ✓, 34/42 ✓, 137/64 ✗ |
| Andromeda | 912/725 ✗ |

The V < 11 subset (2.6× the stars) or Gaia G < 12 tube queries (`queries/gaia`) close the remaining gaps.

## Conclusions
1. **0–24 h is fully buildable now** from commercial-use sources: all 4 courses pass every §6.4 gate,
   with 45–59 named objects per course in the first 24 h (target ≥ 30). DB 0.34 MB, lookup ≈ 5 µs.
2. **24–100 h cannot be filled with distinct real objects without Gaia-derived distances.** Only 8–55% of the
   slots can be filled. Wider tubes don't help: catalogue stars without Gaia thin out past
   ~1,000 ly.
3. With Gaia data (direct or via AT-HYG), 24–100 h is feasible after small milestone retiming.
4. Size: well under 25 MB. Extrapolating from 24 h, 4 × 1,195 slots plus ~5k objects stays < 1 MB.

## Decision (Yulmu, 2026-12-01): use Gaia
The star layer now comes from AT-HYG v3.2 (V < 11), whose distances are mostly Gaia DR3. All 4 courses
validate to 100 h (1,195 slots each), DB 0.91 MB. Commercial release still needs ESA authorisation
(P9 licence checklist).

## Options considered for 24–100 h
- Ask ESA for commercial authorisation (data.licences@esa.int) covering Gaia DR3, Hipparcos and Tycho-2.
  If granted: `celestial gaia-queries`, then `scripts/gaia_fetch.py` on a networked machine, then `build --hours 100 --with-gaia`.
- Or change PLAN §5.3 so 24–100 h travels more slowly (reach about 1,500–2,000 ly at 100 h) and only uses
  catalogue-quality objects. That is a design change.
