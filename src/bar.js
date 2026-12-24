"use strict";

// The engine behind the Glide app (native/app). The app starts this when
// somebody types or talks, and the two exchange one JSON object per line.
//
// From the app:  find (which AI tools are here), setup, prepare, voice (somebody talks or stopped),
//                words (the sentence so far), settled (its final words), typing (the microphone went
//                off for it), quiet, submit, compose, stop
// To the app:    found, state, kept (sentences still waiting for the rest), clear, settle (close the
//                sentence), cursor (where the pointer is), marks (they are gone), step, said, tasks

const path = require("node:path");
const os = require("node:os");
const { createLiveHost } = require("./host");
const { createModel } = require("./model");
const { findAgents } = require("./agents");
const { LiveTasks } = require("./tasks");
const { questionInProgress } = require("./answers");
const { launchRequest } = require("./launch");
const { clickRequest, startsWithClick } = require("./live-click");

const EARLY_WORDS = 3;      // words of a spoken task before the screen is made ready for it
const PAUSE_MS = 230;       // the microphone has already measured 250 ms of quiet
const UNFINISHED_MS = 1500; // more patience when it clearly goes on
const DICTATION_MS = 520; // room to breathe during longer messages
const STILL_MS = 1300;      // no new word for this long: the sentence is over, whatever else can be heard
const RUN_SECONDS = 300;

const STOP = /^(?:(?:ok(?:ay)?|no|wait|please|glide|hey)[, ]+)*(?:stop|cancel|abort|quit|halt|never ?mind|forget it)(?: (?:it|that|this|now|everything|glide|please))*$/i;
const FILLER = /^(?:u+h+|u+m+|h+m+|mm+-?h*m*|ah+|oh+|er+|ok(?:ay)?|yeah|right|alright|thanks?(?: you)?|cool|nice|good|great)$/i;
const UNFINISHED = /(?:[,:;…]|\b(?:and|or|but|then|to|the|a|an|of|in|on|at|for|with|from|my|your|this|that|into|called|named|um+|uh+|so|because|if|when))$/i;

