#!/usr/bin/env node
"use strict";

// glide "open Safari and search for flights to Tokyo" --model openrouter:anthropic/claude-haiku-5.5

const path = require("node:path");
const fs = require("node:fs");
const { LiveDesk } = require("./desk");
const { LiveControlSession } = require("./loop");
const { createModel } = require("./model");

const HELP = `glide: fast live computer use for macOS

Usage: glide "TASK" --model PROVIDER:MODEL [options]

  --model SPEC        openai:..., openrouter:..., deepseek:..., anthropic:..., ollama:..., custom:...
  --base-url URL      chat completions URL for custom (any OpenAI-compatible server)
  --seconds N         time limit (default 180)
  --fps N             screen pictures per second (default 12; 20+ for games)
  --pointer SPEED     fast | balanced | deliberate (default balanced)
  --on-user stop      end when you touch the mouse or keyboard (default: pause)
  --edge PX           longest picture edge sent to the model (default 1024)
  --no-cursor         don't draw the agent's own cursor
  --json              print the result as JSON

While it runs, type a line and press Enter to steer it ("use the blue one instead").

Keys come from OPENAI_API_KEY, OPENROUTER_API_KEY, DEEPSEEK_API_KEY, ANTHROPIC_API_KEY or GLIDE_API_KEY.
Your mouse, keys and scrolling come first: Glide waits and then carries on.
Press Escape twice to stop.`;

function parseArgs(argv) {
  const options = { seconds: 180, fps: 12, pointer: "balanced", onUser: "pause", edge: 1024, json: false };
  const rest = [];
  for (let index = 0; index < argv.length; index += 1) {
    const arg = argv[index];
    const next = () => argv[++index];
    if (arg === "--model") options.model = next();
    else if (arg === "--base-url") options.baseUrl = next();
    else if (arg === "--seconds") options.seconds = Number(next());
    else if (arg === "--fps") options.fps = Number(next());
    else if (arg === "--pointer") options.pointer = next();
    else if (arg === "--on-user") options.onUser = next();
    else if (arg === "--edge") options.edge = Number(next());
    else if (arg === "--json") options.json = true;
    else if (arg === "--no-cursor") options.cursor = false;
    else if (arg === "-h" || arg === "--help") options.help = true;
    else rest.push(arg);
  }
  options.task = rest.join(" ").trim();
  return options;
}

async function main() {
  const options = parseArgs(process.argv.slice(2));
  if (options.help || !options.task) { console.log(HELP); process.exit(options.help ? 0 : 1); }
  if (process.platform !== "darwin") { console.error("Glide runs on macOS 13 or later."); process.exit(1); }
  const helperPath = path.join(__dirname, "..", "bin", "livedesk");
  if (!fs.existsSync(helperPath)) { console.error("Build the native helper first: ./build.sh"); process.exit(1); }
  const model = createModel({ spec: options.model || process.env.GLIDE_MODEL, baseUrl: options.baseUrl });
  const desk = new LiveDesk({ helperPath });
  const fps = Math.max(2, Math.min(30, options.fps || 12));
  const session = new LiveControlSession({
    desk,
    model,
    options: {
      maxSeconds: options.seconds,
      pointerPreset: options.pointer,
      onUserInput: options.onUser === "stop" ? "stop" : "pause",
      imagesKept: fps >= 20 ? 2 : 1,
      capture: { fps, maxEdge: options.edge, quality: 0.55, textDelayUs: 250, displays: "all", agentCursor: options.cursor !== false },
    },
    onEvent: (event) => {
      if (options.json) return;
      if (event.type === "action") process.stdout.write(`${event.ok ? "  " : "✗ "}${event.line}\n`);
      else if (event.type === "say") process.stdout.write(`» ${event.text}\n`);
      else if (event.type === "status") process.stdout.write(`· ${event.message}\n`);
    },
  });
  const controller = new AbortController();
  process.on("SIGINT", () => controller.abort());
  // Steering: each line typed in the terminal goes to the running session.
  if (process.stdin.isTTY) {
    process.stdin.setEncoding("utf8");
    let pending = "";
    process.stdin.on("data", (chunk) => {
      pending += chunk;
      let index;
      while ((index = pending.indexOf("\n")) >= 0) {
        const line = pending.slice(0, index).trim();
        pending = pending.slice(index + 1);
        if (line) session.steer(line);
      }
    });
  }
  try {
    const result = await session.run({ task: options.task, signal: controller.signal });
    if (options.json) console.log(JSON.stringify(result, null, 2));
    else {
      const t = result.timing;
      console.log(`\n${result.status}: ${result.summary}`);
      console.log(`${t.actions} actions in ${(t.elapsedMs / 1000).toFixed(1)} s · ${t.replies} replies · first token ${t.medianFirstTokenMs ?? "-"} ms (median) · action ${t.medianActionMs ?? "-"} ms (median)`);
    }
    process.exitCode = result.status === "done" ? 0 : 2;
    process.stdin.pause();
    if (result.status === "done" && result.marks) {
      // What it pointed out stays up long enough to read: until a click, a
      // scroll, Esc twice, a changed screen, or the time is over.
      if (!options.json) console.log(`The marks stay for up to ${Math.round(result.marksStayMs / 1000)} s; click to clear them.`);
      desk.linger(result.marksStayMs);
      while (!desk.closed && !controller.signal.aborted) await new Promise((resolve) => setTimeout(resolve, 100));
    }
  } finally {
    desk.stop();
    process.stdin.pause();
  }
}

main().catch((error) => { console.error(error.message || error); process.exit(1); });
