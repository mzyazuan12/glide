"use strict";

// The engine behind the Glide bar (native/glide-bar.swift). The bar starts this
// when somebody types or talks, and the two exchange one JSON object per line.
//
// From the bar:  setup, prepare, voice (somebody talks or stopped), words
//                (what was heard), settled, submit, compose, stop
// To the bar:    state, heard, step, said, tasks, settle

const path = require("node:path");
const os = require("node:os");
const { createLiveHost } = require("./host");
const { createModel } = require("./model");
const { LiveTasks } = require("./tasks");

const EARLY_WORDS = 3;      // words of a spoken task before the screen is made ready for it
const SETTLE_MS = 160;      // quiet this long: the recogniser reads out what it has for good
const PAUSE_MS = 400;       // quiet this long: the sentence is over
const UNFINISHED_MS = 1100; // more patience when the sentence clearly goes on
const RUN_SECONDS = 300;

const STOP = /^(?:(?:ok(?:ay)?|no|wait|please|glide|hey)[, ]+)*(?:stop|cancel|abort|quit|halt|never ?mind|forget it)(?: (?:it|that|this|now|everything|glide|please))*$/i;
const FILLER = /^(?:u+h+|u+m+|h+m+|mm+-?h*m*|ah+|oh+|er+|ok(?:ay)?|yeah|right|alright|thanks?(?: you)?|cool|nice|good|great)$/i;
const UNFINISHED = /(?:[,:;…]|\b(?:and|or|but|then|to|the|a|an|of|in|on|at|for|with|from|my|your|this|that|into|called|named|um+|uh+|so|because|if|when))$/i;

const plain = (text) => String(text || "").replace(/[.!?。！？]+$/u, "").trim();
const isStop = (text) => STOP.test(plain(text));
const isFiller = (text) => plain(text).split(/[,.]\s*|\s+/).filter(Boolean).every((word) => FILLER.test(word));
const isUnfinished = (text) => { const words = String(text || "").trim(); return !/[.!?。！？]$/u.test(words) && UNFINISHED.test(words) || /[,:;…]$/.test(words); };
const wordCount = (text) => (String(text || "").match(/[\p{L}\p{N}]+/gu) || []).length;
const joined = (a, b) => (a && b && !/\s$/.test(a) && !/^\s/.test(b) && /[\p{Script=Latin}\d.,!?]$/u.test(a) ? `${a} ${b}` : `${a}${b}`);

const KEY_NAMES = { cmd: "⌘", command: "⌘", shift: "⇧", alt: "⌥", option: "⌥", opt: "⌥", ctrl: "⌃", control: "⌃", return: "↩", enter: "↩", tab: "⇥", escape: "esc", esc: "esc", delete: "⌫", backspace: "⌫", space: "space", up: "↑", down: "↓", left: "←", right: "→" };

// What a command line does, in words a person would use. "" for lines that
// change nothing on screen.
function stepText(line) {
  const text = String(line || "").trim();
  const [, op = "", rest = ""] = /^(\S+)\s*(.*)$/s.exec(text) || [];
  const words = rest.replace(/\s+/g, " ").trim();
  const short = words.length > 44 ? `${words.slice(0, 43).trimEnd()}…` : words;
  switch (op.toLowerCase()) {
    case "click": return /\bright\b/.test(rest) ? "Right-click" : /\bx2\b/.test(rest) ? "Double-click" : "Click";
    case "double": return "Double-click";
    case "drag": return "Drag";
    case "scroll": return "Scroll";
    case "text": case "paste": return words ? `Type “${short}”` : "Type";
    case "open": return words ? `Open ${short}` : "Open";
    case "key": case "hold": return `Press ${words.split(" ")[0].split("+").map((key) => KEY_NAMES[key.toLowerCase()] || key.toUpperCase()).join("")}`;
    case "read": case "inspect": case "peek": return "Look closer";
    case "wait": case "sleep": return "Wait";
    default: return "";
  }
}

