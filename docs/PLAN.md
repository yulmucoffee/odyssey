# Odyssey: Architecture and Phased Implementation Plan

**Status:** v1.1 · 2026-12-01 · decisions settled · planning only, no app code yet
**Inputs:** the original spec (thread root, 2026-12-01) plus the addendum from the same day: no visible spaceship, fully realistic visuals, planets that look real and are built from open sources, and a UI inspired by *2001: A Space Odyssey* that is ultra-minimal, thin, modern, futuristic and form-breaking.
**Where the work runs:** app phases run on the MacBook, because Xcode previews are needed. The data and asset pipelines can run in the cloud.
**Decisions:** Yulmu settled D1–D10 on 2026-12-01 (§16). Two differ from the first draft: **D3**, Sprint minutes move in 1-minute steps, and **D8**, there is no inspection mode, only the view out of a window, for every object.

---

## 0. Summary

- **App shape.** A native SwiftUI app for **iOS 26+** plus one WidgetKit extension. Almost all code lives in one local Swift package, `OdysseyKit`, split into 9 targets. There is one third-party dependency: GRDB, used for read-only SQLite.
- **Renderer.** One custom **Metal** renderer replaces SpriteKit (D1). Photorealism needs HDR float render targets, cube maps, lookup tables, a separate resolution for each pass, and exact frame pacing. SpriteKit's `SKShader` only accepts GLSL-style source and offers none of those. The renderer stays **2.5D**: it uses no meshes, only screen-space impostors, billboards and point sprites.
- **Realism.**
  - Real maps on the planets: NASA/USGS public-domain data, plus Solar System Scope textures under CC BY 4.0.
  - A real sky: NASA SVS Deep Star Maps, with Hipparcos and Gaia stars at physically correct brightness and colour.
  - Real photos for famous deep-sky objects, from ESA/Hubble, ESA/Webb and ESO (all CC BY 4.0).
  - Physically based shading: atmospheres, rings, regolith, limb darkening, and gravitational lensing around black holes.
  - No ship, no cockpit, no cartoon warp streaks.
- **Time → distance.**
  - Every journey follows a **Course**: a curated path through real objects in one direction of the sky (D2).
  - Every journey starts with the same 30-minute **solar grand tour**, from the Moon to Pluto.
  - After that, the journey passes one **real catalogue object per 5-minute slot**, up to 10,000 h.
  - The same course and the same duration always give the same destination. The destination is shown live while the user picks a time.
  - Sprint durations are set to the minute (D3). A target that falls between two waypoints arrives at the last waypoint before it, with a slower final approach that lands exactly on time.
- **Arrival = the window (D8).** There is no separate inspection mode for any object. The ship stops near the destination and the user is simply looking out of the window. Dragging drifts the viewpoint around the object under its real light.
- **Celestial DB.** An offline, deterministic Python pipeline combines HYG/AT-HYG (Hipparcos), Gaia DR3 with Bailer-Jones distances, OpenNGC, IAU star names and our own curated YAML. It produces `celestial.sqlite`, about 20–25 MB for 4 launch courses. A validator checks that every slot is filled.
- **Timer.**
  - The timer is pure timestamp math, with no running timers anywhere.
  - The Live Activity uses the system `timerInterval` views and needs no background updates.
  - A local notification marks arrival.
- **UI ("Silence").**
  - The universe is the interface, and the UI uses one thin typeface.
  - White ink at four opacities and hairlines replace chrome.
  - Gestures come first: hold to launch, pinch to change the time scale, tap to reveal controls.
  - Liquid Glass appears only on transient controls.
- **Delivery.** 10 phases. P0 is three spikes that retire the biggest risks: renderer cost, Live Activity behaviour and catalogue density.

---

## 1. Requirements digest

| ID | Requirement | Source |
|---|---|---|
| F1 | Up to 3 independent journey slots. At most 1 runs at a time, and another can start only after the running one is paused. | spec §2 |
| F2 | Tiers: Sprint is 5 min to under 100 h, set with a two-column h/m wheel. Expedition is 100 to 999 h, set with a one-column h wheel in large type. Odyssey is 1,000 to 10,000 h, set by direct numeric input. | spec §2 |
| F3 | Waypoints: the solar system from 5 to 30 min (Moon first, Pluto at 30 min). Famous nearby stars and constellations from 30 min to 24 h. A real catalogue object every 5 min from 24 h to 10,000 h. | spec §3 |
| F4 | Naming happens only on arrival. A major object keeps its real name and gets a log title. A nameless object gets a permanent nickname from the user. No popups or alerts while travelling. | spec §3 |
| F5 | Pause keeps position. Abort & Dock lands at the nearest object, counts as success, and its record is kept. The Logbook lists object, name, elapsed time and date. | spec §4 |
| F6 | Clean screenshot with no UI. | spec §6 |
| F7 | The timer never stops in the background, because it is timestamp-based. On re-entry the position syncs at once. | spec §6 |
| F8 | Live Activity and Dynamic Island show the timer (with `timerInterval`), the current region or object, and progress. | spec §6 |
| F9 | Background sound, mixed with other audio or solo, with presets: deep space, unknown radio, waves and wind. | spec §6 |
| N1 | Light 2.5D rendering. At least 2 stars are visible at all times. Nebulae come from a noise shader and take about 1 h to cross the screen. Close flybys. Arrival inspection uses a sphere-mapped impostor that rotates on drag, with a movable light (replaced by the window view, D8). | spec §5 |
| N2 | Power: 20–30 fps while idle, 120 fps on touch or while looking around on arrival. | spec §5 |
| N3 | Liquid Glass controls. During a journey, only the time is shown at the top. | spec §6 |
| A1 | The spaceship is never shown. | addendum |
| A2 | Visuals are fully realistic. | addendum |
| A3 | Planets look real: real imagery from open sources, with licences checked. | addendum |
| A4 | The UI is inspired by *2001*: ultra-minimal, thin, modern, futuristic and form-breaking, with everything removable removed. | addendum |

**How this plan reads "realistic":** appearance is physically based (light, colour, scale and brightness), while camera motion is cinematic rather than physical. A literal faster-than-light view would be unwatchable, because stars would flash past in milliseconds. The noise-shader nebula from N1 stays for ambient and unnamed nebulosity, and famous objects use real imagery (§7).

**What D8 changes in N1:** the spec's arrival inspection (a sphere-mapped impostor rotated by drag, with a light the user can move) is replaced by the window view. Every object, from planets and stars to nebulae, galaxies and black holes, is seen exactly as it would look outside a window. The touch-to-120 fps rule still applies while the user drags.

---

## 2. Platform baseline

- **Target:** iOS **26.0** minimum, built with the current iOS 27 SDK (D7). iOS 26 is where the Liquid Glass SwiftUI APIs (`glassEffect`, `GlassEffectContainer`, `.buttonStyle(.glass)`) and Apple-hosted Background Assets packs first appear.
- **Devices:** iPhone only, portrait only. Dynamic Island where the hardware has it, and the Lock Screen Live Activity on every device.
- **Language:** Swift 6 language mode with strict concurrency, SwiftUI lifecycle and Observation (`@Observable`).
- **Data:** SwiftData holds user data in an App Group container. GRDB opens the celestial DB read-only (`immutable=1`).
- **Graphics:** Metal 3 (MSL). An `MTKView` with `isPaused = true` is drawn on demand from our own `CADisplayLink`, which sets `preferredFrameRateRange`. Info.plist sets `CADisableMinimumFrameDurationOnPhone = YES`, which is required for more than 60 Hz.
- **System frameworks:** AVAudioSession and AVAudioEngine; ActivityKit and WidgetKit; AppIntents (`LiveActivityIntent`); UserNotifications; Photos (add-only); MetricKit.
- **Offline v1:** no network, no account, no analytics. The privacy manifest declares the required-reason APIs, such as UserDefaults.

