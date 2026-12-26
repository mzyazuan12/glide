"use strict";

// The live control loop. The model watches the newest picture of the screen and answers
// in command lines. Each line runs the moment it is complete, while the model writes the
// next; when a reply ends, the next picture goes back with what became of it. There is no
// round trip for an action, no planner and no second model.
//
// The conversation (talk.js) goes on from task to task. acts.js carries the commands out.
// desk, model and clock are handed in, so the loop runs in tests on a pretended screen.

const fs = require("node:fs");
const { parseLine, partialText } = require("./grammar");
const { LineStream } = require("./line-stream");
const { Acts, windowText } = require("./acts");
const { YES, refuses, visibleAnswer } = require("./answers");
const { lingerMs } = require("./callouts");
const { Menus, shortcutsOf } = require("./menus");
const { rulesText } = require("./rules");
const { Talk } = require("./talk");
const { titleFrom } = require("./tasks");

const DEFAULTS = Object.freeze({
  maxSeconds: 3600,
  maxReplies: 600,
  maxIdleReplies: 3,      // replies in a row without a command, on a still screen, end the run
  maxWatching: 60,        // the same while the screen goes on changing
  maxTokens: 1500,
  settleMs: 120,          // a picture must be this much newer than the last action
  frameWaitMs: 700,       // no newer picture by then: the screen did not change
  resumeAfterMs: 350,     // quiet time after the user's own input before going on
  typeAheadChars: 16,     // long text is typed while it is still being written
  imagesKept: 8,          // pictures kept in the model's context
  pointerPreset: "balanced",
  onUserInput: "pause",   // or "stop"
  replyTimeoutMs: 12000,  // no first word by then: ask again
  stallMs: 15000,         // a reply that stops in the middle ends there
  outageMs: 45000,        // how long a lost connection is retried
  busyMs: 150000,         // the same when only so many replies a minute are allowed
  busyTryMs: 5000,        // how often it is tried then, unless the service says when
  helperRestarts: 2,      // a crashed helper is started again this often
  permission: "auto",     // ask, auto or bypass
  terminal: "on",
  commandMs: 4000,        // a command without the screen is waited for this long, then goes on beside the work
  reviewRisky: true,      // pause on Send/Pay/Delete… buttons so the user can stop it
  reviewMs: 4000,         // review length when the task did not ask for that action
  reviewAskedMs: 1500,    // review length when it did
  approveMs: 30000,       // how long a click the safety check stopped waits for the user's yes
  askMs: 120000,          // how long a question waits for the user's answer; 0: nobody can answer
  silenceMs: 30000,       // a spoken task with no new word for this long is dropped
  returnPointer: true,    // put the pointer back where the user had it
});

// What a command needs. The user's own mouse takes the pointer and clicks away, their
// typing the keyboard and clicks; everything else goes on.
const NEEDS = new Map([
  ...["move", "moveBy", "nudge", "scroll"].map((op) => [op, ["pointer"]]),
  ...["click", "down", "up", "drag", "stroke", "review"].map((op) => [op, ["pointer", "click"]]),
  ...["key", "hold", "let", "text", "paste", "copy", "replace", "select", "system"].map((op) => [op, ["keyboard"]]),
  ...["open", "start", "window", "menu", "file"].map((op) => [op, ["click"]]),
]);
const TAKES = { mouse: ["pointer", "click"], key: ["keyboard", "click"] };
// Looking, drawing and what needs no screen never get in the user's way.
const PASSIVE = new Set(["ink", "erase", "inspect", "read", "recall", "peek", "angle", "sleep", "waitUntil", "waitFor", "waitClick", "run", "fetch", "glide"]);
const WAITS = new Set(["sleep", "waitUntil", "waitFor", "waitClick"]);
// Their answer comes with the next picture, so the reply ends there.
const ASKS = new Set(["inspect", "read", "recall", "fetch", "file"]);
// Belongs on the list of what can be undone.
const CHANGES = new Set(["click", "drag", "stroke", "key", "text", "paste", "replace", "menu", "open", "quit", "window", "system", "sound", "run", "start", "file", "glide"]);
// Its effect is there to be seen.
const SHOWS = new Set(["click", "drag", "stroke", "text", "paste", "replace", "menu", "open", "window"]);

const EARLY_WORDS = 3;  // fewer cannot hold a finished part and the word after it
const MORE_CHARS = 12;  // that somebody has to say before the model is asked again
const FRONT_MS = 150;   // the first picture waits this long for the shortcuts of the app
const SPOKEN = "(These words were spoken. A name may be misheard: go by what fits the screen.)";

const pause = (ms) => new Promise((resolve) => { setTimeout(resolve, ms); });
const seconds = (ms) => `${(ms / 1000).toFixed(2)} s`;
const picture = (image) => ({ type: "image_url", image_url: { url: `data:image/jpeg;base64,${image.toString("base64")}`, detail: "high" } });
const words = (text) => String(text || "").trim();
const alike = (a, b) => { const bare = (text) => (text.toLowerCase().match(/[\p{L}\p{N}]+/gu) || []).join(" "); return bare(a) === bare(b); };
const PLAYING = { playing: " This Mac is playing sound right now: maybe it was that." };

// A sentence or a line of a list, where a command belongs. A word or two, or anything with a
// place in the picture, is a command that went wrong. A sentence can also begin like a command:
// "Type the note, then switch back."
const isRemark = (line, { error = "", kind }) => (/^(?:Unknown|Not a) command/.test(error) || kind === "action" && /^\p{Lu}.*[.:…]$/u.test(line)) && (line.match(/\p{L}+/gu) || []).length > 2 && !/\d,\s*\d/.test(line);

// A failed request worth sending again: no answer at all, or a busy server.
function worthRetrying(error) {
  const status = Number(error?.status);
  return !status || status === 408 || status === 409 || status === 425 || status === 429 || status >= 500;
}

function errorCode(error) {
  const status = Number(error?.status);
  if (status === 401 || status === 403) return "auth";
  if (status === 402 || /credit balance|insufficient (credits|balance|quota)/i.test(String(error?.message))) return "credits";
  if (status === 404) return "model";
  if (status === 429 || status >= 500) return "busy";
  return status ? "request" : error?.code || "offline";
}

function median(values) {
  const sorted = [...values].sort((a, b) => a - b), middle = Math.floor(sorted.length / 2);
  if (!sorted.length) return null;
  return sorted.length % 2 ? sorted[middle] : (sorted[middle - 1] + sorted[middle]) / 2;
}

