// The JSON the app uploads. Field names follow the app's SwiftData model (GymStore/Models.swift).

export interface SetDoc {
  uid: string;
  order: number;
  roundNo?: number;
  kind?: string; // warmup | mobility | ramp | working
  status?: string; // planned | completed | skipped
  targetRepsMin?: number | null;
  targetRepsMax?: number | null;
  targetWeightKg?: number | null;
  targetDurationS?: number | null;
  targetRIR?: number | null;
  restS?: number | null;
  reps?: number | null;
  weightKg?: number | null;
  repsRight?: number | null;
  weightKgRight?: number | null;
  durationS?: number | null;
  distanceM?: number | null;
  note?: string | null;
  loggedAt?: string | null;
  avgHR?: number | null;
  maxHR?: number | null;
  [extra: string]: unknown;
}

export interface ExerciseDoc {
  order: number;
  name: string;
  effortRPE?: number | null;
  effortRPERight?: number | null;
  notes?: string | null;
  feedbackTags?: string[];
  sets: SetDoc[];
  [extra: string]: unknown;
}

export interface BlockDoc {
  order: number;
  kind?: string;
  rounds?: number;
  label?: string | null;
  exercises: ExerciseDoc[];
  [extra: string]: unknown;
}

export interface WorkoutDoc {
  uid: string;
  updatedAt: string;
  deleted?: boolean;
  name: string;
  status?: string;
  source?: string;
  plannedFor?: string | null;
  startedAt?: string | null;
  endedAt?: string | null;
  sessionRPE?: number | null;
  notes?: string | null;
  blocks: BlockDoc[];
  [extra: string]: unknown;
}

export interface ActivityDoc {
  uid: string;
  updatedAt: string;
  deleted?: boolean;
  date: string;
  kind: string;
  name?: string;
  minutes?: number;
  km?: number;
  effort?: number | null;
  [extra: string]: unknown;
}

export type Target = "workout" | "exercise" | "set" | "exerciseDef" | "equipment" | "gym" | "day" | "setting" | "swimPlan" | "swimLog";
export type Op = "update" | "insert" | "delete";

/** One edit to a logged workout. `before` and `after` hold only the fields that changed (or the whole set for
 * insert/delete), so the app can apply it and undo it. */
export interface Change {
  seq?: number;
  workoutUid: string;
  target: Target;
  /** workout: its uid; exercise: "b<block order>e<exercise order>"; set: its uid. */
  targetKey: string;
  op: Op;
  before: Record<string, unknown> | null;
  after: Record<string, unknown> | null;
  reason?: string | null;
  undoes?: number | null;
}

export class InputError extends Error {}

export function checkWorkout(w: unknown): WorkoutDoc {
  const d = w as WorkoutDoc;
  if (!d || typeof d !== "object") throw new InputError("workout must be an object");
  if (typeof d.uid !== "string" || !d.uid) throw new InputError("workout.uid is required");
  if (typeof d.updatedAt !== "string") throw new InputError(`workout ${d.uid}: updatedAt is required`);
  if (!d.deleted) {
    if (!Array.isArray(d.blocks)) throw new InputError(`workout ${d.uid}: blocks must be an array`);
    for (const b of d.blocks) {
      if (!Array.isArray(b.exercises)) throw new InputError(`workout ${d.uid}: block exercises must be an array`);
      for (const e of b.exercises) {
        if (typeof e.name !== "string") throw new InputError(`workout ${d.uid}: exercise name is required`);
        if (!Array.isArray(e.sets)) throw new InputError(`workout ${d.uid}: exercise sets must be an array`);
        for (const s of e.sets) if (typeof s.uid !== "string") throw new InputError(`workout ${d.uid}: set uid is required`);
      }
    }
  }
  return d;
}

export function checkActivity(a: unknown): ActivityDoc {
  const d = a as ActivityDoc;
  if (!d || typeof d !== "object") throw new InputError("activity must be an object");
  if (typeof d.uid !== "string" || !d.uid) throw new InputError("activity.uid is required");
  if (typeof d.updatedAt !== "string") throw new InputError(`activity ${d.uid}: updatedAt is required`);
  if (!d.deleted && (typeof d.date !== "string" || typeof d.kind !== "string"))
    throw new InputError(`activity ${d.uid}: date and kind are required`);
  return d;
}
