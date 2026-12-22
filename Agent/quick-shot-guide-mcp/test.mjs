// Runs the connector against a skills folder and checks the answers.  node test.mjs <skills folder>
import { spawn } from "node:child_process";
import { fileURLToPath } from "node:url";
import { dirname, join } from "node:path";
import assert from "node:assert/strict";

const here = dirname(fileURLToPath(import.meta.url));
const child = spawn(process.execPath, [join(here, "server.mjs"), process.argv[2]], { stdio: ["pipe", "pipe", "inherit"] });
let buffer = "";
const waiting = new Map();
child.stdout.on("data", (d) => {
  buffer += d;
  let i;
  while ((i = buffer.indexOf("\n")) >= 0) {
    const msg = JSON.parse(buffer.slice(0, i));
    buffer = buffer.slice(i + 1);
    waiting.get(msg.id)?.(msg);
  }
});
let next = 1;
const ask = (method, params) => new Promise((done) => {
  const id = next++;
  waiting.set(id, done);
  child.stdin.write(JSON.stringify({ jsonrpc: "2.0", id, method, params }) + "\n");
});

const init = await ask("initialize", { protocolVersion: "2025-06-18", capabilities: {}, clientInfo: { name: "test", version: "0" } });
assert.equal(init.result.protocolVersion, "2025-06-18");
assert.equal(init.result.serverInfo.name, "quick-shot-guide");
child.stdin.write(JSON.stringify({ jsonrpc: "2.0", method: "notifications/initialized" }) + "\n");
const listed = await ask("tools/list", {});
assert.deepEqual(listed.result.tools.map((t) => t.name), ["list_guides", "get_guide", "search_guides", "report_stale"]);
const all = await ask("tools/call", { name: "list_guides", arguments: {} });
const first = /^- ([a-z0-9-]+): /m.exec(all.result.content[0].text)?.[1];
assert.ok(first, "a guide is listed");
const guide = await ask("tools/call", { name: "get_guide", arguments: { name: first, screenshots: true } });
assert.ok(guide.result.content[0].text.startsWith(`---\nname: ${first}\n`));
assert.ok(guide.result.content.some((c) => c.type === "image" && c.mimeType === "image/png" && c.data.length > 100));
const escape = await ask("tools/call", { name: "get_guide", arguments: { name: "../" + first } });
assert.equal(escape.result.isError, true);
// Search: the first guide's own name finds it, with a step line; nonsense finds nothing.
const word = first.split("-")[0];
const found = await ask("tools/call", { name: "search_guides", arguments: { query: word } });
assert.ok(found.result.content[0].text.includes(`- ${first}:`), "search finds the guide by a word of its name");
const none = await ask("tools/call", { name: "search_guides", arguments: { query: "zzqxv" } });
assert.ok(none.result.content[0].text.startsWith("No shared guide matches"));
// report_stale writes one note in .quick-shot-guide-reviews and refuses bad input.
const { readdirSync, readFileSync, rmSync } = await import("node:fs");
const reviews = join(process.argv[2], ".quick-shot-guide-reviews");
const before = (() => { try { return readdirSync(reviews).length; } catch { return 0; } })();
const reported = await ask("tools/call", { name: "report_stale", arguments: { guide: first, step: 1, note: "The button is now called Export…" } });
assert.ok(reported.result.content[0].text.startsWith("Noted."));
const files = readdirSync(reviews).filter((f) => f.startsWith(first + "-1-"));
assert.equal(readdirSync(reviews).length, before + 1);
const note = JSON.parse(readFileSync(join(reviews, files[files.length - 1]), "utf8"));
assert.deepEqual([note.guide, note.step, note.note], [first, 1, "The button is now called Export…"]);
rmSync(join(reviews, files[files.length - 1]));
for (const bad of [{ guide: "../" + first, step: 1, note: "x" }, { guide: first, step: 0, note: "x" }, { guide: first, step: 1, note: "  " }, { guide: first, step: 999, note: "x" }]) {
  const r = await ask("tools/call", { name: "report_stale", arguments: bad });
  assert.equal(r.result.isError, true, JSON.stringify(bad));
}
const missing = await ask("nope", {});
assert.equal(missing.error.code, -32601);
console.log(`ok: ${first}, ${guide.result.content.filter((c) => c.type === "image").length} screenshots`);
child.kill();
