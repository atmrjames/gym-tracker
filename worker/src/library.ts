// The app's library as Claude sees it: exercises, gym equipment, days planned on the calendar and a few settings.
// The app uploads them (PUT /api/library); Claude's changes to them go through the same change log as log edits,
// with before and after, applied by the app on its next sync and undoable (James, 18 Dec: Claude should be able to
// do almost anything in the app).
import { type Change, InputError, type Target } from "./model";

export type LibraryKind = "exercise" | "equipment" | "gym" | "day" | "setting";
/** Swim plans and logged swims, read and changed with their own tools (swims.ts). */
export type SwimKind = "swimPlan" | "swimLog";
export const LIBRARY_KINDS: LibraryKind[] = ["exercise", "equipment", "gym", "day", "setting"];
/** Also stored, not edited: equipment photos, small JPEGs the app sends so Claude can look at a setup (19 Dec). */
export const STORED_KINDS: string[] = [...LIBRARY_KINDS, "photo", "health", "swimPlan", "swimLog"];
/** Library changes carry this in place of a workout uid. */
export const LIBRARY = "library";
/** A library exercise's change target, apart from an exercise in a workout ("exercise"). */
export const targetFor = (kind: LibraryKind): Target => (kind === "exercise" ? "exerciseDef" : kind);
export const kindFor = (target: Target): LibraryKind | SwimKind => (target === "exerciseDef" ? "exercise" : (target as LibraryKind | SwimKind));

/** One uploaded item: an exercise or a piece of equipment by uid, a day by its date, a setting by its name. */
export interface LibraryItem {
  kind: LibraryKind | "photo" | "health" | SwimKind;
  key: string;
  doc?: Record<string, unknown>;
  deleted?: boolean;
}

const MUSCLES = ["chest", "frontDelts", "sideDelts", "rearDelts", "rotatorCuff", "lats", "upperBack", "traps", "lowerBack", "biceps",
  "triceps", "forearms", "abs", "obliques", "hipFlexors", "glutes", "quads", "hamstrings", "adductors", "abductors", "calves"];
export const DAY_PLANS = ["gym", "run", "run-z2", "run-z3", "run-all-out", "swim", "walk", "football", "golf", "other", "rest",
  "break", "injured", "sick", "holiday", "busy", "cycle-indoor", "cycle-outdoor"];

type Spec = { kind: "string" | "text" | "strings" | "muscles" | "num" | "nums" | "int" | "bool" | "enum" | "options" | "setups" | "date" | "progression" | "setting"; values?: string[]; nullable?: boolean };
const PREFERENCES = ["preferred", "occasional", "low", "avoid"];
const WEIGHT_MODES = ["stack", "total", "perSide", "bodyweight", "bodyweightPlus", "assisted"];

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
    preference: { kind: "enum", values: PREFERENCES, nullable: true },
    reviewOn: { kind: "date", nullable: true },
    category: { kind: "enum", values: ["strength", "mobility", "cardio"], nullable: true },
    nextTime: { kind: "text", nullable: true },
    progression: { kind: "progression", nullable: true },
    setup: { kind: "text", nullable: true },
    // Pain-tracked (Claude, 20 Dec): the app asks 0-10 during it and the morning after, without a Pain tag.
    painTracked: { kind: "bool" },
    // The equipment setup it's done on ("High pulley"), so its photos show with the exercise.
    setupName: { kind: "text", nullable: true },
    defaultRestS: { kind: "int", nullable: true },
    precautions: { kind: "text", nullable: true },
    notes: { kind: "text", nullable: true },
    link: { kind: "text", nullable: true },
    symbol: { kind: "text", nullable: true },
    equipmentOptions: { kind: "options" },
  },
  equipment: {
    name: { kind: "string" },
    kind: { kind: "enum", values: ["weightStack", "freeWeights", "station", "cardio", "accessory"] },
    availableKg: { kind: "nums" },
    perSide: { kind: "bool" },
    notes: { kind: "text", nullable: true },
    aliases: { kind: "strings" },
    loading: { kind: "enum", values: ["stack", "pairs", "single", "plates", "none"] },
    brand: { kind: "text", nullable: true },
    model: { kind: "text", nullable: true },
    connectivity: { kind: "text", nullable: true },
    plateKg: { kind: "nums" },
    barKg: { kind: "num", nullable: true },
    forceRatio: { kind: "num", nullable: true },
    gym: { kind: "string" },
    setups: { kind: "setups" },
  },
  gym: {
    name: { kind: "string" },
    notes: { kind: "text", nullable: true },
    latitude: { kind: "num", nullable: true },
    longitude: { kind: "num", nullable: true },
    radiusM: { kind: "num", nullable: true },
    order: { kind: "int" },
    copyEquipmentFrom: { kind: "string" },
  },
  day: { plan: { kind: "enum", values: DAY_PLANS, nullable: true }, note: { kind: "text", nullable: true } },
  setting: { value: { kind: "setting", nullable: true } },
};

