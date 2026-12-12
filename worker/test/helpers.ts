import { exports } from "cloudflare:workers";
import type { WorkoutDoc } from "../src/model";

export const CLAUDE = "claude-key-for-tests-0123456789abcdef";
export const APP = "app-key-for-tests-0123456789abcdefgh";

export function call(path: string, init: Omit<RequestInit, "body"> & { key?: string; body?: unknown } = {}) {
  const headers = new Headers(init.headers);
  if (init.key) headers.set("authorization", `Bearer ${init.key}`);
  if (init.body !== undefined) headers.set("content-type", "application/json");
  return (exports as unknown as { default: Fetcher }).default.fetch(new Request(`https://gym.example${path}`, {
    method: init.method ?? (init.body !== undefined ? "POST" : "GET"),
    headers,
    body: init.body !== undefined ? JSON.stringify(init.body) : undefined,
  }));
}

let id = 0;
export async function rpc(method: string, params?: unknown) {
  const res = await call("/mcp", { key: CLAUDE, body: { jsonrpc: "2.0", id: ++id, method, params } });
  return (await res.json()) as { result?: any; error?: { code: number; message: string } };
}

export async function tool(name: string, args: Record<string, unknown> = {}) {
  const r = await rpc("tools/call", { name, arguments: args });
  const text = r.result.content[0].text as string;
  let data: any = text;
  try { data = JSON.parse(text); } catch {}
  return { isError: !!r.result.isError, text, data };
}

export function workout(uid = "W1", over: Partial<WorkoutDoc> = {}): WorkoutDoc {
  return {
    uid, updatedAt: "2026-12-12T08:00:00+11:00", name: "Push", status: "completed", source: "app",
    startedAt: "2026-12-12T07:00:00+11:00", endedAt: "2026-12-12T07:50:00+11:00", sessionRPE: 7,
    blocks: [
      { order: 1, kind: "single", rounds: 1, exercises: [{ order: 1, name: "Machine Bench Press", effortRPE: 8, sets: [
        { uid: `${uid}-S1`, order: 1, roundNo: 1, kind: "ramp", status: "completed", reps: 6, weightKg: 85 },
        { uid: `${uid}-S2`, order: 2, roundNo: 1, kind: "working", status: "completed", reps: 10, weightKg: 155 },
        { uid: `${uid}-S3`, order: 3, roundNo: 1, kind: "working", status: "completed", reps: 9, weightKg: 155 },
      ] }] },
      { order: 2, kind: "superset", rounds: 1, exercises: [
        { order: 1, name: "Lat Pulldown", sets: [{ uid: `${uid}-S4`, order: 1, roundNo: 1, kind: "working", status: "completed", reps: 12, weightKg: 100 }] },
        { order: 2, name: "Standing Leg Curl", sets: [{ uid: `${uid}-S5`, order: 1, roundNo: 1, kind: "working", status: "skipped" }] },
      ] },
    ],
    ...over,
  };
}
