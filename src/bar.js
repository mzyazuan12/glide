"use strict";

// The engine behind the Glide app (native/app). The app starts this when
// somebody types or talks, and the two exchange one JSON object per line.
//
// From the app:  find (which AI tools are here), setup, check, prepare, voice (somebody talks or
//                stopped), words (the sentence so far), settled (its final words), typing (the
//                microphone went off for it), quiet, submit, compose, stop, undo
//                voice mode says with "voice" that the microphone is open all the time, and
//                whether this Mac plays something or another app has the microphone; with the key
//                held down, that only letting go ends the sentence
// To the app:    found, ready, checked, state, kept (sentences still waiting for the rest), clear,
//                settle (close the sentence), cursor (where the pointer is), marks (they are gone),
//                step, said, answer, tasks, set (a setting of its own)

const path = require("node:path");
const os = require("node:os");
const { createLiveHost } = require("./host");
const { createModel } = require("./model");
const { findAgents } = require("./agents");
const { LiveTasks } = require("./tasks");

const EARLY_WORDS = 2;      // words of a spoken task before the screen is made ready for it
const PAUSE_MS = 420;       // quiet this long after a word: the sentence is over
const NOTHING_MS = 900;     // voice mode: no word after so long, then it was a noise or a film
const HELD_MS = 900;        // the same while the key is held: what was said so far is done, and they may go on
const UNFINISHED_MS = 1500; // more patience when it clearly goes on
const RUN_SECONDS = 3600;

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