/** The settings Claude may change, with what each does. */
export const SETTINGS: Record<string, string> = {
  "stretches.auto": "Add warm-up stretches for the day's muscles in front of a plan that has no warm-up of its own (true or false).",
  weeklySetTargets: "Working sets per muscle per week he aims for, e.g. {\"sideDelts\": [8, 10], \"chest\": [10, 14]}; null clears them. Shown in the app and in get_context.",
};

function check(kind: LibraryKind, field: string, v: unknown, key?: string): unknown {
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
    case "date": if (typeof v !== "string" || !/^\d{4}-\d{2}-\d{2}$/.test(v)) throw bad("a date like 2026-12-23"); return v;
    case "enum": if (!spec.values!.includes(v as string)) throw bad(`one of ${spec.values!.join(", ")}`); return v;
    case "options": {
      // [{equipment: ["Press station"], weightMode: "stack"}, {equipment: ["Dumbbell pairs", "Adjustable bench"], weightMode: "perSide"}]
      // Each way may carry its own preference and precautions (Claude, 19 Dec), e.g. dumbbells low, machine normal.
      if (!Array.isArray(v)) throw bad("a list of {equipment: [names], weightMode, preference?, precautions?}");
      return v.map((o) => {
        const x = o as { equipment?: unknown; weightMode?: unknown; preference?: unknown; precautions?: unknown };
        const e = x.equipment, m = x.weightMode;
        if (!Array.isArray(e) || e.some((s) => typeof s !== "string")) throw bad("a list of {equipment: [names], weightMode}");
        if (m !== undefined && m !== null && !WEIGHT_MODES.includes(m as string)) throw bad(`weightMode one of ${WEIGHT_MODES.join(", ")}`);
        if (x.preference !== undefined && x.preference !== null && !PREFERENCES.includes(x.preference as string)) throw bad(`preference one of ${PREFERENCES.join(", ")}`);
        if (x.precautions !== undefined && x.precautions !== null && typeof x.precautions !== "string") throw bad("precautions as text");
        const out: Record<string, unknown> = { equipment: (e as string[]).map((s) => s.trim()).filter(Boolean) };
        if (m) out.weightMode = m;
        if (x.preference) out.preference = x.preference;
        if (x.precautions) out.precautions = x.precautions;
        return out;
      });
    }
    case "progression": {
      // {weightKg, reps, next, changedOn, why} (Claude, 20 Dec)
      if (typeof v !== "object" || Array.isArray(v)) throw bad("{weightKg, reps, next, changedOn, why}");
      const o = v as Record<string, unknown>, out: Record<string, unknown> = {};
      if (o.weightKg !== undefined && o.weightKg !== null) { if (typeof o.weightKg !== "number" || o.weightKg < 0) throw bad("weightKg as a number"); out.weightKg = o.weightKg; }
      for (const k of ["reps", "next", "why"]) if (o[k] !== undefined && o[k] !== null) out[k] = String(o[k]);
      if (o.changedOn !== undefined && o.changedOn !== null) {
        if (typeof o.changedOn !== "string" || !/^\d{4}-\d{2}-\d{2}$/.test(o.changedOn)) throw bad("changedOn as a date like 2026-12-20");
        out.changedOn = o.changedOn;
      }
      const extra = Object.keys(o).filter((k) => !["weightKg", "reps", "next", "changedOn", "why"].includes(k));
      if (extra.length) throw bad("only weightKg, reps, next, changedOn and why");
      return out;
    }
    case "setting": {
      if (key === "weeklySetTargets") {
        if (typeof v !== "object" || Array.isArray(v)) throw bad('{"sideDelts": [8, 10], ...}');
        const out: Record<string, number[]> = {};
        for (const [m, r] of Object.entries(v as Record<string, unknown>)) {
          if (!MUSCLES.includes(m)) throw bad(`muscles from ${MUSCLES.join(", ")}`);
          if (!Array.isArray(r) || r.length !== 2 || r.some((n) => !Number.isInteger(n) || n < 0) || r[0] > r[1]) throw bad(`[min, max] whole numbers for ${m}`);
          out[m] = r as number[];
        }
        return out;
      }
      if (typeof v !== "boolean") throw bad("true or false");
      return v;
    }
    case "setups": {
      // [{name, accessories?: [..], settings?, availableKg?: [..], notes?}]
      if (!Array.isArray(v)) throw bad("a list of {name, accessories, settings, availableKg, notes}");
      return v.map((s) => {
        const o = s as Record<string, unknown>;
        if (typeof o.name !== "string" || !o.name.trim()) throw bad("setups that each have a name");
        const acc = Array.isArray(o.accessories) ? (o.accessories as unknown[]).filter((a) => typeof a === "string") : [];
        const kg = Array.isArray(o.availableKg) ? [...new Set((o.availableKg as unknown[]).filter((n) => typeof n === "number" && n >= 0) as number[])].sort((a, b) => a - b) : undefined;
        const out: Record<string, unknown> = { name: o.name.trim(), accessories: acc };
        if (typeof o.settings === "string" && o.settings) out.settings = o.settings;
        if (kg && kg.length) out.availableKg = kg;
        if (typeof o.notes === "string" && o.notes) out.notes = o.notes;
        return out;
      });
    }
  }
}