---

## 3. Architecture

### 3.1 Repository layout

```
odyssey/
├─ Odyssey.xcodeproj               # 2 thin targets (App, Widgets), buildable folders
├─ App/                            # @main, scene wiring, Info.plist, entitlements,
│                                  # asset catalogs (texture sets), celestial.sqlite
├─ Widgets/                        # Live Activity + Dynamic Island extension
├─ Packages/OdysseyKit/
│  ├─ Package.swift
│  ├─ Sources/
│  │  ├─ OdysseyCore/              # pure Swift: Tier, Journey state machine, TimeMath, slot math
│  │  ├─ OdysseyCelestial/         # GRDB store, Object/Waypoint/Course, destination & dock lookup,
│  │  │                            # solar ephemerides (Keplerian elements)
│  │  ├─ OdysseyData/              # SwiftData models, repositories, App Group container
│  │  ├─ OdysseyEngine/            # JourneyEngine, notifications, LiveActivityController
│  │  ├─ OdysseyActivity/          # ActivityAttributes, ContentState, LiveActivityIntents (shared)
│  │  ├─ OdysseyRender/            # Metal renderer, passes, .metal shaders, frame governor, capture
│  │  ├─ OdysseyAudio/             # session policy, engine graph, presets
│  │  ├─ OdysseyDesign/            # tokens, type, hairlines, glass controls, wheels, haptics
│  │  └─ OdysseyFeatures/          # Space, Chart, Voyage, Arrival (window + naming), Log, Settings
│  └─ Tests/                       # one test target per source target
├─ tools/
│  ├─ celestial-pipeline/          # Python (uv): fetch → normalize → courses → select → sqlite → validate
│  └─ asset-pipeline/              # Python: textures → cube maps/mips/normals, atmosphere LUTs,
│                                  # DSO image prep, ATTRIBUTION.md
└─ docs/
   ├─ adr/                         # ADR-001 renderer, ADR-002 courses, ADR-003 persistence, …
   └─ spikes/                      # P0 measurements
```

Keeping the `.xcodeproj` thin, with code in the package and buildable folders, keeps `pbxproj` churn, merge conflicts and AI edits to project files rare.

### 3.2 Module dependencies

```
App ─► OdysseyFeatures ─┬─► OdysseyEngine ─┬─► OdysseyData ──────► OdysseyCore
                        │                  ├─► OdysseyCelestial ─► OdysseyCore
                        │                  └─► OdysseyActivity ──► OdysseyCore
                        ├─► OdysseyRender ───► OdysseyCore   (value types only)
                        ├─► OdysseyAudio
                        └─► OdysseyDesign
Widgets ─► OdysseyActivity, OdysseyDesign
```

Rules:
1. `OdysseyCore` imports no UI framework, so its tests run fast on the macOS host.
2. `OdysseyRender` never touches SwiftData. It receives a `Sendable` `VoyageFrameState`.
3. The widget never opens a database. Everything it shows arrives in `ContentState`.
4. P0 must confirm that Xcode compiles `.metal` files in a package target into `default.metallib` inside `Bundle.module`. If it does not, the shaders move to the App target and the renderer takes an `MTLLibrary` injected from there.

### 3.3 Runtime flow

- `JourneyEngine` (`@MainActor @Observable`) is the single source of truth for slots and journeys.
- On every display-link tick, the Voyage screen builds a `VoyageFrameState` and hands it to the renderer. It holds elapsed time, course, slot index and fraction, the smoothed odometer, the active flybys, the region, and an exposure hint.
- When the scene phase changes, `engine.reconcile(now:)` runs. It finalises any arrival that happened in the background, re-requests the Live Activity if needed, and resumes audio state.

---

## 4. Domain model and persistence

### 4.1 Journey state machine

```
             start                    pause
  [ready] ─────────► [running] ◄───────────────► [paused]
                       │    │       resume           │
       elapsed ≥ target│    │ dock                   │ dock
                       ▼    ▼                        ▼
                 [arrived · pending log] ◄───────────┘
                       │  name or log title saved (or skipped)
                       ▼
                   [logged]  → slot freed
```

- **At most one `running` journey across all slots.** The engine enforces this, and a property test checks it. If journey B is started or resumed while A runs, A is auto-paused and a one-line note appears ("I · PAUSED"). No dialog is shown.
- **Arrival is computed, never ticked:** `arrivedAt = runningSince + (target − accumulated)`. If the app was suspended at that moment, the arrival is finalised on the next foreground with that exact timestamp.
- **A pending-log arrival survives killing the app** and is the first thing shown on the next open.
- **Dock:** see §5.6.

### 4.2 Time math (OdysseyCore)

```
elapsed(now) = min(target, accumulated + max(0, now − runningSince ?? now))
pause:  accumulated += now − runningSince; runningSince = nil; close segment
resume: runningSince = now; open segment
```

- The timer uses the wall clock (`Date`), because the Live Activity timer views need `Date`s. Negative intervals are clamped, and `significantTimeChangeNotification` triggers a reconcile.
- Manual clock tampering is an accepted risk for a personal tool (R13).
- A `Clock` protocol is injected everywhere, so tests run deterministically.
- The HUD never uses a `Timer`. It uses self-updating `Text(timerInterval:)`, or the display link that is already running for rendering.

### 4.3 SwiftData models

The models are CloudKit-ready: every property has a default, relationships are optional, and there are no `.unique` constraints. That keeps iCloud sync possible later without migrations.

| Model | Fields |
|---|---|
| `Journey` | `id: UUID`, `slotIndex: Int (0…2)`, `tier`, `courseKey`, `targetSeconds: Int` (multiple of 60), `targetSlot: Int`, `status`, `accumulatedSeconds: Double`, `runningSince: Date?`, `createdAt`, `endedAt?`, `segments: [FocusSegment]?` |
| `FocusSegment` | `start: Date`, `end: Date?`, `journey?`. Used for daily focus stats and as an audit trail. |
| `LogEntry` | `id`, `journeyID`, `outcome` (completed, docked or returned), `objectKey`, `snapshot` (display name, designation, kind, distanceLy), `courseKey`, `slot`, `elapsedSeconds`, `targetSeconds`, `arrivedAt`, `logTitle?`, `tier` |
| `Nickname` | `objectKey`, `name`, `createdAt`, `updatedAt`. One per object, enforced in code. |

- **Object identity.** `objectKey` is the canonical designation (`"HIP 70890"`, `"NGC 1976"`, `"Gaia DR3 4472832130942575872"`, `"SOL-MOON"`). Combined with the snapshot, the logbook survives DB rebuilds, and DB row ids stay internal (R14).
- **Settings** live in `@AppStorage`: sound preset, mix mode and volume; elapsed or remaining display; arrival notification on or off; explicit controls (accessibility); keep-awake (off by default).

---

## 5. Time → distance ("warp") mapping

### 5.1 Concepts

- **Slot.** A point on the 5-minute grid after the solar tour: `t_k = 30 min + 5 min · k`, for `k = 0 … 119,994` (which reaches 10,000 h).
- **Course.** A path through real space in one general direction of the sky, defined by curated **milestones** (famous objects pinned to planned times). Each course owns one waypoint per slot.
- **Waypoint.** `(course, slot) → (object, odometer s_k [ly], flyby offset)`.
- **Odometer `s(t)`.** Distance travelled along the path, always increasing. The distance shown to the user is each object's real distance from Earth.
- **Why courses.** If all slots were sorted by distance from Earth, consecutive objects would sit in opposite directions and the camera would whip around the sky. A course keeps the view coherent: what lies ahead approaches and slides past. It also gives variety, because a 3 h journey lands somewhere different on each course.

