// A quick check of Claude's plan CSV (the app's FormatVersion 1 plan format) so mistakes come back at once.
// The app's PlanParser does the full review on import; this mirrors its row-level rules only.

export const COLUMNS = [
  "FormatVersion", "PlanID", "WorkoutName", "WorkoutDate", "EstMinutes", "Block", "BlockType", "RoundNo", "Order",
  "Exercise", "ExerciseID", "WeightMode", "SideMode", "SetType", "SetNo", "TargetReps", "TargetWeightKg",
  "TargetDurationS", "TargetRIR", "RestS", "Cue", "Progression", "PlanNote", "SideRestS", "Gym",
];
const REQUIRED = ["FormatVersion", "PlanID", "WorkoutName", "Block", "BlockType", "RoundNo", "Order", "Exercise", "SetType", "SetNo"];
const ENUMS: Record<string, string[]> = {
  BlockType: ["single", "superset", "circuit"],
  SetType: ["warmup", "mobility", "ramp", "working"],
  WeightMode: ["stack", "total", "perSide", "bodyweight", "bodyweightPlus", "assisted"],
  SideMode: ["bilateral", "alternating", "eachSide"],
};

export function parseCSV(text: string): string[][] {
  const rows: string[][] = [];
  let row: string[] = [];
  let field = "";
  let quoted = false;
  for (let i = 0; i < text.length; i++) {
    const ch = text[i];
    if (quoted) {
      if (ch === '"' && text[i + 1] === '"') { field += '"'; i++; }
      else if (ch === '"') quoted = false;
      else field += ch;
    } else if (ch === '"') quoted = true;
    else if (ch === ",") { row.push(field); field = ""; }
    else if (ch === "\n" || ch === "\r") {
      if (ch === "\r" && text[i + 1] === "\n") i++;
      row.push(field); field = "";
      if (row.some((f) => f.trim() !== "")) rows.push(row);
      row = [];
    } else field += ch;
  }
  row.push(field);
  if (row.some((f) => f.trim() !== "")) rows.push(row);
  return rows;
}

export interface PlanCheck {
  planId?: string;
  name?: string;
  date?: string;
  rows: number;
  exercises: string[];
  errors: string[];
  warnings: string[];
  csv: string;
}

/** The exercises he has set to Avoid, with his reason, from the context pack's "## Avoided exercises" list. */
export function avoidedExercises(contextMarkdown: string | null | undefined): Map<string, string> {
  const out = new Map<string, string>();
  if (!contextMarkdown) return out;
  const lines = contextMarkdown.split("\n");
  const start = lines.findIndex((l) => l.trim() === "## Avoided exercises");
  if (start < 0) return out;
  for (const line of lines.slice(start + 1)) {
    if (line.startsWith("## ")) break;
    // "- Leg Press (review 2026-12-23): physio" — the review date isn't part of the name.
    const m = /^- (.+?)(?: \(review[^)]*\))?(?:: (.*))?$/.exec(line.trim());
    if (m) out.set(m[1].trim().toLowerCase(), (m[2] ?? "").trim());
  }
  return out;
}

/** Ways of doing an exercise he has set to Avoid while the exercise itself is fine: name (lower case) → weight modes. */
export type AvoidedWays = Map<string, Set<string>>;

