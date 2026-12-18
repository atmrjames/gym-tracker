import { describe, expect, it } from "vitest";
import { addExerciseChange, applyChange, deleteSetChange, insertSetChange, inverse, moveSetChange, updateChange } from "../src/edits";
import { workout } from "./helpers";

describe("edits", () => {
  it("records before and after and undoes an update", () => {
    const doc = workout();
    const c = updateChange(doc, "set", "W1-S3", { reps: 10, note: "Counted wrong" });
    expect(c.before).toEqual({ reps: 9, note: null });
    applyChange(doc, c);
    expect(doc.blocks[0].exercises[0].sets[2]).toMatchObject({ reps: 10, note: "Counted wrong" });
    applyChange(doc, inverse(c));
    expect(doc.blocks[0].exercises[0].sets[2]).toMatchObject({ reps: 9, note: null });
  });

  it("rejects fields that can't be edited and bad values", () => {
    const doc = workout();
    expect(() => updateChange(doc, "set", "W1-S1", { uid: "X" })).toThrow(/can't be edited/);
    expect(() => updateChange(doc, "set", "W1-S1", { reps: -1 })).toThrow(/whole number/);
    expect(() => updateChange(doc, "exercise", "b1e1", { effortRPE: 11 })).toThrow(/RPE/);
    expect(() => updateChange(doc, "set", "nope", { reps: 1 })).toThrow(/No set/);
    expect(() => updateChange(doc, "set", "W1-S1", {})).toThrow(/Nothing to change/);
  });

  it("adds a set after the last one and undoes it", () => {
    const doc = workout();
    const c = insertSetChange(doc, 1, 1, { reps: 8, weightKg: 155 }, "NEW");
    applyChange(doc, c);
    const sets = doc.blocks[0].exercises[0].sets;
    expect(sets.at(-1)).toMatchObject({ uid: "NEW", order: 4, reps: 8, status: "completed", kind: "working" });
    applyChange(doc, inverse(c));
    expect(doc.blocks[0].exercises[0].sets.map((s) => s.uid)).not.toContain("NEW");
  });

  it("deletes a set and puts it back", () => {
    const doc = workout();
    const c = deleteSetChange(doc, "W1-S2");
    applyChange(doc, c);
    expect(doc.blocks[0].exercises[0].sets.map((s) => s.uid)).toEqual(["W1-S1", "W1-S3"]);
    applyChange(doc, inverse(c));
    expect(doc.blocks[0].exercises[0].sets.map((s) => s.uid)).toEqual(["W1-S1", "W1-S2", "W1-S3"]);
  });

  it("renames an exercise by key", () => {
    const doc = workout();
    applyChange(doc, updateChange(doc, "exercise", "b2e2", { name: "Seated Leg Curl" }));
    expect(doc.blocks[1].exercises[1].name).toBe("Seated Leg Curl");
  });

  it("skips a change whose target the app removed", () => {
    const doc = workout();
    const c = updateChange(doc, "set", "W1-S1", { reps: 7 });
    doc.blocks[0].exercises[0].sets.shift();
    expect(applyChange(doc, c)).toBe(false);
  });

  it("changes a planned set's targets", () => {
    const doc = workout();
    const c = updateChange(doc, "set", "W1-S1", { targetWeightKg: 60, targetRepsMin: 8, targetRepsMax: 10, restS: 90 });
    applyChange(doc, c);
    expect(doc.blocks[0].exercises[0].sets[0]).toMatchObject({ targetWeightKg: 60, targetRepsMin: 8, targetRepsMax: 10, restS: 90 });
    expect(() => updateChange(doc, "set", "W1-S1", { targetWeightKg: -5 })).toThrow(/number of 0 or more/);
  });

  it("adds an exercise to a logged workout, moves a set into it, and undoes both", () => {
    const doc = workout();
    const add = addExerciseChange(doc, "b1e1", { name: "Press Station Calf Raise", weightMode: "stack" });
    expect(applyChange(doc, add)).toBe(true);
    expect(doc.blocks[0].exercises.map((e) => e.name)).toEqual(["Machine Bench Press", "Press Station Calf Raise"]);
    const move = moveSetChange(doc, "W1-S3", "b1e2");
    expect(applyChange(doc, move)).toBe(true);
    expect(doc.blocks[0].exercises[0].sets.map((s) => s.uid)).toEqual(["W1-S1", "W1-S2"]);
    expect(doc.blocks[0].exercises[1].sets.map((s) => s.uid)).toEqual(["W1-S3"]);
    expect(applyChange(doc, inverse(move))).toBe(true);
    expect(doc.blocks[0].exercises[0].sets.map((s) => s.uid)).toEqual(["W1-S1", "W1-S2", "W1-S3"]);
    expect(applyChange(doc, inverse(add))).toBe(true);
    expect(doc.blocks[0].exercises).toHaveLength(1);
    expect(() => moveSetChange(doc, "W1-S1", "b1e1")).toThrow(/already/);
    expect(() => moveSetChange(doc, "W1-S1", "b9e1")).toThrow(/No exercise/);
  });

  it("takes a rest between sides on an exercise", () => {
    const doc = workout();
    expect(applyChange(doc, updateChange(doc, "exercise", "b1e1", { sideRestS: 60 }))).toBe(true);
    expect(doc.blocks[0].exercises[0].sideRestS).toBe(60);
  });
});
