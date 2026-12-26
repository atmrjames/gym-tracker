// Claude's edits to logged workouts, as pure functions on the workout doc so the Worker and the app agree.
import { type Change, type ExerciseDoc, InputError, type SetDoc, type Target, type WorkoutDoc } from "./model";

type Kind = "string" | "text" | "int" | "num" | "rpe" | "date" | "day" | "tags" | "status" | "setKind" | "bool";

type LogTarget = "workout" | "exercise" | "set";
const FIELDS: Record<LogTarget, Record<string, Kind>> = {
  workout: { name: "string", notes: "text", sessionRPE: "rpe", startedAt: "date", endedAt: "date", plannedFor: "day", deleted: "bool" },
  exercise: { name: "string", effortRPE: "rpe", effortRPERight: "rpe", notes: "text", feedbackTags: "tags", sideRestS: "int", painScore: "int", painNextDay: "int" },
  set: {
    reps: "int", weightKg: "num", repsRight: "int", weightKgRight: "num", durationS: "num", distanceM: "num",
    note: "text", status: "status", kind: "setKind", roundNo: "int", resistanceLevel: "num", cadenceRpm: "num", targetLevel: "num", targetCadenceRpm: "num", targetCadenceMaxRpm: "num",
    targetRepsMin: "int", targetRepsMax: "int", targetWeightKg: "num", targetDurationS: "num", targetRIR: "int", restS: "int",
  },
};

export const EDITABLE = {
  workout: Object.keys(FIELDS.workout).filter((k) => k !== "deleted"),
  exercise: Object.keys(FIELDS.exercise),
  set: Object.keys(FIELDS.set),
};

function checkValue(target: LogTarget, field: string, v: unknown): unknown {
  const kind = FIELDS[target][field];
  if (!kind) throw new InputError(`${field} can't be edited on a ${target}. Editable: ${Object.keys(FIELDS[target]).join(", ")}`);
  if (v === null) {
    if (kind === "string" || kind === "status" || kind === "setKind" || kind === "bool") throw new InputError(`${field} can't be blank`);
    return null;
  }
  const bad = (what: string) => new InputError(`${field} must be ${what}, not ${JSON.stringify(v)}`);
  switch (kind) {
    case "string": if (typeof v !== "string" || !v.trim()) throw bad("non-empty text"); return v.trim();
    case "text": if (typeof v !== "string") throw bad("text"); return v;
    case "int": if (!Number.isInteger(v) || (v as number) < 0) throw bad("a whole number of 0 or more"); return v;
    case "num": if (typeof v !== "number" || !Number.isFinite(v) || v < 0) throw bad("a number of 0 or more"); return v;
    case "rpe": if (typeof v !== "number" || v < 0 || v > 10) throw bad("an RPE from 0 to 10"); return v;
    case "date": if (typeof v !== "string" || Number.isNaN(Date.parse(v))) throw bad("an ISO 8601 date-time with offset, like 2026-12-12T07:30:00+11:00"); return v;
    case "day": if (typeof v !== "string" || !/^\d{4}-\d{2}-\d{2}$/.test(v)) throw bad("a date like 2026-12-14"); return v;
    case "tags": if (!Array.isArray(v) || v.some((t) => typeof t !== "string")) throw bad("a list of text tags"); return v;
    case "status": if (!["planned", "completed", "skipped"].includes(v as string)) throw bad("planned, completed or skipped"); return v;
    case "setKind": if (!["warmup", "mobility", "ramp", "working"].includes(v as string)) throw bad("warmup, mobility, ramp or working"); return v;
    case "bool": if (typeof v !== "boolean") throw bad("true or false"); return v;
  }
}

export function exerciseKey(blockOrder: number, exerciseOrder: number): string {
  return `b${blockOrder}e${exerciseOrder}`;
}

function findExercise(doc: WorkoutDoc, key: string): ExerciseDoc | undefined {
  const m = /^b(\d+)e(\d+)$/.exec(key);
  if (!m) return undefined;
  const block = doc.blocks.find((b) => b.order === Number(m[1]));
  return block?.exercises.find((e) => e.order === Number(m[2]));
}

