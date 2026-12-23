// The MCP tools Claude sees. Reads cover the whole log; writes are plans and recorded, undoable log edits.
import { addExerciseChange, deleteSetChange, EDITABLE, insertSetChange, inverse, moveSetChange, removeExerciseChange, updateChange } from "./edits";
import { clashesWith, clashKey, DAY_PLANS, FIELDS, isLibraryChange, kindFor, LIBRARY, LIBRARY_KINDS, libraryChange, type LibraryItem, type LibraryKind, mergeChange, SETTINGS } from "./library";
import { type Change, type ExerciseDoc, InputError, type WorkoutDoc } from "./model";
import { type AvoidedWays, avoidedExercises, checkPlan, type Gear } from "./plan";
import * as store from "./store";
import { deletePlanChange, INTERRUPTIONS, planChange, planTotals, SECTION_TYPES, sectionsChange, STROKES } from "./swims";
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

/** The context pack without its long tail of exercises not done in 6 months (Claude, 19 Dec: 53 KB, mostly that). */
export function compactContext(markdown: string): string {
  const lines = markdown.split("\n");
  const start = lines.findIndex((l) => l.trim() === "## Other exercises in the library");
  if (start < 0) return markdown;
  let end = lines.findIndex((l, i) => i > start && l.startsWith("## "));
  if (end < 0) end = lines.length;
  const count = lines.slice(start, end).filter((l) => l.startsWith("- ")).length;
  return [...lines.slice(0, start), "## Other exercises in the library", "",
    `${count} more exercises, not done in the last 6 months: get_library kind exercise lists them all (query filters by name), or get_context with full true.`, "",
    ...lines.slice(end)].join("\n");
}

/** Equipment names (and other names, and setups) some gym has, letters only. */
function equipmentKeys(equipment: LibraryItem[]): Set<string> {
  const out = new Set<string>();
  for (const e of equipment.filter((i) => !i.deleted)) {
    for (const n of [e.doc?.name, ...((e.doc?.aliases as string[] | undefined) ?? []),
      ...((e.doc?.setups as { name?: string }[] | undefined) ?? []).map((x) => x.name)]) if (typeof n === "string") out.add(clashKey(n));
  }
  return out;
}
const NOT_GEAR = new Set(["mobility", "bodyweight", "none", "noequipment"].map(clashKey));