### 5.2 Shared solar grand tour (0–30 min, all courses)

| t | Waypoint | Note |
|---|---|---|
| 0:00 | Departure from high Earth orbit | Earth fills the lower third of the frame and recedes |
| 0:05 | Moon | 384,400 km, about 0.004 c on average |
| 0:07 | Mercury | |
| 0:09 | Venus | |
| 0:11 | Mars | |
| 0:14 | Jupiter | Galilean moons appear as small lit discs |
| 0:18 | Saturn | rings, with shadows on and from the planet |
| 0:22 | Uranus | |
| 0:26 | Neptune | |
| 0:30 | Pluto (with Charon) | about 39.5 AU, about 13 c on average since the Moon |

- At launch, the planets' **real current positions** are computed from JPL's approximate Keplerian elements. Lighting and phase are therefore correct for that date.
- The path visits the planets in the order the spec gives, like a Voyager-style "Grand Tour".
- Every tour body sits on a whole minute, so with 1-minute picker steps (D3) each one is a direct target. For example, 14 min goes to Jupiter and 26 min to Neptune.

### 5.3 Regime schedule (the same for every course; the pipeline tunes the exact values)

| Band | Time | Reach (from Earth, approx.) | Content |
|---|---|---|---|
| Solar | 0–30 min | ≤ 40 AU | planets, Moon, Pluto/Charon |
| Outer Solar System | 30–50 min | ≤ 0.1 ly | Kuiper Belt objects (Eris, Makemake, Arrokoth…), spacecraft heading the course's way (Voyager 1/2, Pioneer 10, New Horizons) |
| Neighbourhood | 50 min–24 h | ≤ ~1,500 ly | Alpha Centauri, Sirius, Procyon, Vega, Hyades, Pleiades, Betelgeuse, Rigel, the Orion complex (M42 ≈ 1,344 ly), Gaia BH1 (≈ 1,560 ly) |
| Local Arm | 24–100 h | ≤ ~6,000 ly | HIP and Gaia stars, M16/M8/M20, the Crab Nebula, Cygnus X-1, Eta Carinae |
| Galaxy | 100–1,000 h | ≤ ~80,000 ly | spiral arms, globular clusters (ω Centauri), the Galactic Centre (Sgr A* ≈ 26,700 ly on the Sagittarius course), the halo |
| Local Group | 1,000–3,000 h | ≤ ~3 Mly | LMC/SMC and M31/M33, toured through Gaia-resolved stars |
| Local Universe | 3,000–7,000 h | ≤ ~1 Gly | Centaurus A, the Virgo Cluster and M87*, Sombrero, Coma |
| Deep Universe | 7,000–10,000 h | → cosmic horizon (≈ 46 Gly comoving) | Gaia galaxies and quasars (3C 273…). The last waypoint is the edge of the observable universe. |

Average pace for flavour (never shown literally): about 1,500 ly in 24 h is about 5.5 × 10⁵ c.

### 5.4 Courses

| Course | Highlights (milestone examples) | Launch? |
|---|---|---|
| **Centaurus** (default for the first journey ever) | Voyager 2 → Proxima and α Cen (≈ 50 min) → Hadar → ω Centauri (~300 h) → Centaurus A (~3,500 h) → Shapley Supercluster → horizon | ✓ |
| **Orion** | Pioneer 10 → Sirius → Procyon → Aldebaran → Bellatrix → Betelgeuse → Rigel → the Belt → M42 (≈ 24 h) → Horsehead → Rosette → the anticentre → the Fornax Cluster → horizon toward the CMB Cold Spot (Eridanus) | ✓ |
| **Sagittarius** | New Horizons, Voyager 1 → Barnard's Star → Antares → Lagoon/Trifid/Omega/Eagle → **Sgr A*** (~600 h) → exit to the Sagittarius Dwarf → … | ✓ |
| **Andromeda** | Mirach → Almach → out of the disc → **M31** (~2,000 h) → M32/M110 → M33 → Perseus–Pisces → horizon | ✓ |
| Virgo | Spica → **M87*** → Sombrero → Markarian's Chain → Coma → 3C 273 | later |
| Cygnus, Taurus, Ursa Major, Carina, Perseus, Lyra, Scorpius | … | later |

- **Choosing a course on the Chart screen:** swipe the destination line sideways. The smart default is the course with the most unvisited famous objects at the chosen duration.
- After its main milestone, each course turns toward high galactic latitude and leaves through the halo. That avoids the zone of avoidance and the poorly measured far side of the disc.

### 5.5 Slot allocation (in the pipeline, per course)

1. **Path.** A smooth 3D curve through the milestones: centripetal Catmull-Rom, parameterised in log-distance.
2. **Candidates.** Every object inside a tube around the path (radius ≈ `tan 8° · s`, with a floor). For each, compute its projection `s` along the path and its perpendicular offset `ρ`.
3. **Leg budgets.** Milestones are pinned to their planned times, so each leg between two milestones has a fixed number of slots, `N`.
4. **Inside a leg,** choose `N` candidates at the quantiles of a blended CDF, `F = ½ · uniform(log s) + ½ · cumulative-candidate-count`. Near each quantile, pick the best of `score = interest (named, famous tier, brightness, type variety) − λ·ρ − duplicate penalty`. The result: voids are crossed in a few slots and dense fields slow the pace, so the felt warp follows real structure.
5. **Infeasible leg** (fewer candidates than `N`): the validator fails, and the fix is to move milestone times or widen the tube. Spike S3 measures this before any real build.
6. **Output.** For each slot, `(object_id, s, offset)`, plus the knots of a smoothed `s(t)` spline for the renderer.

### 5.6 Runtime rules

- **Destination** for a chosen duration `T`: the **last waypoint at or before `T`**. `T` has 1-minute resolution (D3). The waypoint grid stays at 5 minutes after the tour, and the tour itself sits on whole minutes.
  - When `T` falls between waypoints (for example 2 h 13 min), only the final leg is time-stretched: the ship leaves the previous waypoint on schedule, decelerates, and reaches the destination exactly at `T`. That leg runs at most 4 minutes slow, which reads as a natural arrival.
  - Expedition and Odyssey targets are whole hours, so they always land on the grid.
  - While the user scrolls, the preview costs one primary-key lookup per change.
- **Passing.** Crossing `t_k` passes waypoint k silently: no UI and no haptics, as the spec asks.
- **Abort & Dock at elapsed `e`.** The journey docks at the nearest waypoint by `|t_k − e|`, and a tie goes to the waypoint already passed. The real elapsed time is recorded, not the slot time. If `e < 2.5 min`, the record is "Returned to Earth", with no naming (D4).
- **Region label**, used by the Live Activity: each course maps slot ranges to region keys. Examples: SOLAR SYSTEM, OUTER SOLAR SYSTEM, LOCAL BUBBLE, ORION ARM, GALACTIC BULGE, HALO, LOCAL GROUP, VIRGO SUPERCLUSTER, COSMIC WEB.
- **Visual speed.** The renderer reads the smoothed `d log s / dt` and maps it to a bounded "cinematic" flow rate. It never shows the literal FTL rate.

---

## 6. Celestial DB and build pipeline

### 6.1 Data sources

