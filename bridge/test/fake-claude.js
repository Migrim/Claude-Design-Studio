#!/usr/bin/env node
// Stands in for `claude -p`: edits index.html in the working folder and prints stream-json events.
import fs from "node:fs";
let input = ""; process.stdin.on("data", (d) => (input += d)).on("end", () => {
  const out = (o) => console.log(JSON.stringify(o));
  out({ type: "system", subtype: "init" });
  out({ type: "assistant", message: { content: [{ type: "tool_use", name: "Edit", input: { file_path: process.cwd() + "/index.html" } }] } });
  fs.writeFileSync("index.html", fs.readFileSync("index.html", "utf8").replace("Hello", "Hi"));
  fs.writeFileSync("notes.md", "asked: " + input.includes("Request: shorten"));
  fs.writeFileSync("pic.png", Buffer.from([1, 2, 3]));
  out({ type: "result", subtype: "success", is_error: false, result: "Shortened the greeting." });
});
