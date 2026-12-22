"use strict";

// The game player: for games that go on by themselves and are over in the time
// a model needs for one answer. A small trained network looks at every picture
// (native/player.m, a few milliseconds each), runner.js decides on the key.
// It knows one kind of game so far: running or riding away from the camera on
// three lanes, like Subway Surfers. It says so when the game is another one.
//
// It costs nothing while it is not used: the network, the second look at the
// screen and the thread this runs in start with play and end with it.

const fs = require("node:fs");
const path = require("node:path");
const { spawn } = require("node:child_process");
const { EventEmitter } = require("node:events");
const { Worker, isMainThread, parentPort, workerData } = require("node:worker_threads");
const { makeRunner } = require("./runner");

// What it does with what it sees. see(numbers, t) -> { key?, event? }.
//   event  "knows": this is its kind of game; "lost": a run ended (seconds);
//          "strange": the keys do something else here; "again": look anew for
//          the place of the game
class Play {
  constructor() {
    this.runner = makeRunner();
    this.known = false;
    this.hits = 0;
    this.misses = 0;
    this.sure = 0;          // looks in a row in which the game ran
    this.at = -1;
    this.reset();
  }

  reset() { this.runner.reset(); this.since = null; this.lost = null; this.asked = 0; this.askedAt = -9; }

  get playing() { return this.since != null; }

  see(numbers, t) {
    const { runner } = this;
    const dt = this.at < 0 ? 0 : t - this.at;
    this.at = t;
    const sure = runner.sure(numbers);
    if (!this.known) {
      if (sure > 0.9) { this.hits += 1; this.misses = 0; } else { this.hits = Math.max(0, this.hits - 2); this.misses += 1; }
      runner.see(numbers, t);
      if (this.hits < 24) return this.misses >= 40 ? this.#again() : {};
      this.known = true;
      this.misses = 0;
      return { event: "knows" };
    }
    // A menu or another page is there: the game may come back somewhere else.
    if (sure > 0.5) this.misses = 0; else if ((this.misses += 1) > 240) return this.#again();
    const runs = runner.see(numbers, t);
    if (runner.strange()) return { event: "strange" };
    if (runs) {
      this.sure += 1;
      if (this.sure < 5) return {};
      if (this.since == null) this.since = t;
      this.lost = null; this.asked = 0;
      const key = runner.next(t);
      if (!key) return {};
      runner.did(key, t);
      return { key };
    }
    this.sure = 0;
    if (this.since == null && this.lost == null) return {};
    if (this.since != null) {
      if (this.lost == null) this.lost = t;
      if (t - this.lost < 1.2) return {};
      const seconds = Math.max(0, this.lost - this.since);
      this.since = null;
      return { event: "lost", seconds };
    }
    // The next run starts by itself. First the offer to go on for a price has
    // to pass.
    if (t - this.lost > 7.5 && this.asked < 12 && t - this.askedAt > 1.5 && dt < 1) { this.asked += 1; this.askedAt = t; return { key: "space" }; }
    return {};
  }

  #again() { this.misses = 0; this.hits = 0; return { event: "again" }; }
}

// Takes the helper's packets apart: a 32-bit length, a letter, the content.
function unpack(onJson, onNumbers) {
  let have = Buffer.alloc(0);
  return (chunk) => {
    have = have.length ? Buffer.concat([have, chunk]) : chunk;
    while (have.length >= 4) {
      const end = 4 + have.readUInt32LE(0);
      if (have.length < end) return;
      const kind = have[4];
      if (kind === 74) { try { onJson(JSON.parse(have.toString("utf8", 5, end))); } catch { /* not for us */ } }
      else if (kind === 78) onNumbers(new Float32Array(new Uint8Array(have.subarray(13, end)).buffer), have.readDoubleLE(5));
      have = have.subarray(end);
    }
  };
}

