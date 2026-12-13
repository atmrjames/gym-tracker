import { describe, expect, it } from "vitest";
import { APP, CLAUDE, call, rpc, tool, workout } from "./helpers";
import { EXAMPLE } from "./plan.test";

const put = (workouts: unknown[]) => call("/api/workouts", { method: "PUT", key: APP, body: { workouts } });

describe("auth", () => {
  it("refuses missing, wrong and crossed keys", async () => {
    expect((await call("/mcp", { body: {} })).status).toBe(401);
    expect((await call("/mcp", { key: "wrong", body: {} })).status).toBe(401);
    expect((await call("/mcp", { key: APP, body: {} })).status).toBe(401);
    expect((await call("/api/status", { key: CLAUDE })).status).toBe(401);
    expect((await call("/api/status", { key: APP })).status).toBe(200);
    expect((await call("/", {})).status).toBe(404);
  });
});

describe("mcp", () => {
  it("initialises and lists tools", async () => {
    const init = await rpc("initialize", { protocolVersion: "2025-06-18", capabilities: {}, clientInfo: { name: "t", version: "1" } });
    expect(init.result.protocolVersion).toBe("2025-06-18");
    expect(init.result.capabilities.tools).toBeDefined();
    const note = await call("/mcp", { key: CLAUDE, body: { jsonrpc: "2.0", method: "notifications/initialized" } });
    expect(note.status).toBe(202);
    const list = await rpc("tools/list");
    const names = list.result.tools.map((t: { name: string }) => t.name);
    expect(names).toContain("save_plan");
    expect(names).toContain("undo_change");
    for (const t of list.result.tools) expect(t.inputSchema.type).toBe("object");
    expect((await rpc("nope")).error?.code).toBe(-32601);
    expect((await call("/mcp", { key: CLAUDE, method: "GET" })).status).toBe(405);
  });
});

describe("sync and tools", () => {
  it("reads what the app uploads", async () => {
    expect((await put([workout("W1"), workout("W2", { startedAt: "2026-12-09T07:00:00+11:00", name: "Pull" })])).status).toBe(200);
    await call("/api/context", { method: "PUT", key: APP, body: { markdown: "# Gym context pack\nhello" } });
    await call("/api/activities", { method: "PUT", key: APP, body: { activities: [
      { uid: "A1", updatedAt: "x", date: "2026-12-10T18:00:00+11:00", kind: "run", name: "Outdoor Run", minutes: 31, km: 5.2, effort: 6 },
    ] } });

    expect((await tool("get_context")).data).toMatchObject({ workouts: 2, activities: 1, contextPack: "# Gym context pack\nhello" });
    const list = (await tool("list_workouts", { from: "2026-12-10" })).data;
    expect(list).toHaveLength(1);
    expect(list[0]).toMatchObject({ uid: "W1", minutes: 50, setsDone: 4 });
    const w = (await tool("get_workout", { workout_uid: "W1" })).data;
    expect(w.blocks[1].exercises[1].key).toBe("b2e2");
    const history = (await tool("exercise_history", { exercise: "machine bench press" })).data;
    expect(history.map((h: { workoutUid: string }) => h.workoutUid)).toEqual(["W1", "W2"]);
    expect(history[0].sets).toHaveLength(3);
    expect((await tool("exercise_history", { exercise: "bench" })).data).toHaveLength(2);
    expect((await tool("list_activities", { kind: "run" })).data[0]).toMatchObject({ km: 5.2 });
    expect((await tool("get_workout", { workout_uid: "nope" })).isError).toBe(true);
  });

  it("saves plans, refuses bad ones, and hands them to the app", async () => {
    const bad = await tool("save_plan", { csv: EXAMPLE.replace(",working,1,10-12", ",working,1,lots") });
    expect(bad.isError).toBe(true);
    expect(bad.text).toMatch(/TargetReps/);
    const ok = await tool("save_plan", { csv: EXAMPLE, note: "Push day" });
    expect(ok.data).toMatchObject({ saved: true, planId: "EX-1", rows: 10 });
    const pending = (await (await call("/api/plans", { key: APP })).json()) as { plans: { plan_id: string; csv: string }[] };
    expect(pending.plans.map((p) => p.plan_id)).toEqual(["EX-1"]);
    expect(pending.plans[0].csv).toBe(EXAMPLE);
    await call("/api/plans/EX-1", { key: APP, body: { status: "imported" } });
    expect((await tool("list_plans")).data[0]).toMatchObject({ plan_id: "EX-1", status: "imported" });
    expect((await (await call("/api/plans", { key: APP })).json() as { plans: unknown[] }).plans).toEqual([]);
  });

  it("edits the log, keeps the edit across a crossing upload, and undoes it", async () => {
    await put([workout("W1")]);
    const e = await tool("edit_set", { workout_uid: "W1", set_uid: "W1-S3", fields: { reps: 10 }, reason: "miscounted" });
    expect(e.data).toMatchObject({ saved: true, before: { reps: 9 }, after: { reps: 10 } });
    await tool("add_set", { workout_uid: "W1", exercise_key: "b1e1", fields: { reps: 8, weightKg: 155 }, reason: "forgot to log" });

    // The app uploads its own (older) copy before it has pulled the edits: they survive.
    await put([workout("W1", { notes: "felt good" })]);
    let w = (await tool("get_workout", { workout_uid: "W1" })).data;
    expect(w.notes).toBe("felt good");
    expect(w.blocks[0].exercises[0].sets.map((s: { reps: number }) => s.reps)).toEqual([6, 10, 10, 8]);

    // The app pulls, applies and acknowledges; later uploads are then taken as they are.
    const { changes } = (await (await call("/api/changes", { key: APP })).json()) as { changes: { seq: number; op: string }[] };
    expect(changes.map((c) => c.op)).toEqual(["update", "insert"]);
    await call("/api/changes/ack", { key: APP, body: { upTo: changes.at(-1)!.seq } });
    expect((await (await call("/api/changes", { key: APP })).json() as { changes: unknown[] }).changes).toEqual([]);

    const undo = await tool("undo_change", { change: changes[0].seq });
    expect(undo.data.after).toEqual({ reps: 9 });
    w = (await tool("get_workout", { workout_uid: "W1" })).data;
    expect(w.blocks[0].exercises[0].sets[2].reps).toBe(9);
    const log = (await tool("list_changes", { workout_uid: "W1" })).data;
    expect(log.map((c: { op: string; appliedInApp: boolean }) => [c.op, c.appliedInApp])).toEqual([["update", false], ["insert", true], ["update", true]]);
  });

  it("deletes and restores a workout", async () => {
    await put([workout("W9")]);
    const d = await tool("delete_workout", { workout_uid: "W9", reason: "duplicate" });
    expect((await tool("list_workouts")).data.map((w: { uid: string }) => w.uid)).not.toContain("W9");
    expect((await tool("exercise_history", { exercise: "Lat Pulldown" })).data.map((h: { workoutUid: string }) => h.workoutUid)).not.toContain("W9");
    expect(((await (await call("/api/workouts/W9", { key: APP })).json()) as { deleted: boolean }).deleted).toBe(true);
    expect((await call("/api/workouts/nope", { key: APP })).status).toBe(404);
    await tool("undo_change", { change: d.data.change });
    expect((await tool("list_workouts")).data.map((w: { uid: string }) => w.uid)).toContain("W9");
  });

  it("rejects malformed uploads", async () => {
    expect((await put([{ uid: "X" }])).status).toBe(400);
    expect((await call("/api/workouts", { method: "PUT", key: APP, body: { workouts: Array(101).fill(workout()) } })).status).toBe(400);
  });
});