// What a command does, in words for the person who watches. "" for what they need not know.
// name: what stands on the thing that is clicked.
function stepText(command, name = command.words) {
  const short = (text, most = 28) => { const words = String(text || "").replace(/\s+/g, " ").trim(); return words.length > most ? `${words.slice(0, most - 1).trimEnd()}…` : words; };
  const quoted = (verb, text) => (short(text) ? `${verb} “${short(text)}”` : verb), site = (url) => url.replace(/^https?:\/\/(?:www\.)?/i, "").split(/[/?#]/)[0];
  const press = [...(command.mods || []), command.key].filter(Boolean).map((key) => KEY_NAMES[key] || key.toUpperCase()).join("");
  switch (command.op) {
    case "click": return `${command.button === "right" ? "Right-clicking" : command.count === 2 ? "Double-clicking" : "Clicking"} ${short(name)}`.trim();
    case "drag": return "Dragging";
    case "stroke": return "Drawing";
    case "scroll": return "Scrolling";
    case "text": case "paste": return quoted("Typing", command.text);
    case "replace": return quoted("Changing", command.old);
    case "select": return quoted("Selecting", command.old);
    case "menu": return `Choosing ${short(command.name.split(">").at(-1))}`;
    case "copy": return "Copying";
    case "open": return `Opening ${short(command.file ? path.basename(command.file) : command.url ? site(command.url) : command.name)}`;
    case "quit": return `Quitting ${short(command.name)}`;
    case "run": case "start": return "Running a command";
    case "file": return `Finding ${short(command.words)}`;
    case "fetch": return `Reading ${short(site(command.url))}`;
    case "read": case "inspect": case "peek": return "Looking closer";
    case "key": return press === "⌘V" ? "Pasting" : press === "⌘C" ? "Copying" : `Pressing ${press}`;
    case "hold": return `Holding ${press}`;
    case "window": return "Moving the window";
    case "sound": return "Changing the sound";
    case "waitFor": return quoted("Waiting for", command.words);
    case "waitClick": return "Waiting for your click";
    case "sleep": case "waitUntil": return "Waiting";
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
    this.doing = null;      // the command that is being carried out
    this.step = "";         // and how that is called
    this.kept = "";         // sentences that are closed and wait for the rest
    this.guess = "";        // the sentence that is being said
    this.talking = false;
    this.held = false;      // the key is held down while they talk
    this.open = false;      // voice mode: not every word is for Glide
    this.playing = false;   // and a film may be speaking
    this.busy = false;      // or somebody is in a call: nothing of that is for Glide
    this.hidden = "";       // words the model has not taken on yet: nobody sees that it thinks about them
    this.asking = false;    // the model has put a question to the user
    this.closing = false;   // the app was asked for the final words
    this.after = null;      // { text, options } or { undo }: what came when the run was over already
    this.timer = null;
    this.patient = false;   // the sentence clearly goes on: the timer gives it longer
  }

  get words() { return joined(this.kept, this.guess).replace(/^[\s.,;:…–—-]+/, "").trim(); }

  receive(message) {
    switch (message?.type) {
      case "find": this.send({ type: "found", tools: this.find() }); break;
      case "setup": this.#setup(message); break;
      case "check": void this.#check(); break;
      case "prepare": this.host?.prewarm(); break;
      case "voice": this.open = message.open === true; this.playing = message.playing === true; this.busy = message.busy === true; this.held = message.held === true; this.#voice(message.on === true); break;
      case "words": this.#heard(message); break;
      case "settled": this.#settled(message.text); break;
      case "quiet": this.#reset(); if (this.listening) this.host?.stop(); break; // the microphone was switched off
      case "typing": this.#reset(); this.talking = false; break; // what was heard so far is dropped
      case "submit": this.#submit(message.text, { later: message.later === true, spoken: message.spoken === true }); break;
      case "compose": if (this.running && !this.listening) this.host.compose(message.on === true); break;
      case "stop": this.#stop(); break;
      case "undo": this.#undo(); break;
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
    this.timer = null;
    this.kept = "";
    this.guess = "";
    this.closing = false;
  }

  #voice(on) {
    this.talking = on;
    this.clearTimer(this.timer);
    this.timer = null;
    if (this.busy && this.hidden && this.listening) this.host.stop();
    if (!on) this.#wait();
    else if (!this.running && !this.busy) this.host?.prewarm({ keepMarks: this.open });
    if (this.words) this.#early();
  }

  // The sentence is closed when it has been quiet for long enough.
  #wait() {
    this.clearTimer(this.timer);
    this.timer = null;
    if (!this.words && !this.open || this.closing) return;
    this.patient = isUnfinished(this.words);
    this.timer = this.setTimer(() => {
      this.timer = null;
      if (this.talking) return;
      if (this.held && this.listening) { this.host.hear(this.words, { quiet: true, rest: true }); return; }
      if (this.held && !this.running) return;
      this.closing = true;
      this.send({ type: "settle" });
    }, !this.words ? NOTHING_MS : this.patient ? UNFINISHED_MS : this.held ? HELD_MS : PAUSE_MS);
  }

  // The sentence so far. Every guess replaces the one before it.
  #heard({ text = "" }) {
    const first = !this.words;
    this.guess = String(text || "");
    const words = this.words;
    if (!words) return;
    this.#early();
    if (!this.talking && (first || !this.timer || this.patient && !isUnfinished(words))) this.#wait();
  }

  // The model gets to work before the sentence is closed. In a pause that may be its end it
  // takes the words for all of them.
  #early() {
    const { words } = this, quiet = !this.talking && !isUnfinished(words), how = quiet ? { quiet } : undefined;
    if (this.listening) this.host.hear(words, how);
    else if (!this.running && !this.playing && !this.busy && !isStop(words) && !isFiller(words) && (quiet || wordCount(words) >= EARLY_WORDS)) this.#run(words, { listening: true, ...how, ...this.#heardOnly });
  }

  // The final words of the sentence.
  #settled(text) {
    if (!this.closing) return; // it was stopped, or sent, while the last word was still on its way
    this.closing = false;
    this.kept = joined(this.kept, String(text || ""));
    this.guess = "";
    const words = this.words;
    if (!words) { if (this.listening) { this.listening = false; this.host.stop(); } return; } // it was no speech after all
    // Somebody went on talking while the sentence was being closed.
    if (this.talking) { this.send({ type: "kept", text: this.kept }); return; }
    this.#reset();
    // An order that has begun is still heard to its end: it may have opened that app itself.
    if (this.busy && (this.hidden || !this.listening)) { this.send({ type: "clear" }); return; }
    this.#spoken(words);
  }

  get #heardOnly() { return this.open ? { overheard: this.playing ? "playing" : "room" } : {}; }

  #spoken(words) {
    const how = { spoken: true, ...this.#heardOnly };
    if (this.running && !this.playing && this.host.allow(words, how)) return;
    if (this.asking && !/^(?:stop|cancel)/i.test(words)) { this.#answer(words, how); return; }
    if (isStop(words)) { this.#stop(); this.send({ type: "clear" }); return; }
    if (this.listening) {
      this.listening = false;
      this.spoken = true;
      if (this.hidden) this.hidden = words;
      this.host.hear(words, { final: true, ...how });
      if (!this.hidden) this.send({ type: "state", state: "running", task: words, spoken: true });
      return;
    }
    if (isFiller(words) && !this.asking) { this.send({ type: "clear" }); return; }
    if (this.running) { this.#change(words, how); return; }
    this.#run(words, how);
  }

  #stop() {
    this.#reset();
    this.after = null;
    this.host?.stop();
  }

  #change(text, options) {
    if (this.host.steer(text, options) === false) this.#later(text, options);
    else if (!options?.overheard) this.send({ type: "state", state: "running", change: text, spoken: options?.spoken === true });
  }

  // The work is over and only being tidied up: this is the next task.
  #later(text, options) { this.after = { text: joined(this.after?.text || "", text), options }; }

  #answer(text, options) {
    this.asking = false;
    this.host.steer(text, options);
    this.send({ type: "state", state: "running", answer: text, spoken: options?.spoken === true });
  }

  // spoken: the key was let go, and this is all that was said.
  #submit(value, { later, spoken }) {
    const text = String(value || "").trim();
    if (!text) { if (this.running) this.host.compose(false); return; }
    this.#reset();
    if (this.asking && !(spoken && this.listening)) { this.#answer(text); return; }
    if (this.running && this.host.allow(text)) return;
    if (this.running && !this.listening) {
      if (isStop(text)) this.#stop();
      else if (!later) this.#change(text);
      else if (!this.host.queue(text)) this.#later(text);
      return;
    }
    if (this.listening) {
      this.listening = false;
      this.host.hear(text, { final: true });
      if (!this.asking) this.send({ type: "state", state: "running", task: text });
      return;
    }
    this.#run(text);
  }

  #undo() {
    if (this.hidden) { this.after = { undo: true }; this.host.stop(); return; }
    if (this.running) return;
    const undo = this.host?.undo({ maxSeconds: RUN_SECONDS });
    if (undo) void this.#follow(undo.over, undo.title);
  }

  #run(task, { listening = false, quiet = false, spoken = false, overheard = "" } = {}) {
    if (!this.host) { this.send({ type: "state", state: "setup", text: this.setupError }); return; }
    void this.#follow(this.host.run({ task, listening, spoken, ...(quiet ? { quiet } : {}), ...(overheard ? { overheard } : {}), maxSeconds: RUN_SECONDS }), task, { listening, spoken, overheard });
  }

  // Shown from its beginning, or, when it was only heard, from the moment the model takes it on.
  #show(task) {
    this.hidden = "";
    this.send({ type: "state", state: this.listening ? "listening" : "running", ...(this.listening ? {} : { task, spoken: this.spoken }) });
  }

  async #follow(run, task, { listening = false, spoken = false, overheard = "" } = {}) {
    this.running = true;
    this.listening = listening;
    this.spoken = spoken;
    this.typed = [];
    if (overheard) this.hidden = task; else this.#show(task);
    let result;
    try { result = await run; } catch (error) { result = { status: "error", summary: String(error?.message || error) }; }
    this.running = this.listening = this.asking = false;
    const unseen = this.hidden && ["ignored", "stopped"].includes(result.status);
    this.hidden = "";
    this.send(unseen ? { type: "clear" } : {
      type: "state", state: "finished", outcome: result.status, text: result.summary || "", code: result.code || "",
      seconds: result.timing ? Math.round(result.timing.elapsedMs / 100) / 10 : null, actions: result.timing?.actions ?? null,
      marks: result.status === "done" ? result.marksStayMs || 0 : 0, typed: this.spoken ? this.typed : [],
      ...(this.host?.canUndo?.() ? { undo: true } : {}),
    });
    const { after } = this;
    this.after = null;
    if (after?.undo) { this.#undo(); return; }
    if (after) { this.#run(after.text, after.options); return; }
    // Somebody was already saying the next thing.
    if (!this.talking) this.#wait();
  }

  #event(event) {
    if (event.type === "taken_on") { if (this.hidden) this.#show(this.hidden); }
    else if (event.type === "cursor") this.send(event.fly == null ? { type: "cursor", x: event.x, y: event.y, press: event.press } : { type: "cursor", x: event.x, y: event.y, fly: event.fly });
    else if (event.type === "marks_gone") this.send({ type: "marks" });
    else if (event.type === "doing") this.#step(this.step = stepText(this.doing = event.command));
    else if (event.type === "target") { if (this.doing?.op === "click" && !this.doing.words) this.#step(this.step = stepText(this.doing, event.name)); }
    else if (event.type === "action") {
      const typed = event.ok && /^(?:text|paste)\s+(.+)$/s.exec(event.line || "");
      if (typed && this.typed.length < 8) this.typed.push(typed[1].slice(0, 2000));
    }
    else if (event.type === "say") this.send({ type: "said", text: event.text, ...(event.answer ? { answer: true } : {}) });
    else if (event.type === "answer") this.send({ type: "answer", text: event.text });
    else if (event.type === "self") this.send({ type: "set", name: event.name, value: event.value });
    else if (event.type === "question") { this.asking = true; this.send({ type: "state", state: "question", text: event.text, choices: event.choices }); }
    else if (event.type === "status" && event.status === "answered") { this.asking = false; this.send({ type: "state", state: "running" }); this.#step(this.step); }
    else if (event.type === "tasks") this.send({ type: "tasks", waiting: event.tasks.filter((task) => task.state === "queued").map((task) => task.title) });
    else if (event.type === "status" && event.status === "approval") this.send({ type: "state", state: "asking", text: event.message });
    else if (event.type === "status" && ["queued", "next_task", "work", "recording_failed"].includes(event.status)) this.#step(event.message);
  }
  #step(text) { if (text) this.send({ type: "step", text }); }

  dispose() { this.#reset(); this.host?.dispose(); this.host = null; }
}

function realHost(message, onEvent) {
  const model = createModel({ useEnv: false, spec: message.model, apiKey: message.key || "", baseUrl: message.baseUrl || "", reasoning: message.effort || "" });
  const home = process.env.GLIDE_HOME || path.join(os.homedir(), ".glide");
  const host = createLiveHost({
    helperPath: () => message.helper || path.join(__dirname, "..", "bin", "livedesk"),
    createModel: () => model,
    excludePids: () => (message.pid ? [message.pid] : []), // Glide itself is never in the picture
    privateApps: () => (Array.isArray(message.private) ? message.private : []),
    capture: { agentCursor: false, tellCursor: true, maxEdge: 1280, ...(/^#[\da-f]{6}$/i.test(message.color || "") ? { cursorColor: message.color } : {}) }, // the app draws the pointer
    tasks: new LiveTasks({ file: path.join(home, "tasks.json") }),
    getSettings: () => ({ liveInstructions: message.instructions || "", livePointerSpeed: "fast", terminal: message.terminal, permission: message.permission }),
  });
  host.onEvent(onEvent);
  // A blue square tests whether the model sees, without a picture of the user's screen.
  const swatch = "data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAIAAAACACAIAAABMXPacAAABWklEQVR4nO3OQQ0AMBAEofVv+iqDxzRBANvuo/wgzg/i/CDOD+L8IM4P4vwgzg/i/CDOD+L8IM4P4vwgzg/i/CDOD+L8IM4P4vwgzg/i/CDOD+L8IM4P4vwgzg/i/CDOD+L8IM4P4vwgzg/i/CDOD+L8IM4P4vwgzg/i/CDOD+L8IM4P4vwgzg/i/CDOD+L8IM4P4vwgzg/i/CDOD+L8IM4P4vwgzg/i/CDOD+L8IM4P4vwgzg/i/CDOD+L8IM4P4vwgzg/i/CDOD+L8IM4P4vwgzg/i/CDOD+L8IM4P4vwgzg/i/CDOD+L8IM4P4vwgzg/i/CDOD+L8IM4P4vwgzg/i/CDOD+L8IM4P4vwgzg/i/CDOD+L8IM4P4vwgzg/i/CDOD+L8IM4P4vwgzg/i/CDOD+L8IM4P4vwgzg/i/CDOD+L8IM4P4vwgzg/i/CDOD+L8IM4P4vwg7QGY6MOyYa3yZwAAAABJRU5ErkJggg==";
  const ask = async (text) => {
    let answer = "";
    try { for await (const event of model.stream({ messages: [{ role: "system", content: "You are being connected to Glide." }, { role: "user", content: [{ type: "text", text }, { type: "image_url", image_url: { url: swatch } }] }], maxTokens: 300, signal: AbortSignal.timeout(40000) })) if (event.text) answer += event.text; } finally { host.forget(); }
    return answer;
  };
  if (model.early) host.warmModel(); // its first answer is slow: have it now
  return { ...host, ask, run: (args) => host.run(args, { model }), undo: (args) => host.undo(args, { model }), dispose() { host.dispose(); model.dispose?.(); } };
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
