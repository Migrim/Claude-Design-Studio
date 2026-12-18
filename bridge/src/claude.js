import { spawn } from "node:child_process";
import readline from "node:readline";

const SYSTEM = [
  "You are editing a design for Design Studio. The design's files are in your working folder; edit them in place.",
  "Pages are .html files, kept self-contained (inline CSS and JS, no build step, no new dependencies unless asked).",
  "Change only what the request needs and keep everything else as it is.",
  "This request was sent remotely: you can only read and edit files in your working folder.",
  "When you are done, reply in one to three plain sentences about what you changed.",
].join(" ");

const KIND_HINT = {
  deck: "This design is a slide deck: every slide is a <section class=\"slide\"> of 1920×1080 px.",
  motion: "This design is a motion piece: keep its timeline and player markup working.",
};

export function buildPrompt({ prompt, selection, page, kind }) {
  const parts = [];
  if (KIND_HINT[kind]) parts.push(KIND_HINT[kind]);
  if (selection && selection.selector) {
    parts.push([
      `The request is about one element the user picked in the preview${page ? ` of ${page}` : ""}:`,
      `selector: ${selection.selector}`,
      selection.label ? `label: ${selection.label}` : "",
      selection.context ? `rendered:\n${selection.context}` : "",
      `markup:\n${selection.html}`,
    ].filter(Boolean).join("\n"));
  } else if (page) parts.push(`The user is looking at ${page}.`);
  parts.push(`Request: ${prompt}`);
  return parts.join("\n\n");
}

/** A short line for what Claude is doing, from one stream event (or null). */
export function describe(event) {
  if (event?.type !== "assistant") return null;
  for (const block of event.message?.content || []) {
    if (block.type === "tool_use") {
      const file = String(block.input?.file_path || block.input?.path || block.input?.pattern || "").split("/").pop();
      const verb = { Read: "Reading", Edit: "Editing", MultiEdit: "Editing", Write: "Writing", Glob: "Looking for files", Grep: "Searching" }[block.name] || block.name;
      return file && verb !== "Looking for files" ? `${verb} ${file}` : verb;
    }
  }
  return event.message?.content?.some((b) => b.type === "text") ? "Thinking…" : null;
}

/**
 * Runs Claude Code (the `claude` program, signed in as this user) in `cwd` with file tools only.
 * Returns { reply, stop() , done: Promise<{ reply, error }> }.
 */
export function run({ cwd, prompt, model, onProgress, bin = process.env.CLAUDE_BIN || "claude" }) {
  const args = [
    "-p", "--output-format", "stream-json", "--verbose",
    "--permission-mode", "acceptEdits",
    "--allowedTools", "Read,Edit,MultiEdit,Write,Glob,Grep",
    "--disallowedTools", "Bash,WebFetch,WebSearch,Task,NotebookEdit",
    "--setting-sources", "project", "--strict-mcp-config",
    "--max-turns", "60",
    "--append-system-prompt", SYSTEM,
  ];
  if (model) args.push("--model", model);
  const child = spawn(bin, args, { cwd, stdio: ["pipe", "pipe", "pipe"], env: { ...process.env, CLAUDE_CODE_DISABLE_TERMINAL_TITLE: "1" } });
  let reply = "", error = "", stopped = false, err = "";
  readline.createInterface({ input: child.stdout }).on("line", (line) => {
    let ev; try { ev = JSON.parse(line); } catch { return; }
    const text = describe(ev);
    if (text) onProgress?.(text);
    if (ev.type === "result") {
      if (typeof ev.result === "string") reply = ev.result;
      if (ev.is_error) error = ev.result || "Claude Code stopped with an error.";
    }
  });
  child.stderr.on("data", (d) => { err = (err + d).slice(-2000); });
  child.stdin.end(prompt);
  const done = new Promise((resolve) => {
    child.on("error", (e) => resolve({ reply, error: e.code === "ENOENT" ? "Claude Code isn't installed on this machine (the `claude` command was not found)." : e.message, stopped }));
    child.on("close", (code) => resolve({ reply, error: error || (code && !stopped ? (err.trim().split("\n").pop() || `Claude Code exited with code ${code}.`) : ""), stopped }));
  });
  return {
    done,
    stop() {
      stopped = true;
      child.kill("SIGINT");
      setTimeout(() => child.kill("SIGTERM"), 4000).unref();
    },
  };
}
