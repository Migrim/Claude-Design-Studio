import fs from "node:fs";
import os from "node:os";
import path from "node:path";

const dir = path.join(process.env.XDG_CONFIG_HOME || path.join(os.homedir(), ".config"), "design-studio-bridge");
const file = path.join(dir, "config.json");

export function load() {
  try { return JSON.parse(fs.readFileSync(file, "utf8")); } catch { return {}; }
}

export function save(config) {
  fs.mkdirSync(dir, { recursive: true, mode: 0o700 });
  fs.writeFileSync(file, JSON.stringify(config, null, 2), { mode: 0o600 });
  fs.chmodSync(file, 0o600);
}

export function clear() { try { fs.unlinkSync(file); } catch {} }

/** Server, API key and token: flags and environment win over what `login` stored. */
export function settings(flags = {}) {
  const c = load();
  return {
    baseUrl: (flags.server || process.env.ONEAUTH_BASE_URL || c.baseUrl || "https://one-auth.net").replace(/\/+$/, ""),
    apiKey: flags["api-key"] || process.env.ONEAUTH_API_KEY || c.apiKey || "",
    token: process.env.ONEAUTH_TOKEN || c.token || "",
    user: c.user || "",
  };
}
export const configFile = file;
