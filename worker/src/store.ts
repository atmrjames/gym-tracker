// D1 reads and writes. Every statement binds values; nothing is spliced into SQL.
import { applyChange } from "./edits";
import { applyLibraryChange, isLibraryChange, LIBRARY, type LibraryItem, type LibraryKind, type SwimKind } from "./library";
import type { ActivityDoc, Change, WorkoutDoc } from "./model";

export interface Env {
  DB: D1Database;
  CLAUDE_KEY: string;
  APP_KEY: string;
}

const now = () => new Date().toISOString();

function setRows(db: D1Database, doc: WorkoutDoc): D1PreparedStatement[] {
  const out = [db.prepare("DELETE FROM sets WHERE workout_uid = ?").bind(doc.uid)];
  if (doc.deleted) return out;
  const day = (doc.startedAt ?? doc.plannedFor ?? "").slice(0, 10) || null;
  const insert = db.prepare(
    `INSERT OR REPLACE INTO sets (uid, workout_uid, day, exercise, block_order, exercise_order, set_order, round_no, kind, status,
       reps, weight_kg, reps_right, weight_kg_right, duration_s, distance_m, rpe) VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)`,
  );
  for (const b of doc.blocks)
    for (const e of b.exercises)
      for (const s of e.sets)
        out.push(insert.bind(
          s.uid, doc.uid, day, e.name, b.order, e.order, s.order, s.roundNo ?? 1, s.kind ?? null, s.status ?? null,
          s.reps ?? null, s.weightKg ?? null, s.repsRight ?? null, s.weightKgRight ?? null, s.durationS ?? null,
          s.distanceM ?? null, e.effortRPE ?? null,
        ));
  return out;
}

function workoutRow(db: D1Database, doc: WorkoutDoc): D1PreparedStatement {
  return db.prepare(
    `INSERT INTO workouts (uid, name, status, source, started_at, ended_at, planned_for, session_rpe, doc, updated_at, deleted)
     VALUES (?,?,?,?,?,?,?,?,?,?,?)
     ON CONFLICT(uid) DO UPDATE SET name=excluded.name, status=excluded.status, source=excluded.source,
       started_at=excluded.started_at, ended_at=excluded.ended_at, planned_for=excluded.planned_for,
       session_rpe=excluded.session_rpe, doc=excluded.doc, updated_at=excluded.updated_at, deleted=excluded.deleted`,
  ).bind(
    doc.uid, doc.name ?? "", doc.status ?? null, doc.source ?? null, doc.startedAt ?? null, doc.endedAt ?? null,
    doc.plannedFor ?? null, doc.sessionRPE ?? null, JSON.stringify(doc), doc.updatedAt, doc.deleted ? 1 : 0,
  );
}

export async function getWorkout(env: Env, uid: string): Promise<WorkoutDoc | null> {
  const row = await env.DB.prepare("SELECT doc FROM workouts WHERE uid = ?").bind(uid).first<{ doc: string }>();
  return row ? (JSON.parse(row.doc) as WorkoutDoc) : null;
}

export function rowToChange(r: Record<string, unknown>): Change {
  return {
    seq: r.seq as number, workoutUid: r.workout_uid as string, target: r.target as Change["target"],
    targetKey: r.target_key as string, op: r.op as Change["op"],
    before: r.before ? JSON.parse(r.before as string) : null, after: r.after ? JSON.parse(r.after as string) : null,
    reason: (r.reason as string) ?? null, undoes: (r.undoes as number) ?? null,
  };
}

/** The app's upload. The app owns the log, but edits Claude made that the app hasn't applied yet are laid back
 * on top, so an upload that crosses an edit doesn't lose it. */
