# Gym MCP Worker

A personal Cloudflare Worker (free plan, with D1) that sits between the iPhone app and Claude:

- **Claude** connects to `POST /mcp` as a custom connector (MCP over streamable HTTP, stateless JSON responses).
  It reads the log and the context pack, saves plans for the app, and edits logged workouts. Every edit is
  recorded with before and after values, and it can be undone.
- **The app** syncs through `/api/*`. It uploads workouts, Health activities and the context pack, then pulls
  Claude's plans and edits.

The app's own store and the OneDrive exports stay the record. This copy exists so Claude can reach the data.

## Keys

There are two secrets, each at least 32 characters. Each one opens only its own side:

| Secret | Used by | Header |
|---|---|---|
| `CLAUDE_KEY` | Claude connector | `Authorization: Bearer <key>` |
| `APP_KEY` | iPhone app (kept in the Keychain) | `Authorization: Bearer <key>` |

To make one, run `openssl rand -base64 33`. To rotate one, run `wrangler secret put` again, then update Claude
(remove the connector and add it back) or the app's Settings.

## Setup (once, on the Mac)

```sh
cd worker
npm install
npx wrangler login                      # opens the browser to sign in to Cloudflare
npx wrangler d1 create gym              # paste the database_id it prints into wrangler.jsonc
npx wrangler secret put CLAUDE_KEY
npx wrangler secret put APP_KEY
npm run deploy                          # applies migrations, deploys; prints https://gym-mcp.<subdomain>.workers.dev
```

In Claude, go to **Settings → Connectors → Add custom connector**. Enter the URL `https://gym-mcp.<subdomain>.workers.dev/mcp`
and choose API key authentication with `CLAUDE_KEY` as a Bearer token. Then switch the connector on in the health project.

## Free-plan limits

- Workers: 100k requests a day, with 10 ms of CPU per request.
- D1: 5 GB in all, 500 MB per database, 5M rows read and 100k rows written a day.

Each D1 batch counts as one query, so an upload is a single batch. Re-uploading one workout rewrites its set
rows, about 30 row writes. The first full history upload of about 840 workouts and 10k sets is about 11k writes.
Send it in pages of 50 workouts so each request stays inside the CPU limit.

## App API

All bodies are JSON. Dates are ISO 8601 with the local offset (`2026-12-12T07:30:00+11:00`), so the first 10
characters give the local day.

| Call | Body / query | Reply |
|---|---|---|
| `GET /api/status` | | counts, `pendingChanges`, `pendingPlans` |
| `PUT /api/workouts` | `{ workouts: [WorkoutDoc] }` (up to 100) | `{ saved, pendingChanges }` |
| `PUT /api/activities` | `{ activities: [ActivityDoc] }` (up to 500) | `{ saved }` |
| `PUT /api/context` | `{ markdown }` (GymApp_Context.md) | `{ saved }` |
| `GET /api/workouts/<uid>` | | the Worker's copy (to restore a workout Claude deleted, then undid) |
| `GET /api/changes?after=<seq>` | | `{ changes: [Change] }` that the app hasn't acknowledged, oldest first |
| `POST /api/changes/ack` | `{ upTo: <seq> }` | `{ acked }` |
| `GET /api/plans` | | `{ plans: [{ plan_id, name, workout_date, note, csv, … }] }` pending |
| `POST /api/plans/<id>` | `{ status: "imported" \| "dismissed" }` | |

The shapes are in `src/model.ts`. A `WorkoutDoc` is the workout tree, using the SwiftData field names
(blocks → exercises → sets, each set with its `uid`). An upload with `deleted: true` removes a workout from what
Claude sees.

**Sync order:** pull changes, apply them, acknowledge them, then upload. If an upload crosses an edit the app
hasn't applied yet, the Worker puts that edit back on top, so the edit isn't lost.

**Applying a change** works the same way as `applyChange` in `src/edits.ts`:

- `update` assigns the `after` fields to the target. The target is the workout (its uid), an exercise
  (`b<block order>e<exercise order>`), or a set (its uid). A workout `deleted: true` means delete it.
- `insert` adds `after.set` to the exercise at `after.blockOrder` / `after.exerciseOrder`.
- `delete` removes the set.

If the target no longer exists, skip the change. Undo arrives as a new change, so the app only ever applies
changes in order.

## Tests

`npm test` runs the Worker against a local D1 in workerd, through `@cloudflare/vitest-plugin`. `npm run typecheck`
checks the types.