function findSet(doc: WorkoutDoc, uid: string): { exercise: ExerciseDoc; blockOrder: number; set: SetDoc } | undefined {
  for (const b of doc.blocks)
    for (const e of b.exercises) {
      const set = e.sets.find((s) => s.uid === uid);
      if (set) return { exercise: e, blockOrder: b.order, set };
    }
  return undefined;
}

function pick(obj: Record<string, unknown>, keys: string[]): Record<string, unknown> {
  const out: Record<string, unknown> = {};
  for (const k of keys) out[k] = obj[k] === undefined ? null : obj[k];
  return out;
}

/** Builds an update change for a workout, exercise or set, checking every field and recording the old values. */
export function updateChange(doc: WorkoutDoc, target: LogTarget, key: string, fields: Record<string, unknown>, reason?: string): Change {
  const keys = Object.keys(fields);
  if (!keys.length) throw new InputError("Nothing to change: give at least one field");
  const after: Record<string, unknown> = {};
  for (const k of keys) after[k] = checkValue(target, k, fields[k]);
  let current: Record<string, unknown> | undefined;
  if (target === "workout") current = doc;
  else if (target === "exercise") current = findExercise(doc, key);
  else current = findSet(doc, key)?.set;
  if (!current) throw new InputError(`No ${target} ${key} in workout ${doc.uid}`);
  return { workoutUid: doc.uid, target, targetKey: target === "workout" ? doc.uid : key, op: "update", before: pick(current, keys), after, reason };
}

/** Adds a set to an exercise (a set that was done but not logged). It goes after the exercise's last set. */
export function insertSetChange(doc: WorkoutDoc, blockOrder: number, exerciseOrder: number, fields: Record<string, unknown>, uid: string, reason?: string): Change {
  const key = exerciseKey(blockOrder, exerciseOrder);
  const exercise = findExercise(doc, key);
  if (!exercise) throw new InputError(`No exercise ${key} in workout ${doc.uid}`);
  const set: SetDoc = { uid, order: Math.max(0, ...exercise.sets.map((s) => s.order)) + 1, roundNo: 1, kind: "working", status: "completed" };
  for (const [k, v] of Object.entries(fields)) (set as Record<string, unknown>)[k] = checkValue("set", k, v);
  return { workoutUid: doc.uid, target: "set", targetKey: uid, op: "insert", before: null, after: { blockOrder, exerciseOrder, set }, reason };
}

/** Moves a set to another exercise in the same workout (James, 18 Dec: a 35 kg press-station set logged under a
 * dumbbell calf raise). Recorded as an update of the set's place, so undo puts it back where it was. */
export function moveSetChange(doc: WorkoutDoc, uid: string, toKey: string, reason?: string): Change {
  const found = findSet(doc, uid);
  if (!found) throw new InputError(`No set ${uid} in workout ${doc.uid}`);
  const to = findExercise(doc, toKey);
  if (!to) throw new InputError(`No exercise ${toKey} in workout ${doc.uid}`);
  const from = exerciseKey(found.blockOrder, found.exercise.order);
  if (from === toKey) throw new InputError(`That set is already under ${toKey}`);
  const order = Math.max(0, ...to.sets.map((s) => s.order)) + 1;
  return {
    workoutUid: doc.uid, target: "set", targetKey: uid, op: "update",
    before: { exercise: from, order: found.set.order }, after: { exercise: toKey, order }, reason,
  };
}

/** Adds an exercise, with no sets yet, to a workout: into the same block, straight after `afterKey` (James, 18 Dec). */
export function addExerciseChange(doc: WorkoutDoc, afterKey: string, exercise: Partial<ExerciseDoc> & { name: string }, reason?: string): Change {
  const m = /^b(\d+)e(\d+)$/.exec(afterKey);
  const anchor = findExercise(doc, afterKey);
  if (!m || !anchor) throw new InputError(`No exercise ${afterKey} in workout ${doc.uid}`);
  const name = exercise.name.trim();
  if (!name) throw new InputError("name is required");
  const doc2: ExerciseDoc = { feedbackTags: [], ...exercise, name, order: anchor.order + 1, sets: [] };
  return {
    workoutUid: doc.uid, target: "exercise", targetKey: exerciseKey(Number(m[1]), anchor.order + 1), op: "insert",
    before: null, after: { blockOrder: Number(m[1]), exerciseOrder: anchor.order + 1, exercise: doc2 }, reason,
  };
}