class Bar {
  constructor({ createHost, send, setTimer = setTimeout, clearTimer = clearTimeout, now = () => performance.now() }) {
    this.createHost = createHost;
    this.send = send;
    this.setTimer = setTimer;
    this.clearTimer = clearTimer;
    this.now = now;
    this.quietSince = 0;
    this.host = null;
    this.setupError = "";
    this.running = false;
    this.listening = false; // the run started before the user had finished talking
    this.settled = "";      // words that will not change any more, not yet used
    this.guess = "";        // the newest words, which still may
    this.talking = false;
    this.asking = false;    // the model has put a question to the user
    this.waited = false;    // the sentence was unfinished and got more time already
    this.timer = null;
  }

  get words() { return joined(this.settled, this.guess).replace(/^[\s.,;:…–—-]+/, "").trim(); }

  receive(message) {
    switch (message?.type) {
      case "setup": this.#setup(message); break;
      case "prepare": this.host?.prewarm(); break;
      case "voice": this.#voice(message.on === true); break;
      case "words": this.#heard(message); break;
      case "settled": this.#settled(); break;
      case "quiet": this.#reset(); if (this.listening) this.host?.stop(); break; // the microphone was switched off
      case "submit": this.#submit(message.text, { later: message.later === true }); break;
      case "compose": if (this.running && !this.listening) this.host.compose(message.on === true); break;
      case "stop": this.#reset(); this.host?.stop(); break;
      default: break;
    }
  }

  #setup(message) {
    if (this.running) return;
    this.host?.dispose();
    this.host = null;
    this.setupError = "";
    try { this.host = this.createHost(message, (event) => this.#event(event)); } catch (error) { this.setupError = String(error?.message || error); }
    this.send({ type: "ready", error: this.setupError });
  }

  #reset() {
    this.clearTimer(this.timer);
    this.timer = null;
    this.settled = "";
    this.guess = "";
  }

