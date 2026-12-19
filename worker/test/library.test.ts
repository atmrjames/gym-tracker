import { describe, expect, it } from "vitest";
import { applyChange, inverse, removeExerciseChange } from "../src/edits";
import { applyLibraryChange, libraryChange, mergeChange, type LibraryItem } from "../src/library";
import { compactContext } from "../src/tools";
import { avoidedExercises, checkPlan } from "../src/plan";
import { APP, call, rpc, tool, workout } from "./helpers";

const lib = (items: unknown[]) => call("/api/library", { method: "PUT", key: APP, body: { items } });
const changes = async (v = "2") =>
  ((await (await call(`/api/changes?v=${v}`, { key: APP })).json()) as { changes: { seq: number; target: string; op: string; workoutUid: string }[] }).changes;

const legPress = { kind: "exercise", key: "E-LP", doc: { name: "Leg Press", aliases: ["Machine Leg Press"], preference: null, notes: "Seat on 5", uses: 39 } };
const curl = { kind: "exercise", key: "E-CC", doc: { name: "Cable Curl", aliases: [], uses: 0 } };
const bench = { kind: "equipment", key: "Q-1", doc: { name: "Adjustable bench", kind: "station", availableKg: [], perSide: false } };

describe("library functions", () => {
  const items = (): LibraryItem[] => structuredClone([legPress, curl, bench]) as LibraryItem[];

  it("sets avoid by name or other name, with before values, and undoes", () => {
    const list = items();
    const c = libraryChange(list, "exercise", "update", "machine leg press", { preference: "avoid" }, "new", "physio");
    expect(c).toMatchObject({ workoutUid: "library", target: "exerciseDef", targetKey: "E-LP", before: { preference: null }, after: { preference: "avoid" } });
    applyLibraryChange(list, c);
    expect(list[0].doc!.preference).toBe("avoid");
    applyLibraryChange(list, inverse(c));
    expect(list[0].doc!.preference).toBe(null);
  });

  it("checks fields and refuses what would break the app", () => {
    const list = items();
    expect(() => libraryChange(list, "exercise", "update", "Leg Press", { primaryMuscles: ["knees"] }, "n")).toThrow(/list from/);
    expect(() => libraryChange(list, "exercise", "update", "Leg Press", { uses: 3 }, "n")).toThrow(/can't be set/);
    expect(() => libraryChange(list, "exercise", "delete", "Leg Press", {}, "n")).toThrow(/avoid instead/);
    expect(() => libraryChange(list, "exercise", "create", undefined, { name: "leg press" }, "n")).toThrow(/clash|already/);
    expect(() => libraryChange(list, "equipment", "create", undefined, { name: "Rings" }, "n")).toThrow(/needs a kind/);
    expect(() => libraryChange(list, "setting", "update", "theme", { value: true }, "n")).toThrow(/No setting/);
    expect(() => libraryChange(list, "day", "update", "tomorrow", { plan: "gym" }, "n")).toThrow(/like 2026/);
    expect(() => libraryChange(list, "day", "update", "2026-12-19", { plan: "nap" }, "n")).toThrow(/one of/);
  });

  it("merges exercises and undoes as a split; checks options, setups and gyms", () => {
    const list = items();
    const c = mergeChange(list, "Leg Press", ["Cable Curl"], undefined, "test");
    expect(c).toMatchObject({ target: "exerciseDef", targetKey: "E-LP", op: "update", after: { mergeFrom: ["Cable Curl"] }, before: { splitMerge: ["Cable Curl"] } });
    applyLibraryChange(list, c);
    expect(list[1].deleted).toBe(true);
    expect(list[0].doc!.aliases).toContain("Cable Curl");
    expect(inverse(c).after).toMatchObject({ splitMerge: ["Cable Curl"] });
    expect(() => mergeChange(list, "Leg Press", ["Nope"], undefined)).toThrow(/No exercise/);

    const o = libraryChange(items(), "exercise", "update", "Leg Press",
      { equipmentOptions: [{ equipment: ["Pulley station"], weightMode: "stack" }, { equipment: ["Dumbbell pairs"] }] }, "n");
    expect(o.after).toMatchObject({ equipmentOptions: [{ equipment: ["Pulley station"], weightMode: "stack" }, { equipment: ["Dumbbell pairs"] }] });
    expect(() => libraryChange(items(), "exercise", "update", "Leg Press", { equipmentOptions: [{ equipment: "x" }] }, "n")).toThrow(/list of/);
    const s = libraryChange(items(), "equipment", "update", "Adjustable bench",
      { setups: [{ name: "Flat", accessories: ["Pad"] }, { name: "Incline 30°", settings: "Notch 3" }], loading: "none", brand: "Matrix" }, "n");
    expect(s.after).toMatchObject({ setups: [{ name: "Flat", accessories: ["Pad"] }, { name: "Incline 30°", accessories: [], settings: "Notch 3" }] });
    expect(() => libraryChange(items(), "equipment", "update", "Adjustable bench", { setups: [{}] }, "n")).toThrow(/name/);
    // The same piece can be added to another gym, not twice to one.
    const two = items();
    two[2].doc!.gym = "Home";
    expect(libraryChange(two, "equipment", "create", undefined, { name: "Adjustable bench", kind: "station", gym: "Work" }, "Q-2").op).toBe("insert");
    expect(() => libraryChange(two, "equipment", "create", undefined, { name: "Adjustable bench", kind: "station", gym: "Home" }, "Q-3")).toThrow(/in that gym/);
    const g = libraryChange(two, "gym", "create", undefined, { name: "Work", copyEquipmentFrom: "Home" }, "G-1");
    expect(g).toMatchObject({ target: "gym", op: "insert" });
  });

  it("creates and deletes; plans a day and clears it", () => {
    const list = items();
    const c = libraryChange(list, "equipment", "create", undefined, { name: "Rings", kind: "accessory", availableKg: [0] }, "Q-NEW");
    expect(c.op).toBe("insert");
    applyLibraryChange(list, c);
    expect(list.at(-1)).toMatchObject({ key: "Q-NEW", doc: { name: "Rings" } });
    const d = libraryChange(list, "exercise", "delete", "Cable Curl", {}, "n");
    applyLibraryChange(list, d);
    expect(list[1].deleted).toBe(true);
    applyLibraryChange(list, inverse(d));
    expect(list[1].deleted).toBe(false);
    const day = libraryChange(list, "day", "update", "2026-12-19", { plan: "injured" }, "n");
    expect(day).toMatchObject({ target: "day", op: "insert", targetKey: "2026-12-19" });
    expect(inverse(day).op).toBe("delete");
  });

  it("takes an exercise out of a planned workout and puts it back", () => {
    const doc = workout("P1", { status: "planned", startedAt: null });
    doc.blocks[0].exercises.push({ order: 2, name: "Isometric Leg Extension", sets: [] }, { order: 3, name: "Cable Curl", sets: [] });
    const c = removeExerciseChange(doc, "b1e2", "physio");
    applyChange(doc, c);
    expect(doc.blocks[0].exercises.map((e) => [e.order, e.name])).toEqual([[1, "Machine Bench Press"], [2, "Cable Curl"]]);
    applyChange(doc, inverse(c));
    expect(doc.blocks[0].exercises.map((e) => [e.order, e.name])).toEqual([[1, "Machine Bench Press"], [2, "Isometric Leg Extension"], [3, "Cable Curl"]]);
    expect(() => removeExerciseChange(workout("W1"), "b1e1")).toThrow(/planned workout/);
  });
});

describe("19 Dec review: clashes, ways, review dates, day notes", () => {
  const items = (): LibraryItem[] => structuredClone([legPress, curl, bench]) as LibraryItem[];

  it("refuses a name another exercise answers to, plurals too", () => {
    expect(() => libraryChange(items(), "exercise", "create", undefined, { name: "Machine Leg Presses" }, "n")).toThrow(/clash with Leg Press/);
    expect(() => libraryChange(items(), "exercise", "update", "Cable Curl", { aliases: ["Leg press"] }, "n")).toThrow(/clash/);
    expect(libraryChange(items(), "exercise", "update", "Leg Press", { aliases: ["Machine Leg Press", "Sled Press"] }, "n").op).toBe("update");
  });

  it("keeps a way's own preference and precautions, and a review date", () => {
    const o = libraryChange(items(), "exercise", "update", "Leg Press", {
      equipmentOptions: [{ equipment: ["Leg press"], weightMode: "stack" }, { equipment: ["Dumbbell pairs"], weightMode: "perSide", preference: "avoid", precautions: "Knee" }],
      reviewOn: "2026-12-23" }, "n");
    expect(o.after).toMatchObject({ reviewOn: "2026-12-23", equipmentOptions: [{ weightMode: "stack" }, { preference: "avoid", precautions: "Knee" }] });
    expect(() => libraryChange(items(), "exercise", "update", "Leg Press", { reviewOn: "Tuesday" }, "n")).toThrow(/date/);
    expect(() => libraryChange(items(), "exercise", "update", "Leg Press", { equipmentOptions: [{ equipment: [], preference: "never" }] }, "n")).toThrow(/preference/);
  });

  it("notes a day with or without a plan", () => {
    const d = libraryChange(items(), "day", "update", "2026-12-23", { note: "physio 8 am" }, "n");
    expect(d).toMatchObject({ op: "insert", after: { doc: { note: "physio 8 am" } } });
  });

  it("refuses an avoided way in a plan, and reads avoided names with review dates", () => {
    const csv = "FormatVersion,PlanID,WorkoutName,Block,BlockType,RoundNo,Order,Exercise,WeightMode,SetType,SetNo,Gym\n1,p,Legs,1,single,1,1,Leg Press,perSide,working,1,Home";
    expect(checkPlan(csv, new Set(), new Map(), new Map([["leg press", new Set(["perSide"])]])).errors.join()).toMatch(/WeightMode perSide is set to Avoid/);
    expect(checkPlan(csv.replace(",perSide,", ",stack,"), new Set(), new Map(), new Map([["leg press", new Set(["perSide"])]])).errors).toEqual([]);
    const a = avoidedExercises("## Avoided exercises\n\n- Squat (review 2026-12-23): knee\n- Lunge\n");
    expect([...a.keys()]).toEqual(["squat", "lunge"]);
    expect(a.get("squat")).toBe("knee");
  });

  it("shortens the context pack", () => {
    const md = "# Pack\n## Exercises done\n- A\n## Other exercises in the library\n\nIntro\n- B\n- C\n## Workouts\n- W";
    const c = compactContext(md);
    expect(c).toContain("2 more exercises");
    expect(c).not.toContain("- B");
    expect(c).toContain("## Workouts\n- W");
  });
});

describe("library over the API", () => {
  it("uploads, reads, edits, keeps unapplied edits on re-upload, and waits for an app that can apply them", async () => {
    expect((await lib([legPress, curl, bench, { kind: "setting", key: "stretches.auto", doc: { value: true } }])).status).toBe(200);
    const read = await tool("get_library", { kind: "exercise", query: "leg" });
    expect(read.data.items.map((i: { name: string }) => i.name)).toEqual(["Leg Press"]);

    const e = await tool("edit_library", { kind: "exercise", action: "update", key: "Leg Press", fields: { preference: "avoid" }, reason: "physio" });
    expect(e.isError).toBe(false);
    await tool("edit_library", { kind: "day", action: "update", key: "2026-12-19", fields: { plan: "rest" }, reason: "knee" });
    expect((await tool("edit_library", { kind: "setting", action: "update", key: "stretches.auto", fields: { value: false }, reason: "x" })).data.before).toEqual({ value: true });

    // An upload that crosses the edit keeps it.
    await lib([{ ...legPress, doc: { ...legPress.doc, notes: "Seat on 6" } }]);
    const again = (await tool("get_library", { kind: "exercise", query: "Leg Press" })).data.items[0];
    expect(again).toMatchObject({ preference: "avoid", notes: "Seat on 6" });

    // An old app doesn't get library changes; the new one does.
    expect((await changes("1")).some((c) => c.workoutUid === "library")).toBe(false);
    const forNew = await changes("2");
    expect(forNew.filter((c) => c.workoutUid === "library").map((c) => c.target)).toEqual(["exerciseDef", "day", "setting"]);

    const undo = await tool("undo_change", { change: e.data.change });
    expect(undo.isError).toBe(false);
    expect((await tool("get_library", { kind: "exercise", query: "Leg Press" })).data.items[0].preference).toBe(null);
    expect((await tool("edit_library", { kind: "exercise", action: "delete", key: "Leg Press", reason: "x" })).isError).toBe(true);
    expect((await lib([{ kind: "nope", key: "x", doc: {} }])).status).toBe(400);

    // Many at once, each its own change; then only library changes listed.
    const bulk = await tool("edit_library", { kind: "exercise", action: "update", keys: ["Leg Press", "Cable Curl"], fields: { preference: "low", notes: "sweep" }, reason: "sweep" });
    expect(bulk.data.changes.length).toBe(2);
    const listed = (await tool("list_changes", { scope: "library", limit: 2 })).data;
    expect(listed.every((c: { workoutUid: string }) => c.workoutUid === "library")).toBe(true);
    expect((await tool("edit_library", { kind: "exercise", action: "update", keys: ["Leg Press", "Nope"], fields: { preference: "low" }, reason: "x" })).isError).toBe(true);
  });

  it("shows equipment photos as images", async () => {
    await lib([{ ...bench, doc: { ...bench.doc, photos: 1 } }, { kind: "photo", key: "P-1", doc: { equipment: "Q-1", setupName: "Flat", jpeg: "AAAA", order: 0 } }]);
    const r = await rpc("tools/call", { name: "get_equipment_photo", arguments: { equipment: "Adjustable bench" } });
    expect(r.result.content[0].text).toMatch(/1 photo/);
    expect(r.result.content[1]).toEqual({ type: "image", data: "AAAA", mimeType: "image/jpeg" });
  });

  it("removes an exercise from a planned workout over MCP", async () => {
    const plan = workout("P2", { status: "planned", startedAt: null, plannedFor: "2026-12-19" });
    plan.blocks[0].exercises.push({ order: 2, name: "Isometric Leg Extension", sets: [] });
    await call("/api/workouts", { method: "PUT", key: APP, body: { workouts: [plan] } });
    const r = await tool("remove_exercise", { workout_uid: "P2", exercise_key: "b1e2", reason: "physio" });
    expect(r.isError).toBe(false);
    const w = (await tool("get_workout", { workout_uid: "P2" })).data;
    expect(w.blocks[0].exercises.map((x: { name: string }) => x.name)).toEqual(["Machine Bench Press"]);
    const planned = (await tool("list_workouts", { status: "planned" })).data;
    expect(planned.map((x: { uid: string }) => x.uid)).toContain("P2");
    expect((await changes("1")).some((c) => c.target === "exercise" && c.op === "delete")).toBe(false);
  });
});
