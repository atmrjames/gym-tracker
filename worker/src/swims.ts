// Swims in sections (James, 23 Dec): plans Claude writes and the sections of swims he has done, kept in the library
// table as kinds swimPlan (by uid) and swimLog (by the Health workout's id). Changes go through the same undoable
// log as library edits; the app applies them the same way (GymCore/Swim.swift).
import { LIBRARY, type LibraryItem } from "./library";
import { type Change, InputError } from "./model";

export const STROKES = ["freestyle", "backstroke", "breaststroke", "butterfly", "mixed", "kickboard"];
export const SECTION_TYPES = ["warm-up", "normal", "push", "cool-down"];
export const INTERRUPTIONS = ["traffic", "cramps", "other"];
const MAX_SECTIONS = 60, MAX_LENGTHS = 400, MAX_REST = 1800;

type Obj = Record<string, unknown>;

function whole(v: unknown, what: string, min: number, max: number): number {
  if (!Number.isInteger(v) || (v as number) < min || (v as number) > max) throw new InputError(`${what} must be a whole number from ${min} to ${max}, not ${JSON.stringify(v)}`);
  return v as number;
}
function one(v: unknown, what: string, list: string[]): string {
  if (!list.includes(v as string)) throw new InputError(`${what} must be one of ${list.join(", ")}, not ${JSON.stringify(v)}`);
  return v as string;
}
function list(v: unknown): Obj[] {
  if (!Array.isArray(v) || !v.length || v.length > MAX_SECTIONS || v.some((s) => !s || typeof s !== "object" || Array.isArray(s)))
    throw new InputError(`sections must be a list of 1 to ${MAX_SECTIONS} sections`);
  return v as Obj[];
}
function only(s: Obj, at: string, known: string[]) {
  const extra = Object.keys(s).filter((k) => !known.includes(k));
  if (extra.length) throw new InputError(`${at}: unknown field ${extra.join(", ")}. Fields: ${known.join(", ")}`);
}
const uid = () => crypto.randomUUID().toUpperCase();
const sum = (sections: Obj[]) => sections.reduce((n, s) => n + Number(s.lengths), 0);

/** A plan's sections as Claude gives them, checked, each with an id the app matches by. */
export function planSections(v: unknown): Obj[] {
  return list(v).map((s, i) => {
    const at = `section ${i + 1}`;
    only(s, at, ["type", "lengths", "stroke", "restS", "note"]);
    const out: Obj = {
      id: uid(), type: one(s.type ?? "normal", `${at} type`, SECTION_TYPES), lengths: whole(s.lengths, `${at} lengths`, 1, MAX_LENGTHS),
      stroke: one(s.stroke ?? "freestyle", `${at} stroke`, STROKES), restS: whole(s.restS ?? 0, `${at} restS`, 0, MAX_REST),
    };
    if (typeof s.note === "string" && s.note.trim()) out.note = s.note.trim();
    return out;
  });
}

/** Saves a plan for a day: a new one, or the day's plan changed (there's one a day). */
export function planChange(plans: LibraryItem[], date: string, fields: { name?: string; note?: string; poolLengthM?: number; sections: unknown }, reason?: string): Change {
  if (!/^\d{4}-\d{2}-\d{2}$/.test(date) || Number.isNaN(Date.parse(date))) throw new InputError("date is a day like 2026-12-24");
  const pool = fields.poolLengthM;
  if (pool !== undefined && (typeof pool !== "number" || pool < 10 || pool > 100)) throw new InputError("poolLengthM is the pool's length in metres, 10 to 100");
  const existing = plans.find((p) => !p.deleted && p.doc?.date === date);
  const doc: Obj = { date, name: fields.name ?? null, note: fields.note ?? null, poolLengthM: pool ?? existing?.doc?.poolLengthM ?? 25, sections: planSections(fields.sections) };
  const base = { workoutUid: LIBRARY, target: "swimPlan" as const, reason };
  if (!existing) return { ...base, targetKey: uid(), op: "insert", before: null, after: { doc } };
  const before: Obj = {};
  for (const k of Object.keys(doc)) before[k] = existing.doc?.[k] ?? null;
  return { ...base, targetKey: existing.key, op: "update", before, after: doc };
}

export function deletePlanChange(plans: LibraryItem[], date: string, reason?: string): Change {
  const existing = plans.find((p) => !p.deleted && p.doc?.date === date);
  if (!existing) throw new InputError(`No swim plan for ${date}`);
  return { workoutUid: LIBRARY, target: "swimPlan", targetKey: existing.key, op: "delete", before: { doc: existing.doc ?? {} }, after: null, reason };
}

/** A logged swim's sections as they should be. They must account for every length the Watch recorded. */
export function sectionsChange(log: LibraryItem, v: unknown, reason?: string): Change {
  const old = (log.doc?.sections as Obj[] | undefined) ?? [];
  const planned = new Set(((log.doc?.plan as { sections?: Obj[] } | undefined)?.sections ?? []).map((s) => s.id));
  const sections = list(v).map((s, i) => {
    const at = `section ${i + 1}`;
    only(s, at, ["id", "type", "lengths", "stroke", "interruptions", "note", "plannedID"]);
    const was = s.id === undefined ? undefined : old.find((o) => o.id === s.id);
    if (s.id !== undefined && !was) throw new InputError(`${at}: no section ${JSON.stringify(s.id)} in this swim`);
    // Fields left out keep what the section had.
    const m: Obj = { ...was, ...s };
    const out: Obj = { id: was?.id ?? uid(), type: one(m.type ?? "normal", `${at} type`, SECTION_TYPES), lengths: whole(m.lengths, `${at} lengths`, 0, MAX_LENGTHS) };
    if (m.stroke !== undefined && m.stroke !== null) out.stroke = one(m.stroke, `${at} stroke`, STROKES);
    const x = m.interruptions ?? [];
    if (!Array.isArray(x)) throw new InputError(`${at} interruptions must be a list from ${INTERRUPTIONS.join(", ")}`);
    out.interruptions = [...new Set(x.map((t) => one(t, `${at} interruptions`, INTERRUPTIONS)))];
    if (typeof m.note === "string" && m.note.trim()) out.note = m.note.trim();
    if (m.plannedID !== undefined && m.plannedID !== null) {
      if (!planned.has(m.plannedID)) throw new InputError(`${at}: no planned section ${JSON.stringify(m.plannedID)}`);
      out.plannedID = m.plannedID;
    }
    return out;
  });
  const total = Number(log.doc?.lengths ?? 0);
  if (sum(sections) !== total) throw new InputError(`The sections add up to ${sum(sections)} lengths, but the Watch recorded ${total}. Give every section, so they add up.`);
  return { workoutUid: LIBRARY, target: "swimLog", targetKey: log.key, op: "update", before: { sections: old }, after: { sections }, reason };
}

export function planTotals(doc: Obj): Obj {
  const s = (doc.sections as Obj[] | undefined) ?? [];
  const lengths = sum(s);
  return { lengths, distanceM: lengths * Number(doc.poolLengthM ?? 25), restS: s.slice(0, -1).reduce((n, x) => n + Number(x.restS ?? 0), 0) };
}