| Source | Used for | Licence / credit | Notes |
|---|---|---|---|
| HYG v4 / **AT-HYG** (Hipparcos new reduction + Tycho-2 + Yale + Gliese) | named and bright stars, HIP numbers, the neighbourhood | **CC BY-SA 4.0** (verified). AT-HYG moved from GitHub to Codeberg. | Hipparcos credit to ESA |
| **Gaia DR3** `gaia_source` + Bailer-Jones (2021) geometric distances (`external.gaiaedr3_distance`) | stars beyond the reach of Hipparcos. Stars resolved in the LMC, SMC and M31, with distance = host galaxy distance + a depth model. | ESA/Gaia/DPAC. The licence is **believed to be CC BY-SA 3.0 IGO and still needs confirming**: the archive's credit page was down for maintenance when checked. | Tube queries only, never whole-sky dumps |
| Gaia DR3 `galaxy_candidates` (`redshift_ugc`) and `qso_candidates` (`redshift_qsoc`) | fill for the far universe, 50 Mly to the horizon | same as Gaia | Redshift → comoving distance (astropy, Planck18) |
| **OpenNGC** | nebulae, clusters and galaxies: type, size, position angle, Hubble type, redshift, parallax | **CC BY-SA 4.0** (verified). Columns include `Pax`, `RadVel`, `Redshift`. | Cross-identifies Messier numbers and common names |
| IAU WGSN star names | proper names | credit IAU | |
| **Curated YAML (ours)** | solar system bodies and orbital elements; about 400 famous objects with ko/en names, referenced distances and 1–2 line descriptions; black holes (Sgr A*, M87*, Cygnus X-1, Gaia BH1/BH3); spacecraft; course milestones | ours | hand-checked |

- **Galaxy distances.** Redshift alone is useless below about 30 Mly, and M31 is even blueshifted. Famous nearby galaxies therefore use curated distances that do not depend on redshift.
- **SIMBAD and NED** serve only for manual cross-checks. Their terms are aimed at research use, so nothing is bulk-embedded from them.

### 6.2 Pipeline (`tools/celestial-pipeline`, Python with uv and pinned dependencies)

```
fetch ─► normalize ─► distances ─► cross-match/dedupe ─► merge curated
      ─► course paths ─► candidates ─► slot allocation (§5.5)
      ─► build sqlite ─► validate ─► report.md + ATTRIBUTION.md
```

- **Deterministic.** Source versions are pinned (OpenNGC git tag, HYG version, saved ADQL text). Gaia subsampling uses `random_index`, and seeds are fixed. Input checksums go into `meta`.
- **Gaia queries** are cone or tube queries along each course path, using `CONTAINS(POINT…, CIRCLE…)` with parallax-quality cuts and a join to Bailer-Jones distances.
- **The output** is `celestial.sqlite`, a `report.md` (coverage, speed-profile plot, milestone table, size), and an attribution manifest.

### 6.3 Schema

```sql
CREATE TABLE meta (key TEXT PRIMARY KEY, value TEXT);          -- schema_version, build hash, sources, spline knots
CREATE TABLE object (
  id INTEGER PRIMARY KEY,
  key TEXT NOT NULL UNIQUE,                 -- canonical designation = objectKey
  kind INTEGER NOT NULL,                    -- planet, moon, dwarf, spacecraft, star, open/globular cluster,
                                            -- emission/reflection/planetary nebula, SNR, galaxy, quasar, black hole
  name_key TEXT,                            -- → name_i18n (famous only)
  ra REAL, dec REAL, dist_ly REAL, dist_src INTEGER, dist_err REAL,
  vmag REAL, bv REAL, teff REAL, radius_rsun REAL,
  maj_arcmin REAL, min_arcmin REAL, pa_deg REAL, hubble TEXT,
  famous INTEGER DEFAULT 0,                 -- 0..3 interest tier
  asset TEXT                                -- texture/image pack reference, if any
);
CREATE TABLE course (id INTEGER PRIMARY KEY, key TEXT UNIQUE, max_slot INTEGER, sort INTEGER);
CREATE TABLE waypoint (
  course_id INTEGER, slot INTEGER, object_id INTEGER,
  s_ly REAL, off_x REAL, off_y REAL,       -- odometer + flyby geometry
  PRIMARY KEY (course_id, slot)
) WITHOUT ROWID;
CREATE TABLE tour (seq INTEGER PRIMARY KEY, t_sec INTEGER, object_id INTEGER);   -- 0–30 min
CREATE TABLE region (course_id INTEGER, start_slot INTEGER, region_key TEXT, PRIMARY KEY (course_id, start_slot));
CREATE TABLE name_i18n (name_key TEXT, lang TEXT, name TEXT, PRIMARY KEY (name_key, lang));
CREATE TABLE description_i18n (object_id INTEGER, lang TEXT, text TEXT, PRIMARY KEY (object_id, lang));
```

### 6.4 Validation gates (run in CI on every DB build)

- Every slot of every shipped course is filled, and no object appears twice within a course.
- Milestones sit exactly at their planned slots.
- The odometer strictly increases, and the rolling median of distance from Earth never decreases.
- A report of the largest hop and of speed-profile smoothness.
- Famous-object coverage meets its target, for example ≥ 30 named objects within 24 h on each course.
- The DB is ≤ 25 MB, the same inputs produce the same output hash, and the attribution manifest is complete.

### 6.5 Size

An object row is about 40 B and a waypoint about 16 B. Four courses × 120k slots gives about 480k waypoints and about 450k objects, or roughly 20–25 MB after `VACUUM`. Later courses ship as Background Assets packs (§8.5).

---

## 7. Visual realism and asset sourcing

### 7.1 Realism rules

1. **No ship, cockpit, reticle or lens flare.** The camera is an invisible observer.
2. **Physically based light.** Magnitude → flux → HDR. Colour comes from a blackbody (B–V → T_eff). Planets are lit by the Sun with the correct phase, and night sides are dark.
3. **No twinkling** (there is no atmosphere), **no cartoon warp streaks**, and **no Hubble false-colour palette**. Colour is true: H-α red-pink and O III teal.
4. **Real imagery wherever it exists.** Elsewhere, physically modelled procedural detail. **An unresolved object stays a point of light** in its true colour, and the app never invents a surface for it.
5. **Slow, stately camera.** Motion is choreographed, not literal FTL.
6. **One consistent camera model:** auto-exposure, a filmic tone map and subtle grain. Near a bright star the background dims, as it would through a real camera.

### 7.2 Asset sources (licences checked on 2026-12-01)

| Asset | Source | Licence / credit | How it is used |
|---|---|---|---|
| Base maps for the planets, Sun and Saturn's rings | Solar System Scope textures (2k/8k) | **CC BY 4.0**, "© Solar System Scope", free to use | Primary maps for Mercury to Neptune. **Not** their dwarf-planet maps, because some of those are invented. |
| Moon | NASA SVS **CGI Moon Kit**: LRO colour up to 27360×13680, LOLA displacement up to 23040×11520 | NASA material is generally not copyrighted. Credit "NASA's Scientific Visualization Studio". No endorsement. | Colour map, plus a normal map derived from the displacement. The page notes the maps are tuned for looks, which suits us. |
| Earth | NASA Blue Marble NG, Black Marble, cloud maps (Visible Earth) | NASA, with credit and no endorsement | day, night, cloud and specular layers |
| Mercury, Mars, Venus (radar), Pluto/Charon, Ceres | USGS Astrogeology and NASA mission mosaics (MESSENGER, MOLA/Viking, Magellan, New Horizons, Dawn) | US government work, with credit to the mission | normal maps from the DEMs |
| Jupiter and Saturn detail (optional upgrade) | NASA/JPL Cassini and Juno global maps | "Courtesy NASA/JPL-Caltech", any use, no endorsement. Check each caption for third-party content. | replaces the SSS maps if they are sharper |
| Sky backdrop | NASA SVS **Deep Star Maps 2020**: about 1.7 B stars from Hipparcos-2, Tycho-2 and Gaia DR2, up to 65536×32768 half-float EXR | Credit "NASA/Goddard Space Flight Center Scientific Visualization Studio. Gaia DR2: ESA/Gaia/DPAC". The page states no licence of its own, so NASA's guidelines apply (to confirm). | downsampled to a 4k–8k HDR cube map |
| Photos of famous deep-sky objects | **ESA/Hubble, ESA/Webb, ESO** | **CC BY 4.0**. The credit must be shown exactly as given ("ESA/Hubble", "ESA/Webb", "ESO/…"). No endorsement and no logos. | Billboards with the star layer separated out, for parallax. Ground-based ESO images or star-free versions are preferred, so telescope diffraction spikes don't read as "camera". |
| NASA/STScI images | | Generally not copyrighted, credit NASA. Third-party images are marked. | checked one by one |
| Atmosphere model | Bruneton, *Precomputed Atmospheric Scattering* (code) | **Licence to confirm** from the repository's LICENSE file (believed to be BSD-3) | used offline only, to bake lookup tables |
| Fonts | System SF Pro and Apple SD Gothic Neo. Optionally an SIL OFL display face for the wordmark only. | Apple system / OFL | |

