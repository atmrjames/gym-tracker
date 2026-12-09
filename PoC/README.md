# Gym PoC

Throwaway proofs of concept from section 13 of the v1 spec. Not app code; delete once the results are recorded.

Round 1 covers the three riskiest proofs plus HR density, which falls out of the same workout:

| # | Proof | How to run | Pass when |
|---|-------|-----------|-----------|
| 1 | OneDrive folder writes | iPhone: Choose folder, pick the OneDrive *Health and Workout* folder. The app writes on every launch/foreground. Reopen it after a day or more. Ask ChatGPT to read `GymApp_PoC_history.csv`. | Writes still succeed days later with no re-pick; ChatGPT sees the newest row (note the lag). |
| 2 | Watch launch and mirroring | iPhone: Start on Watch. Log sets on both devices; tap Resend last on each. Force-quit the Watch app mid-workout, reopen it. End from either device. | Watch app opens and starts; both lists show every set once; dupes ignored count rises; Watch recovers with sets kept; one workout in Health. |
| 3 | Effort score | After ending, iPhone: set effort, Relate effort to latest workout. Open Fitness on iPhone. | Effort shows on the workout in Fitness. Note which path worked (relate only, or save then relate). |
| 6 | HR density | iPhone: Analyse heart rate after the workout. | Readings roughly every 5 s or better; few or no sets with < 3 readings. |

Round 2:

| # | Proof | How to run | Pass when |
|---|-------|-----------|-----------|
| 4 | Live Activity Log Set | iPhone: Start Live Activity. Lock the phone; tap Log Set on the Lock Screen a few times, twice quickly once. Unlock and check section 5. | Each tap logs one set while locked; rest countdown ticks; the quick double tap raises dupes, not sets. |
| 5 | SwiftData + CloudKit with Watch | Add a set on the Watch (second page) and on the iPhone; note how long each takes to appear on the other. Then put both in flight mode, edit the newest set on each, reconnect. | Sets appear on both within a minute or so; the conflict resolves to one value (note which) with no duplicate rows. |

## Results (9 Dec 2026, iPhone 18 Pro Max + Watch Series 12, iOS/watchOS 27)

| # | Result |
|---|--------|
| 1 | Folder picking **fails** for OneDrive (and Google Drive): greyed out in the picker. **Single-file fallback works**: picking an existing OneDrive file and overwriting it in place via a bookmark succeeded (manual and on foreground). Pending: still works days later, and ChatGPT sees new rows. Implication: the app can update existing files in OneDrive but not create new ones there, so each export file (WorkoutExport.csv, GymApp_History_v1.csv, GymApp_Context.md) is picked once. |
| 2 | **Pass.** startWatchApp launched the Watch app; mirrored session reached iPhone in 28 s; 4 sets (2 each side) on both devices, each once; resend ignored as duplicate; one Health workout. Live HR showed 0 at first (Watch not authorised to share HR, and iPhone did not keep the mirrored builder); fixed, see recovery row. |
| 3 | **Pass.** `relateWorkoutEffortSample` alone (no separate save) works on the Watch-recorded workout; re-relating replaces it (5 then 7 showed as 7 Hard in Fitness). |
| 6 | **Pass.** 13 readings in 67 s: median gap 5 s, max 8 s (about 12/min), so a 1 to 3 minute set window gets 12 to 36 readings. The test sets were seconds apart, hence 3 of 4 under 3 readings. |

| 4 | **Pass.** Five Lock Screen Log Set taps while locked wrote five sets to the app-group SwiftData store via a LiveActivityIntent; no extras. |
| 5 | **Pass with lag.** CloudKit sync works both ways. iPhone to Watch arrived only after the Watch app reopened (the Watch fetches on push or launch), so live workout data must go over the mirrored session, as planned; CloudKit is for history. Offline conflict test not run. |
| 2 (recovery) | Gym test: a user force-quit of the Watch app ended and saved the workout early, and sets logged before it were lost to the phone. After the fix (reclaim the session on launch, resend kept sets): **pass.** "Recovered after relaunch (2 sets kept)", one Health workout with all 4 sets, phone ignored all 4 resends as duplicates. Retest 20:21 after 2677b3a: **pass.** Force-quit and reopen ("Recovered after relaunch (0 sets kept)"), then a set logged on the Watch reached the phone (received 1); one Health workout with 1 set. Live HR on the phone now matches the Watch (75). |
| 1 (update) | Writes kept working about 11 hours later after relaunches with no re-pick. Days-later still pending. |
| 1 (ChatGPT) | **Pass.** ChatGPT (work account, OneDrive connector) read the live file at 20:25, about a minute after the 20:24:19 write: all 23 rows, newest included. Searching OneDrive by filename found nothing, but browsing to the folder did, so the AI prompt should give the folder path. |

## Build

```sh
brew install xcodegen   # once
cd PoC && xcodegen generate && open GymPoC.xcodeproj
```

Set your team in both targets (or `DEVELOPMENT_TEAM` in `project.yml`), then run the GymPoC scheme on the iPhone; the Watch app installs with it.
