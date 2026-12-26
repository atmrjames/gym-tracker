import { describe, expect, it } from "vitest";
import { avoidedExercises, checkPlan, type Gear, parseCSV, supersetWarnings } from "../src/plan";

// The app's PlanFormat.example (GymCore), which the app's own tests prove imports cleanly.
export const EXAMPLE = `FormatVersion,PlanID,WorkoutName,WorkoutDate,EstMinutes,Block,BlockType,RoundNo,Order,Exercise,ExerciseID,WeightMode,SideMode,SetType,SetNo,TargetReps,TargetWeightKg,TargetDurationS,TargetRIR,RestS,Cue,Progression,PlanNote
1,EX-1,Example,2026-12-12,40,1,single,1,1,Wall Slide Stretch,,bodyweight,bilateral,mobility,1,,,60,,0,Slow and controlled,,
1,EX-1,Example,2026-12-12,40,2,single,1,1,Machine Bench Press,,stack,bilateral,ramp,1,6,85,,,60,Elbows at 45 degrees,Add a rep to set 1,
1,EX-1,Example,2026-12-12,40,2,single,1,1,Machine Bench Press,,stack,bilateral,ramp,2,3,125,,,90,,,
1,EX-1,Example,2026-12-12,40,2,single,1,1,Machine Bench Press,,stack,bilateral,working,1,10-12,155,,2,120,,,
1,EX-1,Example,2026-12-12,40,2,single,1,1,Machine Bench Press,,stack,bilateral,working,2,10-12,155,,2,120,,,
1,EX-1,Example,2026-12-12,40,3,single,1,1,Lat Pulldown,,stack,bilateral,ramp,1,6,65,,,60,,,
1,EX-1,Example,2026-12-12,40,4,superset,1,1,Lat Pulldown,,stack,bilateral,working,1,10-12,100,,2,0,Chest up,,
1,EX-1,Example,2026-12-12,40,4,superset,1,2,Standing Leg Curl,,stack,eachSide,working,1,10-12,35,,2,90,Hips still,,
1,EX-1,Example,2026-12-12,40,4,superset,2,1,Lat Pulldown,,stack,bilateral,working,2,10-12,100,,2,0,,,
1,EX-1,Example,2026-12-12,40,4,superset,2,2,Standing Leg Curl,,stack,eachSide,working,2,10-12,35,,2,90,,,`;

describe("plan check", () => {
  it("passes the app's example", () => {
    const c = checkPlan("```csv\n" + EXAMPLE + "\n```");
    expect(c.errors).toEqual([]);
    expect(c).toMatchObject({ planId: "EX-1", name: "Example", date: "2026-12-12", rows: 10 });
    expect(c.exercises).toEqual(["Wall Slide Stretch", "Machine Bench Press", "Lat Pulldown", "Standing Leg Curl"]);
  });

  it("reads quoted fields", () => {
    expect(parseCSV('a,b\n"x, y","say ""hi"""\r\n')).toEqual([["a", "b"], ["x, y", 'say "hi"']]);
  });

  it("names each mistake", () => {
    const bad = EXAMPLE.replace("bilateral,working,1,10-12,155,,2", "bilateral,work,1,ten,155,,7").replace("1,EX-1,Example,2026-12-12,40,3", "2,EX-1,Example,2026-12-12,40,3");
    const c = checkPlan(bad);
    expect(c.errors.join("\n")).toMatch(/SetType must be one of/);
    expect(c.errors.join("\n")).toMatch(/TargetReps must be/);
    expect(c.errors.join("\n")).toMatch(/TargetRIR must be 0-4/);
    expect(c.errors.join("\n")).toMatch(/FormatVersion differs/);
  });

  it("takes a cadence range for a bike section", () => {
    const csv = (rpm: string) => `FormatVersion,PlanID,WorkoutName,Block,BlockType,RoundNo,Order,Exercise,SetType,SetNo,TargetDurationS,RestS,TargetLevel,TargetCadenceRpm
1,R-1,Ride,1,single,1,1,Cycling,warmup,1,120,0,5,${rpm}`;
    for (const good of ["85-95", "90", ""]) expect(checkPlan(csv(good)).errors).toEqual([]);
    for (const bad of ["95-85", "fast"]) expect(checkPlan(csv(bad)).errors.join()).toMatch(/TargetCadenceRpm must be/);
  });

  it("refuses missing columns and warns on unknown exercises", () => {
    expect(checkPlan("PlanID,Exercise\nA,B").errors[0]).toMatch(/Missing required columns/);
    const c = checkPlan(EXAMPLE, new Set(["machine bench press", "Lat Pulldown"]));
    expect(c.warnings[0]).toMatch(/Wall Slide Stretch, Standing Leg Curl/);
  });

  it("turns back a plan with an exercise he set to Avoid, with his reason", () => {
    const context = "# Pack\n\n## Avoided exercises\n\nHe has set these to Avoid.\n\n- Standing Leg Curl: knee tendinitis, physio says no\n- Leg Press\n\n## Other\n- Not this: x\n";
    const avoided = avoidedExercises(context);
    expect([...avoided.keys()]).toEqual(["standing leg curl", "leg press"]);
    const c = checkPlan(EXAMPLE, new Set(), avoided);
    expect(c.errors).toEqual(["Standing Leg Curl is set to Avoid in the app (knee tendinitis, physio says no). Use an alternative for the same muscles."]);
    expect(checkPlan(EXAMPLE, new Set(), avoidedExercises(null)).errors).toEqual([]);
  });
});

describe("superset check", () => {
  it("warns about shared dumbbells and one stack with two setups", () => {
    const rows: Record<string, string>[] = [
      { Block: "2", BlockType: "superset", Exercise: "Lateral Raise", SetType: "working", TargetWeightKg: "8" },
      { Block: "2", BlockType: "superset", Exercise: "Shoulder Press", SetType: "working", TargetWeightKg: "14", WeightMode: "perSide" },
      { Block: "3", BlockType: "superset", Exercise: "Tricep Pushdown", SetType: "working", TargetWeightKg: "65" },
      { Block: "3", BlockType: "superset", Exercise: "Cable Curl", SetType: "working", TargetWeightKg: "35" },
      { Block: "4", BlockType: "single", Exercise: "Chest Fly", SetType: "working", TargetWeightKg: "65" },
    ];
    const gear: Gear = {
      ways: new Map([
        ["lateral raise", [{ equipment: ["Dumbbell pairs"] }]],
        ["shoulder press", [{ equipment: ["Press station"], weightMode: "stack" }, { equipment: ["Dumbbell pairs"], weightMode: "perSide" }]],
        ["tricep pushdown", [{ equipment: ["High pulley"] }]],
        ["cable curl", [{ equipment: ["Low pulley"] }]],
      ]),
      pieceOf: new Map([["high pulley", "Pulley station"], ["low pulley", "Pulley station"]]),
    };
    const w = supersetWarnings(rows, gear);
    expect(w).toHaveLength(2);
    expect(w[0]).toMatch(/Lateral Raise.*Shoulder Press.*dumbbells/);
    expect(w[1]).toMatch(/High pulley.*Low pulley.*Pulley station/);
  });
});