**Not used:**
- Shadertoy code, whose default licence is CC BY-NC-SA 3.0 (no commercial use), unless a shader states another licence.
- Digitized Sky Survey cutouts, which carry commercial restrictions.
- Hobbyist planet maps marked personal or non-commercial.
- NASA and ESA logos.
- Any still frame or UI element from the film.

**Attribution.** Both pipelines write `ATTRIBUTION.md`, which feeds an in-app Credits screen. Because the DB is derived from CC BY-SA data (OpenNGC, HYG/AT-HYG and probably Gaia), the DB itself is distributed under CC BY-SA. App code is unaffected, and Credits says so. A licence check is required before release (R6).

### 7.3 Look per object class

There is one view for everything, the window (D8). The right-hand column describes the same window once the ship has stopped at a viewing distance suited to the object. It is not a separate mode, panel or UI.

| Class | In flight | Out of the window on arrival |
|---|---|---|
| Planets and moons | real maps on a sphere impostor, with the correct Sun-lit phase | The planet hangs outside: cube-map albedo and normal map, an atmosphere lookup table for Earth, Venus and Mars, Saturn's rings with shadows both ways, drifting clouds on Earth, band rotation that differs by latitude on the giants, and a Hapke-like regolith so the full Moon looks flat the way it does in reality. |
| Dwarf planets and TNOs | a point of light | Pluto, Charon and Ceres use real maps. The rest stay an unresolved point of true-coloured light, because that is all a window would show. |
| Spacecraft | a tiny sunlit point | still a tiny point; no model is ever shown |
| Stars | a point-spread-function sprite from magnitude and colour | A physically modelled disc, exposed like a camera would: blackbody colour, limb darkening by T_eff, granulation scaled by surface gravity (huge cells on supergiants such as Betelgeuse), starspots and a faint corona. Companions are points. |
| Nebulae | Famous ones: layers of a real photo with parallax. Others: true-colour volumetric noise ray-marched at ¼ resolution. A nearby nebula drifts across the screen over about 1 h. | the ship sits at its edge, with the glow filling part of the sky |
| Galaxies | Famous ones: a real photo oriented by OpenNGC's position angle and inclination. Others: procedural, by Hubble type. | seen from a vantage point outside the disc, with bulge, arm and dust layers |
| Clusters | real member stars where Gaia has them | the ship sits among the member stars |
| Black holes | lensing of the background through a precomputed deflection lookup table | the lensed sky plus an accretion disc with Doppler beaming and gravitational redshift |
| Quasars and distant galaxies | a point or a faint smudge | a procedural host galaxy, with a jet hint for radio-loud ones such as 3C 273 |

**Dragging on arrival** drifts the viewpoint a little around the object at a fixed distance, as if the ship were slowly repositioning. The light never moves, because it is the real Sun or star, so planets show their phases naturally. Drag also pans across nebulae and galaxies. Nothing else appears on screen.

---

## 8. Rendering architecture

### 8.1 Metal instead of SpriteKit (D1, ADR-001)

| Need | SpriteKit | Custom Metal |
|---|---|---|
| HDR float targets, exposure, filmic tone map | no | yes |
| Cube maps, 3D lookup tables, mip control | limited (`SKShader` is GLSL-style source) | yes |
| A separate resolution per pass (¼-res nebula, ½-res sky) | awkward | yes |
| Exact frame pacing and drawing only when needed | partial | yes (`CADisplayLink` + manual draw) |
| Thousands of stars at near-zero CPU cost | `SKEmitterNode` simulates on the CPU | instanced point sprites placed in the vertex shader |

The 2.5D intent of the spec is unchanged: no meshes, no SceneKit or RealityKit.

### 8.2 Frame structure

1. **Sky.** HDR cube-map lookup, one fetch per pixel at ½ resolution while cruising. A galaxy-scale sky texture is re-baked every few minutes of travel. Beyond the Milky Way, the sky shows the Milky Way from outside.
2. **Diffuse layer.** Nebula and galaxy layers at ¼ resolution, re-rendered at most 2 times a second and cross-faded between bakes, so the motion looks continuous at almost no cost.
3. **Stars.** Instanced point sprites, up to about 20k visible, each drawn with a physically based point-spread function. They come from real objects near the path, streamed from the DB by slot window, plus a deterministic statistical fill from a galactic density model. They flow out from the vanishing point. **At least 8 stars are always visible**, and a test simulates the whole range to check it.
4. **Hero objects.** Flyby and arrival impostors: sphere, disc, volume or lens.
5. **Post.** Exposure adaptation, a filmic tone map (AgX/ACES-like), bloom on bright pixels only at ¼ resolution, blue-noise dither and subtle grain. EDR output is optional.

Render targets are RGBA16F. Uniforms are triple-buffered, and each frame uses one command buffer.

### 8.3 Sphere impostor and the arrival window

- Each pixel solves a ray–sphere intersection to get a normal. The normal is rotated by the body's real spin and the camera's orbit, then used to sample a **cube map**: the equirectangular maps are converted to cube maps offline, so there is no seam and no pinching at the poles.
- The silhouette is anti-aliased analytically.
- **Drag moves the camera, not the object (D8).** An arcball maps a one-finger drag to a small orbit of the viewpoint at a fixed distance, easing to rest after release. The light stays fixed to the real Sun or host star, so the terminator and phase change as they would from a moving ship. The spec's separate light rotation is dropped.
- The same camera-orbit rule drives every other impostor (discs, volumes, lenses), so arrival works the same way for every class.
- The atmosphere comes from a baked lookup table. The rings come from a plane intersection, with shadows in both directions.

### 8.4 Flyby choreography

- Every major waypoint has a flyby window, `[t_k − w, t_k + w]`. The width `w` depends on size class, and nebulae get up to ±30 min.
- The approach geometry comes from the stored offset, and the object grows in perspective, in proportion to 1/z.
- Minor waypoints pass as ordinary stars.

### 8.5 Texture budget and delivery

- **In the app bundle:** cube maps with 512² faces (ASTC, using asset-catalog texture sets) for every tour body, 1k images for famous deep-sky objects, and the DB. The download target is **≤ 80 MB**.
- **HD packs:** cube maps with 2048² faces, DSO images and later courses ship as **Apple-hosted Background Assets** asset packs, which need iOS 26+. A third-party source reports that iOS 27's release notes deprecate On-Demand Resources in favour of Background Assets. The arrival window uses an HD pack when one is present.

### 8.6 Clean capture and re-entry

- **Capture** renders the final frame offscreen, without UI, at native resolution or 2×. It goes to Photos (add-only permission) or the share sheet, so nothing on screen needs to hide first.
- **A separate "UI-free" mode,** toggled with a two-finger tap, hides everything until the next tap.
- **On re-entry,** the camera snaps to `s(now)` behind a 0.6 s exposure dip, like a camera re-acquiring the scene. There is no fake streak.

