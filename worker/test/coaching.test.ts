import { describe, expect, it } from "vitest";
import { syncLine } from "../src/index";
import { APP, call, rpc, tool, workout } from "./helpers";
import { EXAMPLE } from "./plan.test";

// Claude's 20 Dec requests: dry run, sync time everywhere, a review queue, progression / next time / setup, set targets.
describe("coaching", () => {
  it("says when the app last synced and what awaits review", () => {
    const at = Date.parse("2026-12-20T09:00:00Z");
    expect(syncLine({ appLastSync: "2026-12-20T08:48:00Z", contextUpdatedAt: null, unreviewedWorkouts: 0 }, at))
      .toBe("App last synced 2026-12-20 08:48 UTC (12 min ago). 0 finished workouts awaiting review.");
    expect(syncLine({ appLastSync: null, contextUpdatedAt: null, unreviewedWorkouts: 2 }, at)).toMatch(/never.*2 finished workouts/);
  });

  it("checks a plan without saving it", async () => {
    const dry = (await tool("save_plan", { csv: EXAMPLE, dry_run: true })).data;
    expect(dry).toMatchObject({ saved: false, dryRun: true, ok: true });
    expect((await tool("list_plans")).data).toHaveLength(0);
    const bad = (await tool("save_plan", { csv: EXAMPLE.replace(",working,1,10-12", ",working,1,lots"), dry_run: true })).data;
    expect(bad.ok).toBe(false);
    expect(bad.errors.join(" ")).toMatch(/TargetReps/);
  });

  it("adds the sync line to every answer and queues finished workouts for review", async () => {
    const recent = new Date(Date.now() - 3600_000).toISOString();
    await call("/api/workouts", { method: "PUT", key: APP, body: { workouts: [workout("W9", { endedAt: recent, startedAt: recent })] } });
    await call("/api/plans", { key: APP });
    const r = await rpc("tools/call", { name: "list_workouts", arguments: { unreviewed: true } });
    expect(r.result.content[1].text).toMatch(/App last synced .* min ago.*1 finished workout/);
    expect(JSON.parse(r.result.content[0].text).map((w: { uid: string }) => w.uid)).toEqual(["W9"]);
    expect((await tool("mark_reviewed", { workout_uid: "W9", note: "fine" })).data).toMatchObject({ reviewed: true });
    expect((await tool("list_workouts", { unreviewed: true })).data).toEqual([]);
  });

  it("sets progression, next time, setup and weekly set targets", async () => {
    await call("/api/library", { method: "PUT", key: APP, body: { items: [
      { kind: "exercise", key: "E1", doc: { name: "Lateral Raise", aliases: [], uses: 3 } },
      { kind: "setting", key: "weeklySetTargets", doc: { value: null } },
    ] } });
    const p = await tool("edit_library", { kind: "exercise", action: "update", key: "Lateral Raise", reason: "t",
      fields: { progression: { weightKg: 8, reps: "12-15", next: "9 kg at 15", changedOn: "2026-12-18", why: "all sets RIR 2" }, nextTime: "go up to 9 kg", setup: "Stand side-on" } });
    expect(p.data.after.progression).toMatchObject({ weightKg: 8, next: "9 kg at 15" });
    expect((await tool("edit_library", { kind: "exercise", action: "update", key: "Lateral Raise", reason: "t", fields: { progression: { weight: 8 } } })).isError).toBe(true);
    const t = await tool("edit_library", { kind: "setting", action: "update", key: "weeklySetTargets", reason: "t", fields: { value: { sideDelts: [8, 10] } } });
    expect(t.data.after.value).toEqual({ sideDelts: [8, 10] });
    expect((await tool("edit_library", { kind: "setting", action: "update", key: "weeklySetTargets", reason: "t", fields: { value: { sideDelts: [10, 8] } } })).isError).toBe(true);
    expect((await tool("edit_library", { kind: "setting", action: "update", key: "stretches.auto", reason: "t", fields: { value: "yes" } })).isError).toBe(true);
  });

  it("serves recovery days from Apple Health", async () => {
    expect((await tool("get_recovery")).text).toMatch(/No recovery data/);
    await call("/api/library", { method: "PUT", key: APP, body: { items: [
      { kind: "health", key: "2026-12-19", doc: { weightKg: 84.2, hrvMs: 48, restingHR: 56, sleepH: 7.1 } },
      { kind: "health", key: "2026-12-20", doc: { hrvMs: 52, restingHR: 54, sleepH: 6.4 } },
    ] } });
    const r = (await tool("get_recovery", { days: 1 })).data;
    expect(r).toEqual([{ day: "2026-12-20", hrvMs: 52, restingHR: 54, sleepH: 6.4 }]);
  });
});

describe("plan weights the gym has (20 Dec)", () => {
  it("refuses a dumbbell weight that doesn't exist", async () => {
    const { loadErrors } = await import("../src/plan");
    const gear = {
      ways: new Map([["lateral raise", [{ equipment: ["Dumbbell pairs"], weightMode: "perSide" }]]]),
      pieceOf: new Map<string, string>(),
      loads: new Map([["dumbbell pairs", [3, 4, 5, 6, 7, 8, 9, 10, 12.5, 15]]]),
    };
    const rows = [{ Exercise: "Lateral Raise", WeightMode: "perSide", TargetWeightKg: "11" }, { Exercise: "Lateral Raise", WeightMode: "perSide", TargetWeightKg: "10" }];
    const errors = loadErrors(rows, gear);
    expect(errors).toEqual(["Row 1: Lateral Raise at 11 kg isn't a weight the gym has on Dumbbell pairs (nearest 10 or 12.5 kg)."]);
  });
});
