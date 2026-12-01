# ADR-001: Custom Metal renderer (2.5D)

Status: accepted (D1, 2026-12-01)

Photorealism needs HDR float targets, cube maps, LUTs, per-pass resolution and exact frame pacing. SpriteKit offers none of these. We use one Metal renderer in `OdysseyRender`, drawn on demand from our own `CADisplayLink` (`MTKView.isPaused = true`). No meshes: only screen-space impostors, billboards and point sprites. No ship is ever drawn.

Shaders live in the package target. If Xcode does not emit `default.metallib` into `Bundle.module` (R8), the fallback is runtime compilation from bundled `.metal` source.
