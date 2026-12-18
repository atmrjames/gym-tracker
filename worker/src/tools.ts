// The MCP tools Claude sees. Reads cover the whole log; writes are plans and recorded, undoable log edits.
import { deleteSetChange, EDITABLE, insertSetChange, inverse, updateChange } from "./edits";
import { type Change, InputError, type WorkoutDoc } from "./model";
import { avoidedExercises, checkPlan } from "./plan";
import * as store from "./store";
import type { Env } from "./store";

type Args = Record<string, unknown>;
interface Tool {
  name: string;
  title: string;
  description: string;
  inputSchema: Record<string, unknown>;
  annotations: Record<string, boolean | string>;
  run: (env: Env, args: Args) => Promise<unknown>;
}

const day = { type: "string", description: "A date like 2026-12-14 (local to where the workout was)." };
const reason = { type: "string", description: "Why the change is made, in a few words (kept in the change log)." };
const obj = (properties: Record<string, unknown>, required: string[] = []) => ({ type: "object", properties, required, additionalProperties: false });
const read = { readOnlyHint: true, destructiveHint: false, idempotentHint: true, openWorldHint: false };
const write = (destructive: boolean) => ({ readOnlyHint: false, destructiveHint: destructive, idempotentHint: false, openWorldHint: false });

function str(args: Args, key: string, required = true): string | undefined {
  const v = args[key];
  if (v === undefined || v === null || v === "") { if (required) throw new InputError(`${key} is required`); return undefined; }
  if (typeof v !== "string") throw new InputError(`${key} must be text`);
  return v;
}
function int(args: Args, key: string, fallback: number, max: number): number {
  const v = args[key];
  if (v === undefined || v === null) return fallback;
  if (!Number.isInteger(v) || (v as number) < 1) throw new InputError(`${key} must be a whole number of 1 or more`);
  return Math.min(v as number, max);
}
function fields(args: Args): Record<string, unknown> {
  const f = args.fields;
  if (!f || typeof f !== "object" || Array.isArray(f)) throw new InputError("fields must be an object of field: new value");
  return f as Record<string, unknown>;
}
async function workout(env: Env, args: Args): Promise<WorkoutDoc> {
  const uid = str(args, "workout_uid")!;
  const doc = await store.getWorkout(env, uid);
  if (!doc) throw new InputError(`No workout ${uid}. Use list_workouts to find its uid.`);
  return doc;
}
async function edit(env: Env, doc: WorkoutDoc, change: Change) {
  const seq = await store.saveEdit(env, doc, change);
  return { saved: true, change: seq, before: change.before, after: change.after, note: "The app applies this on its next sync. undo_change reverses it." };
}

function summary(doc: WorkoutDoc) {
  const sets = doc.blocks.flatMap((b) => b.exercises.flatMap((e) => e.sets));
  const minutes = doc.startedAt && doc.endedAt ? Math.round((Date.parse(doc.endedAt) - Date.parse(doc.startedAt)) / 60000) : null;
  return {
    uid: doc.uid, name: doc.name, startedAt: doc.startedAt ?? null, plannedFor: doc.plannedFor ?? null, planID: (doc.planID as string | undefined) ?? null,
    minutes, status: doc.status, source: doc.source,
    sessionRPE: doc.sessionRPE ?? null, setsDone: sets.filter((s) => s.status === "completed").length,
    exercises: [...new Set(doc.blocks.flatMap((b) => b.exercises.map((e) => e.name)))],
  };
}

