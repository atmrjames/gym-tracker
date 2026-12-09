# GymCore

Core for the gym app (build order milestone 1, spec sections 5, 6 and 14). `GymCore` is platform-free (no UI, SwiftData or HealthKit), so it builds and tests anywhere Swift runs. `GymStore` is the SwiftData store and only builds on Apple platforms.

- `CSV`, `CSVTable`: RFC 4180 reading and writing.
- `PlanParser`: FormatVersion 1 plan import with the preview's validation (versions, required columns, row order, supersets by round, SetNo, ramp linking, exercise-level fields, library matching, load availability with nearest choices, never snapped).
- `PlanWriter`: plan back to CSV.
- `LibraryCSV`: GymApp_Library_v1.csv (muscles from a fixed list, preference, precautions, equipment, rest). The app writes it, the AI fills it in once, and the app merges it back; blank cells leave fields unchanged.
- `GymStore` (SwiftData, CloudKit-safe): Gym, GymEquipment, Exercise, Workout, WorkoutBlock, WorkoutExercise, WorkoutSet. Upserts by stable IDs, so FitBod and plan imports are idempotent; reads back to records for exports.
- `FitBod`: WorkoutExport.csv parse and legacy write, sessions, identity (timestamp + exercise + occurrence), idempotent re-import diff with corrections, and `ReconciliationReport`.

## Tests

```sh
swift test            # GymCore everywhere; GymStore on a Mac only
# Also check the real FitBod export (kept out of the repo):
GYM_FITBOD_EXPORT=/path/to/WorkoutExport.csv GYM_REPORT_OUT=/tmp/report.md swift test
```

`Tests/GymCoreTests/Fixtures/chatgpt-test-plan.csv` is ChatGPT's real plan from 8 Dec.