function pick(obj: Record<string, unknown>, keys: string[]): Record<string, unknown> {
  const out: Record<string, unknown> = {};
  for (const k of keys) out[k] = obj[k] === undefined ? null : obj[k];
  return out;
}

/** Letters only with a plural s off, as the app compares names: "Bodyweight squats" and "Bodyweight Squat" clash. */
export function clashKey(s: string): string {
  let k = s.toLowerCase().replace(/[^a-z]/g, "");
  if (k.length > 4 && k.endsWith("sses")) k = k.slice(0, -2);
  else if (k.length > 3 && k.endsWith("s") && !k.endsWith("ss")) k = k.slice(0, -1);
  return k;
}

/** Other exercises sharing a name or other name with these names (Claude, 19 Dec: an Avoid on one missed the other). */
export function clashesWith(items: LibraryItem[], names: string[], exceptKey?: string): string[] {
  const keys = new Set(names.map(clashKey).filter(Boolean));
  return items.filter((i) => i.kind === "exercise" && !i.deleted && i.key !== exceptKey)
    .filter((i) => [String(i.doc?.name ?? ""), ...((i.doc?.aliases as string[] | undefined) ?? [])].some((n) => keys.has(clashKey(n))))
    .map((i) => String(i.doc?.name));
}

/** Finds an item by its key, or an exercise or piece of equipment by name (or an exercise's other names). */
export function findItem(items: LibraryItem[], kind: LibraryKind, keyOrName: string): LibraryItem | undefined {
  const live = items.filter((i) => i.kind === kind && !i.deleted);
  const k = keyOrName.trim().toLowerCase();
  return live.find((i) => i.key.toLowerCase() === k)
    ?? live.find((i) => String(i.doc?.name ?? "").toLowerCase() === k)
    ?? live.find((i) => ((i.doc?.aliases as string[] | undefined) ?? []).some((a) => a.toLowerCase() === k));
}

/** Merges exercises into one (James, 19 Dec): the most used (or the one already called name) keeps its key; the
 * others' history moves to it in the app. Undo splits them back. */