class LiveControlSession {
  // tasks: a LiveTasks store (tasks.js); judge: the safety check (safety.js); talk: the
  // conversation so far (talk.js), when it is to go on.
  constructor({ desk, model, options = {}, tasks = null, judge = null, talk = null, onEvent = () => {}, now = () => Date.now(), readImage = (file) => fs.promises.readFile(file) }) {
    this.options = { ...DEFAULTS, ...options };
    Object.assign(this, { desk, model, tasks, judge, now, readImage });
    this.onEvent = onEvent;
    this.talk = talk || new Talk({ keeps: Boolean(model.keeps), pictures: this.options.imagesKept });
    this.menus = desk.front ? new Menus((request, ms) => desk.request(request, ms)) : null;
    this.acts = new Acts(this, { menus: this.menus });
    this.stats = { replies: 0, actions: 0, failures: 0, firstTokenMs: [], replyMs: [], actionMs: [], interruptions: 0, interruptionKinds: [] };

    this.task = "";
    this.taskId = null;
    this.next = null;         // the task that follows this one, once decided
    this.said = [];           // the user's words in this task, the request first
    this.links = [];          // addresses that were read
    this.notes = [];
    this.lines = [];          // what it told the user
    this.replies = [];        // the last ones, for whoever looks into a run

    this.turn = null;         // the reply that runs now
    this.sent = null;         // the last reply and the picture it answered
    this.repeat = { text: "", count: 0, sent: 0 }; // sent in a row; count: without any effect
    this.idleReplies = 0;
    this.watching = 0;
    this.interjected = false; // the user has said something that no reply has dealt with
    this.doubted = false;     // an end was sent back once because nothing had happened
    this.talked = false;      // a reply of words only was asked about
    this.pending = [];        // lines for the next message
    this.answers = [];        // what inspect, read, copy and run found: { text, image? }
    this.front = "";          // the app in front
    this.shortcuts = new Map(); // app -> promise of its shortcuts

    this.listening = false;   // the user is still saying what they want
    this.pausing = false;     // and pauses: this may be all of it
    this.draft = null;        // { words, heard }: the reply that is written in such a pause takes them for all of it
    this.overheard = "";      // the task came through the open microphone, and may not be for it: "room", or "playing" while the Mac plays sound
    this.aside = [];          // the same, for what was said during the work
    this.asking = null;       // resolves the question the user has not answered yet
    this.composing = false;   // the user is writing to it: nothing runs
    this.pausedMs = 0;        // time the user took, which the limit leaves out
    this.motion = false;      // two pictures per message
    this.taken = new Set();   // what the user took over during this reply: pointer, click, keyboard
    this.held = new Set();    // keys and buttons it is holding down
    this.usesInput = false;   // it has moved, clicked or typed in this run
    this.lastActionT = 0;
    this.actedAt = 0;
    this.userInputAt = 0;
    this.disturbedAt = 0;
    this.stopped = null;      // reason once the session must end
    this.ending = false;      // the last task is over, only tidying up is left
    this.restarts = 0;
  }

  emit(event) { try { this.onEvent(event); } catch { /* the display never breaks the run */ } }
  tell(line) { this.pending.push(line); }
  answer(text, image = null) {
    this.links.push(...(text.match(/https?:\/\/[^\s"'<>)\]]+/g) || []).slice(0, 400));
    this.links = this.links.slice(-400);
    this.answers.push({ text, image });
  }

  get interrupted() { return Boolean(this.turn?.interrupted); }
  get known() { return [...this.said, ...this.links].join("\n"); }
  get #over() { return Boolean(this.stopped || this.turn.interrupted || this.turn.failure); }

  // Now on the helper's monotonic clock, which pictures and replies are timed with.
  helperNow() {
    const frame = this.desk.latestFrame?.();
    if (frame?.t != null && frame.receivedAt) return frame.t + (Date.now() - frame.receivedAt) / 1000;
    return Date.now() / 1000;
  }

  // ── What the user does and says meanwhile ──

  stop(reason = "stopped") {
    this.stopped ||= reason;
    this.turn?.abort.abort();
    this.asking?.(null);
    this.acts.end();
    this.desk.cancel();
  }

  // Ends the reply that runs, between two commands: what is being typed or dragged is
  // finished, only waiting is cut short.
  #interrupt() {
    if (!this.turn) return;
    this.turn.interrupted = true;
    this.turn.abort.abort();
    if (WAITS.has(this.doing)) this.desk.cancel();
  }

  // New words while it works. A question gets its answer and the work goes on; anything
  // else changes the task.
  // False when the work is over: then it is the next task.
  steer(text, { spoken = false, overheard = "" } = {}) {
    const said = words(text);
    if (!said) { this.compose(false); return true; }
    if (this.stopped || this.ending) return false;
    if (!overheard) this.#takeOn();
    this.said.push(said);
    if (this.overheard) this.task += `\n${said}`;
    else if (overheard && !this.asking) this.aside.push(said);
    else this.#log("user", said);
    if (this.asking) this.asking({ text: said, spoken, overheard });
    else {
      this.interjected = true;
      this.tell(overheard ? `Heard just now: "${said}". ${SPOKEN}${PLAYING[overheard] || ""} For you: a question gets one say line, a change is followed, and the task goes on in the same reply. Not for you: write ignore, and in the same reply the next commands of the task.` : `The user just said: "${said}".${spoken ? ` ${SPOKEN}` : ""} If it is a question, answer it now in one say line and go straight on with the task in the same reply. If it changes or adds to the task, follow it. What is done stays done.`);
      this.#interrupt();
      this.emit({ type: "status", status: "steered", message: `Steered: ${said.slice(0, 80)}` });
    }
    this.compose(false);
    return true;
  }

  // A yes or no said to the card of the safety check, instead of a key or a click on it.
  allow(text) {
    const yes = YES.test(text);
    if (!this.approving || !this.desk.decide || !yes && !refuses(text)) return false;
    this.approving = false;
    void this.desk.decide(yes);
    return true;
  }

  // Something for after the current task. Returns the task, or null.
  queue(text) {
    const said = words(text);
    if (!said || !this.tasks || this.stopped || this.ending) return null;
    const task = this.tasks.create({ request: said, state: "queued" });
    this.compose(false);
    this.#emitTasks();
    this.emit({ type: "status", status: "queued", message: `Next: ${task.title}` });
    return task;
  }

  // While the user writes to it, nothing runs: the keyboard is theirs. Its commands wait,
  // and go on if they change their mind quickly; after longer, from a new picture.
  compose(on) {
    if (Boolean(on) === this.composing) return;
    this.composing = Boolean(on);
    if (on) this.composeSince = this.now();
    else this.pausedMs += this.now() - this.composeSince;
    this.emit(on ? { type: "status", status: "composing", message: "Waiting while you write." } : { type: "status", status: "running", message: "" });
  }

  // The words of a task the user is still saying. What they have finished saying is done
  // meanwhile; new words never stop the reply that runs. `quiet`: they pause, and this may be
  // all of it. Then the reply to the whole is written already, and runs once that is sure.
  hear(text, { final = false, quiet = false, spoken = false, overheard = "" } = {}) {
    if (!this.listening) return;
    const said = words(text), drafted = this.draft != null && alike(this.draft.words, said || this.task) && !(final && this.draft.heard && !overheard);
    this.heardAt = this.now();
    if (!final) {
      if (said) this.task = said;
      this.pausing = quiet;
      if (this.draft && !(quiet && drafted)) this.#discard("They went on speaking");
      else if (quiet && !this.draft && !this.turn?.actions) this.#interrupt();
      return;
    }
    if (!overheard) this.#takeOn();
    if (this.draft && !drafted) this.#discard("That was not all of it, or was heard wrongly");
    this.listening = false;
    if (!said) { this.stop("stopped"); return; }
    this.task = said;
    this.said = [said];
    if (!this.overheard) this.#writeDown();
    if (!this.draft) {
      this.tell(this.#complete({ spoken, overheard }));
      if (!this.turn?.actions) this.#interrupt();
    }
    this.#emitTasks();
  }

  #complete({ spoken, overheard }) {
    const { turn } = this, begun = this.didSome || turn?.actions && !turn.interrupted;
    return `${this.overheard ? "Heard, and complete now" : begun ? "The user has finished speaking" : "New task"}: "${this.task}"${spoken ? ` ${SPOKEN}` : ""}${PLAYING[overheard] || ""}${begun ? " What you did for it already stays done. Do only the rest, or write done if nothing is left." : ""}`;
  }

  #discard(why) {
    this.draft = null;
    if (this.turn) this.turn.dropped = why;
    this.#interrupt();
  }

  // The commands of such a reply wait here.
  async #untilSure(turn) {
    while (this.listening && !this.stopped && !turn.interrupted) {
      if (this.now() - this.heardAt > this.options.silenceMs) this.stop("stopped");
      await pause(10);
    }
  }

  // What was heard is for it after all: from here on it is a task like any other.
  #takeOn() {
    if (!this.overheard) return;
    this.overheard = "";
    if (!this.listening) this.#writeDown();
    this.emit({ type: "taken_on", task: this.task });
    for (const text of this.turn?.remark.splice(0) || []) { this.turn.answered = true; this.#say(text); }
  }

  #writeDown() {
    this.tasks?.update(this.taskId, { title: titleFrom(this.task), request: this.task });
    this.#log("user", this.task);
  }

