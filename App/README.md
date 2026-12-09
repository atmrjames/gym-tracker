# Gym (the real app)

Milestone 2, round 1: the app shell. Uses `GymCore` and `GymStore` from `../GymCore`.

```sh
cd App && xcodegen generate && open GymTracker.xcodeproj
```

- Bundle ID `com.atmrjames.gymtracker`, app group `group.com.atmrjames.gymtracker`, iCloud container `iCloud.com.atmrjames.gymtracker` (CloudKit private database). The store lives in the app group so the Live Activity and widgets can share it later.
- Tabs: Home (planned and recent workouts), History, Exercises (library with muscles, equipment, priority and precautions), Data (import FitBod history and the exercise library, gym equipment).
- FitBod import runs off the main thread with progress and is idempotent.