export async function putWorkouts(env: Env, docs: WorkoutDoc[]): Promise<{ saved: number; pendingChanges: number }> {
  const pending = docs.length
    ? (await env.DB.prepare(
        `SELECT * FROM changes WHERE acked = 0 AND workout_uid IN (SELECT value FROM json_each(?)) ORDER BY seq`,
      ).bind(JSON.stringify(docs.map((d) => d.uid))).all()).results.map(rowToChange)
    : [];
  const statements: D1PreparedStatement[] = [];
  for (const doc of docs) {
    for (const c of pending) if (c.workoutUid === doc.uid && !doc.deleted) applyChange(doc, c);
    statements.push(workoutRow(env.DB, doc), ...setRows(env.DB, doc));
  }
  if (statements.length) await env.DB.batch(statements);
  return { saved: docs.length, pendingChanges: pending.length };
}

/** Saves Claude's edit: the new doc and the change record, in one batch. Returns the change's seq. */
export async function saveEdit(env: Env, doc: WorkoutDoc, change: Change): Promise<number> {
  applyChange(doc, change);
  doc.updatedAt = now();
  const results = await env.DB.batch([
    env.DB.prepare(
      `INSERT INTO changes (created_at, workout_uid, target, target_key, op, before, after, reason, undoes) VALUES (?,?,?,?,?,?,?,?,?) RETURNING seq`,
    ).bind(now(), change.workoutUid, change.target, change.targetKey, change.op,
      change.before ? JSON.stringify(change.before) : null, change.after ? JSON.stringify(change.after) : null,
      change.reason ?? null, change.undoes ?? null),
    workoutRow(env.DB, doc),
    ...setRows(env.DB, doc),
  ]);
  return (results[0].results[0] as { seq: number }).seq;
}

export async function getChange(env: Env, seq: number): Promise<Change | null> {
  const r = await env.DB.prepare("SELECT * FROM changes WHERE seq = ?").bind(seq).first();
  return r ? rowToChange(r) : null;
}

export async function listChanges(env: Env, opts: { afterSeq?: number; unackedOnly?: boolean; workoutUid?: string; limit?: number; oldApp?: boolean; swims?: boolean }) {
  const where: string[] = ["seq > ?"];
  const binds: unknown[] = [opts.afterSeq ?? 0];
  // An app from before library changes can't read them, and would skip an exercise taken out: they wait for it.
  if (opts.oldApp) where.push("target IN ('workout', 'exercise', 'set') AND NOT (target = 'exercise' AND op != 'update')");
  // Swim changes wait for an app that knows them, as it would skip and confirm them otherwise.
  if (opts.unackedOnly && !opts.swims) where.push("target NOT IN ('swimPlan', 'swimLog')");
  if (opts.unackedOnly) where.push("acked = 0");
  if (opts.workoutUid) { where.push("workout_uid = ?"); binds.push(opts.workoutUid); }
  binds.push(Math.min(opts.limit ?? 200, 500));
  const { results } = await env.DB.prepare(`SELECT * FROM changes WHERE ${where.join(" AND ")} ORDER BY seq LIMIT ?`).bind(...binds).all();
  return results.map((r) => ({ ...rowToChange(r), createdAt: r.created_at as string, acked: r.acked === 1 }));
}

export async function ackChanges(env: Env, upTo: number): Promise<number> {
  const r = await env.DB.prepare("UPDATE changes SET acked = 1 WHERE seq <= ? AND acked = 0").bind(upTo).run();
  return r.meta.changes ?? 0;
}

export async function putActivities(env: Env, docs: ActivityDoc[]): Promise<number> {
  if (!docs.length) return 0;
  await env.DB.batch(docs.map((a) => env.DB.prepare(
    `INSERT INTO activities (uid, kind, name, date, minutes, km, effort, doc, updated_at, deleted) VALUES (?,?,?,?,?,?,?,?,?,?)
     ON CONFLICT(uid) DO UPDATE SET kind=excluded.kind, name=excluded.name, date=excluded.date, minutes=excluded.minutes,
       km=excluded.km, effort=excluded.effort, doc=excluded.doc, updated_at=excluded.updated_at, deleted=excluded.deleted`,
  ).bind(a.uid, a.kind ?? null, a.name ?? null, a.date ?? null, a.minutes ?? null, a.km ?? null, a.effort ?? null,
    JSON.stringify(a), a.updatedAt, a.deleted ? 1 : 0)));
  return docs.length;
}