  #onUser = (event) => {
    if (!event?.own) this.userInputAt = this.now();
    this.stats.interruptions += 1;
    this.stats.interruptionKinds.push(`${event?.kind || "input"}@${((this.now() - this.startedAt) / 1000).toFixed(1)}s`);
    if (event?.kind === "click") this.onUserClick?.();
    if (this.options.onUserInput === "stop") { this.stop("user_took_over"); return; }
    // Typing in its own window is a message to it. And somebody who only moves the mouse is
    // not in the way until it wants the mouse itself.
    if (event?.own || event?.kind === "mouse" && !this.usesInput) return;
    // A picture from before the user's input says nothing about what they did.
    if (Number.isFinite(event?.t)) this.lastActionT = Math.max(this.lastActionT, event.t);
    // Their mouse and its typing do not meet, nor their typing and its pointer: only the
    // next command that would collide gives way.
    if (TAKES[event?.kind] && this.turn) { for (const scope of TAKES[event.kind]) this.taken.add(scope); return; }
    this.disturbedAt = this.now();
    // The page moved under what was outlined: those marks are wrong now.
    if (event?.kind === "scroll") for (const [id, mark] of [...this.acts.marks]) if (mark.pointed) void this.acts.eraseMark(id);
    if (this.turn) {
      this.tell(`The user ${{ click: "clicked", scroll: "scrolled" }[event?.kind] || "used the computer"} while your commands were running; the rest of that reply was skipped and held keys were released. Look at the new picture before continuing.`);
      this.#interrupt();
      this.desk.cancel();
    }
    this.emit({ type: "status", status: "paused", message: "Paused: you took over. Glide continues when you stop." });
  };

  #onEscape = () => this.stop("user_pressed_escape");

  #onDisplays = () => {
    this.tell("The displays just changed (one was connected, removed or rearranged). The picture may be laid out differently now: go on with the task from it, and check first what your last commands did.");
    this.#interrupt();
  };

  // Puts a question to the user and waits for steer() to bring the answer: { text, spoken }. Null: none came.
  async ask({ text, choices = [] }) {
    this.#log("ask", text);
    if (!(this.options.askMs > 0)) return null;
    const since = this.now();
    this.emit({ type: "question", text, choices });
    let timer;
    const said = await new Promise((resolve) => { this.asking = resolve; timer = setTimeout(resolve, this.options.askMs, null); });
    clearTimeout(timer);
    this.asking = null;
    this.pausedMs += this.now() - since;
    this.emit({ type: "status", status: "answered", message: "" });
    return said;
  }

  async #askUser({ text, choices }) {
    const said = await this.ask({ text, choices });
    const without = `Take the safest way that fits the task, or write fail and say what you need to know`;
    if (said != null) this.tell(`You asked: "${text}" The user answered: "${said.text}".${said.spoken ? ` ${SPOKEN}` : ""}${said.overheard ? " It was heard through the open microphone: if it is no answer to that, ask again." : ""}`);
    else if (!this.stopped) this.tell(this.options.askMs > 0 ? `You asked: "${text}" The user did not answer. ${without}.` : `Nobody can answer now. ${without}: ${text}`);
  }

  // ── Tasks ──

  #log(kind, text) {
    this.tasks?.log(this.taskId, kind, text);
    this.talk.note(this.taskId, { ask: "say" }[kind] || kind, text);
  }

  #emitTasks() {
    if (this.tasks) this.emit({ type: "tasks", active: this.taskId, tasks: this.tasks.list(["active", "queued", "paused"]).map(({ id, title, state }) => ({ id, title, state })) });
  }

  #begin({ id = null, request, spoken = false, by = "", title = "" }) {
    this.task = words(request);
    const known = id == null ? null : this.tasks?.get(id);
    this.notes = known ? known.notes.slice() : [];
    const before = known?.state === "paused" ? [`You worked on it before and stopped: ${known.reason || "it was paused."} Go on from where the screen is now, and do not repeat what is done.`, ...known.log.slice(-12).map((entry) => `- ${entry.text}`)] : [];
    if (this.tasks) {
      const task = known || this.tasks.create({ request: !this.overheard && this.task || "(spoken)", title, state: "queued", by });
      this.taskId = task.id;
      this.task ||= task.request;
      this.tasks.setState(task.id, "active");
    } else this.taskId = (this.taskId || 0) + 1;
    Object.assign(this, { next: null, sent: null, idleReplies: 0, watching: 0, interjected: false, doubted: false, talked: false, didSome: false, repeat: { text: "", count: 0, sent: 0 } });
    this.said = this.task && !this.listening ? [this.task] : [];
    this.acts.begin();
    this.beganAt = Date.now();
    this.taskStartedAt = this.now();
    this.taskPausedMs = this.pausedMs;
    this.taskReplies = this.stats.replies;
    if (!this.listening) {
      if (!this.overheard) this.talk.note(this.taskId, "user", this.task);
      this.tell(`${this.overheard ? "Heard" : "New task"}: "${this.task}"${spoken ? ` ${SPOKEN}` : ""}${PLAYING[this.overheard] || ""}`);
      if (before.length) this.tell(before.join("\n"));
      if (this.notes.length) this.tell(`Your notes on it: ${this.notes.map((note, index) => `${index + 1}. ${note}`).join(" | ")}`);
    }
    this.#emitTasks();
  }

  #finish({ status, summary, state }) {
    this.#log("end", `${status}: ${summary}`);
    if (!this.tasks || this.taskId == null) return;
    const kept = status === "done" ? "done" : status === "failed" ? "failed" : state || "paused";
    this.tasks.setState(this.taskId, kept, { ended: status, ...(kept === "paused" ? { reason: summary } : { summary }) });
    this.#emitTasks();
  }

  async run({ task, taskId = null, listening = false, quiet = false, spoken = false, overheard = "", by = "", title = "", signal = null } = {}) {
    const { options, desk } = this;
    this.startedAt = this.now();
    this.heardAt = this.startedAt;
    this.listening = Boolean(listening);
    this.pausing = quiet;
    this.task = words(task);
    this.overheard = overheard;
    const onAbort = () => this.stop("stopped");
    signal?.addEventListener?.("abort", onAbort, { once: true });
    if (signal?.aborted) onAbort();
    desk.on("user", this.#onUser);
    desk.on("escape2", this.#onEscape);
    desk.on("displays", this.#onDisplays);
    const finished = []; // { id, title, status, summary }
    let outcome = null;
    try {
      this.picture = (await desk.start(options.capture || {})).picture;
      desk.arm(true);
      this.talk.system = rulesText({ permission: options.permission, withTasks: Boolean(this.tasks), preferences: this.tasks?.preferences(), instructions: options.instructions, saveFolder: options.saveFolder, extraRules: options.extraRules });
      this.#begin({ id: taskId, request: this.task, spoken, by, title });
      this.emit({ type: "status", status: "running", message: "Live control started." });
      this.home = (await desk.waitForFrame({ after: 0, timeoutMs: 3000 }))?.cursor || null;
      while (!this.stopped) {
        outcome = await this.#work();
        if (!outcome) break; // stopped from outside
        if (outcome.status === "ignored") break;
        this.#finish(outcome);
        if (outcome.status !== "switched") finished.push({ id: this.taskId, title: this.tasks?.get(this.taskId)?.title || titleFrom(this.task), status: outcome.status, summary: outcome.summary });
        const next = outcome.status === "error" ? null : this.next != null ? this.tasks?.get(this.next) : this.tasks?.nextQueued();
        if (!next || this.stopped) break;
        this.tell(`The task before this one ended (${outcome.status}): ${outcome.summary.slice(0, 200)}`);
        this.#begin({ id: next.id, request: next.request });
        this.emit({ type: "status", status: "next_task", message: `Next: ${next.title}` });
        outcome = null;
      }
    } catch (error) {
      outcome = { status: "error", summary: String(error?.message || error).slice(0, 400), code: error?.code };
      if (!this.overheard) this.#finish(outcome);
    } finally {
      this.ending = true;
      signal?.removeEventListener?.("abort", onAbort);
      desk.off("user", this.#onUser);
      desk.off("escape2", this.#onEscape);
      desk.off("displays", this.#onDisplays);
      this.acts.end();
      desk.arm(false);
      await desk.request({ op: "release" }, 2000).catch(() => {});
      // The pointer goes back to where the user left it, unless they moved it.
      const moved = this.stats.interruptionKinds.some((kind) => /^(?:mouse|click)/.test(kind));
      if (options.returnPointer && this.home && this.acts.pointer && !moved && [null, "stopped"].includes(this.stopped)) await desk.request({ op: "move", x: this.home.x, y: this.home.y, ms: 0 }, 1500).catch(() => {});
    }
    if (!outcome) {
      outcome = { status: this.stopped, summary: { user_pressed_escape: "The user pressed Escape twice.", user_took_over: "The user took over the mouse or keyboard." }[this.stopped] || "Stopped." };
      if (!this.overheard) this.#finish(outcome);
    }
    if (this.overheard) { // nobody asked for anything
      this.tasks?.setState(this.taskId, "done");
      this.tasks?.remove(this.taskId);
      this.talk.forget(this.taskId);
    }
    this.tasks?.pauseQueued(outcome.status === "done" ? "Not started." : "The run before it was stopped.");
    this.#emitTasks();
    if (finished.length > 1) {
      const open = finished.filter((item) => item.status !== "done");
      outcome = { ...outcome, status: open.at(-1)?.status || "done", summary: finished.map((item) => `${item.title}: ${item.summary}`).join("\n"), tasks: finished };
    }
    return this.#result(outcome);
  }

  #result({ state: _state, ...outcome }) {
    const { stats } = this, elapsedMs = this.now() - this.startedAt, marks = [...this.acts.marks.values()];
    return {
      ...outcome,
      said: this.lines,
      notes: this.notes,
      ...(this.tasks ? { taskId: this.taskId } : {}),
      lastReplies: this.replies,
      finalFrame: this.desk.latestFrame()?.path || null,
      marks: marks.length,
      marksStayMs: lingerMs(marks.length, marks.reduce((sum, mark) => sum + mark.characters, 0)),
      timing: {
        elapsedMs,
        replies: stats.replies,
        actions: stats.actions,
        failedCommands: stats.failures,
        interruptions: stats.interruptions,
        interruptionKinds: stats.interruptionKinds,
        medianFirstTokenMs: median(stats.firstTokenMs),
        medianReplyMs: median(stats.replyMs),
        medianActionMs: median(stats.actionMs),
        actionsPerSecond: elapsedMs > 0 ? Number((stats.actions / (elapsedMs / 1000)).toFixed(2)) : 0,
      },
    };
  }

  // One task, reply after reply. Returns how it ended, or null when the run was stopped.
  async #work() {
    const { options } = this;
    let brokenSince = 0, failures = 0, limited = false;
    for (;;) {
      await this.#revive();
      await this.#untilNeeded();
      if (this.stopped) return null;
      if (this.now() - this.taskStartedAt - (this.pausedMs - this.taskPausedMs) > options.maxSeconds * 1000) return { status: "timeout", summary: `Stopped after the ${options.maxSeconds} s limit.` };
      if (this.stats.replies - this.taskReplies >= options.maxReplies) return { status: "reply_limit", summary: `Stopped after ${options.maxReplies} replies.` };
      try {
        const ended = await this.#reply();
        if (brokenSince) {
          this.tell(limited ? "The service you run on answers only so many replies a minute. Put more into each reply." : `Your connection was lost for ${seconds(this.now() - brokenSince)} before that reply.`);
          this.emit({ type: "status", status: "running", message: "Connected again." });
        }
        brokenSince = failures = 0;
        limited = false;
        if (ended) return ended;
      } catch (error) {
        if (this.stopped) return null;
        const summary = String(error?.message || error).slice(0, 400);
        brokenSince ||= this.now();
        limited ||= Number(error?.status) === 429;
        const told = Number(error?.retryAfterMs) || 0, left = (limited ? options.busyMs : options.outageMs) - (this.now() - brokenSince);
        if (!worthRetrying(error) || left <= 0 || told > left) return { status: "error", code: errorCode(error), summary };
        const delay = Math.min(left, limited ? told || options.busyTryMs : Math.max(told, Math.min(8000, 400 * 2 ** failures)));
        failures += 1;
        this.emit({ type: "status", status: "reconnecting", message: `No answer from the model. Trying again… (${summary.slice(0, 120)})` });
        for (const until = this.now() + delay; !this.stopped && this.now() < until;) await pause(Math.min(100, delay));
      }
    }
  }

  // An exited helper is started again; the run goes on from a new picture.
  async #revive() {
    const { desk } = this;
    if (!desk.closed || !desk.restart) return;
    if (this.restarts >= this.options.helperRestarts) throw Object.assign(new Error("The screen helper stopped working."), { code: "helper_exited" });
    this.restarts += 1;
    this.emit({ type: "status", status: "reconnecting", message: "The screen helper stopped. Starting it again…" });
    this.picture = (await desk.restart()).picture;
    desk.arm(true);
    this.acts.marks.clear();
    this.held.clear();
    this.sent = null;
    this.lastActionT = 0;
    this.tell("The screen helper stopped and was started again, so some of your last commands may not have run, held keys were released and your marks are gone. Check the new picture before you repeat anything.");
    await desk.waitForFrame({ after: 0, timeoutMs: 3000 });
  }

  // The user's hands are off the mouse and keyboard. False when the run was stopped meanwhile.
  async quiet() {
    // Before it has touched them itself, only a screen the user is changing is worth a short wait.
    const since = () => (this.usesInput ? this.userInputAt : this.disturbedAt), ms = this.usesInput ? this.options.resumeAfterMs : Math.min(400, this.options.resumeAfterMs);
    while (!this.stopped && (since() && this.now() - since() < ms || this.composing)) await pause(30);
    return !this.stopped;
  }

  // While somebody speaks there is nothing to ask before they have said more, unless it is
  // in the middle of a part they have finished.
  async #untilNeeded() {
    await this.quiet();
    const enough = () => (this.task.match(/[\p{L}\p{N}]+/gu) || []).length >= EARLY_WORDS && (this.sent?.ran || this.task.length >= (this.preparedFor?.length || 0) + MORE_CHARS || this.preparedFor == null);
    while (!this.stopped && this.listening && !this.pausing && !enough()) {
      if (this.now() - this.heardAt > this.options.silenceMs) { this.stop("stopped"); return; } // the microphone went away without a last word
      await pause(20);
    }
  }

  // Waits while the user writes. Past a moment, the screen it planned for is old: the rest
  // of that reply is dropped.
  async #whileComposing() {
    if (!this.composing) return;
    const since = this.now();
    while (this.composing && !this.stopped && !this.interrupted) await pause(30);
    if (this.interrupted || this.now() - since < 1500) return;
    this.tell("The user was writing to you for a while and then sent nothing, so the rest of your last reply was skipped. Go on from the new picture.");
    this.#interrupt();
  }

  // ── What the model is sent ──

  async #nextPicture() {
    const { desk, options, sent } = this;
    // It only looked, and nothing has moved since: the same picture again would tell it nothing.
    if (sent?.idle) for (const until = this.now() + Math.min(3000, 700 * this.idleReplies); this.now() < until && !this.stopped && !this.pending.length && !this.listening && desk.latestFrame()?.seq === sent.seq;) await pause(30);
    return this.#settled();
  }

  // The newest picture, a moment after the screen has reacted to the last action. No reaction
  // at all is waited for longer.
  #settled() {
    const { lastActionT, options } = this;
    return this.desk.waitForFrame({ after: lastActionT + options.settleMs / 1000, stableAfter: lastActionT, timeoutMs: options.frameWaitMs });
  }

  // The app in front, and its shortcuts the first time the model meets it.
  async #lookFront() {
    if (!this.menus) return;
    const front = await this.desk.front().catch(() => null), app = front?.ok ? front.app : "";
    if (!app) return;
    if (app !== this.front) this.tasks?.did(this.taskId, `[${app} is in front]`);
    this.front = app;
    if (this.talk.told.has(app)) return;
    if (!this.shortcuts.has(app)) this.shortcuts.set(app, this.menus.look().then(shortcutsOf));
    const list = await Promise.race([this.shortcuts.get(app), pause(FRONT_MS)]);
    if (list == null) return; // it comes with a later picture
    this.talk.told.add(app);
    if (list) this.tell(`Shortcuts of ${app}, from its menus: ${list}`);
  }

  async #message(frame) {
    const { talk, desk } = this;
    if (talk.isFull) talk.afresh();
    const [image] = await Promise.all([frame?.path && (frame.seq !== this.sent?.seq || !talk.turns.length) ? this.readImage(frame.path).catch(() => null) : null, this.#lookFront()]);
    const header = [`Picture ${frame?.seq ?? "?"} (${this.picture.w}x${this.picture.h})${frame?.receivedAt ? `, taken ${seconds(this.now() - frame.receivedAt)} ago` : ""}; ${seconds(this.now() - this.taskStartedAt)} into the task. It is ${new Date().toLocaleString("en-GB", { weekday: "long", day: "numeric", month: "long", year: "numeric", hour: "2-digit", minute: "2-digit" })}.${this.front ? ` ${this.front} is in front.` : ""}`];
    if (frame && !image && frame.seq === this.sent?.seq) header.push("The screen still looks exactly as in the last picture.");
    if (!talk.turns.length && talk.before && !this.listening) header.push(`The task now: "${this.task}"`);
    if (this.listening) this.preparedFor = this.task;
    if (this.draft) header.push(this.#complete({ spoken: true, overheard: this.overheard }));
    else if (this.listening) header.push(`${this.overheard ? "Heard, and somebody is STILL SPEAKING. The" : "The user is STILL SPEAKING. Their"} words so far: "${this.task.slice(0, 1500)}". What of it is finished, or can be got ready, and is not done yet? Do that now.`);
    if (frame?.cursor) { const at = desk.toPicture(frame.cursor); header.push(`Pointer at ${Math.round(at.x)},${Math.round(at.y)}.`); }
    if (frame?.t != null) header.push(`Monotonic time ${this.helperNow().toFixed(2)} s; this picture was captured at ${Number(frame.t).toFixed(2)} s.`);
    const thumbs = (this.layout || []).filter((region) => region.kind === "thumb");
    if (thumbs.length) header.push(`Other displays (thumbnails, may be stale): ${thumbs.map(({ rect }, index) => `${index + 1} at ${Math.round(rect.x)},${Math.round(rect.y)} ${Math.round(rect.w)}x${Math.round(rect.h)}`).join("; ")}. The large view is the display with the pointer; peek N shows another.`);
    if (this.held.size) header.push(`Still held down: ${[...this.held].join(", ")}.`);
    const open = this.tasks?.list(["active", "queued"]) || [];
    if (open.length > 1) header.push(`Tasks: ${open.map((item) => `#${item.id} ${item.state === "active" ? "(now)" : "(queued)"} ${item.title.slice(0, 80)}`).join("; ")}. Work on the one marked now; the next starts by itself when you write done.`);
    this.telling = { pending: this.pending.splice(0), answers: this.answers.splice(0) };
    header.push(...this.telling.pending);
    const content = [{ type: "text", text: header.join("\n") }];
    const earlier = this.motion && image ? desk.earlierFrame?.(300) : null;
    if (earlier && earlier.seq !== frame.seq) {
      const before = await this.readImage(earlier.path).catch(() => null);
      if (before) content.push({ type: "text", text: `${seconds((frame.t - earlier.t) * 1000)} before the newest picture:` }, picture(before), { type: "text", text: "The newest picture:" });
    }
    if (image) content.push(picture(image));
    for (const { text, image: close } of this.telling.answers) content.push({ type: "text", text }, ...(close ? [picture(close)] : []));
    if (image) this.newestImage = image;
    return talk.messages(content);
  }

  // What the last reply did to the screen, judged only now, because an app needs a moment
  // to show it. True when the same commands have had no effect for too long.
  #judgeLast(frame) {
    const { sent } = this;
    if (!sent || !frame) return false;
    let box = frame.seq === sent.seq ? null : this.desk.changedBetween?.(sent.seq, frame.seq);
    if (box === undefined && (frame.change ?? 1) < 0.002) box = null; // an older helper tells only how much
    // Looking on while something moves is watching, not idling.
    if (sent.idle && box) { this.idleReplies = 0; this.watching += 1; } else this.watching = 0;
    if (this.listening) return false;
    const same = Boolean(sent.reply) && sent.reply === this.repeat.text;
    this.repeat = { text: sent.reply, count: same && box === null ? this.repeat.count + 1 : 1, sent: same ? this.repeat.sent + 1 : 1 };
    if (box) this.tell(`Changed on screen since your last picture: ${Math.round(box.w)}x${Math.round(box.h)} at ${Math.round(box.x)},${Math.round(box.y)}.`);
    else if (box === null) this.tell(`Nothing changed on screen since your last picture.${sent.reply && sent.idle ? " If the goal is reached, write done now; otherwise act." : ""}`);
    if (this.repeat.count >= 3) this.tell(`You have sent this exact reply ${this.repeat.count} times and the screen did not change. Do something different, or write fail.`);
    else if (box && !sent.idle && this.repeat.sent >= 8) this.tell(`You have sent this exact reply ${this.repeat.sent} times. Go on only if that change is the effect you want; several commands fit in one reply.`);
    return this.repeat.count >= 6;
  }

  // ── One reply ──

  // Returns how the task ended, or null when it goes on.
  async #reply() {
    const { options, desk, stats } = this;
    const frame = await this.#nextPicture();
    if (this.stopped) return null;
    if (this.#judgeLast(frame)) return { status: "failed", summary: "Stopped: the same commands kept repeating without any effect on the screen." };
    // Places in this reply mean this picture, even if the main display switches while it runs.
    this.layout = Array.isArray(frame?.layout) ? frame.layout : Array.isArray(desk.layout) ? desk.layout : undefined;
    this.acts.see(frame?.layout);
    const { listening } = this, draft = this.draft = listening && this.pausing ? { words: this.task, heard: Boolean(this.overheard) } : null;
    const messages = await this.#message(frame), user = messages.at(-1);
    // They went on, or stopped, while the message was put together: it says something else now.
    if (this.draft !== draft || !draft && listening && (!this.listening || this.pausing)) {
      this.pending.unshift(...this.telling.pending);
      this.answers.unshift(...this.telling.answers);
      this.draft = null;
      return null;
    }
    const turn = this.turn = {
      abort: new AbortController(), lines: new LineStream(), chain: Promise.resolve(), begun: this.now(), firstAt: null,
      dropped: "", kept: [], remarks: [], actions: 0, ran: 0, ranAt: [], shows: false, did: [], typed: "", prose: null, answered: false, ignored: false, remark: [],
      failure: null, ended: null, closed: false, interrupted: false, cold: "",
    };
    this.taken.clear();
    if (draft) turn.chain = this.#untilSure(turn);
    const broke = await this.#read(messages, turn);
    await turn.chain;
    this.draft = null;
    const reply = turn.kept.join("\n"), first = turn.firstAt == null ? null : turn.firstAt - turn.begun;
    const cut = turn.typed && `text ${turn.typed}`;
    if (cut) { turn.did.push(`${cut} (cut off there)`); this.tasks?.did(this.taskId, turn.did.at(-1)); }
    // Nothing of it arrived: ask again with a fresh picture, and tell it everything again. What
    // did arrive has run, and the next message says so.
    if (broke && !turn.kept.length && !cut) {
      this.turn = this.sent = null;
      this.pending.unshift(...this.telling.pending);
      this.answers.unshift(...this.telling.answers);
      throw broke;
    }
    stats.replies += 1;
    stats.replyMs.push(this.now() - turn.begun);
    if (first != null) stats.firstTokenMs.push(first);
    this.talk.push(user, reply || turn.remarks.join("\n"));
    this.replies = [...this.replies, reply.slice(0, 300)].slice(-4);
    if (turn.did.length) this.talk.note(this.taskId, "did", turn.did.join("; "));

    // Cut off before its first word: there is nothing to say about it.
    const { failure, interrupted } = turn, lines = interrupted && !reply ? [] : [`Your last reply: ${turn.ran === turn.actions ? `${turn.actions} command${turn.actions === 1 ? "" : "s"}` : `${turn.ran} of ${turn.actions} commands ran,`} in ${seconds(this.now() - turn.begun)}${first == null ? "" : ` (first token after ${seconds(first)})`}.`];
    if (turn.dropped && reply) lines.push(`${turn.dropped}, so nothing of that reply ran.`);
    if (failure) {
      this.talk.note(this.taskId, "not", `${failure.line.slice(0, 120)}: ${failure.error}`);
      lines.push(`Line "${failure.line.slice(0, 120)}" failed: ${failure.error}. Everything after it was skipped and held keys were released.`);
      if (failure.code !== "cancelled") await desk.request({ op: "release" }, 2000).catch(() => {});
    }
    if (failure || interrupted) this.held.clear();
    if (turn.remarks.length && turn.actions) lines.push("You wrote words before your commands. The user had to wait for them: begin with the command.");
    if (cut) lines.push(`Of the text you were writing, this much was typed: "${turn.typed.slice(-200)}".`);
    if (turn.cold) lines.push(`${turn.cold} was not running and starts with a window of its own. What you wrote after it was meant for a screen you had not seen, so it was skipped. Go on from the new picture.`);
    if (broke) lines.push("The connection broke in the middle of that reply; only the commands listed ran.");
    if (turn.ranAt.length) lines.push(`Ran (monotonic time): ${turn.ranAt.slice(-8).join("; ")}.`);
    if (!reply && !interrupted) lines.push("Your last reply was words only, so nothing happened. Write the commands, one per line. If the words are what the user should know, write answer and the words.");

    // Left out is what was heard, never the task it is working on.
    if (turn.remark.length && !turn.ignored && !interrupted) this.#takeOn();
    if (!interrupted) {
      if (!turn.ignored) for (const one of this.aside) this.#log("user", one);
      this.aside = [];
    }
    if (turn.ignored && !this.overheard && !interrupted) {
      this.interjected = false;
      if (!turn.actions && !turn.ended) lines.push(`What was heard is left out. The task goes on: "${this.task.slice(0, 1500)}". Write the next command.`);
    }

    // "done" from before the user stepped in, or before a command failed, covers commands that never ran.
    let ended = failure || interrupted || this.listening || turn.cold && turn.ran < turn.actions ? null : turn.ended;
    if (!reply && !interrupted && !this.listening && turn.remarks.length) {
      if (this.talked) ended = { status: "done", summary: visibleAnswer(turn.remarks.join("\n"), true).slice(0, 4000) };
      this.talked = true;
    }
    if (ended) ended = await this.#accepted(ended, turn, frame, lines);
    if (turn.interrupted) ended = null; // said just now
    else if (turn.actions) this.interjected = false;
    this.didSome ||= turn.ran > 0;
    this.sent = { reply, seq: frame?.seq ?? 0, idle: turn.actions === 0 && !failure, ran: turn.ran > 0 && failure?.code !== "still_speaking" && reply !== this.sent?.reply };
    // A model that stops acting without saying done must not idle until the time limit.
    const busy = turn.actions || failure || ended || interrupted || this.listening || turn.kept.some((line) => /^(?:task|remember|forget|motion|say)\b/i.test(line));
    this.idleReplies = busy ? 0 : this.idleReplies + 1;
    this.turn = null;
    const stalled = this.idleReplies >= options.maxIdleReplies || this.watching >= options.maxWatching;
    if (stalled && this.overheard) return { status: "ignored", summary: "" };
    if (stalled) return { status: "stalled", summary: `The model sent ${Math.max(this.idleReplies, this.watching)} replies in a row without a command or done. Check the final picture: the goal may already be reached.` };
    if (this.idleReplies === options.maxIdleReplies - 1) lines.push("You sent no command in your last replies. Write done if the goal is reached, otherwise the next command.");
    if (lines.length) this.pending.unshift(lines.join("\n"));
    return ended;
  }

  // Whether this is really the end. Three things are often taken for it and are not: having
  // answered a question that came up during the work, having written the commands, and not
  // knowing at once how to do it.
  async #accepted(ended, turn, frame, lines) {
    const { desk, options } = this;
    if (this.overheard) return { status: "ignored", summary: "" };
    if (this.interjected && !turn.actions && !turn.answered && ended.status === "done") {
      this.interjected = false;
      if (ended.summary) this.#say(ended.summary, { answer: true });
      lines.push(`The user has your answer. The task goes on: "${this.task.slice(0, 1500)}". Write the next command. Only if nothing of it is left, write done.`);
      return null;
    }
    if (ended.status === "failed" && !this.didSome && !turn.actions && !this.doubted) {
      this.doubted = true;
      lines.push(`You gave up before you tried anything. You have the user's whole Mac: every app, the browser, the menus, the files and Terminal. Try it now. If it really cannot be done, or needs the user, write fail again and say what for.`);
      return null;
    }
    if (ended.status === "done" && turn.shows && !this.doubted) {
      const after = await this.#settled();
      if (after?.seq === frame?.seq || desk.changedBetween?.(frame?.seq, after?.seq) === null) {
        this.doubted = true;
        lines.push("You wrote done, but nothing at all changed on the screen after your commands. Look whether they worked. If they did, write done again.");
        return null;
      }
    }
    return ended;
  }

  // Reads the stream and starts every line as it comes. Returns the error that broke it off.
  async #read(messages, turn) {
    const { options } = this, { abort, lines } = turn;
    // A model that never starts, or stops in the middle, is not waited for.
    let late = false, broke = null, shownAt = 0;
    let watch = setTimeout(() => { late = true; abort.abort(); }, options.replyTimeoutMs);
    try {
      for await (const { text } of this.model.stream({ messages, maxTokens: options.maxTokens, signal: abort.signal })) {
        if (!text) continue;
        turn.firstAt ??= this.now();
        clearTimeout(watch);
        for (const line of lines.push(text)) this.#line(turn, line);
        if (turn.closed) break;
        // The rest of an answer comes at once, or not at all.
        watch = setTimeout(() => abort.abort(), turn.prose ? Math.min(2500, options.stallMs) : options.stallMs);
        const begun = !(this.draft && this.listening) && turn.prose?.length > 1 && turn.prose || (!turn.actions && !this.listening && /^\s*answer\s+(.+)/i.exec(lines.open)?.slice(1));
        if (begun && !this.interjected && this.now() - shownAt >= 35) {
          this.#takeOn();
          this.emit({ type: "answer", text: visibleAnswer([...begun, ...(turn.prose ? [lines.open] : [])].join("\n")) });
          shownAt = this.now();
        }
        this.#typeAhead(turn);
      }
      if (!turn.closed && !late) for (const line of lines.flush()) this.#line(turn, line);
    } catch (error) {
      if (!abort.signal.aborted) broke = error;
    } finally { clearTimeout(watch); }
    if (turn.prose) turn.ended.summary = visibleAnswer(turn.prose.join("\n"), true).slice(0, 4000);
    if (shownAt && (this.stopped || turn.interrupted)) this.emit({ type: "answer", text: "" });
    return late && !turn.interrupted && !this.stopped ? new Error("The model did not answer in time.") : broke;
  }

  // Nothing more of this reply is wanted.
  #close(turn) { turn.closed = true; turn.abort.abort(); }

  #fail(turn, line, { error, code }) {
    this.stats.failures += 1;
    turn.failure ||= { line, error: error || code || "failed", code };
    this.#close(turn);
  }

  // A long `text` line is typed as it is written, not after its newline.
  #typeAhead(turn) {
    if (turn.closed || turn.prose) return;
    const text = partialText(turn.lines.open), piece = text.slice(turn.ahead || 0);
    if (piece.length < this.options.typeAheadChars) return;
    const more = Boolean(turn.ahead);
    turn.ahead = text.length;
    turn.chain = turn.chain.then(() => this.#act(turn, `text ${piece}`, { op: "text", text: piece, more, ahead: true }));
  }

  #line(turn, line) {
    if (turn.closed) return;
    if (turn.prose) { if (!/^\s*look\s*$/i.test(line)) turn.prose.push(line.replace(/^\s*answer\s+/i, "")); return; } // the rest of an answer, whatever it says
    const command = parseLine(line, { picture: this.picture }), label = line.trim(), ahead = turn.ahead;
    turn.ahead = 0;
    if (command.kind === "skip") return;
    // Words before the first command are a thought, and alone they may be the answer. Between
    // commands they are a step that was not understood: what follows would act on the wrong thing.
    if (!turn.kept.length && isRemark(label, command)) { turn.remarks.push(label); return; }
    turn.kept.push(label);
    const inTurn = (work) => { turn.chain = turn.chain.then(() => (this.#over ? null : work())); };
    if (command.error) { this.#fail(turn, label, command); return; }
    if (command.kind === "ignore") {
      turn.ignored = true;
      this.said = this.said.filter((one) => !this.aside.includes(one)); // at once: it allows nothing that this reply still does
      if (this.overheard && !turn.actions) { turn.ended = { status: "ignored", summary: "" }; this.#close(turn); }
      return;
    }
    // Nobody wants to be talked to in the middle of a sentence.
    if (command.kind === "say" && this.listening && !this.draft) return;
    // Before it is clear that the words were for it, a remark may be about leaving them out.
    if (this.overheard && command.kind === "say") { turn.remark.push(command.text); return; }
    if (!["look", "note", "noteClear", "motion"].includes(command.kind) && !WAITS.has(command.op) && (command.kind !== "done" || command.text || turn.actions)) { if (this.draft) inTurn(() => this.#takeOn()); else this.#takeOn(); }
    switch (command.kind) {
      case "look": this.#close(turn); return;
      case "answer": case "done": case "fail":
        turn.ended = { status: command.kind === "fail" ? "failed" : "done", summary: "" };
        turn.prose = [command.text];
        return;
      case "say":
        turn.answered = true;
        inTurn(() => this.#say(command.text, { answer: this.interjected }));
        return;
      case "ask":
        turn.actions += 1; // waiting for an answer is no idling
        inTurn(async () => { if (this.listening) return; await this.#askUser(command); turn.ran += 1; });
        this.#close(turn);
        return;
      case "note":
        this.notes = [...this.notes, command.text].slice(-20);
        this.tasks?.note(this.taskId, command.text);
        this.talk.note(this.taskId, "note", command.text);
        return;
      case "noteClear":
        if (command.index == null) this.notes = [];
        else this.notes.splice(command.index - 1, 1);
        this.tasks?.clearNote(this.taskId, command.index);
        return;
      case "motion": this.motion = command.on; return;
      case "memory": inTurn(() => this.#memory(command)); return;
      // In its turn: "done" for a task must not overtake its clicks.
      case "task": inTurn(() => { const ended = !this.listening && this.#taskCommand(command); if (ended) { turn.ended = ended; this.#close(turn); } }); return;
      default:
        turn.actions += 1;
        if (ahead) { command.text = command.text.slice(ahead); command.more = true; }
        turn.chain = turn.chain.then(() => this.#act(turn, label, command));
        if (ASKS.has(command.op)) this.#close(turn);
    }
  }

  // Carries one command out, when its turn comes. command.ahead: a piece of a line still being written.
  async #act(turn, label, command) {
    await this.#whileComposing();
    if (this.#over) return;
    const needs = NEEDS.get(command.op) || [];
    if (turn.cold) return;
    if (needs.some((scope) => this.taken.has(scope))) { this.#giveWay(turn, label); return; }
    if (!this.usesInput && !PASSIVE.has(command.op)) {
      this.usesInput = true;
      if (this.userInputAt && this.now() - this.userInputAt < this.options.resumeAfterMs) {
        this.tell("The user was moving the mouse when you wanted to use it, so your commands from there on were skipped. Look at the new picture and continue.");
        this.emit({ type: "status", status: "paused", message: "Waiting for you to let go of the mouse." });
        this.#interrupt();
        return;
      }
    }
    const begin = this.now();
    this.doing = command.op;
    const result = await this.acts.do(command).catch((error) => ({ ok: false, error: String(error?.message || error) }));
    this.doing = "";
    this.actedAt = this.now();
    if (result?.t) this.lastActionT = Math.max(this.lastActionT, result.t);
    if (command.ahead) {
      if (result?.ok === false) this.#fail(turn, label, result);
      else turn.typed += command.text;
      return;
    }
    this.stats.actionMs.push(this.now() - begin);
    this.stats.actions += 1;
    this.emit({ type: "action", line: label, ok: result?.ok !== false });
    if (result?.ok === false) { this.#fail(turn, label, result); return; }
    turn.typed = "";
    turn.ran += 1;
    turn.ranAt.push(`${label.slice(0, 60)}${result?.checked ? ` (checked: ${result.checked})` : ""} at ${this.helperNow().toFixed(2)}`);
    turn.shows ||= SHOWS.has(command.op);
    if (result?.cold) turn.cold = result.cold;
    const did = `${label.slice(0, 160)}${result?.did ? ` (${result.did})` : ""}`;
    turn.did.push(did);
    if (CHANGES.has(command.op)) this.tasks?.did(this.taskId, did);
    if (command.op === "hold" && command.ms == null) for (const key of command.keys || [command.key]) this.held.add(key);
    else if (command.op === "down") this.held.add(`${command.button || "left"} mouse button`);
    else if (command.op === "let") this.held.delete(command.key);
    else if (command.op === "up") this.held.delete(`${command.button || "left"} mouse button`);
    else if (command.op === "release") this.held.clear();
  }

  // The user is using what this command needs: it and the rest are skipped.
  #giveWay(turn, label) {
    const typing = this.taken.has("keyboard");
    this.disturbedAt = this.now();
    this.tell(`The user ${typing ? "was typing" : "moved the mouse"}, so "${label.slice(0, 80)}" and everything after it were skipped; what came before it ran. Look at the new picture and continue.`);
    this.emit({ type: "status", status: "paused", message: `Paused: you have the ${typing ? "keyboard" : "mouse"}. Glide continues when you stop.` });
    turn.interrupted = true;
    turn.abort.abort();
  }

  #say(text, { answer = false } = {}) {
    this.lines.push(text);
    this.#log("say", text);
    this.emit({ type: "say", text, answer });
  }

  #memory({ op, text, index }) {
    if (!this.tasks) return;
    if (op === "forget") { if (!this.tasks.forget(index)) this.tell(`There is no remembered line ${index}.`); return; }
    const kept = this.tasks.remember(text);
    if (!kept.ok) this.tell(kept.error);
    else if (!kept.known) this.emit({ type: "remembered", text });
  }

  // Changes the task list. Returns how the current task ended when it did.
  #taskCommand({ op, id, text, title, request }) {
    const { tasks } = this;
    if (!tasks) { this.tell("There is no task list in this run."); return null; }
    if (op === "list") {
      this.answer(`Tasks:\n${tasks.list(["active", "queued", "paused"]).map((task) => `#${task.id} (${task.state}) ${task.title}${task.reason ? `: ${task.reason}` : ""}`).join("\n") || "none"}`);
      return null;
    }
    if (op === "add") {
      const task = tasks.create({ request, title, state: "queued", by: "model" });
      this.tell(`Queued as task #${task.id}: ${task.title}. It starts after the current one.`);
      this.#emitTasks();
      return null;
    }
    const task = tasks.get(id);
    if (!task) { this.tell(`There is no task #${id}.`); return null; }
    const current = task.id === this.taskId;
    if (op === "start") {
      if (current) return null;
      this.next = task.id;
      return { status: "switched", state: "queued", summary: `Set aside for "${task.title}".` };
    }
    const state = { pause: "paused", drop: "dropped", done: "done" }[op];
    if (op === "title") tasks.update(id, { title: text });
    else if (current) return { status: state, state, summary: text || { pause: "Paused.", drop: "Dropped.", done: "Done." }[op] };
    else tasks.setState(id, state, op === "done" ? { summary: text } : { reason: text });
    this.#emitTasks();
    return null;
  }
}

module.exports = { LiveControlSession, windowText, worthRetrying };