  #voice(on) {
    this.talking = on;
    if (on) this.waited = false;
    this.clearTimer(this.timer);
    this.timer = null;
    if (on) { if (!this.running) this.host?.prewarm(); return; }
    this.quietSince = this.now();
    if (this.words) this.#after(SETTLE_MS);
  }

  // Asks for the last words, unless somebody is talking again by then.
  #after(ms) {
    this.clearTimer(this.timer);
    this.timer = this.setTimer(() => { this.timer = null; if (!this.talking && this.words) this.send({ type: "settle" }); }, ms);
  }

  // `final` words stay as they are; `guess` replaces the guess before it.
  #heard({ final = "", guess = "" }) {
    this.settled = joined(this.settled, final);
    this.guess = guess;
    const words = this.words;
    this.send({ type: "heard", text: words, sure: Math.max(0, words.length - this.guess.trim().length) });
    if (!words) return;
    if (this.listening) this.host.hear(words);
    else if (!this.running && wordCount(words) >= EARLY_WORDS && !isStop(words)) this.#run(words, { listening: true });
    if (!this.talking && !this.timer) this.#after(SETTLE_MS);
  }

  // The recogniser has read out everything it had. Is that the whole sentence?
  #settled() {
    if (this.talking) return;
    const words = this.words;
    if (!words) return;
    const left = PAUSE_MS - (this.now() - this.quietSince);
    if (left > 5) { this.clearTimer(this.timer); this.timer = this.setTimer(() => { this.timer = null; this.#settled(); }, left); return; }
    if (isUnfinished(words) && !this.waited) { this.waited = true; this.#after(UNFINISHED_MS); return; }
    this.waited = false;
    this.#reset();
    this.#spoken(words);
  }

  #spoken(words) {
    if (this.asking && !/^(?:stop|cancel)/i.test(words)) { this.#answer(words, { spoken: true }); return; }
    if (isStop(words)) { this.host?.stop(); this.send({ type: "heard", text: "" }); return; }
    if (this.listening) { this.listening = false; this.host.hear(words, { final: true, spoken: true }); this.send({ type: "state", state: "running", task: words }); return; }
    if (isFiller(words) && !this.asking) { this.send({ type: "heard", text: "" }); return; }
    if (this.running) { this.host.steer(words, { spoken: true }); this.send({ type: "state", state: "running", change: words }); return; }
    this.#run(words, { spoken: true });
  }

  #answer(text, options) {
    this.asking = false;
    this.host.steer(text, options);
    this.send({ type: "state", state: "running", answer: text });
  }

  #submit(value, { later }) {
    const text = String(value || "").trim();
    if (!text) { if (this.running) this.host.compose(false); return; }
    if (this.asking) { this.#answer(text); return; }
    if (this.running && !this.listening) {
      if (isStop(text)) this.host.stop();
      else if (later) this.host.queue(text);
      else { this.host.steer(text); this.send({ type: "state", state: "running", change: text }); }
      return;
    }
    this.#reset();
    if (this.listening) { this.listening = false; this.host.hear(text, { final: true }); this.send({ type: "state", state: "running", task: text }); return; }
    this.#run(text);
  }

  async #run(task, { listening = false, spoken = false } = {}) {
    if (!this.host) { this.send({ type: "state", state: "setup", text: this.setupError }); return; }
    this.running = true;
    this.listening = listening;
    this.send({ type: "state", state: listening ? "listening" : "running", task: listening ? "" : task });
    let result;
    try { result = await this.host.run({ task, listening, spoken, maxSeconds: RUN_SECONDS }); } catch (error) { result = { status: "error", summary: String(error?.message || error) }; }
    this.running = false;
    this.listening = false;
    this.asking = false;
    const waiting = this.words;
    this.send({ type: "state", state: "finished", outcome: result.status, text: result.summary || "", code: result.code || "", seconds: result.timing ? Math.round(result.timing.elapsedMs / 100) / 10 : null, actions: result.timing?.actions ?? null });
    // Somebody was already saying the next thing.
    if (waiting && !this.talking) this.#after(SETTLE_MS);
  }

  #event(event) {
    if (event.type === "action") { const text = event.ok ? stepText(event.line) : ""; if (text) this.send({ type: "step", text }); }
    else if (event.type === "say") this.send({ type: "said", text: event.text });
    else if (event.type === "question") { this.asking = true; this.send({ type: "state", state: "question", text: event.text, choices: event.choices }); }
    else if (event.type === "status" && event.status === "answered") { if (this.asking) { this.asking = false; this.send({ type: "state", state: "running" }); } }
    else if (event.type === "tasks") this.send({ type: "tasks", waiting: event.tasks.filter((task) => task.state === "queued").map((task) => task.title) });
    else if (event.type === "status" && event.status === "approval") this.send({ type: "state", state: "asking", text: event.message });
    else if (event.type === "status" && ["review", "queued", "next_task", "recording_failed"].includes(event.status)) this.send({ type: "step", text: event.message });
  }

  dispose() { this.#reset(); this.host?.dispose(); this.host = null; }
}

function realHost(message, onEvent) {
  const model = createModel({ spec: message.model, apiKey: message.key || "", baseUrl: message.baseUrl || "" });
  const home = process.env.GLIDE_HOME || path.join(os.homedir(), ".glide");
  const host = createLiveHost({
    helperPath: () => message.helper || path.join(__dirname, "..", "bin", "livedesk"),
    createModel: () => model,
    excludePids: () => (message.pid ? [message.pid] : []), // the bar is never in the picture
    tasks: new LiveTasks({ file: path.join(home, "tasks.json") }),
    getSettings: () => ({ liveInstructions: message.instructions || "" }),
  });
  host.onEvent(onEvent);
  return { ...host, run: (args) => host.run(args, { model }) };
}

function main() {
  const send = (message) => process.stdout.write(`${JSON.stringify(message)}\n`);
  const bar = new Bar({ createHost: realHost, send });
  const leave = () => { bar.dispose(); setTimeout(() => process.exit(0), 150); };
  let pending = "";
  process.stdin.setEncoding("utf8");
  process.stdin.on("data", (chunk) => {
    pending += chunk;
    let index;
    while ((index = pending.indexOf("\n")) >= 0) {
      const line = pending.slice(0, index);
      pending = pending.slice(index + 1);
      let message = null;
      try { message = JSON.parse(line); } catch { /* not for us */ }
      if (message) bar.receive(message);
    }
  });
  process.stdin.on("end", leave); // the bar is gone
  process.on("SIGTERM", leave);
}

if (require.main === module) main();

module.exports = { Bar, stepText, isStop, isFiller, isUnfinished };
