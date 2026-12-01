# ADR-003: Persistence

Status: accepted (2026-12-01)

- User data: SwiftData in the App Group container, CloudKit-ready rules (defaults everywhere, optional relationships, no `.unique`).
- Celestial data: GRDB opening `celestial.sqlite` read-only (`immutable=1`).
- Object identity: canonical designation string (`objectKey`) plus a snapshot in every log entry, so the logbook survives DB rebuilds.
- Timer: pure timestamp math; no running timers. Live Activity uses system `timerInterval` views.