export const TOOLS: Tool[] = [
  {
    name: "get_context",
    title: "Read the gym context pack",
    description: "Start here. The app's context pack (GymApp_Context.md): exercise library and names to use, gym equipment and available loads, plan CSV rules and example, cycle, streak, recovery, recent training. Also says when the app last synced.",
    inputSchema: obj({}),
    annotations: read,
    async run(env) {
      const ctx = await store.getContext(env);
      const counts = await env.DB.prepare(
        "SELECT (SELECT COUNT(*) FROM workouts WHERE deleted = 0) AS workouts, (SELECT COUNT(*) FROM activities WHERE deleted = 0) AS activities, (SELECT MAX(updated_at) FROM workouts) AS lastWorkoutSync",
      ).first();
      return { contextUpdatedAt: ctx?.updated_at ?? null, ...counts, contextPack: ctx?.markdown ?? "The app hasn't uploaded its context pack yet." };
    },
  },
  {
    name: "list_workouts",
    title: "List gym workouts",
    description: "Gym workouts logged in the app (and imported from FitBod), newest first: uid, start, minutes, session RPE, sets done, exercises. status planned lists the workouts waiting to be done, with their PlanID and day. Use get_workout for sets.",
    inputSchema: obj({ from: day, to: day, status: { type: "string", enum: ["planned", "active", "completed"] }, limit: { type: "integer", description: "Most to return, default 20, max 100." }, include_deleted: { type: "boolean" } }),
    annotations: read,
    async run(env, a) {
      const where = ["1=1"];
      const binds: unknown[] = [];
      if (!a.include_deleted) where.push("deleted = 0");
      const from = str(a, "from", false), to = str(a, "to", false), status = str(a, "status", false);
      if (status) { where.push("status = ?"); binds.push(status); }
      if (from) { where.push("substr(COALESCE(started_at, planned_for), 1, 10) >= ?"); binds.push(from); }
      if (to) { where.push("substr(COALESCE(started_at, planned_for), 1, 10) <= ?"); binds.push(to); }
      binds.push(int(a, "limit", 20, 100));
      const { results } = await env.DB.prepare(
        `SELECT doc, deleted FROM workouts WHERE ${where.join(" AND ")} ORDER BY COALESCE(started_at, planned_for) DESC LIMIT ?`,
      ).bind(...binds).all<{ doc: string; deleted: number }>();
      return results.map((r) => ({ ...summary(JSON.parse(r.doc)), ...(r.deleted ? { deleted: true } : {}) }));
    },
  },
  {
    name: "get_workout",
    title: "Read one workout",
    description: "A workout in full: blocks, exercises (each with the key edit_exercise and add_set take, like b2e1), and every set with its uid, targets and what was done. Weights are kg; perSide weights are one dumbbell.",
    inputSchema: obj({ workout_uid: { type: "string" } }, ["workout_uid"]),
    annotations: read,
    async run(env, a) {
      const doc = await workout(env, a);
      for (const b of doc.blocks) for (const e of b.exercises) (e as Record<string, unknown>).key = `b${b.order}e${e.order}`;
      return doc;
    },
  },
  {
    name: "exercise_history",
    title: "Exercise history",
    description: "Every logged set of one exercise, grouped by session, newest first. Matches the exact name first, then any name containing it.",
    inputSchema: obj({ exercise: { type: "string" }, from: day, limit: { type: "integer", description: "Sessions to return, default 10, max 60." } }, ["exercise"]),
    annotations: read,
    async run(env, a) {
      const name = str(a, "exercise")!;
      const from = str(a, "from", false) ?? "0000";
      const limit = int(a, "limit", 10, 60);
      const query = (match: string, value: string) => env.DB.prepare(
        `SELECT s.*, w.started_at FROM sets s JOIN workouts w ON w.uid = s.workout_uid
         WHERE s.workout_uid IN (SELECT DISTINCT workout_uid FROM sets WHERE exercise ${match} AND COALESCE(day, '') >= ? ORDER BY day DESC LIMIT ?)
           AND s.exercise ${match} AND w.deleted = 0
         ORDER BY s.day DESC, s.block_order, s.exercise_order, s.set_order`,
      ).bind(value, from, limit, value).all();
      let { results } = await query("= ? COLLATE NOCASE", name);
      if (!results.length) ({ results } = await query("LIKE ?", `%${name.slice(0, 40).replace(/[%_]/g, "")}%`)); // D1 caps LIKE patterns at 50 bytes
      const sessions = new Map<string, { workoutUid: string; startedAt: unknown; exercise: unknown; rpe: unknown; sets: unknown[] }>();
      for (const r of results) {
        const key = r.workout_uid as string;
        if (!sessions.has(key)) sessions.set(key, { workoutUid: key, startedAt: r.started_at, exercise: r.exercise, rpe: r.rpe, sets: [] });
        sessions.get(key)!.sets.push(Object.fromEntries(Object.entries({
          uid: r.uid, kind: r.kind, status: r.status, round: r.round_no, reps: r.reps, kg: r.weight_kg,
          repsRight: r.reps_right, kgRight: r.weight_kg_right, seconds: r.duration_s, metres: r.distance_m,
        }).filter(([, v]) => v !== null && v !== undefined)));
      }
      return sessions.size ? [...sessions.values()] : `No sets logged for "${name}". list_exercises shows the names in the log.`;
    },
  },
  {
    name: "list_exercises",
    title: "List logged exercises",
    description: "Every exercise name in the log with how many sessions it appears in and when it was last done.",
    inputSchema: obj({}),
    annotations: read,
    async run(env) {
      const { results } = await env.DB.prepare(
        "SELECT exercise, COUNT(DISTINCT workout_uid) AS sessions, MAX(day) AS last FROM sets GROUP BY exercise ORDER BY last DESC",
      ).all();
      return results;
    },
  },
  {
    name: "list_activities",
    title: "List runs, walks and other activities",
    description: "Activities from Apple Health that the app reads (run, walk, swim, football, other, plus Watch gym sessions): date, minutes, km, effort and more.",
    inputSchema: obj({ from: day, to: day, kind: { type: "string", description: "run, walk, swim, football, gym or other" }, limit: { type: "integer", description: "Default 30, max 200." } }),
    annotations: read,
    async run(env, a) {
      const where = ["deleted = 0"];
      const binds: unknown[] = [];
      const from = str(a, "from", false), to = str(a, "to", false), kind = str(a, "kind", false);
      if (from) { where.push("substr(date, 1, 10) >= ?"); binds.push(from); }
      if (to) { where.push("substr(date, 1, 10) <= ?"); binds.push(to); }
      if (kind) { where.push("kind = ?"); binds.push(kind); }
      binds.push(int(a, "limit", 30, 200));
      const { results } = await env.DB.prepare(`SELECT doc FROM activities WHERE ${where.join(" AND ")} ORDER BY date DESC LIMIT ?`).bind(...binds).all<{ doc: string }>();
      return results.map((r) => { const d = JSON.parse(r.doc); delete d.updatedAt; delete d.deleted; return d; });
    },
  },
  {
    name: "list_plans",
    title: "List plans sent to the app",
    description: "Plans saved with save_plan and what happened to them: pending (waiting in the app), imported, dismissed.",
    inputSchema: obj({ status: { type: "string", enum: ["pending", "imported", "dismissed"] }, include_csv: { type: "boolean" } }),
    annotations: read,
    async run(env, a) {
      const rows = await store.listPlans(env, str(a, "status", false));
      return a.include_csv ? rows : rows.map(({ csv: _csv, ...rest }) => rest);
    },
  },
  {
    name: "save_plan",
    title: "Send a workout plan to the app",
    description: "Saves a workout plan for the app, as the app's plan CSV (FormatVersion 1, one row per set; the rules and an example are in get_context). Checked straight away: errors come back to fix, and nothing is saved until it passes. The app offers the plan when he taps Start on its WorkoutDate (or any day if blank), with its own review first. Saving the same PlanID again replaces it, also after he has opened it in the app, as long as he hasn't started it: on its next sync the app swaps the planned workout for the new version (his own edits to it go too, so read it first: list_workouts with status planned, then get_workout). A workout already started keeps its version, and the new one shows as dismissed in list_plans. For a small change to a planned workout (a weight, reps, rest), edit_set on its target fields is quicker and can be undone. Exercises he has set to Avoid are refused.",
    inputSchema: obj({ csv: { type: "string", description: "The plan CSV, header row first." }, note: { type: "string", description: "Optional note shown with the plan in the app." } }, ["csv"]),
    annotations: write(false),
    async run(env, a) {
      const context = (await store.getContext(env)) as { markdown?: string } | null;
      const check = checkPlan(str(a, "csv")!, await store.knownExercises(env), avoidedExercises(context?.markdown));
      if (check.errors.length) throw new InputError(`Plan not saved. Fix these and send it again:\n- ${check.errors.join("\n- ")}`);
      await store.savePlan(env, { planId: check.planId!, name: check.name, date: check.date, csv: check.csv, note: str(a, "note", false) });
      return { saved: true, planId: check.planId, workoutName: check.name, workoutDate: check.date ?? null, rows: check.rows, exercises: check.exercises, warnings: check.warnings };
    },
  },
  {
    name: "delete_plan",
    title: "Withdraw a plan",
    description: "Withdraws a pending plan so the app no longer offers it.",
    inputSchema: obj({ plan_id: { type: "string" } }, ["plan_id"]),
    annotations: write(true),
    async run(env, a) {
      const id = str(a, "plan_id")!;
      if (!(await store.setPlanStatus(env, id, "deleted"))) throw new InputError(`No plan ${id}`);
      return { deleted: id };
    },
  },
  {
    name: "edit_workout",
    title: "Edit a workout's details",
    description: `Changes a logged workout's details. Editable fields: ${EDITABLE.workout.join(", ")}. Dates are ISO 8601 with offset. Recorded with before and after; undo_change reverses it.`,
    inputSchema: obj({ workout_uid: { type: "string" }, fields: { type: "object", description: "field: new value" }, reason }, ["workout_uid", "fields", "reason"]),
    annotations: write(false),
    async run(env, a) {
      const doc = await workout(env, a);
      return edit(env, doc, updateChange(doc, "workout", doc.uid, fields(a), str(a, "reason", false)));
    },
  },
  {
    name: "edit_exercise",
    title: "Edit an exercise in a workout",
    description: `Changes one exercise in a logged workout, found by its key from get_workout (like b2e1). Editable fields: ${EDITABLE.exercise.join(", ")} (effortRPE is the exercise's RPE; renaming fixes a wrong exercise).`,
    inputSchema: obj({ workout_uid: { type: "string" }, exercise_key: { type: "string" }, fields: { type: "object" }, reason }, ["workout_uid", "exercise_key", "fields", "reason"]),
    annotations: write(false),
    async run(env, a) {
      const doc = await workout(env, a);
      return edit(env, doc, updateChange(doc, "exercise", str(a, "exercise_key")!, fields(a), str(a, "reason", false)));
    },
  },
  {
    name: "edit_set",
    title: "Edit a logged set",
    description: `Changes one set, by its uid from get_workout. Editable fields: ${EDITABLE.set.join(", ")}. status is planned, completed or skipped. Weights in kg. On a planned workout, the target fields (targetRepsMin, targetRepsMax, targetWeightKg, targetDurationS, targetRIR, restS) change what he's asked to do.`,
    inputSchema: obj({ workout_uid: { type: "string" }, set_uid: { type: "string" }, fields: { type: "object" }, reason }, ["workout_uid", "set_uid", "fields", "reason"]),
    annotations: write(false),
    async run(env, a) {
      const doc = await workout(env, a);
      return edit(env, doc, updateChange(doc, "set", str(a, "set_uid")!, fields(a), str(a, "reason", false)));
    },
  },
  {
    name: "add_set",
    title: "Add a missed set",
    description: `Adds a set to an exercise (by key, like b2e1) after its last set, for a set that was done but not logged. Fields as edit_set; status defaults to completed and kind to working.`,
    inputSchema: obj({ workout_uid: { type: "string" }, exercise_key: { type: "string" }, fields: { type: "object" }, reason }, ["workout_uid", "exercise_key", "fields", "reason"]),
    annotations: write(false),
    async run(env, a) {
      const doc = await workout(env, a);
      const m = /^b(\d+)e(\d+)$/.exec(str(a, "exercise_key")!);
      if (!m) throw new InputError("exercise_key looks like b2e1 (from get_workout)");
      return edit(env, doc, insertSetChange(doc, Number(m[1]), Number(m[2]), fields(a), crypto.randomUUID().toUpperCase(), str(a, "reason", false)));
    },
  },
  {
    name: "delete_set",
    title: "Delete a logged set",
    description: "Removes one set (by uid). The whole set is kept in the change log, so undo_change puts it back.",
    inputSchema: obj({ workout_uid: { type: "string" }, set_uid: { type: "string" }, reason }, ["workout_uid", "set_uid", "reason"]),
    annotations: write(true),
    async run(env, a) {
      const doc = await workout(env, a);
      return edit(env, doc, deleteSetChange(doc, str(a, "set_uid")!, str(a, "reason", false)));
    },
  },
  {
    name: "delete_workout",
    title: "Delete a workout",
    description: "Marks a whole workout deleted (for a duplicate or a test). It stays in the change log; undo_change restores it.",
    inputSchema: obj({ workout_uid: { type: "string" }, reason }, ["workout_uid", "reason"]),
    annotations: write(true),
    async run(env, a) {
      const doc = await workout(env, a);
      if (doc.deleted) throw new InputError("That workout is already deleted");
      return edit(env, doc, updateChange(doc, "workout", doc.uid, { deleted: true }, str(a, "reason", false)));
    },
  },
  {
    name: "list_changes",
    title: "List log edits",
    description: "Edits made to logged workouts through this connector, newest first, with before and after values and whether the app has applied them.",
    inputSchema: obj({ workout_uid: { type: "string" }, limit: { type: "integer", description: "Default 20, max 100." } }),
    annotations: read,
    async run(env, a) {
      const uid = str(a, "workout_uid", false);
      const limit = int(a, "limit", 20, 100);
      const { results } = await env.DB.prepare(`SELECT * FROM changes ${uid ? "WHERE workout_uid = ?" : ""} ORDER BY seq DESC LIMIT ?`)
        .bind(...(uid ? [uid, limit] : [limit])).all();
      return results.map((r) => ({ ...store.rowToChange(r), createdAt: r.created_at, appliedInApp: r.acked === 1 }));
    },
  },
  {
    name: "undo_change",
    title: "Undo a log edit",
    description: "Reverses an earlier edit (by its change number from list_changes) by recording the opposite change.",
    inputSchema: obj({ change: { type: "integer" } }, ["change"]),
    annotations: write(false),
    async run(env, a) {
      const seq = int(a, "change", 0, Number.MAX_SAFE_INTEGER);
      const c = await store.getChange(env, seq);
      if (!c) throw new InputError(`No change ${seq}`);
      const doc = await store.getWorkout(env, c.workoutUid);
      if (!doc) throw new InputError(`Workout ${c.workoutUid} is gone`);
      return edit(env, doc, inverse(c));
    },
  },
];
