#!/usr/bin/env node
import { parseArgs } from "node:util";
import * as config from "./config.js";
import { login } from "./auth.js";
import { serve } from "./bridge.js";

const HELP = `design-studio-bridge: run Claude Code on this machine for requests typed on one-auth.net

  design-studio-bridge login     sign in (approve a code in your browser)
  design-studio-bridge           wait for requests and run them (same as "run")
  design-studio-bridge logout    forget the sign-in
  design-studio-bridge status    show who is signed in

Options: --server <url>  --api-key <key>  --model <name>
Environment: ONEAUTH_BASE_URL, ONEAUTH_API_KEY, ONEAUTH_TOKEN, CLAUDE_BIN
Claude runs with your own Claude Code sign-in, in a temporary folder with file tools only (no shell, no web).`;

const { values: flags, positionals } = parseArgs({
  allowPositionals: true,
  options: { server: { type: "string" }, "api-key": { type: "string" }, model: { type: "string" }, help: { type: "boolean", short: "h" } },
});
const cmd = positionals[0] || "run";
if (flags.help || cmd === "help") { console.log(HELP); process.exit(0); }

const s = config.settings(flags);
const needKey = () => { if (!s.apiKey) { console.error("No API key. Set ONEAUTH_API_KEY or pass --api-key."); process.exit(2); } };

try {
  if (cmd === "login") {
    needKey();
    const got = await login(s);
    config.save({ baseUrl: s.baseUrl, apiKey: s.apiKey, token: got.token, user: got.user });
    console.log(`Signed in${got.user ? ` as ${got.user}` : ""}. Now run: design-studio-bridge`);
  } else if (cmd === "logout") {
    config.clear(); console.log("Signed out.");
  } else if (cmd === "status") {
    console.log(s.token ? `Signed in${s.user ? ` as ${s.user}` : ""} (${s.baseUrl})` : "Not signed in.");
  } else if (cmd === "run") {
    needKey();
    if (!s.token) { console.error("Not signed in. Run: design-studio-bridge login"); process.exit(2); }
    const stop = new AbortController();
    for (const sig of ["SIGINT", "SIGTERM"]) process.on(sig, () => { console.log("\nStopping…"); stop.abort(); });
    await serve(s, { signal: stop.signal, model: flags.model });
  } else { console.log(HELP); process.exit(1); }
} catch (e) {
  console.error(e.message || e);
  process.exit(1);
}
