// Gym MCP: a personal Cloudflare Worker between the iPhone gym app and Claude.
//   POST /mcp      MCP (streamable HTTP, JSON responses, stateless) for the Claude custom connector. Key: CLAUDE_KEY.
//   /api/...       sync for the app. Key: APP_KEY.
// Each key only opens its own side, and both are compared in constant time.
import { STORED_KINDS, type LibraryItem } from "./library";
import { checkActivity, checkWorkout, InputError } from "./model";
import * as store from "./store";
import type { Env } from "./store";
import { TOOLS } from "./tools";

const VERSIONS = ["2025-11-25", "2025-06-18", "2025-03-26", "2024-11-05"];
const SERVER = { name: "gym-tracker", title: "Gym tracker", version: "1.0.0" };
const INSTRUCTIONS =
  "James's personal gym log from his iPhone app (and his FitBod history), plus runs and walks from Apple Health. " +
  "Call get_context first: it has his exercise names, gym loads and the plan CSV rules. Plans go to the app with save_plan. " +
  "A planned workout can be changed until it starts (save_plan again under its PlanID, or edit it set by set). The exercise " +
  "library (including Avoid), equipment, calendar days and settings are read with get_library and changed with edit_library. " +
  "Swims are planned and logged in sections: save_swim_plan, list_swims, edit_swim. " +
  "Every change is recorded, shown in the app and undoable; say what you changed and why.";

const json = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), { status, headers: { "content-type": "application/json" } });

async function digest(s: string): Promise<ArrayBuffer> {
  return crypto.subtle.digest("SHA-256", new TextEncoder().encode(s));
}

async function authorised(request: Request, key: string | undefined): Promise<boolean> {
  if (!key || key.length < 32) return false; // a missing or weak secret never opens anything
  const header = request.headers.get("authorization") ?? "";
  const given = header.replace(/^Bearer\s+/i, "");
  if (!given) return false;
  const [a, b] = await Promise.all([digest(given), digest(key)]);
  return crypto.subtle.timingSafeEqual(a, b);
}

/** "App last synced 2026-12-20 08:45 UTC (12 min ago). 1 finished workout not yet reviewed: list_workouts unreviewed true." */
export function syncLine(i: store.SyncInfo, at = Date.now()): string {
  const ago = (iso: string | null) => {
    if (!iso) return "never";
    const min = Math.max(0, Math.round((at - Date.parse(iso)) / 60000));
    const when = iso.slice(0, 16).replace("T", " ") + " UTC";
    return `${when} (${min < 60 ? `${min} min` : min < 2880 ? `${Math.round(min / 60)} h` : `${Math.round(min / 1440)} days`} ago)`;
  };
  let line = `App last synced ${ago(i.appLastSync ?? i.contextUpdatedAt)}.`;
  // Always said, 0 too (Claude, 20 Dec: the promised count never appeared when there was none).
  line += i.unreviewedWorkouts > 0
    ? ` ${i.unreviewedWorkouts} finished workout${i.unreviewedWorkouts === 1 ? "" : "s"} awaiting review: list_workouts with unreviewed true, then mark_reviewed.`
    : " 0 finished workouts awaiting review.";
  return line;
}

interface RpcRequest { jsonrpc: "2.0"; id?: string | number | null; method: string; params?: Record<string, unknown> }

async function rpc(env: Env, req: RpcRequest): Promise<unknown | undefined> {
  const reply = (result: unknown) => ({ jsonrpc: "2.0", id: req.id ?? null, result });
  const fail = (code: number, message: string) => ({ jsonrpc: "2.0", id: req.id ?? null, error: { code, message } });
  if (!req || req.jsonrpc !== "2.0" || typeof req.method !== "string") return fail(-32600, "Invalid request");
  if (req.id === undefined) return undefined; // a notification, such as notifications/initialized
  switch (req.method) {
    case "initialize": {
      const asked = req.params?.protocolVersion as string | undefined;
      return reply({
        protocolVersion: asked && VERSIONS.includes(asked) ? asked : VERSIONS[0],
        capabilities: { tools: { listChanged: false } },
        serverInfo: SERVER,
        instructions: INSTRUCTIONS,
      });
    }
    case "ping":
      return reply({});
    case "tools/list":
      return reply({ tools: TOOLS.map(({ run: _run, ...t }) => t) });
    case "tools/call": {
      const name = req.params?.name as string;
      const tool = TOOLS.find((t) => t.name === name);
      if (!tool) return fail(-32602, `Unknown tool: ${name}`);
      try {
        const out = await tool.run(env, (req.params?.arguments as Record<string, unknown>) ?? {});
        // Every answer says how fresh the app's data is (Claude, 20 Dec), and whether finished workouts await review.
        const sync = { type: "text", text: syncLine(await store.syncInfo(env)) };
        // A tool can answer with MCP content of its own (an equipment photo as an image).
        const own = (out as { content?: unknown[] } | null)?.content;
        if (out && typeof out === "object" && Array.isArray(own) && (out as { mcpContent?: boolean }).mcpContent) return reply({ content: [...own, sync] });
        return reply({ content: [{ type: "text", text: typeof out === "string" ? out : JSON.stringify(out) }, sync] });
      } catch (e) {
        const message = e instanceof InputError ? e.message : "The gym server hit an error. Try again, or tell James.";
        if (!(e instanceof InputError)) console.error(name, e);
        return reply({ content: [{ type: "text", text: message }], isError: true });
      }
    }
    default:
      return fail(-32601, `Method not found: ${req.method}`);
  }
}

