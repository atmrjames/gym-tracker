// The app's library as Claude sees it: exercises, gym equipment, days planned on the calendar and a few settings.
// The app uploads them (PUT /api/library); Claude's changes to them go through the same change log as log edits,
// with before and after, applied by the app on its next sync and undoable (James, 18 Dec: Claude should be able to
// do almost anything in the app).
import { type Change, InputError, type Target } from "./model";

export type LibraryKind = "exercise" | "equipment" | "day" | "setting";
export const LIBRARY_KINDS: LibraryKind[] = ["exercise", "equipment", "day", "setting"];
/** Library changes carry this in place of a workout uid. */
export const LIBRARY = "library";
/** A library exercise's change target, apart from an exercise in a workout ("exercise"). */
export const targetFor = (kind: LibraryKind): Target => (kind === "exercise" ? "exerciseDef" : kind);
export const kindFor = (target: Target): LibraryKind => (target === "exerciseDef" ? "exercise" : (target as LibraryKind));

/** One uploaded item: an exercise or a piece of equipment by uid, a day by its date, a setting by its name. */
export interface LibraryItem {
  kind: LibraryKind;
  key: string;
  doc?: Record<string, unknown>;
  deleted?: boolean;
}

const MUSCLES = ["chest", "frontDelts", "sideDelts", "rearDelts", "rotatorCuff", "lats", "upperBack", "traps", "lowerBack", "biceps",
  "triceps", "forearms", "abs", "obliques", "hipFlexors", "glutes", "quads", "hamstrings", "adductors", "abductors", "calves"];
export const DAY_PLANS = ["gym", "run", "run-z2", "run-z3", "run-all-out", "swim", "walk", "football", "golf", "other", "rest",
  "break", "injured", "sick", "holiday", "busy", "cycle-indoor", "cycle-outdoor"];

type Spec = { kind: "string" | "text" | "strings" | "muscles" | "num" | "nums" | "int" | "bool" | "enum"; values?: string[]; nullable?: boolean };

/** What Claude may set on each kind. Read-only fields the app uploads (uses, muscle group) aren't here. */
export const FIELDS: Record<LibraryKind, Record<string, Spec>> = {
  exercise: {
    name: { kind: "string" },
    aliases: { kind: "strings" },
    equipmentNames: { kind: "strings" },
    measurement: { kind: "enum", values: ["repsWeight", "repsOnly", "duration", "durationDistance"] },
    weightMode: { kind: "enum", values: ["stack", "total", "perSide", "bodyweight", "bodyweightPlus", "assisted"], nullable: true },
    sideMode: { kind: "enum", values: ["bilateral", "alternating", "eachSide"], nullable: true },
    primaryMuscles: { kind: "muscles" },
    secondaryMuscles: { kind: "muscles" },
    tertiaryMuscles: { kind: "muscles" },
    preference: { kind: "enum", values: ["preferred", "occasional", "low", "avoid"], nullable: true },
    defaultRestS: { kind: "int", nullable: true },
    precautions: { kind: "text", nullable: true },
    notes: { kind: "text", nullable: true },
    link: { kind: "text", nullable: true },
    symbol: { kind: "text", nullable: true },
  },
  equipment: {
    name: { kind: "string" },
    kind: { kind: "enum", values: ["weightStack", "freeWeights", "station", "cardio", "accessory"] },
    availableKg: { kind: "nums" },
    perSide: { kind: "bool" },
    notes: { kind: "text", nullable: true },
  },
  day: { plan: { kind: "enum", values: DAY_PLANS } },
  setting: { value: { kind: "bool" } },
};

/** The settings Claude may change, with what each does. */
export const SETTINGS: Record<string, string> = {
  "stretches.auto": "Add warm-up stretches for the day's muscles in front of a plan that has no warm-up of its own.",
};

function check(kind: LibraryKind, field: string, v: unknown): unknown {
  const spec = FIELDS[kind][field];
  if (!spec) throw new InputError(`${field} can't be set on ${kind === "exercise" ? "an" : "a"} ${kind}. Settable: ${Object.keys(FIELDS[kind]).join(", ")}`);
  if (v === null || (v === "" && spec.nullable)) {
    if (!spec.nullable) throw new InputError(`${field} can't be blank`);
    return null;
  }
  const bad = (what: string) => new InputError(`${field} must be ${what}, not ${JSON.stringify(v)}`);
  switch (spec.kind) {
    case "string": if (typeof v !== "string" || !v.trim()) throw bad("non-empty text"); return v.trim();
    case "text": if (typeof v !== "string") throw bad("text"); return v;
    case "strings":
      if (!Array.isArray(v) || v.some((s) => typeof s !== "string")) throw bad("a list of text");
      return (v as string[]).map((s) => s.trim()).filter(Boolean);
    case "muscles":
      if (!Array.isArray(v) || v.some((s) => !MUSCLES.includes(s as string))) throw bad(`a list from ${MUSCLES.join(", ")}`);
      return v;
    case "num": if (typeof v !== "number" || v < 0) throw bad("a number of 0 or more"); return v;
    case "nums":
      if (!Array.isArray(v) || v.some((n) => typeof n !== "number" || n < 0)) throw bad("a list of numbers of 0 or more");
      return [...new Set(v as number[])].sort((a, b) => a - b);
    case "int": if (!Number.isInteger(v) || (v as number) < 0) throw bad("a whole number of 0 or more"); return v;
    case "bool": if (typeof v !== "boolean") throw bad("true or false"); return v;
    case "enum": if (!spec.values!.includes(v as string)) throw bad(`one of ${spec.values!.join(", ")}`); return v;
  }
}