export async function putContext(env: Env, markdown: string): Promise<void> {
  await env.DB.prepare(
    "INSERT INTO context (id, markdown, updated_at) VALUES (1, ?, ?) ON CONFLICT(id) DO UPDATE SET markdown=excluded.markdown, updated_at=excluded.updated_at",
  ).bind(markdown, now()).run();
}

export async function getContext(env: Env): Promise<{ markdown: string; updated_at: string } | null> {
  return env.DB.prepare("SELECT markdown, updated_at FROM context WHERE id = 1").first();
}

export async function knownExercises(env: Env): Promise<Set<string>> {
  const { results } = await env.DB.prepare("SELECT DISTINCT exercise FROM sets").all<{ exercise: string }>();
  return new Set(results.map((r) => r.exercise));
}

export async function savePlan(env: Env, p: { planId: string; name?: string; date?: string; csv: string; note?: string }) {
  await env.DB.prepare(
    `INSERT INTO plans (plan_id, name, workout_date, csv, status, note, created_at, updated_at) VALUES (?,?,?,?, 'pending', ?, ?, ?)
     ON CONFLICT(plan_id) DO UPDATE SET name=excluded.name, workout_date=excluded.workout_date, csv=excluded.csv,
       status='pending', note=excluded.note, updated_at=excluded.updated_at`,
  ).bind(p.planId, p.name ?? null, p.date ?? null, p.csv, p.note ?? null, now(), now()).run();
}

export async function listPlans(env: Env, status?: string) {
  const sql = status
    ? "SELECT plan_id, name, workout_date, status, note, created_at, updated_at, csv FROM plans WHERE status = ? ORDER BY workout_date, created_at"
    : "SELECT plan_id, name, workout_date, status, note, created_at, updated_at, csv FROM plans WHERE status != 'deleted' ORDER BY workout_date DESC, created_at DESC LIMIT 50";
  const stmt = env.DB.prepare(sql);
  return (await (status ? stmt.bind(status) : stmt).all()).results;
}

export async function setPlanStatus(env: Env, planId: string, status: string): Promise<boolean> {
  const r = await env.DB.prepare("UPDATE plans SET status = ?, updated_at = ? WHERE plan_id = ?").bind(status, now(), planId).run();
  return (r.meta.changes ?? 0) > 0;
}

// MARK: The library (exercises, equipment, planned days, settings)

function libraryRow(db: D1Database, item: LibraryItem): D1PreparedStatement {
  return db.prepare(
    `INSERT INTO library (kind, key, doc, deleted, updated_at) VALUES (?,?,?,?,?)
     ON CONFLICT(kind, key) DO UPDATE SET doc=excluded.doc, deleted=excluded.deleted, updated_at=excluded.updated_at`,
  ).bind(item.kind, item.key, JSON.stringify(item.doc ?? {}), item.deleted ? 1 : 0, now());
}

export async function getLibrary(env: Env, kind?: LibraryKind | SwimKind | "photo" | "health"): Promise<LibraryItem[]> {
  const stmt = kind
    ? env.DB.prepare("SELECT kind, key, doc, deleted FROM library WHERE kind = ?").bind(kind)
    : env.DB.prepare("SELECT kind, key, doc, deleted FROM library");
  const { results } = await stmt.all<{ kind: LibraryKind; key: string; doc: string; deleted: number }>();
  return results.map((r) => ({ kind: r.kind, key: r.key, doc: JSON.parse(r.doc), deleted: r.deleted === 1 }));
}

