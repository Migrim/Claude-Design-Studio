import os from "node:os";
import { client, ApiError } from "./api.js";
import { deviceName } from "./auth.js";
import * as workspace from "./workspace.js";
import * as claude from "./claude.js";

const sleep = (ms) => new Promise((r) => setTimeout(r, ms));

/** Waits for requests from the website and runs them with Claude Code. Resolves when `signal` aborts. */
export async function serve(settings, { signal, log = console.log, model, interval = 3000, every = 1500 } = {}) {
  const api = client(settings);
  const name = deviceName();
  let current = null;   // { id, stop }
  let failures = 0;

  async function handle(job) {
    const say = (m) => log(`[job ${job.id}] ${m}`);
    let ws = null, last = "", lastAt = 0, timer = null;
    // At most one update every 1.5 s; the newest text is never dropped, only delayed.
    const progress = (text) => {
      if (text === last) return;
      const wait = lastAt + every - Date.now();
      clearTimeout(timer);
      const send = () => { last = text; lastAt = Date.now(); api.progress(job.id, text).catch(() => {}); };
      if (wait <= 0) send(); else timer = setTimeout(send, wait);
    };
    try {
      say(`“${String(job.prompt).slice(0, 60)}”`);
      progress("Opening the design…");
      const design = await api.design(job.id);
      ws = workspace.create(design);
      const sel = job.selection || null;
      const run = claude.run({
        cwd: ws.root, model, onProgress: progress,
        prompt: claude.buildPrompt({ prompt: String(job.prompt).slice(0, 4000), selection: sel, page: sel?.page, kind: design.kind }),
      });
      current.stop = run.stop;
      if (current.cancelled) run.stop();
      const out = await run.done;
      if (out.error && !out.stopped) throw new Error(out.error);
      const changed = workspace.changes(ws);
      const any = Object.keys(changed.edits).length || changed.delete.length;
      if (!any && out.stopped) { await api.fail(job.id, "Stopped."); return; }
      progress("Saving…");
      const res = await api.result(job.id, { number: design.number, edits: changed.edits, delete: changed.delete, reply: out.reply });
      say(res.number ? `saved as version ${res.number}` : "no changes");
    } catch (e) {
      say(`failed: ${e.message}`);
      const why = e instanceof ApiError ? ({ conflict: "The design changed meanwhile. Try again.", file_too_large: "Too big for your plan.", quota_exceeded: "Storage is full.", encrypted: "This design is encrypted." }[e.reason] || "Couldn't save the result.") : e.message;
      await api.fail(job.id, why.slice(0, 300)).catch(() => {});
    } finally {
      clearTimeout(timer);
      if (ws) workspace.remove(ws);
    }
  }

  log(`Waiting for requests as “${name}”. Press Ctrl+C to stop.`);
  while (!signal?.aborted) {
    try {
      const r = await api.poll(name, !!current);
      failures = 0;
      if (current && r.cancel === current.id) { current.cancelled = true; current.stop?.(); }
      if (r.job && !current) {
        current = { id: r.job.id, stop: null, cancelled: false };
        handle(r.job).finally(() => { current = null; });
      }
    } catch (e) {
      if (e instanceof ApiError && (e.reason === "invalid_token" || e.reason === "unauthorized")) throw new Error("Not signed in any more. Run `design-studio-bridge login`.");
      if (e instanceof ApiError && e.reason === "no_license") throw e;
      failures++;
      if (failures === 1 || failures % 20 === 0) log(`Can't reach the server (${e.reason || e.message}). Trying again…`);
    }
    await sleep(Math.min(interval * (1 + Math.min(failures, 10)), 30_000));
  }
  if (current) { current.cancelled = true; current.stop?.(); }
  await api.offline().catch(() => {});
}