export function deleteSetChange(doc: WorkoutDoc, uid: string, reason?: string): Change {
  const found = findSet(doc, uid);
  if (!found) throw new InputError(`No set ${uid} in workout ${doc.uid}`);
  return {
    workoutUid: doc.uid, target: "set", targetKey: uid, op: "delete",
    before: { blockOrder: found.blockOrder, exerciseOrder: found.exercise.order, set: found.set }, after: null, reason,
  };
}

/** Takes an exercise, with its sets, out of a workout that hasn't started (James, 18 Dec). Its block stays, so
 * the other exercises keep their keys; the block's later exercises move up one. */
export function removeExerciseChange(doc: WorkoutDoc, key: string, reason?: string): Change {
  if (doc.status !== "planned") throw new InputError("Only a planned workout that hasn't started can have exercises taken out. For a logged one, delete its sets.");
  const m = /^b(\d+)e(\d+)$/.exec(key);
  const exercise = findExercise(doc, key);
  if (!m || !exercise) throw new InputError(`No exercise ${key} in workout ${doc.uid}`);
  return {
    workoutUid: doc.uid, target: "exercise", targetKey: key, op: "delete",
    before: { blockOrder: Number(m[1]), exerciseOrder: Number(m[2]), exercise: structuredClone(exercise) }, after: null, reason,
  };
}

/** The change that undoes `c`. */
export function inverse(c: Change): Change {
  const op = c.op === "insert" ? "delete" : c.op === "delete" ? "insert" : "update";
  return { workoutUid: c.workoutUid, target: c.target, targetKey: c.targetKey, op, before: c.after, after: c.before, reason: "undo", undoes: c.seq ?? null };
}

/** Applies a change to a doc in place. Returns false when its target is gone (the app removed it since). */
export function applyChange(doc: WorkoutDoc, c: Change): boolean {
  if (c.op === "update") {
    let target: Record<string, unknown> | undefined;
    if (c.target === "workout") target = doc;
    else if (c.target === "exercise") target = findExercise(doc, c.targetKey);
    else {
      const found = findSet(doc, c.targetKey);
      const place = c.after as { exercise?: string; order?: number } | null;
      if (found && typeof place?.exercise === "string") {   // a set moved to another exercise
        const to = findExercise(doc, place.exercise);
        if (!to) return false;
        found.exercise.sets = found.exercise.sets.filter((s) => s.uid !== c.targetKey);
        found.set.order = place.order ?? Math.max(0, ...to.sets.map((s) => s.order)) + 1;
        to.sets.push(found.set);
        to.sets.sort((x, y) => x.order - y.order);
        return true;
      }
      target = found?.set;
    }
    if (!target) return false;
    Object.assign(target, c.after);
    return true;
  }
  if (c.target === "exercise") {   // taken out of a plan, or put back
    const v = (c.op === "insert" ? c.after : c.before) as { blockOrder: number; exerciseOrder: number; exercise: ExerciseDoc };
    const block = doc.blocks.find((b) => b.order === v.blockOrder);
    if (!block) return false;
    let list = [...block.exercises].sort((x, y) => x.order - y.order);
    if (c.op === "delete") {
      if (!list.some((e) => e.order === v.exerciseOrder)) return false;
      list = list.filter((e) => e.order !== v.exerciseOrder);
    } else {
      list.splice(Math.min(v.exerciseOrder - 1, list.length), 0, structuredClone(v.exercise));
    }
    list.forEach((e, i) => { e.order = i + 1; });
    block.exercises = list;
    return true;
  }
  if (c.op === "insert") {
    const a = c.after as { blockOrder: number; exerciseOrder: number; set: SetDoc };
    const exercise = findExercise(doc, exerciseKey(a.blockOrder, a.exerciseOrder));
    if (!exercise) return false;
    if (exercise.sets.some((s) => s.uid === a.set.uid)) return true;
    exercise.sets.push(structuredClone(a.set));
    exercise.sets.sort((x, y) => x.order - y.order);
    return true;
  }
  const found = findSet(doc, c.targetKey);
  if (!found) return false;
  found.exercise.sets = found.exercise.sets.filter((s) => s.uid !== c.targetKey);
  return true;
}