/** The app's upload, with Claude's changes it hasn't applied yet laid back on top, as for workouts. */
export async function putLibrary(env: Env, items: LibraryItem[]): Promise<{ saved: number }> {
  const pending = (await env.DB.prepare("SELECT * FROM changes WHERE acked = 0 AND workout_uid = ? ORDER BY seq").bind(LIBRARY).all())
    .results.map(rowToChange);
  for (const c of pending) {
    const touched = items.filter((i) => i.key === c.targetKey);
    if (touched.length) applyLibraryChange(items, c);
  }
  const statements = items.map((i) => libraryRow(env.DB, i));
  for (let i = 0; i < statements.length; i += 100) await env.DB.batch(statements.slice(i, i + 100));
  return { saved: items.length };
}

/** Saves Claude's change to the library: the item as changed and the change record, in one batch. */
export async function saveLibraryEdit(env: Env, items: LibraryItem[], change: Change): Promise<number> {
  if (!isLibraryChange(change)) throw new Error("not a library change");
  applyLibraryChange(items, change);
  const item = items.find((i) => i.key === change.targetKey)!;
  const results = await env.DB.batch([
    env.DB.prepare(
      `INSERT INTO changes (created_at, workout_uid, target, target_key, op, before, after, reason, undoes) VALUES (?,?,?,?,?,?,?,?,?) RETURNING seq`,
    ).bind(now(), change.workoutUid, change.target, change.targetKey, change.op,
      change.before ? JSON.stringify(change.before) : null, change.after ? JSON.stringify(change.after) : null,
      change.reason ?? null, change.undoes ?? null),
    libraryRow(env.DB, item),
  ]);
  return (results[0].results[0] as { seq: number }).seq;
}

// Server-only rows in the library table, never sent by the app: "meta" (when the app last synced) and "review"
// (finished workouts Claude has reviewed). Claude, 20 Dec: show the sync time everywhere; a flag for new workouts.
export async function touchApp(env: Env): Promise<void> {
  await env.DB.prepare(
    `INSERT INTO library (kind, key, doc, deleted, updated_at) VALUES ('meta', 'app', '{}', 0, ?)
     ON CONFLICT(kind, key) DO UPDATE SET updated_at=excluded.updated_at`,
  ).bind(now()).run();
}

export interface SyncInfo { appLastSync: string | null; contextUpdatedAt: string | null; unreviewedWorkouts: number }

/** Completed app workouts ended in the last 14 days with no review: the post-workout review's queue. */
const UNREVIEWED = `status = 'completed' AND deleted = 0 AND source = 'app' AND ended_at >= ?
  AND uid NOT IN (SELECT key FROM library WHERE kind = 'review')`;
const since = () => new Date(Date.now() - 14 * 86400_000).toISOString();

export async function syncInfo(env: Env): Promise<SyncInfo> {
  const row = await env.DB.prepare(
    `SELECT (SELECT updated_at FROM library WHERE kind = 'meta' AND key = 'app') AS appLastSync,
            (SELECT updated_at FROM context WHERE id = 1) AS contextUpdatedAt,
            (SELECT COUNT(*) FROM workouts WHERE ${UNREVIEWED}) AS unreviewedWorkouts`,
  ).bind(since()).first<SyncInfo>();
  return row ?? { appLastSync: null, contextUpdatedAt: null, unreviewedWorkouts: 0 };
}

export async function unreviewedUids(env: Env): Promise<Set<string>> {
  const { results } = await env.DB.prepare(`SELECT uid FROM workouts WHERE ${UNREVIEWED}`).bind(since()).all<{ uid: string }>();
  return new Set(results.map((r) => r.uid));
}

export async function markReviewed(env: Env, uid: string, note?: string): Promise<void> {
  await env.DB.prepare(
    `INSERT INTO library (kind, key, doc, deleted, updated_at) VALUES ('review', ?, ?, 0, ?)
     ON CONFLICT(kind, key) DO UPDATE SET doc=excluded.doc, updated_at=excluded.updated_at`,
  ).bind(uid, JSON.stringify({ note: note ?? null }), now()).run();
}