export function checkPlan(input: string, knownExercises: Set<string> = new Set(), avoided: Map<string, string> = new Map(),
  avoidedWays: AvoidedWays = new Map()): PlanCheck {
  const csv = input.replace(/^\s*```[a-z]*\s*\n/i, "").replace(/\n\s*```\s*$/, "").trim();
  const errors: string[] = [];
  const warnings: string[] = [];
  const table = parseCSV(csv);
  const result: PlanCheck = { rows: 0, exercises: [], errors, warnings, csv };
  if (table.length < 2) { errors.push("No CSV rows found: give a header row and one row per set."); return result; }
  const header = table[0].map((h) => h.trim());
  const missing = REQUIRED.filter((c) => !header.includes(c));
  if (missing.length) { errors.push(`Missing required columns: ${missing.join(", ")}.`); return result; }
  const unknown = header.filter((h) => h && !COLUMNS.includes(h));
  if (unknown.length) warnings.push(`Unknown columns are ignored: ${unknown.join(", ")}.`);
  const rows = table.slice(1).map((r) => Object.fromEntries(header.map((h, i) => [h, (r[i] ?? "").trim()])));
  result.rows = rows.length;

  const same = (col: string, required: boolean) => {
    const values = [...new Set(rows.map((r) => r[col] ?? ""))];
    if (values.length > 1) errors.push(`${col} differs between rows (${values.join(" / ")}).`);
    if (required && !values[0]) errors.push(`${col} is blank.`);
    return values[0] || undefined;
  };
  if (same("FormatVersion", true) !== "1" && !errors.some((e) => e.startsWith("FormatVersion"))) errors.push("FormatVersion must be 1.");
  result.planId = same("PlanID", true);
  result.name = same("WorkoutName", true);
  result.date = same("WorkoutDate", false);
  if (result.date && !/^\d{4}-\d{2}-\d{2}$/.test(result.date)) errors.push(`WorkoutDate must look like 2026-12-14, not "${result.date}".`);
  same("Gym", false);
  const est = same("EstMinutes", false);
  if (est && !/^\d+$/.test(est)) errors.push("EstMinutes must be a whole number.");

  rows.forEach((r, i) => {
    const line = `Row ${i + 1}`;
    for (const c of ["Block", "RoundNo", "Order", "SetNo"]) if (!/^[1-9]\d*$/.test(r[c] ?? "")) errors.push(`${line}: ${c} must be a whole number of 1 or more, not "${r[c] ?? ""}".`);
    if (!r.Exercise) errors.push(`${line}: Exercise is blank.`);
    for (const [c, allowed] of Object.entries(ENUMS)) {
      const v = r[c] ?? "";
      if ((v || REQUIRED.includes(c)) && !allowed.includes(v)) errors.push(`${line}: ${c} must be one of ${allowed.join(", ")}, not "${v}".`);
    }
    const reps = r.TargetReps ?? "";
    if (reps && !/^\d+(\s*-\s*\d+)?$/.test(reps)) errors.push(`${line}: TargetReps must be a number or range like 10-12, not "${reps}".`);
    for (const c of ["TargetWeightKg", "TargetDurationS", "RestS", "SideRestS"]) {
      const v = r[c] ?? "";
      if (v && !(Number(v) >= 0)) errors.push(`${line}: ${c} must be a number of 0 or more, not "${v}".`);
    }
    const rir = r.TargetRIR ?? "";
    if (rir && !/^[0-4]$/.test(rir)) errors.push(`${line}: TargetRIR must be 0-4, not "${rir}".`);
    if (r.BlockType === "single" && (r.RoundNo !== "1" || r.Order !== "1")) errors.push(`${line}: single blocks use RoundNo 1 and Order 1.`);
  });

  result.exercises = [...new Set(rows.map((r) => r.Exercise).filter(Boolean))];
  if (knownExercises.size) {
    const known = new Set([...knownExercises].map((e) => e.toLowerCase()));
    const fresh = result.exercises.filter((e) => !known.has(e.toLowerCase()));
    if (fresh.length) warnings.push(`Not in the logged history, so check the names match the library: ${fresh.join(", ")}.`);
  }
  // He set these to Avoid in the app (an injury, a physio's advice): a plan with one isn't saved (James, 18 Dec).
  for (const e of result.exercises) {
    if (!avoided.has(e.toLowerCase())) continue;
    const why = avoided.get(e.toLowerCase());
    errors.push(`${e} is set to Avoid in the app${why ? ` (${why})` : ""}. Use an alternative for the same muscles.`);
  }
  // One way of doing it avoided (dumbbells, say), the others fine (Claude, 19 Dec).
  for (const r of rows) {
    const ways = avoidedWays.get((r.Exercise ?? "").toLowerCase());
    if (ways && r.WeightMode && ways.has(r.WeightMode) && !errors.some((e) => e.startsWith(`${r.Exercise} with WeightMode`)))
      errors.push(`${r.Exercise} with WeightMode ${r.WeightMode} is set to Avoid in the app. Use another of its equipment options.`);
  }
  if (errors.length > 20) errors.splice(20, errors.length - 20, `…and ${errors.length - 20} more.`);
  return result;
}