function pick(obj: Record<string, unknown>, keys: string[]): Record<string, unknown> {
  const out: Record<string, unknown> = {};
  for (const k of keys) out[k] = obj[k] === undefined ? null : obj[k];
  return out;
}

/** Finds an item by its key, or an exercise or piece of equipment by name (or an exercise's other names). */
export function findItem(items: LibraryItem[], kind: LibraryKind, keyOrName: string): LibraryItem | undefined {
  const live = items.filter((i) => i.kind === kind && !i.deleted);
  const k = keyOrName.trim().toLowerCase();
  return live.find((i) => i.key.toLowerCase() === k)
    ?? live.find((i) => String(i.doc?.name ?? "").toLowerCase() === k)
    ?? live.find((i) => ((i.doc?.aliases as string[] | undefined) ?? []).some((a) => a.toLowerCase() === k));
}

/** Builds a change to the library: create, update or delete one item. */
export function libraryChange(items: LibraryItem[], kind: LibraryKind, action: "create" | "update" | "delete",
  key: string | undefined, fields: Record<string, unknown>, newKey: string, reason?: string): Change {
  const base = { workoutUid: LIBRARY, target: targetFor(kind), reason };
  if (kind === "setting" && key && !SETTINGS[key]) throw new InputError(`No setting ${key}. Settings: ${Object.keys(SETTINGS).join(", ")}`);
  if (kind === "day" && key && !/^\d{4}-\d{2}-\d{2}$/.test(key)) throw new InputError("key for a day is its date, like 2026-12-19");
  const existing = key ? findItem(items, kind, key) : undefined;

  if (action === "delete") {
    if (kind === "setting") throw new InputError("A setting can't be deleted; set its value instead");
    if (!existing) throw new InputError(`No ${kind} ${key}`);
    if (kind === "exercise" && Number(existing.doc?.uses ?? 0) > 0)
      throw new InputError(`${existing.doc?.name} is in ${existing.doc?.uses} logged or planned workouts, so it can't be deleted. Set its preference to avoid instead.`);
    return { ...base, targetKey: existing.key, op: "delete", before: { doc: existing.doc ?? {} }, after: null };
  }

  const keys = Object.keys(fields);
  if (!keys.length) throw new InputError("Nothing to set: give at least one field");
  const after: Record<string, unknown> = {};
  for (const k of keys) after[k] = check(kind, k, fields[k]);

  // A day or a setting is set whether or not it was there.
  if (kind === "day" || kind === "setting") {
    if (!key) throw new InputError(kind === "day" ? "key is the day, like 2026-12-19" : "key is the setting's name");
    if (existing) return { ...base, targetKey: existing.key, op: "update", before: pick(existing.doc ?? {}, keys), after };
    return { ...base, targetKey: key, op: "insert", before: null, after: { doc: after } };
  }

  if (action === "update") {
    if (!existing) throw new InputError(`No ${kind} ${key}. Use action create for a new one.`);
    if (after.name && findItem(items, kind, after.name as string) && findItem(items, kind, after.name as string)!.key !== existing.key)
      throw new InputError(`There's already ${kind === "exercise" ? "an exercise" : "equipment"} called ${after.name}`);
    return { ...base, targetKey: existing.key, op: "update", before: pick(existing.doc ?? {}, keys), after };
  }

  if (typeof after.name !== "string") throw new InputError("A new one needs a name");
  if (findItem(items, kind, after.name)) throw new InputError(`There's already ${kind === "exercise" ? "an exercise" : "equipment"} called ${after.name}`);
  if (kind === "equipment" && !after.kind) throw new InputError("New equipment needs a kind");
  return { ...base, targetKey: newKey, op: "insert", before: null, after: { doc: after } };
}

/** Applies a library change to the uploaded items in place. Returns false when its target is gone. */
export function applyLibraryChange(items: LibraryItem[], c: Change): boolean {
  const kind = kindFor(c.target);
  const item = items.find((i) => i.kind === kind && i.key === c.targetKey);
  if (c.op === "insert") {
    const doc = structuredClone((c.after as { doc: Record<string, unknown> }).doc);
    if (item) { item.doc = { ...item.doc, ...doc }; item.deleted = false; } else items.push({ kind, key: c.targetKey, doc });
    return true;
  }
  if (!item || item.deleted) return false;
  if (c.op === "delete") { item.deleted = true; return true; }
  item.doc = { ...item.doc, ...c.after };
  return true;
}

export function isLibraryChange(c: Change): boolean {
  return c.workoutUid === LIBRARY;
}
