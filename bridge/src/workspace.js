import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import crypto from "node:crypto";

const TEXT = /\.(html?|css|js|mjs|json|svg|md|txt|csv|xml|glsl|frag|vert|wgsl|gltf)$/i;
const MAX_TEXT = 2_000_000;
const SKIP = new Set([".claude", ".git", "node_modules"]);

const sha = (b) => crypto.createHash("sha256").update(b).digest("hex");

/** A path from the server that stays inside the folder (relative, no "..", no hidden parts). */
export function safe(root, rel) {
  if (typeof rel !== "string" || !rel || rel.startsWith("/") || rel.includes("\0")) return null;
  const parts = rel.split("/");
  if (parts.some((p) => p === ".." || p === "." || p === "" || p.startsWith("."))) return null;
  const full = path.join(root, ...parts);
  return full.startsWith(root + path.sep) ? full : null;
}

/** Writes the design into a fresh folder. Returns what is needed to find out later what changed. */
export function create(design) {
  const root = fs.realpathSync(fs.mkdtempSync(path.join(os.tmpdir(), "design-studio-")));
  const base = new Map();
  const put = (rel, data) => {
    const full = safe(root, rel);
    if (!full) return;
    fs.mkdirSync(path.dirname(full), { recursive: true });
    fs.writeFileSync(full, data);
    base.set(rel, sha(data));
  };
  for (const p of design.pages || []) put(p.name, Buffer.from(p.html || "", "utf8"));
  for (const f of design.files || []) {
    if (typeof f.text === "string") put(f.path, Buffer.from(f.text, "utf8"));
    else if (typeof f.data === "string") put(f.path, Buffer.from(f.data, "base64"));
  }
  return { root, base, skipped: [] };
}

function walk(dir, root, out) {
  for (const e of fs.readdirSync(dir, { withFileTypes: true })) {
    if (SKIP.has(e.name) || e.isSymbolicLink()) continue;
    const full = path.join(dir, e.name);
    if (e.isDirectory()) walk(full, root, out);
    else if (e.isFile()) out.push(path.relative(root, full).split(path.sep).join("/"));
  }
}

/** Text files that are new or changed, and files that are gone. Binary files are left as they were. */
export function changes(ws) {
  const now = [];
  walk(ws.root, ws.root, now);
  const edits = {}, skipped = [];
  for (const rel of now) {
    const data = fs.readFileSync(path.join(ws.root, rel));
    if (ws.base.get(rel) === sha(data)) continue;
    if (!TEXT.test(rel) || data.length > MAX_TEXT) { skipped.push(rel); continue; }
    edits[rel] = data.toString("utf8");
  }
  const gone = [...ws.base.keys()].filter((rel) => !now.includes(rel) && TEXT.test(rel));
  return { edits, delete: gone, skipped };
}

export function remove(ws) { fs.rmSync(ws.root, { recursive: true, force: true }); }
