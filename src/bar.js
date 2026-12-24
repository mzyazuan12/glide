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
const { Hands, Reflex } = require("./hands");
const { meant, knows, summary } = require("./reflex");
const { Connections } = require("./connect");
const { questionInProgress } = require("./answers");
const { launchRequest } = require("./launch");
const { clickRequest, startsWithClick } = require("./live-click");

const EARLY_WORDS = 3;      // words of a spoken task before the screen is made ready for it
const PAUSE_MS = 230;       // the microphone has already measured 250 ms of quiet
const UNFINISHED_MS = 1500; // more patience when it clearly goes on
const DICTATION_MS = 520; // room to breathe during longer messages
const STILL_MS = 1300;      // no new word for this long: the sentence is over, whatever else can be heard
const RUN_SECONDS = 300;
const FOLLOW_MS = 20000;    // this long after a task a few words more belong to it

const STOP = /^(?:(?:ok(?:ay)?|no|wait|please|glide|hey)[, ]+)*(?:stop|cancel|abort|quit|halt|never ?mind|forget it)(?: (?:it|that|this|now|everything|glide|please))*$/i;
const FILLER = /^(?:u+h+|u+m+|h+m+|mm+-?h*m*|ah+|oh+|er+|ok(?:ay)?|yeah|right|alright|thanks?(?: you)?|cool|nice|good|great)$/i;
const UNFINISHED = /(?:[,:;…]|\b(?:and|or|but|then|to|the|a|an|of|in|on|at|for|with|from|my|your|this|that|into|called|named|um+|uh+|so|because|if|when))$/i;

// "Turn off voice mode", "stop listening": true, false or null.
const MODE = /^(?:(?:hey|ok(?:ay)?|glide|please|can you|could you)[, ]+)*(?:(turn on|start|enable|switch on)|(turn off|stop|end|exit|leave|disable|switch off|quit)) (?:the )?(?:voice mode|listening(?: to me)?)(?:[, ]+(?:please|now|glide|thanks))*$/i;
const voiceMode = (text) => { const [, on, off] = MODE.exec(plain(text)) || []; return on ? true : off ? false : null; };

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
// "claude-code:haiku" the way its maker writes it.
const modelName = (spec) => { const name = String(spec || "").split(":").pop().split("/").pop().replace(/[-_]+/g, " ").trim(); return name && /^claude|^anthropic/i.test(spec) && !/claude/i.test(name) ? `Claude ${name.charAt(0).toUpperCase()}${name.slice(1)}` : name.replace(/\bgpt\b/i, "GPT").replace(/^[a-z]/, (letter) => letter.toUpperCase()); };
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
    case "read": case "inspect": case "peek": return "Look closer"; // run, fetch, image and wallpaper say it themselves, before they begin
    case "wait": case "sleep": return "Wait";
    default: return "";
  }
}