---

## 9. Power and thermal management

| Governor state | Trigger | Rate |
|---|---|---|
| Interactive | touch, dragging in the arrival window, arrival cinematic | 120 Hz on ProMotion, 60 Hz otherwise |
| Cruise | running, no touch for 3 s | 30 fps |
| Deep cruise | running, no touch for 60 s | 20 fps |
| Paused | the journey is paused | draws one frame, then stops (space is static) |
| Background or locked | the scene is not active | stopped, no GPU use |

**Modifiers:**
- **Low Power Mode:** cruise capped at 20 fps, interactive at 60 Hz.
- **Thermal `.fair`:** cruise at 20 fps, and the diffuse layer refreshes once a second.
- **Thermal `.serious`:** 15 fps, a ½-resolution sky, a frozen diffuse layer, and no bloom.
- **Thermal `.critical`:** a static frame.

**Budgets (iPhone 15 Pro class, set in P0 and enforced from P4):**

| | Budget |
|---|---|
| GPU while cruising | ≤ 2.5 ms per frame |
| Main thread while cruising | ≤ 1 ms per frame |
| GPU while dragging in the arrival window at 120 fps | ≤ 5 ms per frame |
| Resident memory | ≤ 250 MB |
| Cold launch to first frame | ≤ 1 s |
| Thermal state over a 60-minute voyage | stays nominal or fair |

**Measurement:** Instruments (Metal System Trace, Power Profiler), the Xcode energy gauge, an `os_signpost` around each pass, and MetricKit in TestFlight builds.

**Quality tiers by device class:** 60 Hz devices and older GPUs get fewer stars, no EDR and a cheaper atmosphere.

---

## 10. UI language: "Silence" (inspired by *2001*)

This borrows the film's restraint, symmetry, typography and silence. It recreates none of the film's screens, HAL's eye or its typefaces.

### 10.1 Principles

1. **The universe is the interface.** During a voyage, UI covers less than 3% of the pixels.
2. **One family, two weights.** Thin numerals and tiny caps labels.
3. **Monochrome.** White ink at a few fixed opacities, with no accent colour.
4. **Lines instead of boxes.** Hairlines, no cards, no shadows, no icons where a word works.
5. **Gestures before buttons,** and every gesture has an accessible equivalent.
6. **Slow motion.** Fades and gentle eases, with no springs, bounces or scale pops.
7. **Silence.** No confirmations except for the one irreversible act, Dock, which uses a deliberate hold instead of a dialog.
8. **Glass is transient.** Liquid Glass appears only while controls are revealed.

### 10.2 Tokens

| Token | Value |
|---|---|
| Typeface | SF Pro (system). Numerals Ultralight or Thin with `.monospacedDigit()`. Labels Regular, 11 pt, ALL CAPS, tracking 0.2 em. Hangul falls back to Apple SD Gothic Neo Thin or Regular. |
| Sizes | voyage timer 15 pt Thin, tracking 0.12 em · Chart numerals 120 pt Ultralight · labels 11 pt · log lines 13 pt |
| Ink | white at 0.92 (primary) / 0.56 (secondary) / 0.28 (tertiary) / 0.18 (hairline). One muted warning tone, used only for Dock. |
| Lines | 0.5 pt hairlines. Corners are either square or full capsule. |
| Grid | 8 pt; side margins 24 pt; content kept symmetric around the centre axis |
| Motion | ease-in-out over 0.8–1.6 s, opacity and tracking only. Reduce Motion → plain cross-fades. |
| Haptics | a selection tick on wheels · a soft continuous rumble while holding to launch · one soft transient on arrival |
| Legibility | The renderer reports the brightness under the timer, and a faint local scrim appears only when a bright object passes behind it. |

### 10.3 Screens

**Space (home).** The app opens straight into the live sky of the selected slot.
```
┌─────────────────────────────┐
│                             │
│       (live sky of the      │
│        selected slot)       │
│                             │
│                             │
│   I · PAUSED · 03:12:40     │  ← 0.56, only for the selected slot
│   I ──────   II      III    │  ← slot marks; hairline under the selected one
└─────────────────────────────┘
```
An empty slot shows Earth's limb with "II · READY". Swipe sideways to switch slots, and each slot shows its own place in space.

**Chart (setup).** The tier is a scale: pinch out moves Sprint → Expedition → Odyssey, like "powers of ten".
```
┌─────────────────────────────┐
│ SPRINT                      │  ← tier word; pinch, or tap to cycle
│                             │
│          00 : 52            │  ← 120 pt Ultralight; each column scrolls (h 0–99 | m 0–59, 1-min steps; min 5 min)
│                             │
│ ─────────────────────────── │
│ CENTAURUS   PROXIMA CEN · 4.24 LY │  ← swipe sideways to change course
│                             │
│        HOLD TO LAUNCH       │  ← 0.28; holding fills a hairline from the centre
└─────────────────────────────┘
```
- Expedition shows a single `412` column.
- Odyssey shows `4 500`: tap it to bring up the number pad, with a thin caret and no field box, and it is clamped to 1,000–10,000.
- The wheels are custom (`ScrollView` + `.scrollTargetBehavior(.viewAligned)` + `.sensoryFeedback(.selection)`), with no picker chrome.

**Voyage.**
```
┌─────────────────────────────┐
│          02:14:07           │  ← 15 pt Thin, 0.56; elapsed or remaining (setting)
│                             │
│        (space only)         │
│                             │
└─────────────────────────────┘
```
A tap makes a glass row grow out of the touch point: `PAUSE · DOCK · SOUND · CAPTURE`. It fades after 3 s.

**Arrival and naming.** The same window, stopped at the destination.
```
│   (the object outside the window; drag to drift around it)               │
│                                                                           │
│   HIP 70890                                                               │  0.56
│   ▍                                                                       │  thin caret: type the name in place, Return saves
│   412 LY · 4H 05M · 2026.12.01                                            │  0.28
```
For a famous object the real name is shown, and the caret line becomes the log title.

**Log.** Swipe up on Space. The log reads like a mission record, one line per entry:
```
2026.12.01   ARRIVED   SIRIUS       "first light"   1H 25M    8.6 LY
2026.11.30   DOCKED    HIP 70890    "Illumina"      4H 05M    412 LY
```
Tapping an entry reopens the window at that object.

**Settings:** a typographic list with sound, display, notifications, explicit controls and credits.

### 10.4 Gestures and their accessible equivalents

| Action | Gesture | Equivalent (VoiceOver, or the Explicit controls setting) |
|---|---|---|
| Switch slot | swipe sideways on Space | adjustable "Slot I/II/III" |
| New journey (empty slot) | tap | "Chart a journey" button |
| Change tier | pinch, or tap the tier word | adjustable |
| Set the time | scroll the numerals / tap for the keypad (Odyssey) | adjustable / text field |
| Change course | swipe the destination line | adjustable |
| Launch | press and hold for 1.5 s | "Launch" action |
| Look around on arrival | drag (the viewpoint drifts around the object) | adjustable "Viewpoint" |
| Reveal controls | single tap during a voyage | controls always visible |
| Pause or resume | PAUSE, or long-press the timer | action |
| Dock | hold DOCK for 2 s while a hairline ring fills | action plus a confirmation |
| Clean capture | CAPTURE | action |
| Hide all UI | two-finger tap | action |
| Log / Settings | swipe up / long-press the slot marks | buttons |

A first-run hint of 3 lines, in the same style, teaches hold, tap and pinch, and never appears again.

### 10.5 Liquid Glass

- Revealed controls only: `GlassEffectContainer` with `.glassEffect(.clear.interactive(), in: .capsule)` and a hairline. Controls morph in through `glassEffectID`.
- **Nothing made of glass stays on screen while cruising,** because glass over a live Metal layer re-samples the backdrop on every frame. Spike S1 measures that cost.
- With Reduce Transparency on, a solid near-black capsule with a hairline replaces the glass.