const plain = (text) => String(text || "").replace(/[.!?。！？]+$/u, "").trim();
const isStop = (text) => STOP.test(plain(text));
const isFiller = (text) => plain(text).split(/[,.]\s*|\s+/).filter(Boolean).every((word) => FILLER.test(word));
const isUnfinished = (text) => { const words = String(text || "").trim(); return !/[.!?。！？]$/u.test(words) && UNFINISHED.test(words) || /[,:;…]$/.test(words); };
const pauseFor = words => {
  if (!words) return 550; // short utterances may have no interim transcript
  if (isUnfinished(words)) return UNFINISHED_MS;
  if (!/[.!?。！？]$/u.test(words) && (wordCount(words) >= 8 || /\b(?:write|type|dictate|say|message|tell)\b/i.test(words))) return DICTATION_MS;
  return PAUSE_MS;
};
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
  constructor({ createHost, send, find = findAgents, setTimer = setTimeout, clearTimer = clearTimeout, now = () => performance.now() }) {
    this.createHost = createHost;
    this.send = send;
    this.find = find;
    this.setTimer = setTimer;
    this.clearTimer = clearTimer;
    this.now = now;
    this.host = null;
    this.setupError = "";
    this.running = false;
    this.listening = false; // the run started before the user had finished talking
    this.spoken = false;    // the task was said, not typed
    this.typed = [];        // what the run has typed into apps
    this.kept = "";         // sentences that are closed and wait for the rest
    this.guess = "";        // the sentence that is being said
    this.talking = false;
    this.asking = false;    // the model has put a question to the user
    this.nextGuess = null;  // words from a new recogniser while the previous one finishes
    this.closing = false;   // the app was asked for the final words
    this.timer = null;
    this.still = null;      // runs while the words stay the same
    this.over = false;      // the words stopped, though the room did not
  }

  get words() { return joined(this.kept, this.guess).replace(/^[\s.,;:…–—-]+/, "").trim(); }

  receive(message) {
    switch (message?.type) {
      case "find": this.send({ type: "found", tools: this.find() }); break;
      case "setup": this.#setup(message); break;
      case "check": void this.#check(); break;
      case "prepare": this.host?.prewarm(); break;
      case "voice": this.#voice(message.on === true); break;
      case "words": this.#heard(message); break;
      case "settled": this.#settled(message.text); break;
      case "quiet": this.#reset(); if (this.listening) this.host?.stop(); break; // the microphone was switched off
      case "typing": this.#reset(); this.talking = false; break; // what was heard so far is dropped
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

  // One short question, so that the setup can say whether the model answers.
  async #check() {
    const begin = this.now();
    try {
      if (!this.host) throw new Error(this.setupError || "Pick a model first.");
      const answer = await this.host.ask("What color is the square? Answer with one English word.");
      if (!/\bblue\b/i.test(answer)) throw new Error("Could not confirm image support. Choose a vision model and try again.");
      this.send({ type: "checked", ok: true, text: `It works. It answered in ${((this.now() - begin) / 1000).toFixed(1)} seconds.` });
    } catch (error) { this.send({ type: "checked", ok: false, text: String(error?.message || error).slice(0, 220) }); }
  }

  #reset() {
    this.clearTimer(this.timer);
    this.clearTimer(this.still);
    this.timer = this.still = null;
    this.over = false;
    this.kept = "";
    this.guess = "";
    this.nextGuess = null;
    this.closing = false;
  }

  #voice(on) {
    const wasTalking = this.talking;
    this.talking = on;
    if (on && this.closing && this.nextGuess === null) this.nextGuess = "";
    this.clearTimer(this.timer);
    this.timer = null;
    this.#stillness();
    if (on) { if (!this.running) this.host?.prewarm(); return; }
    this.#wait(wasTalking);
  }

  // The sentence is closed when it has been quiet for long enough.
  #wait(heardVoice = false) {
    this.clearTimer(this.timer);
    this.timer = null;
    if ((!this.words && !heardVoice) || this.closing) return;
    this.timer = this.setTimer(() => { this.timer = null; if (!this.talking) this.#close(); }, pauseFor(this.words));
  }

  #close() {
    if (this.closing) return;
    this.clearTimer(this.timer);
    this.clearTimer(this.still);
    this.timer = this.still = null;
    this.closing = true;
    this.send({ type: "settle" });
  }

  // Music or a game can go on when the person has stopped. Then the words tell.
  #stillness() {
    this.clearTimer(this.still);
    this.still = null;
    if (!this.talking || !this.words || this.closing) return;
    this.still = this.setTimer(() => { this.still = null; this.over = true; this.#close(); }, STILL_MS + (isUnfinished(this.words) ? UNFINISHED_MS - PAUSE_MS : 0));
  }

  // The sentence so far. Every guess replaces the one before it.
  #heard({ text = "" }) {
    if (this.closing && this.nextGuess !== null) { this.nextGuess = String(text || ""); return; }
    const before = this.words;
    this.guess = String(text || "");
    const words = this.words;
    if (!words || words === before) return;
    this.#stillness();
    this.host?.expect?.(words);
    if (this.listening) this.host.hear(words);
    else if (!this.running && !isStop(words) && !isFiller(words) && !questionInProgress(words) &&
      (startsWithClick(words) ? clickRequest(words) : wordCount(words) >= EARLY_WORDS || launchRequest(words))) this.#run(words, { listening: true });
    // Recognition can catch up after the microphone has fallen quiet.
    // A late "and" needs the long pause, and a completed phrase the short one.
    if (!this.talking && (!this.timer || pauseFor(before) !== pauseFor(words))) this.#wait();
  }

  // The final words of the sentence.
  #settled(text) {
    if (!this.closing) return; // late response after Stop or switching to typing
    this.closing = false;
    this.kept = joined(this.kept, String(text || ""));
    this.guess = "";
    // A new sentence can start and even finish before a service returns
    // the previous one. Preserve its own interim words and end timer.
    if (this.nextGuess !== null) {
      const next = this.nextGuess;
      this.nextGuess = null;
      this.over = false;
      this.send({ type: "kept", text: this.kept });
      if (next) this.#heard({ text: next });
      if (this.talking) this.#stillness(); else this.#wait(true);
      return;
    }
    const words = this.words;
    if (!words) { if (this.listening) { this.listening = false; this.host.stop(); } return; } // it was no speech after all
    // Somebody went on talking while the sentence was being closed.
    if (this.talking && !this.over) { this.send({ type: "kept", text: this.kept }); return; }
    this.#reset();
    this.#spoken(words);
  }

  #spoken(words) {
    if (this.asking && !/^(?:stop|cancel)/i.test(words)) { this.#answer(words, { spoken: true }); return; }
    if (isStop(words)) { this.host?.stop(); this.send({ type: "clear" }); return; }
    if (this.listening) { this.listening = false; this.spoken = true; this.host.hear(words, { final: true, spoken: true }); this.send({ type: "state", state: "running", task: words, spoken: true }); return; }
    if (isFiller(words) && !this.asking) { this.send({ type: "clear" }); return; }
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
    if (this.listening && isStop(text)) { this.#reset(); this.host.stop(); return; }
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
    this.host.expect?.(task);
    this.running = true;
    this.listening = listening;
    this.spoken = spoken;
    this.typed = [];
    this.send({ type: "state", state: listening ? "listening" : "running", ...(listening ? {} : { task, spoken }) });
    let result;
    try { result = await this.host.run({ task, listening, spoken, maxSeconds: RUN_SECONDS }); } catch (error) { result = { status: "error", summary: String(error?.message || error) }; }
    this.running = false;
    this.listening = false;
    this.asking = false;
    this.send({
      type: "state", state: "finished", outcome: result.status, text: result.summary || "", code: result.code || "",
      seconds: result.timing ? Math.round(result.timing.elapsedMs / 100) / 10 : null, actions: result.timing?.actions ?? null,
      marks: result.status === "done" ? result.marksStayMs || 0 : 0, typed: this.spoken ? this.typed : [],
    });
    // Somebody was already saying the next thing.
    if (!this.talking) this.#wait();
  }

  #event(event) {
    if (event.type === "cursor") this.send(event.fly == null ? { type: "cursor", x: event.x, y: event.y, press: event.press } : { type: "cursor", x: event.x, y: event.y, fly: event.fly });
    else if (event.type === "marks_gone") this.send({ type: "marks" });
    else if (event.type === "action") {
      const text = event.ok ? stepText(event.line) : "", typed = event.ok && /^(?:text|paste)\s+(.+)$/s.exec(event.line || "");
      if (typed && this.typed.length < 8) this.typed.push(typed[1].slice(0, 2000));
      if (text) this.send({ type: "step", text });
    }
    else if (event.type === "answer" && this.running && !this.listening) this.send({ type: "answer", text: event.text });
    else if (event.type === "say") this.send({ type: "said", text: event.text });
    else if (event.type === "question") { this.asking = true; this.send({ type: "state", state: "question", text: event.text, choices: event.choices }); }
    else if (event.type === "status" && event.status === "answered") { if (this.asking) { this.asking = false; this.send({ type: "state", state: "running" }); } }
    else if (event.type === "tasks") this.send({ type: "tasks", waiting: event.tasks.filter((task) => task.state === "queued").map((task) => task.title) });
    else if (event.type === "status" && event.status === "approval") this.send({ type: "state", state: "asking", text: event.message });
    else if (event.type === "status" && ["review", "queued", "next_task", "recording_failed", "player"].includes(event.status)) this.send({ type: "step", text: event.message });
  }

  dispose() { this.#reset(); this.host?.dispose(); this.host = null; }
}