// The thread beside the engine, so that a picture for the model never holds up
// a jump.
function work({ helper, model, display, exclude }) {
  const tell = (message) => parentPort.postMessage(message);
  const child = spawn(helper, [model], { stdio: ["pipe", "pipe", "ignore"] });
  const send = (message) => { if (child.stdin.writable) child.stdin.write(`${JSON.stringify(message)}\n`); };
  const play = new Play();
  child.stdin.on("error", () => {});
  child.on("error", (error) => tell({ type: "gone", error: error.message }));
  child.on("close", () => tell({ type: "gone", error: "It stopped by itself." }));
  child.stdout.on("data", unpack((message) => {
    if (message.ev === "ready") tell({ type: "ready" });
    else if (message.ev === "error") tell({ type: "gone", error: message.error });
  }, (numbers, t) => {
    const before = play.playing;
    const { key, event, seconds } = play.see(numbers, t);
    if (key) send({ op: "key", name: key, ms: 45 });
    if (event === "again") send({ op: "stage" });
    else if (event) tell({ type: event, seconds });
    if (play.playing !== before) tell({ type: "playing", on: play.playing });
  }));
  parentPort.on("message", (message) => { if (message === "stop") { child.stdin.end(); child.once("close", () => process.exit(0)); setTimeout(() => { child.kill("SIGKILL"); process.exit(0); }, 600); } else if (message === "again") send({ op: "stage" }); });
  send({ op: "start", display, exclude });
}

// What the live loop holds. Events: "change" whenever something is worth telling.
class Player extends EventEmitter {
  constructor({ helper, model, display = 0, exclude = [], now = () => Date.now(), start = null }) {
    super();
    Object.assign(this, { helper, model, display, exclude, now });
    this.state = "starting";  // starting, looking, playing, between, over
    this.runs = [];
    this.why = "";
    this.changedAt = now();
    this.startedAt = now();
    this.start = start || ((data) => new Worker(__filename, { workerData: { gamePlayer: data } }));
  }

  // Resolves when it watches the screen. The first time on a Mac takes some
  // seconds: macOS prepares the network for the Neural Engine once.
  open(timeoutMs = 25000) {
    return new Promise((resolve) => {
      const done = () => { clearTimeout(timer); this.off("change", check); resolve(this.state === "over" ? { ok: false, error: this.why } : { ok: true }); };
      const check = () => { if (this.state !== "starting") done(); };
      const timer = setTimeout(() => { this.stop("The game player did not start in time."); done(); }, timeoutMs);
      this.on("change", check);
      this.worker = this.start({ helper: this.helper, model: this.model, display: this.display, exclude: this.exclude });
      this.worker.on("message", (message) => this.#hear(message));
      this.worker.on("error", (error) => this.stop(error.message));
    });
  }

  #hear(message) {
    if (this.state === "over") return;
    if (message.type === "gone") { this.stop(message.error || "The game player stopped."); return; }
    if (message.type === "strange") { this.stop("It only looked like a game the player knows: left and right do something else here."); return; }
    if (message.type === "ready") this.state = "looking";
    else if (message.type === "knows") { this.knows = true; this.state = "between"; }
    else if (message.type === "playing") this.state = message.on ? "playing" : "between";
    else if (message.type === "lost") { this.runs.push(Math.round((message.seconds || 0) * 10) / 10); this.state = "between"; }
    this.changedAt = this.now();
    this.emit("change", message);
  }

  // A key was pressed that may have started the game: look for it afresh.
  again() { if (this.state === "looking") this.worker?.postMessage("again"); }

  stop(why = "") {
    if (this.state === "over") return;
    this.state = "over";
    this.why = why;
    const { worker } = this;
    worker?.postMessage("stop"); // lets its keys go, then both end
    this.emit("change", { type: "over" });
  }
}

// macOS prepares the network once for every new copy of Glide, which takes some
// seconds. Done while the person still talks, the game does not wait for it.
let warmed = false;
function warmPlayer(helperPath) {
  const files = warmed ? null : playerFiles(helperPath);
  if (!files) return false;
  warmed = true;
  const child = spawn(files.helper, [files.model, "pictures"], { stdio: "ignore" });
  child.on("error", () => {});
  child.unref();
  return true;
}

// Beside the other helper, with its network. Null when this build has none.
function playerFiles(helperPath) {
  const folder = path.dirname(helperPath);
  const files = { helper: path.join(folder, "player"), model: path.join(folder, "runner-sight.mlmodelc") };
  return fs.existsSync(files.helper) && fs.existsSync(files.model) ? files : null;
}

if (!isMainThread && workerData?.gamePlayer) work(workerData.gamePlayer);

module.exports = { Player, Play, playerFiles, warmPlayer, unpack };