export function mergeChange(items: LibraryItem[], into: string, from: string[], name: string | undefined, reason?: string): Change {
  const all = [into, ...from].map((n) => {
    const it = findItem(items, "exercise", n);
    if (!it) throw new InputError(`No exercise ${n}`);
    return it;
  }).filter((it, i, a) => a.findIndex((x) => x.key === it.key) === i);
  if (all.length < 2 && !name) throw new InputError("Give at least two exercises to merge, or a new name");
  const named = name ? all.find((i) => String(i.doc?.name).toLowerCase() === name.toLowerCase()) : undefined;
  const target = named ?? [...all].sort((a, b) => Number(b.doc?.uses ?? 0) - Number(a.doc?.uses ?? 0))[0];
  const others = all.filter((i) => i.key !== target.key).map((i) => String(i.doc?.name));
  const other = name ? findItem(items, "exercise", name) : undefined;
  if (other && !all.some((i) => i.key === other.key)) throw new InputError(`There's already an exercise called ${name}; include it in the merge`);
  return {
    workoutUid: LIBRARY, target: "exerciseDef", targetKey: target.key, op: "update", reason,
    before: { splitMerge: others, name: target.doc?.name ?? null },
    after: { mergeFrom: others, mergeName: name ?? target.doc?.name ?? null },
  };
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
    if (kind === "gym" && Number(existing.doc?.equipment ?? 0) > 0)
      throw new InputError(`${existing.doc?.name} still has ${existing.doc?.equipment} pieces of equipment; move or delete them first`);
    return { ...base, targetKey: existing.key, op: "delete", before: { doc: existing.doc ?? {} }, after: null };
  }

  const keys = Object.keys(fields);
  if (!keys.length) throw new InputError("Nothing to set: give at least one field");
  const after: Record<string, unknown> = {};
  for (const k of keys) after[k] = check(kind, k, fields[k], key);

  // A day or a setting is set whether or not it was there.
  if (kind === "day" || kind === "setting") {
    if (!key) throw new InputError(kind === "day" ? "key is the day, like 2026-12-19" : "key is the setting's name");
    if (existing) return { ...base, targetKey: existing.key, op: "update", before: pick(existing.doc ?? {}, keys), after };
    return { ...base, targetKey: key, op: "insert", before: null, after: { doc: after } };
  }

  // A name or other name another exercise already answers to is refused (Claude, 19 Dec).
  if (kind === "exercise" && (after.name || after.aliases)) {
    const names = [...(after.name ? [after.name as string] : []), ...((after.aliases as string[] | undefined) ?? [])];
    const clash = clashesWith(items, names, existing?.key).filter((n) => !(action === "update" && n === existing?.doc?.name));
    if (clash.length) throw new InputError(`${names.join(", ")} would clash with ${clash.join(", ")}: an Avoid on one could miss the other. Merge them (action merge), or pick another name.`);
  }

  if (action === "update") {
    if (!existing) throw new InputError(`No ${kind} ${key}. Use action create for a new one.`);
    if (after.name && findItem(items, kind, after.name as string) && findItem(items, kind, after.name as string)!.key !== existing.key)
      throw new InputError(`There's already ${kind === "exercise" ? "an exercise" : kind === "gym" ? "a gym" : "equipment"} called ${after.name}`);
    return { ...base, targetKey: existing.key, op: "update", before: pick(existing.doc ?? {}, keys), after };
  }

  if (typeof after.name !== "string") throw new InputError("A new one needs a name");
  // The same piece can be in two gyms (James, 19 Dec): equipment names need only be new in their gym.
  const clash = kind === "equipment"
    ? items.find((i) => i.kind === "equipment" && !i.deleted && String(i.doc?.name ?? "").toLowerCase() === (after.name as string).toLowerCase()
      && String(i.doc?.gym ?? "") === String(after.gym ?? i.doc?.gym ?? ""))
    : findItem(items, kind, after.name);
  if (clash) throw new InputError(`There's already ${kind === "exercise" ? "an exercise" : kind === "gym" ? "a gym" : "equipment"} called ${after.name}${kind === "equipment" ? " in that gym" : ""}`);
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
  const after = (c.after ?? {}) as Record<string, unknown>;
  if (Array.isArray(after.mergeFrom)) {
    // Until the app uploads the merged library: the others gone, their names now other names of this one.
    const names = after.mergeFrom as string[];
    for (const n of names) { const o = findItem(items, "exercise", n); if (o && o.key !== item.key) o.deleted = true; }
    const aliases = new Set([...((item.doc?.aliases as string[] | undefined) ?? []), ...names, String(item.doc?.name)]);
    const name = typeof after.mergeName === "string" ? after.mergeName : String(item.doc?.name);
    aliases.delete(name);
    item.doc = { ...item.doc, name, aliases: [...aliases] };
    return true;
  }
  if (Array.isArray(after.splitMerge)) {
    // Undone in the app; its next upload brings the split exercises back.
    item.doc = { ...item.doc, name: after.name ?? item.doc?.name };
    return true;
  }
  item.doc = { ...item.doc, ...after };
  return true;
}

export function isLibraryChange(c: Change): boolean {
  return c.workoutUid === LIBRARY;
}