### 10.6 Language

Control words are in English capitals (SPRINT, EXPEDITION, ODYSSEY, PAUSE, DOCK) for the look. Content (object names, descriptions, the log, nicknames) comes in Korean and English through String Catalogs (D9).

---

## 11. Live Activity and Dynamic Island

### 11.1 Facts this design rests on (Apple documentation and DTS, checked 2026-12-01)

- A Live Activity can stay active for **up to 8 hours**. It then stays on the Lock Screen for up to 4 more hours (12 hours in total), and the **Dynamic Island clears as soon as it ends**.
- Static and dynamic data together must stay **≤ 4 KB**.
- An app must be in the foreground to *start* a Live Activity, except through an AppIntent that conforms to `LiveActivityIntent`. It may update or end one from the background.
- When `staleDate` passes, the state becomes `.stale` and `isStale` turns true. Forum reports say the view does not always re-render reliably at that moment.
- Forum reports also say that updates sent from the background can stop after about 30 seconds, even while background audio plays. No Apple fix has been published. **The design therefore needs no background updates at all.**

### 11.2 Content

```swift
struct VoyageAttributes: ActivityAttributes {
  struct ContentState: Codable, Hashable {
    var phase: Phase                 // running, paused, arrived, docked
    var timerStart: Date             // = runningSince − accumulated (virtual launch time)
    var timerEnd: Date               // = timerStart + target
    var pausedAt: Date?              // feeds Text(timerInterval:pauseTime:)
    var region: String               // "ORION ARM" — changes over hours, so it is rarely stale
    var destination: String          // "BETELGEUSE"
    var destinationETA: Date         // absolute clock time, stays true while running
  }
  var journeyID: UUID; var slot: Int; var tier: String; var course: String
}
```

### 11.3 Behaviour

- **Running.** `Text(timerInterval: timerStart...timerEnd, countsDown: showRemaining)` and `ProgressView(timerInterval: timerStart...timerEnd, countsDown: false)`. The system draws these, so the app does no work in the background.
- **Paused.** The same views with `pauseTime`, so the values freeze.
- **Arrival.** `staleDate = timerEnd`, and the stale layout shows "ARRIVED · BETELGEUSE". A local notification at `timerEnd` is the reliable signal (D5).
- **Update triggers** are only the state changes: start, pause, resume, dock, arrive, and coming back to the foreground. Region and destination never need a live update.
- **8-hour limit.** When the system ends the activity, the app requests a new one on the next foreground if the journey is still running.
- **Interactive pause and resume** run through a `LiveActivityIntent` in the expanded Dynamic Island and on the Lock Screen.
- **On launch,** the app reconciles: it ends orphaned activities and starts any that are missing.
- **No push server in v1.** Push-to-start and remote updates would need a backend, which is out of scope.

### 11.4 Layouts (same visual language)

| Presentation | Content |
|---|---|
| Lock Screen | black field with faint star dust (a bundled image), the timer in Thin type, a hairline progress bar, `REGION · → DESTINATION · ETA 18:40` |
| Compact | leading: a thin progress ring · trailing: the timer |
| Minimal | the progress ring |
| Expanded | destination and region, the timer, a hairline progress bar, a PAUSE/RESUME button |

---

## 12. Audio

| Mode | AVAudioSession | Effect |
|---|---|---|
| Mix | `.playback` + `.mixWithOthers` | plays over music or lectures |
| Solo | `.playback` | interrupts other audio |
| Off | the session is never activated | the user's other audio is left alone |

- **Engine:** `AVAudioEngine`, with preset layers feeding a mixer, then a master with fades.
  - **Deep Space:** procedural `AVAudioSourceNode` (brown noise through a low-pass filter, a sub drone and a slow LFO).
  - **Unknown Radio:** band-passed static plus synthesised carrier tones and morse-like bursts on a random schedule, with no voice samples.
  - **Wind:** noise with a modulated cut-off and gusts.
  - **Waves:** a CC0 or commissioned recording looped seamlessly, or a procedural version, chosen by a listening test in P7.
  - Every recording is tracked in ATTRIBUTION.
- **Lifecycle:** interruptions (calls; resume if `.shouldResume`), a route change such as unplugging headphones (pause the sound only), media-services reset (rebuild the graph), and the `audio` background mode.
- **App Review 2.5.4:** background audio only while the user has audible sound on. **No silent-audio keep-alive.** The timer never depends on audio.
- **Budget:** under 3% CPU.

---

## 13. Testing, previews and CI

- **Unit tests:**
  - Core: time math, including pause/resume, background gaps, clock changes and arrival timestamps; the state machine; the single-running invariant; tier validation.
  - Celestial: destination lookup, dock-nearest, and the solar tour table.
  - Engine: reconcile, notifications, and Live Activity intent handling, with mocked ActivityKit.
- **Pipeline:** pytest for distance conversions and selection invariants, the validation gates, and the deterministic hash.
- **Previews:** every Feature view gets a `#Preview` backed by `PreviewFixtures`: in-memory SwiftData, a fixture DB and a fixed renderer frame. Metal works in previews on Apple Silicon. Every Live Activity presentation gets a `#Preview(as: .dynamicIsland(...))`.
- **Golden frames:** shaders are rendered at a fixed time and seed and compared within a tolerance, which catches visual regressions in impostors and the tone map.
- **Performance:** signpost metrics from XCTest for the CPU paths, and budgets measured on device in each rendering phase.
- **CI:** a Linux job runs the pipelines and the Core host tests, which is cheap. A macOS job runs the package and app tests on an iOS Simulator. Where long runs go follows the project rule (to be asked when the first full suite exists).

---

## 14. Phased plan

| Phase | Goal | Main deliverables | Exit criteria | Where · model |
|---|---|---|---|---|
| **P0 Foundations + spikes** | Retire the big risks | Repo, thin Xcode project + package skeleton, CI, ADR-001…003. **S1** renderer: a sphere impostor with real Moon maps, a starfield with point-spread functions, and glass over it, measured at 30 and 120 fps on device. **S2** Live Activity: timer views, the stale arrival state, the 8 h end, the intent-driven pause, behaviour while locked. **S3** data: candidate counts per leg for the 4 courses, Gaia query volumes, size. | Spike numbers in `docs/spikes`, ADRs accepted | S1/S2 MacBook, S3 cloud · opus xhigh |
| **P1 Timer core** | A working timer with no visuals | Core types, the state machine, SwiftData models, JourneyEngine, notifications, a debug UI | Tests green for pause/resume, background, arrival, dock and the single-running rule. State survives kill and relaunch. | MacBook · opus medium |
| **P2 Data v1** | Real destinations up to 100 h | Pipeline v1 (tour + curated objects + HYG + OpenNGC + Gaia for 24–100 h), 4 courses up to 100 h, OdysseyCelestial | Validator green; lookups under 1 ms | cloud (pipeline) + MacBook · opus xhigh |
| **P3 UI language + flows** | The "Silence" UI | OdysseyDesign tokens and components; Space, Chart (3 inputs, pinch scale, course swipe, live destination), hold to launch, minimal Voyage HUD over a placeholder sky, naming in place, Log, Settings shell | **Yulmu marks each screen done in preview** (project rule) | MacBook · opus medium |
| **P4 Renderer v1** | Real sky in motion | Sky cube map, stars with point-spread functions from objects near the path, tone map, governor, thermal and Low Power handling, re-entry, clean capture | §9 budgets met on device; star invariant test passes; capture saves | MacBook · opus xhigh |
| **P5 Solar system + arrival** | Planets that look real | Asset pipeline (cube maps, normals, atmosphere lookup tables), impostor shading for every tour body and for stars, tour driven by ephemerides, arrival cinematic, the arrival window with drag-to-drift camera (D8) | Side-by-side review against reference imagery; arrival view at 120 fps within budget while dragging | MacBook · opus xhigh |
| **P6 Live Activity** | Lock Screen and Island | Widget extension, layouts, stale state, intents, reconcile | S2 behaviours confirmed on device through lock and the 8 h limit | MacBook · opus medium |
| **P7 Audio** | Background sound | Session policy, 4 presets, interruption and route handling | Mixes with Music; interruptions handled; CPU under 3% | MacBook · opus medium |
| **P8 Deep sky + full range** | The road to 10,000 h | Pipeline v2 (Gaia galaxies and quasars, stars resolved in the LMC, SMC and M31), the 4 courses to 10,000 h, DSO image prep, volumetric nebulae, galaxy impostors, black-hole lensing, galaxy-scale sky, HD Background Assets packs | All 4 courses validated to 10,000 h; budgets still met | cloud + MacBook · opus xhigh |
| **P9 Polish + release** | Ship to TestFlight | Accessibility, ko/en, Credits and licence checklist, privacy manifest, MetricKit, performance pass, TestFlight | A TestFlight build; licence checklist signed off | MacBook · opus medium, haiku for checks |

