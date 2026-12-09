# GymCore

Platform-free core for the gym app (build order milestone 1, spec sections 6 and 14). No UI, no SwiftData, no HealthKit, so it builds and tests anywhere Swift runs.

- `CSV`, `CSVTable`: RFC 4180 reading and writing.
- `PlanParser`: FormatVersion 1 plan import with the preview's validation (versions, required columns, row order, supersets by round, SetNo, ramp linking, exercise-level fields, library matching, load availability with nearest choices, never snapped).
- `PlanWriter`: plan back to CSV.
- `FitBod`: WorkoutExport.csv parse and legacy write, sessions, identity (timestamp + exercise + occurrence), idempotent re-import diff with corrections, and `ReconciliationReport`.

## Tests

```sh
swift test
# Also check the real FitBod export (kept out of the repo):
GYM_FITBOD_EXPORT=/path/to/WorkoutExport.csv GYM_REPORT_OUT=/tmp/report.md swift test
```

`Tests/GymCoreTests/Fixtures/chatgpt-test-plan.csv` is ChatGPT's real plan from 8 Dec.
