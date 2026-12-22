#!/usr/bin/env node
// Quick Shot Guide connector: lets an agent ask for the guides Quick Shot Guide keeps in a skills folder.
// A small MCP server over stdio (newline-delimited JSON-RPC 2.0) with no dependencies.
//   node server.mjs <skills folder>      or set QUICKSHOTGUIDE_SKILLS_DIR
// It reads the guides, and writes only one thing: a small note in <folder>/.quick-shot-guide-reviews when an agent
// reports that a guide no longer matches the screen (report_stale). Quick Shot Guide reads those notes and marks the
// step "Needs review". Nothing outside the folder it was given is read or written.
import { readFileSync, readdirSync, existsSync, statSync, mkdirSync, writeFileSync } from "node:fs";
import { join, resolve, sep } from "node:path";
import { createInterface } from "node:readline";

const root = resolve(process.argv[2] || process.env.QUICKSHOTGUIDE_SKILLS_DIR || ".");
const VERSIONS = ["2025-11-25", "2025-06-18", "2025-03-26", "2024-11-05"];
const MAX_IMAGE_BYTES = 4 * 1024 * 1024;

function frontmatter(text) {
  const m = /^---\n([\s\S]*?)\n---\n?/.exec(text);
  const out = {};
  if (!m) return out;
  for (const line of m[1].split("\n")) {
    const i = line.indexOf(":");
    if (i < 1) continue;
    let value = line.slice(i + 1).trim();
    if (value.startsWith('"') && value.endsWith('"')) {
      try { value = JSON.parse(value); } catch { value = value.slice(1, -1); }
    }
    out[line.slice(0, i).trim()] = value;
  }
  return out;
}

// The folders Quick Shot Guide made, from the manifest it keeps beside them. With a manifest, only those are
// served, so other skills in the same folder stay out of it. Without one, every skill folder is served.
function owned() {
  try {
    const folders = JSON.parse(readFileSync(join(root, ".quick-shot-guide-skills.json"), "utf8")).folders;
    return folders && typeof folders === "object" ? new Set(Object.keys(folders)) : null;
  } catch {
    return null;
  }
}

function guides() {
  if (!existsSync(root)) return [];
  const mine = owned();
  return readdirSync(root, { withFileTypes: true })
    .filter((d) => d.isDirectory() && !d.name.startsWith(".") && existsSync(join(root, d.name, "SKILL.md")))
    .filter((d) => !mine || mine.has(d.name))
    .map((d) => {
      const meta = frontmatter(readFileSync(join(root, d.name, "SKILL.md"), "utf8"));
      return { name: d.name, description: String(meta.description || "") };
    })
    .sort((a, b) => a.name.localeCompare(b.name));
}

function folderFor(name) {
  if (typeof name !== "string" || !/^[a-z0-9]([a-z0-9-]*[a-z0-9])?$/.test(name)) return null;
  const dir = resolve(root, name);
  const mine = owned();
  if (mine && !mine.has(name)) return null;
  if (!dir.startsWith(root + sep) || !existsSync(join(dir, "SKILL.md"))) return null;
  return dir;
}

// Words of a text, lower case, accents folded, for search.
function words(text) {
  return String(text).normalize("NFD").replace(/[\u0300-\u036f]/g, "").toLowerCase().split(/[^a-z0-9]+/).filter(Boolean);
}

// Guides matching every word of the query (a word matches the start of a word), best first: the name and
// description count most, then tags, then the steps. Each hit carries the step line that matched.
function search(query) {
  const terms = words(query);
  if (!terms.length) return [];
  const hits = [];
  for (const g of guides()) {
    const text = readFileSync(join(root, g.name, "SKILL.md"), "utf8");
    const steps = text.split("\n").filter((l) => /^\d+\. /.test(l));
    const tags = (/^- Tags: (.*)$/m.exec(text) || [])[1] || "";
    const head = words(g.name + " " + g.description), tagWords = words(tags), all = words(text);
    let score = 0, best = null, found = true;
    for (const t of terms) {
      const has = (ws) => ws.some((w) => w.startsWith(t));
      let s = (has(head) ? 4 : 0) + (has(tagWords) ? 3 : 0);
      const step = steps.find((l) => has(words(l)));
      if (step) { s += 1; best = best || step; }
      if (!s && has(all)) s = 0.5;
      if (!s) { found = false; break; }
      score += s;
    }
    if (found) hits.push({ name: g.name, description: g.description, score, step: best });
  }
  return hits.sort((a, b) => b.score - a.score || a.name.localeCompare(b.name));
}

const tools = [
  {
    name: "list_guides",
    description: "List the step-by-step guides this person has shared from Quick Shot Guide: each one's name and what it is for. Call this first when asked to do a task the way it is done here.",
    inputSchema: { type: "object", properties: {}, additionalProperties: false },
  },
  {
    name: "get_guide",
    description: "Get one Quick Shot guide by name: its rules and its steps, in order. Set screenshots to true to also get the marked screenshot for each step.",
    inputSchema: {
      type: "object",
      properties: {
        name: { type: "string", description: "The guide's name from list_guides." },
        screenshots: { type: "boolean", description: "Also return each step's screenshot. Default false." },
      },
      required: ["name"],
      additionalProperties: false,
    },
  },
  {
    name: "search_guides",
    description: "Search the shared Quick Shot guides by words: their names, what they are for, their tags and their steps. Returns the best matches with the step that matched.",
    inputSchema: {
      type: "object",
      properties: { query: { type: "string", description: "Words to look for, like \"invoice\" or \"reset password\"." } },
      required: ["query"],
      additionalProperties: false,
    },
  },
  {
    name: "report_stale",
    description: "Tell Quick Shot Guide that a step of a guide no longer matches the screen (a button moved, was renamed or is gone). Quick Shot Guide marks the step \"Needs review\" with your note for the person who owns the guide. It changes nothing else.",
    inputSchema: {
      type: "object",
      properties: {
        guide: { type: "string", description: "The guide's name from list_guides." },
        step: { type: "integer", minimum: 1, description: "The step's number, from 1." },
        note: { type: "string", description: "What you saw instead, in a sentence." },
      },
      required: ["guide", "step", "note"],
      additionalProperties: false,
    },
  },
];