export const TOOLS: Tool[] = [
  {
    name: "get_context",
    title: "Read the gym context pack",
    description: "Start here. The app's context pack (GymApp_Context.md), short by default (full true adds every other exercise in the library): exercises done in the last 6 months and names to use, gym equipment and available loads, plan CSV rules and example, cycle, streak, recovery, recent training. Also says when the app last synced. You can change nearly everything in the app: plans (save_plan, and edit_set, add_set, delete_set, remove_exercise on a planned workout), the exercise library, equipment, days on the calendar and settings (get_library, edit_library), and logged workouts. Every change is listed in the app and can be undone.",
    inputSchema: obj({ full: { type: "boolean", description: "Include the list of every other exercise in the library (long). Default false: get_library has them." } }),
    annotations: read,
    async run(env, a) {
      const ctx = await store.getContext(env);
      const counts = await env.DB.prepare(
        "SELECT (SELECT COUNT(*) FROM workouts WHERE deleted = 0) AS workouts, (SELECT COUNT(*) FROM activities WHERE deleted = 0) AS activities, (SELECT MAX(updated_at) FROM workouts) AS lastWorkoutSync",
      ).first();
      const md = ctx?.markdown ? (a.full === true ? ctx.markdown : compactContext(ctx.markdown)) : "The app hasn't uploaded its context pack yet.";
      return { contextUpdatedAt: ctx?.updated_at ?? null, ...counts, contextPack: md };
    },
  },
  {
    name: "list_workouts",
    title: "List gym workouts",
    description: "Gym workouts logged in the app (and imported from FitBod), newest first: uid, start, minutes, session RPE, sets done, exercises. status planned lists the workouts waiting to be done, with their PlanID and day. unreviewed true lists finished workouts awaiting a post-workout review. Use get_workout for sets.",
    inputSchema: obj({ from: day, to: day, status: { type: "string", enum: ["planned", "active", "completed"] }, limit: { type: "integer", description: "Most to return, default 20, max 100." }, include_deleted: { type: "boolean" },
      unreviewed: { type: "boolean", description: "Only workouts he finished in the app in the last 14 days that haven't been reviewed yet (mark_reviewed). For a post-workout review run." } }),
    annotations: read,
    async run(env, a) {
      const where = ["1=1"];
      const binds: unknown[] = [];
      if (a.unreviewed) {
        const uids = [...(await store.unreviewedUids(env))];
        if (!uids.length) return [];
        where.push(`uid IN (${uids.map(() => "?").join(",")})`); binds.push(...uids);
      }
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
    name: "get_recovery",
    title: "Body weight, HRV, resting HR and sleep",
    description: "Daily recovery figures from Apple Health, as the app last sent them, newest first: weightKg (last weigh-in), hrvMs (HRV SDNN, day's mean), restingHR, sleepH (time asleep, counted to the day he woke), deepSleepH, and sleepStart / sleepEnd (local times he fell asleep and woke). The newest day is marked partial: it's still being recorded. Up to 30 days.",
    inputSchema: obj({ days: { type: "integer", description: "How many days, default 14, max 30." } }),
    annotations: read,
    async run(env, a) {
      const n = int(a, "days", 14, 30);
      const rows = (await store.getLibrary(env, "health")).filter((i) => !i.deleted).sort((x, y) => (x.key < y.key ? 1 : -1)).slice(0, n);
      if (!rows.length) return "No recovery data yet: the app sends it once Apple Health is connected and he has allowed weight, HRV, resting heart rate and sleep.";
      // The app marks today's row partial (still being recorded) and leaves the flag off once the day is over.
      return rows.map((r) => ({ day: r.key, ...r.doc }));
    },
  },
  {
    name: "mark_reviewed",
    title: "Mark a finished workout reviewed",
    description: "After the post-workout review of a finished workout (list_workouts with unreviewed true), mark it reviewed so it isn't picked up again. Every answer from this server says how many finished workouts await review.",
    inputSchema: obj({ workout_uid: { type: "string" }, note: { type: "string", description: "Optional: a line on what the review found." } }, ["workout_uid"]),
    annotations: write(false),
    async run(env, a) {
      const doc = await workout(env, a);
      await store.markReviewed(env, doc.uid, str(a, "note", false));
      return { reviewed: true, workout_uid: doc.uid, name: doc.name };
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
    description: "Every logged set of one exercise, grouped by session, newest first, with the session's effort (sessionRPE, the exercise's effortRPE), his notes, quick notes (feedbackTags), pain (painScore during, painNextDay the morning after, 0-10) and the equipment used. Matches the exact name first, then any name containing it.",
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
      // Each session's effort, notes, quick notes and pain, as get_workout has them (Claude, 20 Dec).
      for (const s of sessions.values()) {
        const doc = await store.getWorkout(env, s.workoutUid);
        // An exercise can sit in two blocks (its ramps in a single block, then the superset): take each field from
        // whichever has it, so effort on the working block isn't lost to the ramp block (20 Dec Lateral Raise).
        const matches = (doc?.blocks.flatMap((b) => b.exercises) ?? []).filter((x) => String(x.name).toLowerCase() === String(s.exercise).toLowerCase());
        const pick = (k: string) => matches.map((x) => (x as Record<string, unknown>)[k]).find((v) => v !== null && v !== undefined && v !== "" && !(Array.isArray(v) && !v.length));
        const e = matches.length ? { effortRPE: pick("effortRPE"), effortRPERight: pick("effortRPERight"), notes: pick("notes"), feedbackTags: pick("feedbackTags"),
          painScore: pick("painScore"), painNextDay: pick("painNextDay"), equipment: pick("equipment") } as Record<string, unknown> : undefined;
        Object.assign(s, Object.fromEntries(Object.entries({
          sessionRPE: doc?.sessionRPE, workoutNotes: doc?.notes, effortRPE: e?.effortRPE, effortRPERight: e?.effortRPERight,
          notes: e?.notes, feedbackTags: (e?.feedbackTags as string[] | undefined)?.length ? e?.feedbackTags : undefined,
          painScore: e?.painScore, painNextDay: e?.painNextDay, equipment: e?.equipment,
        }).filter(([, v]) => v !== null && v !== undefined && v !== "")));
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
    description: "Activities from Apple Health that the app reads (run, walk, swim, cycling, football, golf, other, plus Watch gym sessions): date, minutes, km, effort and more.",
    inputSchema: obj({ from: day, to: day, kind: { type: "string", description: "run, walk, swim, cycling, football, golf, gym or other" }, limit: { type: "integer", description: "Default 30, max 200." } }),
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
    name: "list_swims",
    title: "Swim plans and logged swims, section by section",
    description: "Swims in sections. what plans: swim plans saved for a day. what logs (the default): swims he has done, newest first, each split into sections and matched to its plan: type, lengths, stroke, pace per 100 m, average and highest heart rate, SWOLF, strokes, rest after, interruptions and vsPlan (how it differed). swimS is time swimming, restS time stopped, startS and endS the time before the first length and after the last. corrected true: he or you fixed the split. each_length true adds every length as [seconds, strokes, SWOLF, average HR].",
    inputSchema: obj({ what: { type: "string", enum: ["logs", "plans"] }, from: day, to: day, limit: { type: "integer", description: "Default 5, max 50." }, each_length: { type: "boolean" } }),
    annotations: read,
    async run(env, a) {
      const plans = str(a, "what", false) === "plans";
      const from = str(a, "from", false), to = str(a, "to", false);
      const rows = (await store.getLibrary(env, plans ? "swimPlan" : "swimLog")).filter((i) => !i.deleted)
        .map((i) => ({ i, day: String(i.doc?.date ?? "").slice(0, 10), date: String(i.doc?.date ?? "") }))
        .filter((r) => (!from || r.day >= from) && (!to || r.day <= to)).sort((x, y) => (x.date < y.date ? 1 : -1)).slice(0, int(a, "limit", 5, 50));
      if (!rows.length) return plans ? "No swim plans." : "No logged swims: the app sends them once Apple Health has a swim with its lengths.";
      return rows.map(({ i }) => {
        const { eachLength, ...doc } = i.doc ?? {};
        return plans ? { ...doc, ...planTotals(doc) } : { swim: i.key, ...doc, ...(a.each_length === true ? { eachLength } : {}) };
      });
    },
  },
  {
    name: "save_swim_plan",
    title: "Plan a swim",
    description: `Saves the swim plan for a day, in sections, which the app shows on that day and matches to the swim afterwards. One plan a day: saving again replaces it. sections in order: type (${SECTION_TYPES.join(", ")}; default normal), lengths (pool lengths, not laps), stroke (${STROKES.join(", ")}; default freestyle), restS (rest after the section in seconds, 0 for none), note. Repeats are written out one by one. poolLengthM defaults to the last plan's for that day, else 25. Read list_swims first for his pace, rests and what got in the way. Undoable.`,
    inputSchema: obj({ date: day, name: { type: "string" }, note: { type: "string" }, poolLengthM: { type: "number" },
      sections: { type: "array", items: obj({ type: { type: "string", enum: SECTION_TYPES }, lengths: { type: "integer" }, stroke: { type: "string", enum: STROKES }, restS: { type: "integer" }, note: { type: "string" } }, ["lengths"]) }, reason },
      ["date", "sections", "reason"]),
    annotations: write(false),
    async run(env, a) {
      const plans = await store.getLibrary(env, "swimPlan");
      const change = planChange(plans, str(a, "date")!, { name: str(a, "name", false), note: str(a, "note", false), poolLengthM: a.poolLengthM as number | undefined, sections: a.sections }, str(a, "reason"));
      const seq = await store.saveLibraryEdit(env, plans, change);
      const doc = (change.op === "insert" ? change.after!.doc : change.after) as Record<string, unknown>;
      return { saved: true, change: seq, replaced: change.op === "update", date: doc.date, ...planTotals(doc), note: "The app shows it on its next sync. undo_change reverses it." };
    },
  },
  {
    name: "delete_swim_plan",
    title: "Delete a swim plan",
    description: "Deletes a day's swim plan. Undoable.",
    inputSchema: obj({ date: day, reason }, ["date", "reason"]),
    annotations: write(true),
    async run(env, a) {
      const plans = await store.getLibrary(env, "swimPlan");
      const seq = await store.saveLibraryEdit(env, plans, deletePlanChange(plans, str(a, "date")!, str(a, "reason")));
      return { deleted: true, change: seq, note: "The app applies this on its next sync. undo_change reverses it." };
    },
  },
  {
    name: "edit_swim",
    title: "Correct a logged swim's sections",
    description: `Changes how a logged swim is split and marked. swim is its key from list_swims. sections is the whole list, in order, and must add up to the lengths the Watch recorded. Give a section's id to keep it (fields left out stay as they were); leave id out for a new one. Fields: id, type (${SECTION_TYPES.join(", ")}), lengths, stroke (${STROKES.join(", ")}; only to correct the Watch), interruptions (list from ${INTERRUPTIONS.join(", ")}), note, plannedID (the plan's section it was). Pace, heart rate, SWOLF and rests are worked out again by the app. Undoable.`,
    inputSchema: obj({ swim: { type: "string" }, sections: { type: "array", items: { type: "object" } }, reason }, ["swim", "sections", "reason"]),
    annotations: write(false),
    async run(env, a) {
      const key = str(a, "swim")!;
      const logs = (await store.getLibrary(env, "swimLog")).filter((i) => i.key.toLowerCase() === key.toLowerCase());
      if (!logs[0] || logs[0].deleted) throw new InputError(`No swim ${key}. list_swims has their keys.`);
      const change = sectionsChange(logs[0], a.sections, str(a, "reason"));
      const seq = await store.saveLibraryEdit(env, logs, change);
      return { saved: true, change: seq, after: change.after, note: "The app applies this on its next sync and sends the new figures. undo_change reverses it." };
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
    description: "Saves a workout plan for the app, as the app's plan CSV (FormatVersion 1, one row per set; the rules and an example are in get_context; an optional Gym column names the gym it's for). Checked straight away: errors come back to fix, and nothing is saved until it passes. The app offers the plan when he taps Start on its WorkoutDate (or any day if blank), with its own review first. Saving the same PlanID again replaces it, also after he has opened it in the app, as long as he hasn't started it: on its next sync the app swaps the planned workout for the new version (his own edits to it go too, so read it first: list_workouts with status planned, then get_workout). A workout already started keeps its version, and the new one shows as dismissed in list_plans. For a small change to a planned workout (a weight, reps, rest), edit_set on its target fields is quicker and can be undone. Exercises he has set to Avoid are refused.",
    inputSchema: obj({ csv: { type: "string", description: "The plan CSV, header row first." }, note: { type: "string", description: "Optional note shown with the plan in the app." },
      dry_run: { type: "boolean", description: "Only check it: errors and warnings come back and nothing is saved." } }, ["csv"]),
    annotations: write(false),
    async run(env, a) {
      const context = (await store.getContext(env)) as { markdown?: string } | null;
      const avoided = avoidedExercises(context?.markdown);
      const ways: AvoidedWays = new Map();
      const gear: Gear = { ways: new Map(), pieceOf: new Map(), loads: new Map() };
      for (const e of await store.getLibrary(env, "equipment")) {
        if (e.deleted) continue;
        // Its weights: plate totals ("loads") where it has them, else availableKg. Setups with their own weights.
        const own = ((e.doc?.loads as number[] | null | undefined) ?? (e.doc?.availableKg as number[] | undefined) ?? []).slice().sort((x, y) => x - y);
        const names = [e.doc?.name as string, ...((e.doc?.aliases as string[] | undefined) ?? [])].filter(Boolean);
        for (const n of names) if (own.length) gear.loads!.set(n.toLowerCase(), own);
        for (const s of (e.doc?.setups as { name?: string; availableKg?: number[] }[] | undefined) ?? []) {
          if (!s.name) continue;
          gear.pieceOf.set(s.name.toLowerCase(), String(e.doc?.name));
          const l = s.availableKg?.length ? s.availableKg.slice().sort((x, y) => x - y) : own;
          if (l.length) gear.loads!.set(s.name.toLowerCase(), l);
        }
      }
      for (const i of await store.getLibrary(env, "exercise")) {
        if (i.deleted) continue;
        const names = [i.doc?.name as string, ...((i.doc?.aliases as string[] | undefined) ?? [])].filter(Boolean);
        const opts = (i.doc?.equipmentOptions as { equipment: string[]; weightMode?: string }[] | undefined) ?? [];
        const all = opts.length ? opts : [{ equipment: (i.doc?.equipmentNames as string[] | undefined) ?? [], weightMode: i.doc?.weightMode as string | undefined }];
        for (const n of names) gear.ways.set(n.toLowerCase(), all);
        const modes = ((i.doc?.equipmentOptions as { weightMode?: string; preference?: string }[] | undefined) ?? [])
          .filter((o) => o.preference === "avoid" && o.weightMode).map((o) => o.weightMode!);
        if (modes.length) for (const n of names) ways.set(n.toLowerCase(), new Set(modes));
        if (i.doc?.preference !== "avoid") continue;
        for (const n of names) avoided.set(n.toLowerCase(), String(i.doc.notes ?? "").split("\n")[0]);
      }
      const check = checkPlan(str(a, "csv")!, await store.knownExercises(env), avoided, ways, gear);
      if (a.dry_run) return { saved: false, dryRun: true, ok: !check.errors.length, errors: check.errors, planId: check.planId ?? null,
        workoutName: check.name ?? null, workoutDate: check.date ?? null, rows: check.rows, exercises: check.exercises, warnings: check.warnings };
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
    description: `Changes one exercise in a logged workout, found by its key from get_workout (like b2e1). Editable fields: ${EDITABLE.exercise.join(", ")} (effortRPE is the exercise's RPE; renaming fixes a wrong exercise; sideRestS is the rest in seconds between the two sides of an eachSide exercise, which the app times after the first side).`,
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
    title: "Add a set",
    description: `Adds a set to an exercise (by key, like b2e1) after its last set, for a set that was done but not logged. Fields as edit_set; status defaults to completed (planned on a planned workout) and kind to working. On a planned workout, give the target fields.`,
    inputSchema: obj({ workout_uid: { type: "string" }, exercise_key: { type: "string" }, fields: { type: "object" }, reason }, ["workout_uid", "exercise_key", "fields", "reason"]),
    annotations: write(false),
    async run(env, a) {
      const doc = await workout(env, a);
      const m = /^b(\d+)e(\d+)$/.exec(str(a, "exercise_key")!);
      if (!m) throw new InputError("exercise_key looks like b2e1 (from get_workout)");
      const f = fields(a);
      if (doc.status === "planned" && f.status === undefined) f.status = "planned";   // a planned workout's sets are still to do
      return edit(env, doc, insertSetChange(doc, Number(m[1]), Number(m[2]), f, crypto.randomUUID().toUpperCase(), str(a, "reason", false)));
    },
  },
  {
    name: "move_set",
    title: "Move a set to another exercise",
    description: "Moves one set (by uid) to another exercise in the same workout (by key from get_workout, like b7e3), e.g. a set logged under the wrong exercise. It goes after that exercise's sets. Undoable.",
    inputSchema: obj({ workout_uid: { type: "string" }, set_uid: { type: "string" }, to_exercise_key: { type: "string" }, reason }, ["workout_uid", "set_uid", "to_exercise_key", "reason"]),
    annotations: write(false),
    async run(env, a) {
      const doc = await workout(env, a);
      return edit(env, doc, moveSetChange(doc, str(a, "set_uid")!, str(a, "to_exercise_key")!, str(a, "reason", false)));
    },
  },
  {
    name: "add_exercise",
    title: "Add an exercise to a workout",
    description: "Adds an exercise with no sets to a workout, logged or planned, in the same block straight after another (by key, like b7e2); the block's later exercises move down one, so read get_workout again before the next edit. Then add_set or move_set fills it. Use a name from the library (get_library). Undoable.",
    inputSchema: obj({
      workout_uid: { type: "string" }, after_exercise_key: { type: "string" }, name: { type: "string" },
      weightMode: { type: "string", enum: ["stack", "total", "perSide", "bodyweight", "bodyweightPlus", "assisted"] },
      sideMode: { type: "string", enum: ["bilateral", "alternating", "eachSide"] }, notes: { type: "string" }, reason,
    }, ["workout_uid", "after_exercise_key", "name", "reason"]),
    annotations: write(false),
    async run(env, a) {
      const doc = await workout(env, a);
      const ex: Partial<ExerciseDoc> & { name: string } = { name: str(a, "name")! };
      for (const k of ["weightMode", "sideMode", "notes"]) { const v = str(a, k, false); if (v) ex[k] = v; }
      return edit(env, doc, addExerciseChange(doc, str(a, "after_exercise_key")!, ex, str(a, "reason", false)));
    },
  },
  {
    name: "delete_set",
    title: "Delete a set",
    description: "Removes one set (by uid), logged or planned. The whole set is kept in the change log, so undo_change puts it back. To take a whole exercise out of a planned workout, use remove_exercise instead: deleting its last set leaves an empty entry.",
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
    name: "remove_exercise",
    title: "Take an exercise out of a planned workout",
    description: "Takes one exercise and its sets out of a planned workout that hasn't started (by key from get_workout, like b6e1). The block's later exercises move up one, so read get_workout again before the next edit in that block. Undoable. To restructure a plan more (reorder, supersets, new exercises), send the whole plan again with save_plan under its PlanID.",
    inputSchema: obj({ workout_uid: { type: "string" }, exercise_key: { type: "string" }, reason }, ["workout_uid", "exercise_key", "reason"]),
    annotations: write(true),
    async run(env, a) {
      const doc = await workout(env, a);
      return edit(env, doc, removeExerciseChange(doc, str(a, "exercise_key")!, str(a, "reason", false)));
    },
  },
  {
    name: "get_library",
    title: "Read the app's library",
    description: "What's set up in the app: exercise (the exercise library: names, other names (also known as), muscles, equipment and the equipment options of exercises done several ways, how it's measured, preference incl. avoid, notes, precautions, how many workouts use it, what it was merged from), equipment (each gym's equipment: weights or plates, loading, brand, model, connectivity, setups with accessories and settings, photo count), gym (his gyms, their places and equipment counts), day (days planned on the calendar: gym, a run, rest, injured…) or setting. query filters by name. As of the app's last sync, with your own unapplied changes included.",
    inputSchema: obj({ kind: { type: "string", enum: LIBRARY_KINDS }, query: { type: "string", description: "Part of a name (exercises, equipment) or a date prefix (days)." } }, ["kind"]),
    annotations: read,
    async run(env, a) {
      const kind = str(a, "kind") as LibraryKind;
      if (!LIBRARY_KINDS.includes(kind)) throw new InputError(`kind is one of ${LIBRARY_KINDS.join(", ")}`);
      const q = str(a, "query", false)?.toLowerCase();
      const items = (await store.getLibrary(env, kind)).filter((i) => !i.deleted)
        .filter((i) => !q || i.key.toLowerCase().startsWith(q) || String(i.doc?.name ?? "").toLowerCase().includes(q)
          || ((i.doc?.aliases as string[] | undefined) ?? []).some((n) => n.toLowerCase().includes(q)));
      if (!items.length && !q) return { items: [], note: "Nothing uploaded yet: the app sends its library on its next sync after it's updated." };
      let list: Record<string, unknown>[] = items.map((i) => ({ key: i.key, ...i.doc }));
      if (kind === "exercise") {
        // What Claude's 19 Dec review found by hand: names another exercise shares, equipment no gym has.
        const all = await store.getLibrary(env, "exercise");
        const have = equipmentKeys(await store.getLibrary(env, "equipment"));
        list = list.map((x) => {
          const names = [String(x.name ?? ""), ...((x.aliases as string[] | undefined) ?? [])];
          const clash = clashesWith(all, names, String(x.key));
          const gear = ((x.equipmentOptions as { equipment?: string[] }[] | undefined)?.flatMap((o) => o.equipment ?? []) ?? (x.equipmentNames as string[] | undefined) ?? []);
          const missing = have.size ? [...new Set(gear.filter((g) => !have.has(clashKey(g)) && !NOT_GEAR.has(clashKey(g))))] : [];
          return { ...x, ...(clash.length ? { clashesWith: clash } : {}), ...(missing.length ? { noGymHas: missing } : {}) };
        });
      }
      if (kind === "equipment") list = list.map(({ loads, ...x }) => (loads == null ? x : { ...x, loads }));
      const out: Record<string, unknown> = { items: list };
      if (kind === "setting") out.settings = SETTINGS;
      if (kind === "equipment") out.note = "photos is how many photos the app has of it: get_equipment_photo shows them.";
      return out;
    },
  },
  {
    name: "get_equipment_photo",
    title: "Look at equipment photos",
    description: "The photos James took of a piece of equipment in the app (a setup, its handles, the weight chart), as images, to check how it's set up. equipment is its key or name from get_library; index picks one photo (from 1), else the first three.",
    inputSchema: obj({ equipment: { type: "string" }, index: { type: "integer" } }, ["equipment"]),
    annotations: read,
    async run(env, a) {
      const name = str(a, "equipment")!;
      const pieces = (await store.getLibrary(env, "equipment")).filter((i) => !i.deleted);
      const k = name.trim().toLowerCase();
      const piece = pieces.find((i) => i.key.toLowerCase() === k) ?? pieces.find((i) => String(i.doc?.name ?? "").toLowerCase() === k)
        ?? pieces.find((i) => ((i.doc?.aliases as string[] | undefined) ?? []).some((n) => n.toLowerCase() === k));
      if (!piece) throw new InputError(`No equipment ${name}. get_library kind equipment lists it.`);
      const photos = (await store.getLibrary(env, "photo")).filter((p) => !p.deleted && p.doc?.equipment === piece.key)
        .sort((x, y) => Number(x.doc?.order ?? 0) - Number(y.doc?.order ?? 0));
      if (!photos.length) return `No photos of ${piece.doc?.name} have reached the server yet${Number(piece.doc?.photos ?? 0) ? " (the app sends them on its next sync)" : ""}.`;
      const index = a.index === undefined ? undefined : int(a, "index", 1, photos.length);
      const chosen = index ? [photos[index - 1]] : photos.slice(0, 3);
      const content: unknown[] = [{ type: "text", text: `${piece.doc?.name}: ${photos.length} photo${photos.length === 1 ? "" : "s"}. ` +
        chosen.map((p, i) => `${index ?? i + 1}: ${[p.doc?.setupName, p.doc?.caption, p.doc?.takenAt].filter(Boolean).join(", ") || "no caption"}`).join("; ") }];
      for (const p of chosen) content.push({ type: "image", data: String(p.doc?.jpeg ?? ""), mimeType: "image/jpeg" });
      return { mcpContent: true, content };
    },
  },
  {
    name: "edit_library",
    title: "Change the app's library",
    description: `Creates, changes or deletes an exercise, a piece of equipment or a gym, merges exercises, plans a day on the calendar, or changes a setting. keys (instead of key) sets the same fields on many at once. Recorded with before and after; the app applies it on its next sync and lists it under Edits from Claude, and undo_change reverses it (a merge's undo splits them back).
- exercise: key is its key or name (from get_library). Fields: ${Object.keys(FIELDS.exercise).join(", ")}. preference: preferred, occasional (normal), low, avoid, or null for normal; avoided exercises are refused in plans. reviewOn: a date (2026-12-23) when a temporary preference is due for a look, e.g. an Avoid until a physio review; the context pack flags it once due. A name or other name that another exercise already has is refused: merge them instead. get_library shows clashesWith and noGymHas (equipment no gym has) where they apply, and category (strength, mobility, cardio; set it where the name misleads, e.g. a loaded Glute Bridge is strength). Equipment is only real gear: a bodyweight way lists no equipment. nextTime: what the next plan must do with it ("go up to 9 kg", "drop the superset"); plans have to follow it, clear it (null) once done. progression: {weightKg, reps, next, changedOn, why}, its current working weight and reps, the next target and the last change, kept up to date after each review so every plan works from the same numbers. setup: seat height, pin, handle or which setup, shown to him when the exercise starts. setupName: the equipment setup it's done on (a setup name from get_library kind equipment, e.g. "High pulley"); that setup's photos then show with the exercise. painTracked: true to ask him for pain 0-10 during it and the next morning (bulk: keys); scores show in get_workout, exercise_history, the History CSV and the context pack's Pain watch. Muscles: chest, frontDelts, sideDelts, rearDelts, rotatorCuff, lats, upperBack, traps, lowerBack, biceps, triceps, forearms, abs, obliques, hipFlexors, glutes, quads, hamstrings, adductors, abductors, calves. notes are his own notes: read them first and keep what's there. An exercise any workout uses can't be deleted; avoid it instead.
  Exercise names carry no equipment (Bench Press, not Machine Bench Press). equipmentOptions: the ways one exercise is done, e.g. [{"equipment":["Press station"],"weightMode":"stack"},{"equipment":["Dumbbell pairs","Adjustable bench"],"weightMode":"perSide","preference":"low","precautions":"Use the machine instead"}]; he picks one when logging. A way's own preference and precautions apply to it only (avoid on a way refuses plans with that WeightMode); the first is the default. action merge: key is the exercise to keep, fields {from: [other exercise names], name?: new name}; their history moves over keeping its equipment, and their names become other names.
- equipment: key is its key or name. Fields: ${Object.keys(FIELDS.equipment).join(", ")}. kind: weightStack, freeWeights, station, cardio, accessory. loading: stack, pairs (dumbbells: weight per hand), single, plates (plateKg one entry per pair, plus barKg), none. availableKg: every weight it offers, in kg (per dumbbell for pairs). gym: the gym's name (the same piece can be in two gyms). setups: the whole list, [{name, accessories, settings, availableKg (only if not the piece's), notes}], e.g. the pulley station's High pulley, Mid pulley, Low pulley, Chest fly, Leg extension and curl, Leg press, or a bike's resistance settings. Photos are added in the app.
- gym: key is its key or name. Fields: ${Object.keys(FIELDS.gym).join(", ")}. copyEquipmentFrom: another gym's name, to copy all its equipment in. A gym with equipment can't be deleted.
- day: key is the date (2026-12-19), action update with fields {plan, note}: plan one of ${DAY_PLANS.join(", ")} (null clears it), note a short note on the day ("physio 8 am"); delete clears both.
- setting: key is its name, fields {value}: ${Object.entries(SETTINGS).map(([k, v]) => `${k} (${v})`).join("; ")}`,
    inputSchema: obj({
      kind: { type: "string", enum: LIBRARY_KINDS },
      action: { type: "string", enum: ["create", "update", "delete", "merge"] },
      key: { type: "string", description: "Which one: its key or name; a day's date; a setting's name. Not for create of an exercise or equipment." },
      keys: { type: "array", items: { type: "string" }, description: "For update or delete of many at once: the same fields set on each (e.g. one preference and note on 19 exercises). Each is its own change, undoable on its own." },
      fields: { type: "object", description: "field: new value" },
      reason,
    }, ["kind", "action", "reason"]),
    annotations: write(true),
    async run(env, a) {
      const kind = str(a, "kind") as LibraryKind;
      if (!LIBRARY_KINDS.includes(kind)) throw new InputError(`kind is one of ${LIBRARY_KINDS.join(", ")}`);
      const action = str(a, "action") as "create" | "update" | "delete" | "merge";
      if (!["create", "update", "delete", "merge"].includes(action)) throw new InputError("action is create, update, delete or merge");
      const f = action === "delete" ? {} : fields(a);
      const items = await store.getLibrary(env, kind);
      let change;
      if (action === "merge") {
        if (kind !== "exercise") throw new InputError("Only exercises can be merged");
        const from = f.from;
        if (!Array.isArray(from) || from.some((n) => typeof n !== "string")) throw new InputError("fields.from is a list of exercise names to merge in");
        const key = str(a, "key", false);
        if (!key) throw new InputError("key is the exercise to keep");
        change = mergeChange(items, key, from as string[], typeof f.name === "string" ? f.name : undefined, str(a, "reason", false));
      } else if (Array.isArray(a.keys)) {
        // Many at once (Claude, 19 Dec: the Avoid sweep took 19 calls). All are checked before any is saved.
        if (action !== "update" && action !== "delete") throw new InputError("keys is for update or delete");
        const keys = (a.keys as unknown[]).filter((k): k is string => typeof k === "string" && !!k.trim());
        if (!keys.length || keys.length > 100) throw new InputError("keys is a list of 1 to 100 keys or names");
        const changes = keys.map((k) => libraryChange(items, kind, action, k, f, crypto.randomUUID().toUpperCase(), str(a, "reason", false)));
        const saved: { key: string; change: number }[] = [];
        for (const c of changes) saved.push({ key: c.targetKey, change: await store.saveLibraryEdit(env, items, c) });
        return { saved: true, changes: saved, note: "The app applies these on its next sync. undo_change reverses each one." };
      } else {
        change = libraryChange(items, kind, action, str(a, "key", false), f, crypto.randomUUID().toUpperCase(), str(a, "reason", false));
      }
      const seq = await store.saveLibraryEdit(env, items, change);
      return { saved: true, change: seq, key: change.targetKey, before: change.before, after: change.after, note: "The app applies this on its next sync. undo_change reverses it." };
    },
  },
  {
    name: "list_changes",
    title: "List edits",
    description: "Edits made through this connector, to workouts (planned or logged) and to the library (workout_uid \"library\", or scope library), newest first, with before and after values and whether the app has applied them.",
    inputSchema: obj({ workout_uid: { type: "string" }, scope: { type: "string", enum: ["library", "workouts"], description: "Only library edits, or only edits to workouts." }, limit: { type: "integer", description: "Default 20, max 100." } }),
    annotations: read,
    async run(env, a) {
      const scope = str(a, "scope", false);
      if (scope === "workouts") {
        const limit = int(a, "limit", 20, 100);
        const { results } = await env.DB.prepare("SELECT * FROM changes WHERE workout_uid <> ? ORDER BY seq DESC LIMIT ?").bind(LIBRARY, limit).all();
        return results.map((r) => ({ ...store.rowToChange(r), createdAt: r.created_at, appliedInApp: r.acked === 1 }));
      }
      const uid = scope === "library" ? LIBRARY : str(a, "workout_uid", false);
      const limit = int(a, "limit", 20, 100);
      const { results } = await env.DB.prepare(`SELECT * FROM changes ${uid ? "WHERE workout_uid = ?" : ""} ORDER BY seq DESC LIMIT ?`)
        .bind(...(uid ? [uid, limit] : [limit])).all();
      return results.map((r) => ({ ...store.rowToChange(r), createdAt: r.created_at, appliedInApp: r.acked === 1 }));
    },
  },
  {
    name: "undo_change",
    title: "Undo an edit",
    description: "Reverses an earlier edit, to a workout or to the library, (by its change number from list_changes) by recording the opposite change.",
    inputSchema: obj({ change: { type: "integer" } }, ["change"]),
    annotations: write(false),
    async run(env, a) {
      const seq = int(a, "change", 0, Number.MAX_SAFE_INTEGER);
      const c = await store.getChange(env, seq);
      if (!c) throw new InputError(`No change ${seq}`);
      if (isLibraryChange(c)) {
        const items = await store.getLibrary(env, kindFor(c.target));
        const seq2 = await store.saveLibraryEdit(env, items, inverse(c));
        return { saved: true, change: seq2, note: "The app applies this on its next sync." };
      }
      const doc = await store.getWorkout(env, c.workoutUid);
      if (!doc) throw new InputError(`Workout ${c.workoutUid} is gone`);
      return edit(env, doc, inverse(c));
    },
  },
];
