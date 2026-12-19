"use strict";

// A movie of one live run with a log beside it: what was asked, every command
// and when it ran, what it said, and how it ended. Only when the user turned
// recordings on; the files stay in their folder until they delete them.

const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");

const TRAIL_MS = 1500; // the result stays in the movie for a moment

function defaultFolder() {
  return path.join(os.homedir(), process.platform === "darwin" ? "Movies" : "Videos", "Glide");
}

function expandHome(folder) {
  const text = String(folder || "").trim();
  return text ? path.resolve(text.replace(/^~(?=$|[\\/])/, os.homedir())) : "";
}

function stamp(date = new Date()) {
  const two = (value) => String(value).padStart(2, "0");
  return `${date.getFullYear()}-${two(date.getMonth() + 1)}-${two(date.getDate())} ${two(date.getHours())}.${two(date.getMinutes())}.${two(date.getSeconds())}`;
}

// Starts recording on a running desk. Resolves { ok, file, error, write(event),
// stop() }; a movie that cannot start still leaves the log.
async function startRecording(desk, { folder = "", audio = false, mic = false, name = "Live control" } = {}) {
  const target = expandHome(folder) || defaultFolder();
  await fs.promises.mkdir(target, { recursive: true });
  const base = path.join(target, `${name} ${stamp()}`);
  const file = `${base}.mp4`;
  const logFile = `${base}.jsonl`;
  const began = Date.now();
  const log = fs.createWriteStream(logFile, { flags: "a", mode: 0o600 });
  log.on("error", () => {});
  const write = (event) => { log.write(`${JSON.stringify({ at: Number(((Date.now() - began) / 1000).toFixed(2)), ...event })}\n`); };
  const started = await desk.record(file, { audio, mic });
  write({ type: "recording", started: new Date(began).toISOString(), movie: started.ok ? path.basename(file) : null, ...(started.ok ? {} : { error: started.error }) });
  return {
    ok: started.ok === true,
    file: started.ok ? file : "",
    logFile,
    error: started.ok ? "" : started.error || "The recording did not start.",
    write,
    async stop() {
      let result = { ok: false };
      if (started.ok) {
        await new Promise((resolve) => { setTimeout(resolve, TRAIL_MS); });
        result = await desk.stopRecording();
      }
      await new Promise((resolve) => { log.end(resolve); });
      return { file: result.ok ? file : "", logFile, error: started.ok && !result.ok ? result.error : "" };
    },
  };
}

module.exports = { startRecording, defaultFolder, expandHome };