function call(name, args) {
  if (name === "list_guides") {
    const all = guides();
    const text = all.length
      ? all.map((g) => `- ${g.name}: ${g.description}`).join("\n")
      : "No guides are shared yet. In Quick Shot Guide, switch a guide on for your agent.";
    return { content: [{ type: "text", text }] };
  }
  if (name === "get_guide") {
    const dir = folderFor(args && args.name);
    if (!dir) return { content: [{ type: "text", text: "No guide has that name. Call list_guides for the names." }], isError: true };
    const content = [{ type: "text", text: readFileSync(join(dir, "SKILL.md"), "utf8") }];
    const assets = join(dir, "assets");
    if (args.screenshots === true && existsSync(assets)) {
      for (const file of readdirSync(assets).filter((f) => /^step-\d+\.png$/.test(f)).sort()) {
        const path = join(assets, file);
        if (statSync(path).size > MAX_IMAGE_BYTES) continue;
        content.push({ type: "text", text: `assets/${file}` });
        content.push({ type: "image", data: readFileSync(path).toString("base64"), mimeType: "image/png" });
      }
    }
    return { content };
  }
  if (name === "search_guides") {
    const hits = search(args && args.query);
    const text = hits.length
      ? hits.slice(0, 10).map((h) => `- ${h.name}: ${h.description}${h.step ? `\n  Step: ${h.step}` : ""}`).join("\n")
      : "No shared guide matches. Call list_guides to see them all.";
    return { content: [{ type: "text", text }] };
  }
  if (name === "report_stale") {
    const dir = folderFor(args && args.guide);
    const step = args && args.step;
    const note = String((args && args.note) || "").trim().slice(0, 500);
    if (!dir) return { content: [{ type: "text", text: "No guide has that name. Call list_guides for the names." }], isError: true };
    if (!Number.isInteger(step) || step < 1) return { content: [{ type: "text", text: "step must be a step number, from 1." }], isError: true };
    if (!note) return { content: [{ type: "text", text: "Say in the note what you saw instead." }], isError: true };
    const count = readFileSync(join(dir, "SKILL.md"), "utf8").split("\n").filter((l) => /^\d+\. /.test(l)).length;
    if (count && step > count) return { content: [{ type: "text", text: `That guide has ${count} steps.` }], isError: true };
    const reviews = join(root, ".quick-shot-guide-reviews");
    mkdirSync(reviews, { recursive: true });
    const date = new Date().toISOString();
    const file = join(reviews, `${args.guide}-${step}-${Date.now()}.json`);
    writeFileSync(file, JSON.stringify({ guide: args.guide, step, note, date }) + "\n");
    return { content: [{ type: "text", text: `Noted. Quick Shot Guide will mark step ${step} of ${args.guide} "Needs review" with your note.` }] };
  }
  return null;
}

function handle(msg) {
  const { id, method, params } = msg;
  const reply = (result) => ({ jsonrpc: "2.0", id, result });
  const fail = (code, message) => ({ jsonrpc: "2.0", id, error: { code, message } });
  if (id === undefined || id === null) return null; // a notification: nothing to answer
  switch (method) {
    case "initialize": {
      const asked = params && params.protocolVersion;
      return reply({
        protocolVersion: VERSIONS.includes(asked) ? asked : VERSIONS[0],
        capabilities: { tools: {} },
        serverInfo: { name: "quick-shot-guide", title: "Quick Shot Guide", version: "0.2.0" },
        instructions: "Guides a person captured with Quick Shot Guide: how tasks are done here, with their rules. List or search them, then get the one that fits before doing the task. Each step says what to check first; if the screen no longer matches, call report_stale and ask the person.",
      });
    }
    case "ping":
      return reply({});
    case "tools/list":
      return reply({ tools });
    case "tools/call": {
      try {
        const result = call(params && params.name, (params && params.arguments) || {});
        return result ? reply(result) : fail(-32602, `Unknown tool: ${params && params.name}`);
      } catch (error) {
        return reply({ content: [{ type: "text", text: `Quick Shot Guide couldn't read that guide: ${error.message}` }], isError: true });
      }
    }
    default:
      return fail(-32601, `Method not found: ${method}`);
  }
}

createInterface({ input: process.stdin, crlfDelay: Infinity }).on("line", (line) => {
  if (!line.trim()) return;
  let msg;
  try { msg = JSON.parse(line); } catch {
    process.stdout.write(JSON.stringify({ jsonrpc: "2.0", id: null, error: { code: -32700, message: "Parse error" } }) + "\n");
    return;
  }
  const out = handle(msg);
  if (out) process.stdout.write(JSON.stringify(out) + "\n");
});