class Bar {
  constructor({ createHost, createHands = null, connections = null, send, find = findAgents, setTimer = setTimeout, clearTimer = clearTimeout, now = () => performance.now() }) {
    this.createHost = createHost;
    this.send = send;
    this.find = find;
    this.setTimer = setTimer;
    this.clearTimer = clearTimer;
    this.now = now;
    this.host = null;
    this.hands = createHands?.() || null; // plain Mac work, without a model (hands.js)
    this.hands?.on?.("cursor", (at) => this.send({ type: "cursor", ...at }));
    // Something that takes a moment: say what, once the sentence is over.
    this.hands?.on?.("work", (text) => { if (this.local) { this.send({ type: "state", state: "running", task: this.local.words || "", spoken: this.local.spoken === true }); this.send({ type: "step", text }); } });
    this.connections = connections; // apps through Composio (connect.js)
    this.suggested = new Set();
    this.reflex = null;     // what the hands make of the sentence that is being said
    this.local = null;      // the hands are finishing a request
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
      case "prepare": this.hands?.wake(); this.host?.prewarm(); break;
      case "connections": void this.#apps(() => this.connections.refresh()); break;
      case "connections_key": void this.#apps(async () => { this.connections.setKey(message.key); await this.connections.refresh(); }); break;
      case "connect": void this.#apps(() => this.connections.connect(message.app, (url) => this.hands?.request({ op: "address", url }, 15000))); break;
      case "disconnect": void this.#apps(() => this.connections.disconnect(message.app)); break;
      case "voice": if (message.always !== undefined) this.always = message.always === true; this.#voice(message.on === true); break;
      case "busy": this.busy = true; break; // another app takes in this sentence too: a call, or dictation
      case "attend": this.attending = message.on !== false; break; // the shortcut was pressed in voice mode: the next words are for Glide
      case "words": this.#heard(message); break;
      case "settled": this.#settled(message.text); break;
      case "quiet": this.#reset(); if (this.listening) this.host?.stop(); break; // the microphone was switched off
      case "typing": this.#reset(); this.talking = false; break; // what was heard so far is dropped
      case "submit": this.#submit(message.text, { later: message.later === true }); break;
      case "compose": if (this.running && !this.listening) this.host.compose(message.on === true); break;
      case "stop": this.#reset(); this.local?.stop(); this.host?.stop(); break;
      default: break;
    }
  }

  #setup(message) {
    if (this.running) return;
    this.host?.dispose();
    this.host = null;
    this.setupError = "";
    this.modelName = modelName(message.model);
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
    this.sure = this.attending = this.busy = false;
    this.reflex?.stop();
    this.reflex = null;
  }

  #voice(on) {
    const wasTalking = this.talking;
    this.talking = on;
    if (on && this.closing && this.nextGuess === null) this.nextGuess = "";
    this.clearTimer(this.timer);
    this.timer = null;
    this.#stillness();
    if (on) { if (!this.running && !this.always) { this.host?.prewarm(); this.#listenAlong(); } return; }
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

  // Every change of the connected apps ends in the same list for the app.
  async #apps(work) {
    if (!this.connections) return;
    let error = "";
    try { await work(); } catch (problem) { error = String(problem?.message || problem).slice(0, 240); }
    this.send({ type: "connections", ready: this.connections.ready, apps: this.connections.list(), ...(error ? { error } : {}) });
  }

  // A task on a page of an app that could be connected: say so, once.
  async #offerApp() {
    if (!this.connections || !this.hands) return;
    const { ok, window, app } = await this.hands.request({ op: "focus" }, 1200);
    const seen = ok && Connections.seen(`${window || ""} ${app || ""}`);
    if (!seen || this.suggested.has(seen.id) || this.connections.active.has(seen.id)) return;
    this.suggested.add(seen.id);
    this.send({ type: "suggest_connect", ...seen, why: `Glide can work with ${seen.name} directly.` });
  }

  // The hands follow the sentence from its first word.
  #listenAlong() {
    if (!this.hands || this.reflex || this.running && !this.listening) return this.reflex;
    const reflex = this.reflex = new Reflex({ hands: this.hands, setTimer: this.setTimer, clearTimer: this.clearTimer, now: this.now, onStep: (part) => this.send({ type: "step", text: part.say, done: true }) });
    this.hands.front().then((front) => { if (front?.ok) reflex.front = front.app; });
    return reflex;
  }

  // What the model is told: only what is left, and what is there already.
  static left(words, { rest, ran = [], extra = [], error = null }) {
    if (!ran.length && !extra.length && !error) return rest;
    const notes = [];
    if (ran.length) notes.push(`Glide has already done this, and it worked: ${ran.map((part) => part.say).join("; ")}. Do not do it again.`);
    if (extra.length) notes.push(`By mistake it also did this: ${extra.map((part) => part.say).join("; ")}.`);
    if (error?.error) notes.push(`A quick try did not work: ${error.error}`);
    return `${rest}\n\n[The whole request was: “${words}”. ${notes.join(" ")} Do only what is left.]`;
  }

  // A request is complete. The hands finish their part first, and a model is
  // asked only when something is left that needs one.
  async #go(words, { spoken = false } = {}) {
    const said = knows(words, { model: this.modelName });
    if (said) { this.reflex?.stop(); this.reflex = null; this.#quietly(); this.send({ type: "state", state: "running", task: words, spoken }); this.#ended({ status: "done", summary: said, timing: { elapsedMs: 0, actions: 0 } }); return; }
    const before = this.local;
    const reflex = this.reflex || this.#listenAlong();
    this.reflex = null;
    this.local = reflex;
    reflex.words = words;
    reflex.spoken = spoken;
    const begun = this.now();
    if (before) await before.chain;
    const result = await reflex.finish(words, { spoken });
    if (this.local === reflex) this.local = null;
    if (reflex.failed?.key === "stopped") { this.#quietly(); this.#ended({ status: "stopped", summary: "Stopped." }); return; }
    const spent = { elapsedMs: this.now() - begun, actions: result.ran.length };
    if (result.error?.code === "accessibility") { this.#quietly(); this.#ended({ status: "error", code: "accessibility", summary: result.error.error, timing: spent }); return; }
    if (!result.rest) {
      this.#quietly();
      this.typed = [];
      this.spoken = spoken;
      if (!result.ran.length) { this.send({ type: "clear" }); return; }
      this.send({ type: "state", state: "running", task: words, spoken });
      this.#ended({ status: "done", summary: summary(result.ran.map((part) => part.say)), timing: spent });
      return;
    }
    const task = Bar.left(words, result);
    void this.#offerApp();
    if (this.running && !this.listening) { this.host.steer(task, { spoken }); return; }
    if (this.listening) { this.listening = false; this.spoken = spoken; this.host.hear(task, { final: true, ...(spoken ? { spoken: true } : {}) }); this.send({ type: "state", state: "running", task: words, ...(spoken ? { spoken: true } : {}) }); return; }
    void this.#run(task, { spoken, shown: words });
  }

  // In voice mode: is this sentence for Glide at all? Once it is, it stays so.
  #forMe(words, whole = false) {
    if (!this.always || this.asking || this.attending || this.sure || this.listening || isStop(words)) return true;
    if (this.busy && !/\bglide\b/i.test(words)) return false; // somebody dictates to another app, or is in a call
    if (!meant(words, { whole, following: this.running || this.now() - (this.endedAt ?? -Infinity) < FOLLOW_MS })) return false;
    this.sure = true;
    this.host?.prewarm();
    this.send({ type: "meant" });
    return true;
  }

  // A run that only got ready is not needed after all.
  #quietly() { if (this.listening) { this.listening = false; this.unneeded = true; this.host.stop(); } }

  #ended(result) {
    this.endedAt = this.now();
    this.send({
      type: "state", state: "finished", outcome: result.status, text: result.summary || "", code: result.code || "",
      seconds: result.timing ? Math.round(result.timing.elapsedMs / 100) / 10 : null, actions: result.timing?.actions ?? null,
      marks: result.status === "done" ? result.marksStayMs || 0 : 0, typed: this.spoken ? this.typed : [],
    });
  }

  // The sentence so far. Every guess replaces the one before it.
  #heard({ text = "" }) {
    if (this.closing && this.nextGuess !== null) { this.nextGuess = String(text || ""); return; }
    const before = this.words;
    this.guess = String(text || "");
    const words = this.words;
    if (!words || words === before) return;
    this.#stillness();
    const mine = this.#forMe(words);
    if (mine) this.host?.expect?.(words);
    const reflex = mine && this.#listenAlong();
    if (!mine) { /* somebody talks to somebody else */ } else if (reflex) {
      const { rest } = reflex.heard(words);
      if (this.listening) { if (rest) this.host.hear(Bar.left(words, { rest, ran: reflex.done })); }
      else if (!this.running && wordCount(rest) >= EARLY_WORDS && !isStop(words) && !isFiller(words) && !questionInProgress(words) && !knows(words)) void this.#run(Bar.left(words, { rest, ran: reflex.done }), { listening: true });
    } else if (this.listening) this.host.hear(words);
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
    if (!this.#forMe(words, true)) { this.#reset(); this.send({ type: "clear" }); return; }
    const { reflex } = this; // it knows what is done already
    this.reflex = null;
    this.#reset();
    this.reflex = reflex;
    this.#spoken(words);
  }

  #spoken(words) {
    if (this.asking && !/^(?:stop|cancel)/i.test(words)) { this.#answer(words, { spoken: true }); return; }
    if (this.running && !this.listening && this.host?.allow?.(words)) { this.send({ type: "state", state: "running" }); return; }
    const mode = voiceMode(words);
    if (mode !== null && (!this.running || this.listening)) { this.#quietly(); this.reflex?.stop(); this.reflex = null; this.send({ type: "clear" }); this.send({ type: "voice_mode", on: mode }); return; }
    if (isStop(words)) { this.local?.stop(); this.reflex?.stop(); this.reflex = null; this.host?.stop(); this.send({ type: "clear" }); return; }
    if (this.hands && !isFiller(words) && (!this.running || this.listening)) { void this.#go(words, { spoken: true }); return; }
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
    if (this.hands) { void this.#go(text); return; }
    if (this.listening) { this.listening = false; this.host.hear(text, { final: true }); this.send({ type: "state", state: "running", task: text }); return; }
    this.#run(text);
  }

  async #run(task, { listening = false, spoken = false, shown = task } = {}) {
    if (!this.host) { this.send({ type: "state", state: "setup", text: this.setupError }); return; }
    this.host.expect?.(task);
    this.running = true;
    this.listening = listening;
    this.spoken = spoken;
    this.typed = [];
    this.send({ type: "state", state: listening ? "listening" : "running", ...(listening ? {} : { task: shown, spoken }) });
    let result;
    try { result = await this.host.run({ task, listening, spoken, maxSeconds: RUN_SECONDS }); } catch (error) { result = { status: "error", summary: String(error?.message || error) }; }
    this.running = false;
    this.listening = false;
    this.asking = false;
    if (this.unneeded) this.unneeded = false; else this.#ended(result);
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
    else if (event.type === "status" && ["work", "review", "queued", "next_task", "recording_failed", "player"].includes(event.status)) this.send({ type: "step", text: event.message });
  }

  dispose() { this.#reset(); this.local?.stop(); this.hands?.stop(); this.host?.dispose(); this.host = null; }
}

function realHost(message, onEvent, connections = null) {
  const model = createModel({ useEnv: false, spec: message.model, apiKey: message.key || "", baseUrl: message.baseUrl || "", reasoning: message.effort || "" });
  const home = process.env.GLIDE_HOME || path.join(os.homedir(), ".glide");
  const host = createLiveHost({
    helperPath: () => message.helper || path.join(__dirname, "..", "bin", "livedesk"),
    createModel: () => model,
    excludePids: () => (message.pid ? [message.pid] : []), // Glide itself is never in the picture
    capture: { agentCursor: false, tellCursor: true, maxEdge: 1280, ...(/^#[\da-f]{6}$/i.test(message.color || "") ? { cursorColor: message.color } : {}) }, // the app draws the pointer
    tasks: new LiveTasks({ file: path.join(home, "tasks.json") }),
    getSettings: () => ({ liveInstructions: message.instructions || "", quickLaunch: true, livePointerSpeed: "fast", terminal: message.terminal || "ask", connections }),
  });
  host.onEvent(onEvent);
  // A synthetic blue square tests vision without sharing the desktop.
  const swatch = "data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAIAAAACACAIAAABMXPacAAABWklEQVR4nO3OQQ0AMBAEofVv+iqDxzRBANvuo/wgzg/i/CDOD+L8IM4P4vwgzg/i/CDOD+L8IM4P4vwgzg/i/CDOD+L8IM4P4vwgzg/i/CDOD+L8IM4P4vwgzg/i/CDOD+L8IM4P4vwgzg/i/CDOD+L8IM4P4vwgzg/i/CDOD+L8IM4P4vwgzg/i/CDOD+L8IM4P4vwgzg/i/CDOD+L8IM4P4vwgzg/i/CDOD+L8IM4P4vwgzg/i/CDOD+L8IM4P4vwgzg/i/CDOD+L8IM4P4vwgzg/i/CDOD+L8IM4P4vwgzg/i/CDOD+L8IM4P4vwgzg/i/CDOD+L8IM4P4vwgzg/i/CDOD+L8IM4P4vwgzg/i/CDOD+L8IM4P4vwgzg/i/CDOD+L8IM4P4vwgzg/i/CDOD+L8IM4P4vwgzg/i/CDOD+L8IM4P4vwgzg/i/CDOD+L8IM4P4vwg7QGY6MOyYa3yZwAAAABJRU5ErkJggg==";
  const ask = async (text) => {
    let answer = "";
    for await (const event of model.stream({ messages: [{ role: "system", content: "You are being connected to Glide." }, { role: "user", content: [{ type: "text", text }, { type: "image_url", image_url: { url: swatch } }] }], maxTokens: 300, signal: AbortSignal.timeout(40000) })) if (event.text) answer += event.text;
    return answer;
  };
  if (model.early) model.warm().catch(() => {}); // its first answer is slow: have it now
  return { ...host, ask, run: (args) => host.run(args, { model }).finally(() => model.rest?.()), dispose() { host.dispose(); model.dispose?.(); } };
}

function main() {
  const send = (message) => process.stdout.write(`${JSON.stringify(message)}\n`);
  const helper = process.env.GLIDE_HELPER || path.join(__dirname, "..", "bin", "livedesk");
  const connections = new Connections();
  if (connections.ready) connections.refresh().catch(() => {});
  const bar = new Bar({ createHost: (message, onEvent) => realHost(message, onEvent, connections), connections, createHands: () => new Hands({ helperPath: helper }), send });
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

module.exports = { Bar, stepText, isStop, isFiller, isUnfinished, voiceMode };
