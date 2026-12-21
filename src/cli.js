#!/usr/bin/env node
"use strict";

// glide "open Safari and search for flights to Tokyo" --model openrouter:anthropic/claude-haiku-5.5

const { execFile } = require("node:child_process");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { createLiveHost } = require("./host");
const { LiveTasks } = require("./tasks");
const { createModel } = require("./model");

const HOME = process.env.GLIDE_HOME || path.join(os.homedir(), ".glide");

const HELP = `glide: fast live computer use for macOS

Usage: glide "TASK" --model PROVIDER:MODEL [options]
       glide --continue [N]        go on with a paused task (the last one, or number N)
       glide tasks [clear]         earlier tasks; clear removes the finished ones
       glide memory [forget N]     lines it was asked to remember
       glide mcp                   be a tool for Claude (see the README)

  --model SPEC        a tool you already have: claude-code:haiku, codex:gpt-6.1-terra, grok:default,
                      opencode:default
                      or with a key: openai:..., openrouter:..., deepseek:..., anthropic:..., ollama:..., custom:...
  --effort LEVEL      how long such a tool thinks: low (default), medium or high
  --base-url URL      chat completions URL for custom (any OpenAI-compatible server)
  --seconds N         time limit (default 180)
  --fps N             screen pictures per second (default 12; 20+ for games)
  --pointer SPEED     fast | balanced | deliberate (default balanced)
  --on-user stop      end when you touch the mouse or keyboard (default: pause)
  --edge PX           longest picture edge sent to the model (default 1024)
  --no-cursor         don't draw the agent's own cursor
  --no-return         leave the pointer where the work ended
  --instructions TEXT what to follow in every run (or @FILE)
  --save-folder DIR   where new files go
  --no-check          skip the second look at clicks like Send, Pay and Delete
  --record            save a movie of the run and a log (default folder ~/Movies/Glide)
  --record-folder DIR, --record-audio, --record-mic
  --hear COMMAND      tell the model what the Mac plays; COMMAND turns {file} (a 16 kHz WAV) into text
  --json              print the result as JSON

While it runs, type a line and press Enter to steer it ("use the blue one instead").
Start the line with + to add a separate task for afterwards.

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
    else if (arg === "--effort") options.effort = next();
    else if (arg === "--seconds") options.seconds = Number(next());
    else if (arg === "--fps") options.fps = Number(next());
    else if (arg === "--pointer") options.pointer = next();
    else if (arg === "--on-user") options.onUser = next();
    else if (arg === "--edge") options.edge = Number(next());
    else if (arg === "--instructions") options.instructions = next();
    else if (arg === "--save-folder") options.saveFolder = next();
    else if (arg === "--record-folder") { options.recordFolder = next(); options.record = true; }
    else if (arg === "--record-audio") options.recordAudio = options.record = true;
    else if (arg === "--record-mic") options.recordMic = options.record = true;
    else if (arg === "--record") options.record = true;
    else if (arg === "--hear") options.hear = next();
    else if (arg === "--continue") { options.resume = "last"; if (/^\d+$/.test(argv[index + 1] || "")) options.resume = Number(next()); }
    else if (arg === "--json") options.json = true;
    else if (arg === "--no-cursor") options.cursor = false;
    else if (arg === "--no-return") options.returnPointer = false;
    else if (arg === "--no-check") options.check = false;
    else if (arg === "-h" || arg === "--help") options.help = true;
    else rest.push(arg);
  }
  options.words = rest;
  options.task = rest.join(" ").trim();
  return options;
}

// `glide tasks` and `glide memory`: what is kept in ~/.glide/tasks.json.
// Returns the lines to print, or null when the words are a task for the screen.
function keptCommand(words, tasks) {
  const [verb, action = "", number = ""] = words;
  if (verb === "tasks" && words.length === 1) {
    const all = tasks.list();
    return all.length ? all.map((task) => `${String(task.id).padStart(4)}  ${task.state.padEnd(7)} ${task.title}${task.state === "paused" && task.reason ? ` (${task.reason})` : task.summary ? `: ${task.summary}` : ""}`) : ["No tasks yet."];
  }
  if (verb === "tasks" && action === "clear" && words.length === 2) { tasks.clearFinished(); return ["Finished tasks are gone."]; }
  if (verb === "memory" && words.length === 1) return tasks.preferences().length ? tasks.preferences().map((text, index) => `${String(index + 1).padStart(4)}  ${text}`) : ["Nothing yet. Say \"remember that ...\" in a task."];
  if (verb === "memory" && action === "forget" && /^\d+$/.test(number) && words.length === 3) return [tasks.forget(Number(number)) ? "Forgotten." : `There is no line ${number}.`];
  return null;
}

// 16-bit mono PCM with a WAV header.
function wav(pcm, rate = 16000) {
  const header = Buffer.alloc(44);
  header.write("RIFF", 0); header.writeUInt32LE(36 + pcm.length, 4); header.write("WAVEfmt ", 8);
  header.writeUInt32LE(16, 16); header.writeUInt16LE(1, 20); header.writeUInt16LE(1, 22);
  header.writeUInt32LE(rate, 24); header.writeUInt32LE(rate * 2, 28); header.writeUInt16LE(2, 32); header.writeUInt16LE(16, 34);
  header.write("data", 36); header.writeUInt32LE(pcm.length, 40);
  return Buffer.concat([header, pcm]);
}

// Runs the user's own speech-to-text command on one piece of sound.
function transcriber(command) {
  return async (pcm) => {
    const folder = await fs.promises.mkdtemp(path.join(os.tmpdir(), "glide-sound-"));
    const file = path.join(folder, "sound.wav");
    try {
      await fs.promises.writeFile(file, wav(pcm));
      const line = command.includes("{file}") ? command.replaceAll("{file}", `'${file}'`) : `${command} '${file}'`;
      return await new Promise((resolve) => { execFile("/bin/sh", ["-c", line], { timeout: 30000 }, (error, out) => resolve(error ? "" : String(out).replace(/\s+/g, " ").trim())); });
    } finally { await fs.promises.rm(folder, { recursive: true, force: true }); }
  };
}

function readInstructions(text) {
  const value = String(text || "");
  return value.startsWith("@") ? fs.readFileSync(value.slice(1), "utf8") : value;
}

async function main() {
  if (process.argv.length === 3 && process.argv[2] === "mcp") { await require("./mcp").main(); return; }
  const options = parseArgs(process.argv.slice(2));
  if (options.help) { console.log(HELP); return; }
  const tasks = new LiveTasks({ file: path.join(HOME, "tasks.json") });
  const kept = keptCommand(options.words, tasks);
  if (kept) { console.log(kept.join("\n")); return; }
  let taskId = null;
  if (options.resume) {
    const paused = tasks.list("paused");
    const task = options.resume === "last" ? paused.at(-1) : paused.find((item) => item.id === options.resume);
    if (!task) throw new Error(options.resume === "last" ? "There is no paused task." : `Task ${options.resume} is not paused.`);
    taskId = task.id;
    options.task = options.task || task.request;
  }
  if (!options.task) { console.log(HELP); process.exitCode = 1; return; }
  if (process.platform !== "darwin") throw new Error("Glide runs on macOS 13 or later.");
  const helper = path.join(__dirname, "..", "bin", "livedesk");
  if (!fs.existsSync(helper)) throw new Error("Build the native helper first: ./build.sh");
  const model = createModel({ spec: options.model || process.env.GLIDE_MODEL, baseUrl: options.baseUrl, reasoning: options.effort });
  const host = createLiveHost({
    helperPath: () => helper,
    tasks,
    transcribe: options.hear ? transcriber(options.hear) : null,
    capture: { maxEdge: options.edge, agentCursor: options.cursor !== false },
    getSettings: () => ({
      liveInstructions: readInstructions(options.instructions),
      liveSaveFolder: options.saveFolder || "",
      liveSafetyCheck: options.check !== false,
      liveReturnPointer: options.returnPointer !== false,
      liveRecordings: options.record === true,
      liveRecordingFolder: options.recordFolder || "",
      liveRecordAudio: options.recordAudio === true,
      liveRecordMic: options.recordMic === true,
      liveHearsMac: Boolean(options.hear),
    }),
  });
  const controller = new AbortController();
  process.on("SIGINT", () => controller.abort());
  // Each line typed in the terminal goes to the running session.
  if (process.stdin.isTTY) {
    process.stdin.setEncoding("utf8");
    let pending = "";
    process.stdin.on("data", (chunk) => {
      pending += chunk;
      let index;
      while ((index = pending.indexOf("\n")) >= 0) {
        const line = pending.slice(0, index).trim();
        pending = pending.slice(index + 1);
        if (line.startsWith("+")) host.queue(line.slice(1).trim());
        else if (line) host.steer(line);
      }
    });
  }
  try {
    const result = await host.run({
      task: options.task,
      taskId,
      maxSeconds: options.seconds,
      pointerSpeed: options.pointer,
      onUserInput: options.onUser === "stop" ? "stop" : "pause",
      fps: Math.max(2, Math.min(30, options.fps || 12)),
      ...(process.stdin.isTTY && !options.json ? {} : { askMs: 0 }),
    }, {
      model,
      signal: controller.signal,
      onEvent: (event) => {
        if (options.json) return;
        if (event.type === "action") process.stdout.write(`${event.ok ? "  " : "✗ "}${event.line}\n`);
        else if (event.type === "say") process.stdout.write(`» ${event.text}\n`);
        else if (event.type === "question") process.stdout.write(`? ${event.text}${event.choices.length ? ` (${event.choices.join(" / ")})` : ""}  Type your answer:\n`);
        else if (event.type === "remembered") process.stdout.write(`· Remembered: ${event.text}\n`);
        else if (event.type === "status" && event.message) process.stdout.write(`· ${event.message}\n`);
      },
    });
    if (options.json) console.log(JSON.stringify(result, null, 2));
    else {
      console.log(`\n${result.status}: ${result.summary}`);
      const t = result.timing;
      if (t) console.log(`${t.actions} actions in ${(t.elapsedMs / 1000).toFixed(1)} s · ${t.replies} replies · first token ${t.medianFirstTokenMs ?? "-"} ms (median) · action ${t.medianActionMs ?? "-"} ms (median)`);
      if (result.recording?.file || result.recording?.log) console.log(`Recording: ${result.recording.file || result.recording.log}`);
      const paused = result.taskId != null && tasks.get(result.taskId)?.state === "paused";
      if (paused) console.log(`To go on: glide --continue ${result.taskId}`);
    }
    process.exitCode = result.status === "done" ? 0 : 2;
    process.stdin.pause();
    if (host.marksUp()) {
      // What it pointed out stays up long enough to read: until a click, a
      // scroll, Esc twice, a changed screen, or the time is over.
      if (!options.json) console.log(`The marks stay for up to ${Math.round(result.marksStayMs / 1000)} s; click to clear them.`);
      while (host.marksUp() && !controller.signal.aborted) await new Promise((resolve) => setTimeout(resolve, 100));
    }
  } finally {
    host.dispose();
    model.dispose?.();
    process.stdin.pause();
  }
}

if (require.main === module) main().catch((error) => { console.error(error.message || error); process.exit(1); });

module.exports = { parseArgs, keptCommand, transcriber, wav };
