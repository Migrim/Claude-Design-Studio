import test from "node:test";
import assert from "node:assert/strict";
import http from "node:http";
import path from "node:path";
import { fileURLToPath } from "node:url";
import { serve } from "../src/bridge.js";
import * as workspace from "../src/workspace.js";
import * as claude from "../src/claude.js";

const here = path.dirname(fileURLToPath(import.meta.url));

test("workspace: writes files, finds text changes, ignores binaries, refuses escapes", () => {
  const ws = workspace.create({
    pages: [{ name: "index.html", html: "<p>a</p>" }],
    files: [{ path: "css/a.css", text: "p{}" }, { path: "../evil.txt", text: "x" }, { path: "img.png", data: Buffer.from([9]).toString("base64") }],
  });
  assert.equal(workspace.safe(ws.root, "../x"), null);
  assert.equal(workspace.safe(ws.root, "/etc/passwd"), null);
  assert.equal(workspace.safe(ws.root, ".claude/x"), null);
  assert.deepEqual(workspace.changes(ws), { edits: {}, delete: [], skipped: [] });
  const fs = await_fs();
  fs.writeFileSync(path.join(ws.root, "index.html"), "<p>b</p>");
  fs.writeFileSync(path.join(ws.root, "new.js"), "1");
  fs.writeFileSync(path.join(ws.root, "img.png"), Buffer.from([7]));
  fs.unlinkSync(path.join(ws.root, "css/a.css"));
  const c = workspace.changes(ws);
  assert.deepEqual(c.edits, { "index.html": "<p>b</p>", "new.js": "1" });
  assert.deepEqual(c.delete, ["css/a.css"]);
  assert.deepEqual(c.skipped, ["img.png"]);
  workspace.remove(ws);
});
import * as fsmod from "node:fs";
function await_fs() { return fsmod; }

test("claude: prompt carries the picked element, events become progress lines", () => {
  const p = claude.buildPrompt({ prompt: "make it bigger", selection: { selector: "h1", html: "<h1>x</h1>", context: "size" }, page: "index.html", kind: "deck" });
  assert.match(p, /slide deck/); assert.match(p, /selector: h1/); assert.match(p, /Request: make it bigger/);
  assert.equal(claude.describe({ type: "assistant", message: { content: [{ type: "tool_use", name: "Edit", input: { file_path: "/a/b/index.html" } }] } }), "Editing index.html");
});

test("bridge: takes a job, runs claude, saves the changed text files, reports progress", async () => {
  const seen = { progress: [], result: null, polls: 0, offline: false };
  let handed = false;
  const server = http.createServer((req, res) => {
    let body = ""; req.on("data", (d) => (body += d)).on("end", () => {
      const send = (o, code = 200) => { res.writeHead(code, { "Content-Type": "application/json" }); res.end(JSON.stringify(o)); };
      if (req.headers.authorization !== "Bearer tok" || req.headers["x-license-api-key"] !== "key") return send({ valid: false, reason: "invalid_token" }, 401);
      if (req.url === "/api/v1/remote/poll") {
        seen.polls++;
        if (handed) return send({ valid: true, job: null, cancel: null });
        handed = true;
        return send({ valid: true, cancel: null, job: { id: 7, project_id: "p", prompt: "shorten", selection: null } });
      }
      if (req.url === "/api/v1/remote/jobs/7/design") return send({ valid: true, number: 3, kind: "prototype", pages: [{ name: "index.html", html: "<h1>Hello</h1>" }], files: [] });
      if (req.url === "/api/v1/remote/jobs/7/progress") { seen.progress.push(JSON.parse(body).text); return send({ valid: true }); }
      if (req.url === "/api/v1/remote/jobs/7/result") { seen.result = JSON.parse(body); return send({ valid: true, number: 4 }); }
      if (req.method === "DELETE") { seen.offline = true; return send({ valid: true }); }
      send({}, 404);
    });
  });
  await new Promise((r) => server.listen(0, "127.0.0.1", r));
  process.env.CLAUDE_BIN = path.join(here, "fake-claude.js");
  const stop = new AbortController();
  const logs = [];
  const done = serve({ baseUrl: `http://127.0.0.1:${server.address().port}`, apiKey: "key", token: "tok" }, { signal: stop.signal, log: (m) => logs.push(m), interval: 50, every: 0 });
  for (let i = 0; i < 100 && !seen.result; i++) await new Promise((r) => setTimeout(r, 50));
  stop.abort(); await done; server.close();
  assert.ok(seen.result, logs.join("\n"));
  assert.equal(seen.result.number, 3);
  assert.deepEqual(seen.result.edits, { "index.html": "<h1>Hi</h1>", "notes.md": "asked: true" });
  assert.equal(seen.result.reply, "Shortened the greeting.");
  assert.ok(seen.progress.includes("Editing index.html"));
  assert.ok(seen.offline);
});