**Order.** P0 comes first. P1 leads to P2, which leads to P3. P4 can run in parallel with P2 and P3 in its own thread once P0 is done. P5 follows P4. P6 and P7 only need P1. P8 needs P2 and P5. P9 comes last. No more than 3–4 threads run at once, per the project rules.

**PRs.** Each phase lands as 2–5 PRs. UI PRs follow the project's approval rule: preview first, Yulmu marks it done, then the commit and PR. Production DB migrations do not apply here (there is no server).

---

## 15. Risks

| ID | Risk | Mitigation |
|---|---|---|
| R1 | Live Activities last 8 h, and updates from the background are unreliable (forum reports: they stop after about 30 s even with audio; stale views don't always re-render). | The design needs no background updates: system timer views, an absolute ETA and a slowly changing region. Refresh on foreground, a notification at arrival, intents for pause and resume. A push server stays optional for later. |
| R2 | Photorealism costs battery and heat. | Impostors, baked lookup tables, low-res diffuse layers re-baked at most twice a second, the governor, enforced budgets, measured first in S1. |
| R3 | Liquid Glass over a live Metal layer re-samples the backdrop on every frame. | Glass is transient only, measured in S1, with a Reduce Transparency fallback. |
| R4 | Catalogue gaps: the Local Group void, the zone of avoidance, the far side of the Galaxy. | Courses leave the plane after their main milestone, voids are crossed in a few slots, stars resolved by Gaia fill the Magellanic Clouds and M31, and S3 checks feasibility first. |
| R5 | Distances are imprecise for faint and far objects. | Curated distances for famous objects, Bailer-Jones distances for Gaia, "≈" in the UI. The spec puts fun ahead of rigour. |
| R6 | Licensing: CC BY-SA data, the exact CC BY credits, NASA/ESA endorsement rules. Gaia's licence is unconfirmed (its page was down), Deep Star Maps states no licence of its own, and the Bruneton licence is unconfirmed. | Attribution manifest → Credits screen, the DB licensed CC BY-SA, a check-off list in P9, a legal review before the App Store. No NC material, no DSS, no logos. |
| R7 | App size from HD textures and extra courses. | 512² faces and a DB ≤ 25 MB in the bundle; HD packs and extra courses through Apple-hosted Background Assets (iOS 26+). |
| R8 | Metal inside a Swift package may not build as expected. | Checked in P0; the fallback is shaders in the App target. |
| R9 | Background audio and App Review. | Only audible, user-started audio, and the timer never depends on it. |
| R10 | Gesture-first UI hurts discoverability. | A 3-line first-run hint, an "Explicit controls" setting, VoiceOver actions. |
| R11 | iCloud sync later. | The CloudKit model rules apply from day 1 (§4.3). |
| R12 | Weaker or 60 Hz devices. | Quality tiers by device class. |
| R13 | The user changes the device clock. | Accepted for a personal tool; negative intervals are clamped. |
| R14 | Object identity across DB rebuilds. | `objectKey` plus a snapshot in every log entry. |
| R15 | Getting too close to the film. | Inspiration only: no HAL eye, no film UI or typefaces, no stills. |

---

## 16. Decisions (settled by Yulmu, 2026-12-01)

| # | Question | Decision |
|---|---|---|
| D1 | Rendering engine | **Custom Metal** instead of SpriteKit, still 2.5D (§8.1) |
| D2 | Route model | **Courses**: swipe to pick, with a smart default (§5.4) |
| D3 | Sprint minute step | **1 minute.** A destination is the last waypoint at or before the target, with a stretched final approach (§5.6). The tour is retimed to whole minutes (§5.2). |
| D4 | Abort in the first 2.5 min | **Record** as "Returned to Earth", with no naming |
| D5 | Arrival notification while the app is closed | **On**. It only fires at the end, never mid-journey. |
| D6 | Nicknames | **Editable** later in the Log |
| D7 | Minimum iOS | **26** |
| D8 | Viewing galaxies, nebulae, black holes and stars | **No special view for anything.** It is just the view out of a window, and the scenery outside is space. On arrival, dragging drifts the viewpoint under real light (§7.3, §8.3). |
| D9 | Control words | **English caps**, with content in Korean |
| D10 | Launch courses | **Four**: Centaurus, Orion, Sagittarius, Andromeda |

**Reading of D8:** Yulmu named galaxies, nebulae and stars. This plan applies the same window rule to planets and black holes too, so no object has an inspection mode. That needs confirming at P5 if planets should spin under the finger instead.

---

## 17. Appendix: sources checked (2026-12-01)

- Solar System Scope textures, CC BY 4.0: https://doc.qt.io/qt-6/qt3d-attribution-solar-system-scope.html
- ESA/Hubble usage terms, CC BY 4.0: https://esahubble.org/copyright/
- ESA/Webb usage terms, CC BY 4.0: https://esawebb.org/copyright
- ESO usage terms, CC BY 4.0: https://www.eso.org/public/copyright/
- NASA images and media guidelines: https://nasa.gov/nasa-brand-center/images-and-media
- JPL image use policy: https://jpl.nasa.gov/jpl-image-use-policy
- NASA SVS Deep Star Maps 2020: https://svs.gsfc.nasa.gov/4851
- NASA SVS CGI Moon Kit: https://svs.gsfc.nasa.gov/4720
- Gaia DR3 credit page (down for maintenance when checked): https://gea.esac.esa.int/archive/documentation/GDR3/Miscellaneous/sec_credit_and_citation_instructions/
- AT-HYG, CC BY-SA 4.0, moved to Codeberg: https://github.com/astronexus/ATHYG-Database
- OpenNGC, CC BY-SA 4.0: https://github.com/mattiaverga/OpenNGC
- Bruneton, Precomputed Atmospheric Scattering: https://ebruneton.github.io/precomputed_atmospheric_scattering
- ActivityKit, Displaying live data with Live Activities: https://developer.apple.com/documentation/activitykit/displaying-live-data-with-live-activities
- Apple DTS on Live Activity duration: https://developer.apple.com/forums/thread/797676
- Forum report, updates stop in the background during audio: https://developer.apple.com/forums/thread/822999
- Forum report, the activity resets after 8 h: https://developer.apple.com/forums/thread/779095
- On-Demand Resources deprecated in favour of Background Assets (third-party summary of the iOS 27 notes): https://blakecrosley.com/blog/on-demand-resources-deprecated-background-assets
