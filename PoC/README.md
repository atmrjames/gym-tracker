# Gym PoC

Throwaway proofs of concept from section 13 of the v1 spec. Not app code; delete once the results are recorded.

Round 1 covers the three riskiest proofs plus HR density, which falls out of the same workout:

| # | Proof | How to run | Pass when |
|---|-------|-----------|-----------|
| 1 | OneDrive folder writes | iPhone: Choose folder, pick the OneDrive *Health and Workout* folder. The app writes on every launch/foreground. Reopen it after a day or more. Ask ChatGPT to read `GymApp_PoC_history.csv`. | Writes still succeed days later with no re-pick; ChatGPT sees the newest row (note the lag). |
| 2 | Watch launch and mirroring | iPhone: Start on Watch. Log sets on both devices; tap Resend last on each. Force-quit the Watch app mid-workout, reopen it. End from either device. | Watch app opens and starts; both lists show every set once; dupes ignored count rises; Watch recovers with sets kept; one workout in Health. |
| 3 | Effort score | After ending, iPhone: set effort, Relate effort to latest workout. Open Fitness on iPhone. | Effort shows on the workout in Fitness. Note which path worked (relate only, or save then relate). |
| 6 | HR density | iPhone: Analyse heart rate after the workout. | Readings roughly every 5 s or better; few or no sets with < 3 readings. |

Round 2 (later): Live Activity Log Set (4) and SwiftData + CloudKit with a Watch target (5).

## Build

```sh
brew install xcodegen   # once
cd PoC && xcodegen generate && open GymPoC.xcodeproj
```

Set your team in both targets (or `DEVELOPMENT_TEAM` in `project.yml`), then run the GymPoC scheme on the iPhone; the Watch app installs with it.
