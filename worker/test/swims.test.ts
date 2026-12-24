import { describe, expect, it } from "vitest";
import { APP, call, tool } from "./helpers";

const lib = (items: unknown[]) => call("/api/library", { method: "PUT", key: APP, body: { items } });
const changes = async (q: string) =>
  ((await (await call(`/api/changes?${q}`, { key: APP })).json()) as { changes: { target: string; op: string }[] }).changes;

const log = {
  kind: "swimLog", key: "S-1", doc: {
    date: "2026-12-16T19:11:22+11:00", poolLengthM: 25, lengths: 12, eachLength: [[30, 12, 42, 120]],
    plan: { id: "PL", sections: [{ id: "P-A", type: "warm-up", lengths: 8 }, { id: "P-B", type: "push", lengths: 4 }] },
    sections: [
      { id: "A", type: "warm-up", lengths: 8, stroke: "freestyle", interruptions: [], plannedID: "P-A", swolf: 42 },
      { id: "B", type: "push", lengths: 4, stroke: "freestyle", interruptions: [], plannedID: "P-B", swolf: 40 },
    ],
  },
};

describe("swims", () => {
  it("plans a swim, replaces it, deletes and undoes", async () => {
    const r = await tool("save_swim_plan", { date: "2026-12-24", name: "Easy", reason: "x", sections: [{ type: "warm-up", lengths: 8, restS: 30 }, { lengths: 20 }] });
    expect(r.data).toMatchObject({ saved: true, replaced: false, lengths: 28, distanceM: 700, restS: 30 });
    const again = await tool("save_swim_plan", { date: "2026-12-24", reason: "x", sections: [{ lengths: 10, stroke: "backstroke" }] });
    expect(again.data.replaced).toBe(true);
    let plans = (await tool("list_swims", { what: "plans" })).data;
    expect(plans.length).toBe(1);
    expect(plans[0]).toMatchObject({ date: "2026-12-24", name: null, lengths: 10, sections: [{ type: "normal", stroke: "backstroke", restS: 0 }] });
    await tool("undo_change", { change: again.data.change });
    plans = (await tool("list_swims", { what: "plans" })).data;
    expect(plans[0]).toMatchObject({ name: "Easy", lengths: 28 });
    const del = await tool("delete_swim_plan", { date: "2026-12-24", reason: "x" });
    expect((await tool("list_swims", { what: "plans" })).text).toBe("No swim plans.");
    await tool("undo_change", { change: del.data.change });
    expect((await tool("list_swims", { what: "plans" })).data[0].lengths).toBe(28);
    // An app from before swims isn't given changes it would drop.
    expect((await changes("v=2")).some((c) => c.target === "swimPlan")).toBe(false);
    expect((await changes("v=2&swims=1")).filter((c) => c.target === "swimPlan").length).toBe(5);
  });

  it("says what's wrong with a plan", async () => {
    for (const [sections, why] of [
      [[], /1 to 60/], [[{ lengths: 0 }], /section 1 lengths/], [[{ lengths: 4, stroke: "crawl" }], /stroke must be one of/],
      [[{ lengths: 4, type: "sprint" }], /type must be one of/], [[{ lengths: 4, rest: 30 }], /unknown field rest/],
    ] as [unknown[], RegExp][]) {
      const r = await tool("save_swim_plan", { date: "2026-12-26", reason: "x", sections });
      expect(r.isError).toBe(true);
      expect(r.text).toMatch(why);
    }
    expect((await tool("save_swim_plan", { date: "tomorrow", reason: "x", sections: [{ lengths: 4 }] })).isError).toBe(true);
  });

  it("reads and corrects a logged swim", async () => {
    expect((await lib([log])).status).toBe(200);
    const [swim] = (await tool("list_swims")).data;
    expect(swim).toMatchObject({ swim: "S-1", lengths: 12 });
    expect(swim.eachLength).toBeUndefined();
    expect((await tool("list_swims", { each_length: true })).data[0].eachLength.length).toBe(1);

    const short = await tool("edit_swim", { swim: "S-1", reason: "x", sections: [{ id: "A" }] });
    expect(short.text).toMatch(/add up to 8 lengths, but the Watch recorded 12/);
    expect((await tool("edit_swim", { swim: "S-1", reason: "x", sections: [{ id: "Z", lengths: 12 }] })).isError).toBe(true);

    const ok = await tool("edit_swim", { swim: "s-1", reason: "x", sections: [{ id: "A", lengths: 7 }, { id: "B", lengths: 5, interruptions: ["traffic"] }] });
    expect(ok.data.after.sections).toEqual([
      { id: "A", type: "warm-up", lengths: 7, stroke: "freestyle", interruptions: [], plannedID: "P-A" },
      { id: "B", type: "push", lengths: 5, stroke: "freestyle", interruptions: ["traffic"], plannedID: "P-B" },
    ]);
    // An upload that crosses the edit keeps it; undo puts the old split back.
    await lib([log]);
    expect((await tool("list_swims")).data[0].sections.map((s: { lengths: number }) => s.lengths)).toEqual([7, 5]);
    await tool("undo_change", { change: ok.data.change });
    expect((await tool("list_swims")).data[0].sections.map((s: { lengths: number }) => s.lengths)).toEqual([8, 4]);
  });
});