function realHost(message, onEvent) {
  const model = createModel({ useEnv: false, spec: message.model, apiKey: message.key || "", baseUrl: message.baseUrl || "", reasoning: message.effort || "" });
  const home = process.env.GLIDE_HOME || path.join(os.homedir(), ".glide");
  const host = createLiveHost({
    helperPath: () => message.helper || path.join(__dirname, "..", "bin", "livedesk"),
    createModel: () => model,
    excludePids: () => (message.pid ? [message.pid] : []), // Glide itself is never in the picture
    capture: { agentCursor: false, tellCursor: true, maxEdge: 1280 }, // the app draws the pointer
    tasks: new LiveTasks({ file: path.join(home, "tasks.json") }),
    getSettings: () => ({ liveInstructions: message.instructions || "", quickLaunch: true, livePointerSpeed: "fast" }),
  });
  host.onEvent(onEvent);
  // A synthetic blue square tests vision without sharing the desktop.
  const swatch = "data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAIAAAACACAIAAABMXPacAAABWklEQVR4nO3OQQ0AMBAEofVv+iqDxzRBANvuo/wgzg/i/CDOD+L8IM4P4vwgzg/i/CDOD+L8IM4P4vwgzg/i/CDOD+L8IM4P4vwgzg/i/CDOD+L8IM4P4vwgzg/i/CDOD+L8IM4P4vwgzg/i/CDOD+L8IM4P4vwgzg/i/CDOD+L8IM4P4vwgzg/i/CDOD+L8IM4P4vwgzg/i/CDOD+L8IM4P4vwgzg/i/CDOD+L8IM4P4vwgzg/i/CDOD+L8IM4P4vwgzg/i/CDOD+L8IM4P4vwgzg/i/CDOD+L8IM4P4vwgzg/i/CDOD+L8IM4P4vwgzg/i/CDOD+L8IM4P4vwgzg/i/CDOD+L8IM4P4vwgzg/i/CDOD+L8IM4P4vwgzg/i/CDOD+L8IM4P4vwgzg/i/CDOD+L8IM4P4vwgzg/i/CDOD+L8IM4P4vwgzg/i/CDOD+L8IM4P4vwg7QGY6MOyYa3yZwAAAABJRU5ErkJggg==";
  const ask = async (text) => {
    let answer = "";
    for await (const event of model.stream({ messages: [{ role: "system", content: "You are being connected to Glide." }, { role: "user", content: [{ type: "text", text }, { type: "image_url", image_url: { url: swatch } }] }], maxTokens: 300, signal: AbortSignal.timeout(40000) })) if (event.text) answer += event.text;
    return answer;
  };
  return { ...host, ask, run: (args) => host.run(args, { model }), dispose() { host.dispose(); model.dispose?.(); } };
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