async function mcp(request: Request, env: Env): Promise<Response> {
  if (request.method !== "POST") return new Response(null, { status: 405, headers: { allow: "POST" } });
  let body: unknown;
  try { body = await request.json(); } catch { return json({ jsonrpc: "2.0", id: null, error: { code: -32700, message: "Parse error" } }, 400); }
  if (Array.isArray(body)) {
    const out = (await Promise.all(body.map((r) => rpc(env, r)))).filter((r) => r !== undefined);
    return out.length ? json(out) : new Response(null, { status: 202 });
  }
  const out = await rpc(env, body as RpcRequest);
  return out === undefined ? new Response(null, { status: 202 }) : json(out);
}

async function api(request: Request, env: Env, path: string): Promise<Response> {
  const body = async () => { try { return (await request.json()) as Record<string, unknown>; } catch { throw new InputError("Body must be JSON"); } };
  const m = request.method;
  if (path === "/api/status" && m === "GET") {
    const row = await env.DB.prepare(
      `SELECT (SELECT COUNT(*) FROM workouts) AS workouts, (SELECT COUNT(*) FROM activities) AS activities,
              (SELECT updated_at FROM context WHERE id = 1) AS contextUpdatedAt,
              (SELECT COUNT(*) FROM changes WHERE acked = 0) AS pendingChanges,
              (SELECT COUNT(*) FROM plans WHERE status = 'pending') AS pendingPlans`,
    ).first();
    return json(row);
  }
  if (path === "/api/workouts" && m === "PUT") {
    const list = (await body()).workouts;
    if (!Array.isArray(list) || list.length > 100) throw new InputError("workouts must be an array of up to 100");
    return json(await store.putWorkouts(env, list.map(checkWorkout)));
  }
  if (path === "/api/activities" && m === "PUT") {
    const list = (await body()).activities;
    if (!Array.isArray(list) || list.length > 500) throw new InputError("activities must be an array of up to 500");
    return json({ saved: await store.putActivities(env, list.map(checkActivity)) });
  }
  if (path === "/api/context" && m === "PUT") {
    const markdown = (await body()).markdown;
    if (typeof markdown !== "string" || !markdown.trim()) throw new InputError("markdown is required");
    await store.putContext(env, markdown);
    return json({ saved: true });
  }
  if (path === "/api/changes" && m === "GET") {
    const q = new URL(request.url).searchParams;
    const after = Number(q.get("after") ?? 0) || 0;
    // v=2: the app reads library changes and exercises taken out of a plan (James, 18 Dec).
    return json({ changes: await store.listChanges(env, { afterSeq: after, unackedOnly: true, limit: 500, oldApp: q.get("v") !== "2", swims: q.get("swims") === "1" }) });
  }
  if (path === "/api/library" && m === "PUT") {
    const list = (await body()).items;
    if (!Array.isArray(list) || list.length > 1000) throw new InputError("items must be an array of up to 1000");
    return json(await store.putLibrary(env, list.map(checkLibraryItem)));
  }
  if (path === "/api/changes/ack" && m === "POST") {
    const upTo = (await body()).upTo;
    if (!Number.isInteger(upTo)) throw new InputError("upTo must be a change number");
    return json({ acked: await store.ackChanges(env, upTo as number) });
  }
  const one = /^\/api\/workouts\/([^/]+)$/.exec(path);
  if (one && m === "GET") {
    const doc = await store.getWorkout(env, decodeURIComponent(one[1]));
    return doc ? json(doc) : json({ error: "Not found" }, 404);
  }
  if (path === "/api/plans" && m === "GET") {
    // Fetched first on every sync: when the app last synced (Claude, 20 Dec).
    await store.touchApp(env);
    // swims: this server takes swim plans and logs, so the app may send them.
    return json({ plans: await store.listPlans(env, "pending"), swims: true });
  }
  const plan = /^\/api\/plans\/([^/]+)$/.exec(path);
  if (plan && m === "POST") {
    const status = (await body()).status;
    if (status !== "imported" && status !== "dismissed") throw new InputError("status must be imported or dismissed");
    const id = decodeURIComponent(plan[1]);
    if (!(await store.setPlanStatus(env, id, status))) return json({ error: `No plan ${id}` }, 404);
    return json({ planId: id, status });
  }
  return json({ error: "Not found" }, 404);
}

function checkLibraryItem(v: unknown): LibraryItem {
  const i = v as LibraryItem;
  if (!i || typeof i !== "object" || !STORED_KINDS.includes(i.kind) || typeof i.key !== "string" || !i.key)
    throw new InputError("each item needs kind (exercise, equipment, gym, day or setting) and key");
  if (!i.deleted && (typeof i.doc !== "object" || i.doc === null)) throw new InputError(`${i.kind} ${i.key}: doc is required`);
  return { kind: i.kind, key: i.key, doc: i.doc ?? {}, deleted: i.deleted === true };
}

export default {
  async fetch(request: Request, env: Env): Promise<Response> {
    const path = new URL(request.url).pathname.replace(/\/+$/, "") || "/";
    try {
      if (path === "/mcp") {
        if (!(await authorised(request, env.CLAUDE_KEY))) return json({ error: "Unauthorised" }, 401);
        return await mcp(request, env);
      }
      if (path.startsWith("/api/")) {
        if (!(await authorised(request, env.APP_KEY))) return json({ error: "Unauthorised" }, 401);
        return await api(request, env, path);
      }
      return json({ error: "Not found" }, 404);
    } catch (e) {
      if (e instanceof InputError) return json({ error: e.message }, 400);
      console.error(e);
      return json({ error: "Server error" }, 500);
    }
  },
} satisfies ExportedHandler<Env>;
