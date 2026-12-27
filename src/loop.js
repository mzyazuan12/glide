"use strict";

// The live control loop. The model watches the newest picture of the screen and answers
// in command lines. Each line runs the moment it is complete, while the model writes the
// next; when a reply ends, the next picture goes back with what became of it. There is no
// round trip for an action, no planner and no second model.
//
// An answer takes about a second, and a sentence or a page goes on meanwhile. So a model that
// can answer several questions at once (`lanes`) is asked again as soon as there is something
// new: more words, or a screen that looks different while the last reply only waits. All of the
// replies are about one task, and whichever knows the next step first takes it. A reply knows how
// many steps had been taken when it was asked for. Those taken since are passed over at its
// beginning; when they were others than it would have taken, it is thrown away.
//
// The conversation (talk.js) goes on from task to task. acts.js carries the commands out.
// desk, model and clock are handed in, so the loop runs in tests on a pretended screen.

const fs = require("node:fs");
const { parseLine, partialText, partialPoint } = require("./grammar");
const { LineStream } = require("./line-stream");
const { Acts, place, stillSpeaking, windowText } = require("./acts");
const { saysYes, refuses, visibleAnswer } = require("./answers");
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
  loadMs: 2000,           // a page that still loads is waited for this long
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
  reviewMs: 2000,         // so long the user can still stop a Send, Pay or Delete they asked for
  approveMs: 120000,      // and so long one that needs their yes waits for it
  askMs: 120000,          // how long a question waits for the user's answer; 0: nobody can answer
  sureMs: 350,            // words that have stood this long were not heard wrongly
  silenceMs: 30000,       // a spoken task with no new word for this long is dropped
  returnPointer: true,    // put the pointer back where the user had it
});

// What a command needs. The user's own mouse takes the pointer and clicks away, their
// typing the keyboard and clicks; everything else goes on.
const AROUND_PX = 24; // what lights up around a field belongs to it
const NEEDS = new Map([
  ...["move", "moveBy", "nudge", "scroll"].map((op) => [op, ["pointer"]]),
  ...["click", "down", "up", "drag", "stroke", "review"].map((op) => [op, ["pointer", "click"]]),
  ...["key", "hold", "let", "text", "paste", "copy", "replace", "select", "system"].map((op) => [op, ["keyboard"]]),
  ...["open", "start", "window", "menu", "file"].map((op) => [op, ["click"]]),
]);
const TAKES = { mouse: ["pointer", "click"], key: ["keyboard", "click"] };
// Looking, drawing and what needs no screen never get in the user's way.
const PASSIVE = new Set(["ink", "erase", "inspect", "read", "recall", "peek", "angle", "sleep", "waitUntil", "waitFor", "waitClick", "run", "offers", "fetch", "glide"]);
const WAITS = new Set(["sleep", "waitUntil", "waitFor", "waitClick"]);
// Their answer comes with the next picture, so the reply ends there.
const ASKS = new Set(["inspect", "read", "recall", "offers", "fetch", "file"]);
// Belongs on the list of what can be undone.
const CHANGES = new Set(["click", "drag", "stroke", "key", "text", "paste", "replace", "menu", "open", "quit", "window", "system", "sound", "run", "start", "file", "glide"]);
const LOST = new Set(["timeout", "helper_exited"]); // it may have been carried out all the same
// Its effect is there to be seen.
const SHOWS = new Set(["click", "drag", "stroke", "text", "paste", "replace", "menu", "open", "window"]);
// Leaves nothing behind, so it is no step.
const LOOKS = new Set([...WAITS, "inspect", "read", "recall", "offers", "fetch", "peek", "angle", "move", "moveBy", "nudge"]);
// Does the same from wherever it is written.
const ANYWHERE = new Set(["open", "start", "run", "quit", "sound", "glide", "task", "memory"]);

const EARLY_WORDS = 2;  // one alone is no order yet
const MORE_CHARS = 12;  // that somebody has to say before a model with one lane is asked again
const TALK_CHARS = 30;  // the same for every model, as long as nothing they said was for it
const PACE_MS = 300;    // between two questions about one sentence or one screen
const VAIN = 2;         // so many about the screen may bring nothing; after that they come at half the pace each time
const NEW_PART = 0.05;  // of the picture that has to look different before it is asked about once more
const STILL_MS = 50;    // a page that is being drawn has come to rest by then
const GLANCE_MS = 200;  // so long what was done a moment ago gets to show itself in a picture that nobody waits for
const MAX_UNSEEN = 3;   // so often it is sent back to look after a paste
const TICK_MS = 5;
const BETWEEN_MS = 500; // from a link to the first word of the next page
const SENT_MS = 1000;   // from a Return in a search to something new under it
const PAINT_MS = 150;   // a page that has just loaded is on the screen by then
const FRONT_MS = 150;   // the first picture waits this long for the shortcuts of the app
const SPOKEN = "(These words were spoken. A name may be misheard: go by what fits the screen.)";

const pause = (ms) => new Promise((resolve) => { setTimeout(resolve, ms); });
const seconds = (ms) => `${(ms / 1000).toFixed(2)} s`;
const picture = (image) => ({ type: "image_url", image_url: { url: `data:image/jpeg;base64,${image.toString("base64")}`, detail: "high" } });
const words = (text) => String(text || "").trim();
const alike = (a, b) => { const bare = (text) => (text.toLowerCase().match(/[\p{L}\p{N}]+/gu) || []).join(" "); return bare(a) === bare(b); };
// What has become of the words a reply was written for: "same", "more" were said after them, or
// they were heard wrongly and "changed". Where a word ends differs from guess to guess (you tube).
const WORDS = new Intl.Segmenter(undefined, { granularity: "word" });
const heardWords = (text) => [...WORDS.segment(text.toLowerCase())].filter((one) => one.isWordLike).map((one) => one.segment.replace(/[^\p{L}\p{N}\p{M}]/gu, ""));
function since(then, now) {
  if (then === now) return "same";
  const before = heardWords(then).join(""), after = heardWords(now);
  let so = "", at = 0;
  while (so.length < before.length && at < after.length) so += after[at++];
  return so !== before ? "changed" : at < after.length ? "more" : "same";
}
const PLAYING = { playing: " This Mac is playing sound right now: maybe it was that." };

// Whether two commands are the same step. Two replies aim at one button in slightly different places.
const near = (a, b, px) => Math.hypot(a.x - b.x, a.y - b.y) <= px;
function sameStep(a, b) {
  if (a.op !== b.op) return false;
  if (a.op === "open") return place(a.url || a.file || a.name) === place(b.url || b.file || b.name);
  const { point: p, points: ps, words: v, text: t = "", ...x } = a, { point: q, points: qs, words: w, text: u = "", ...y } = b, one = p || ps?.[0], other = q || qs?.[0];
  const there = v && w ? alike(v, w) && !(one && other && !near(one, other, 2 * AROUND_PX)) : Boolean(one) === Boolean(other) && !(one && !near(one, other, AROUND_PX));
  return there && (a.op === "ink" ? a.shape === b.shape : t.trim().toLowerCase() === u.trim().toLowerCase() && t.endsWith("\n") === u.endsWith("\n") && JSON.stringify(x) === JSON.stringify(y));
}
// What a command is to a reply that stands at step `at` while others have gone on: "done" already (step: by which), "new",
// or "lost": they did something else, and it was written for another screen. at: where the reply stands then.
// under: the step that was being done when it was asked for, which it may leave out.
function placeOf(steps, at, command, under = -1) {
  if (at >= steps.length || LOOKS.has(command.op) && !WAITS.has(command.op)) return { so: "new", at };
  if (WAITS.has(command.op)) return { so: "done", at };
  const found = ANYWHERE.has(command.op) ? steps.findIndex((one, index) => index >= at && sameStep(one.command, command)) : sameStep(steps[at].command, command) ? at : -1;
  if (found >= 0) return { so: "done", at: found + 1, step: steps[found] };
  if (ANYWHERE.has(command.op)) return { so: "new", at: steps.length };
  return at === under ? placeOf(steps, at + 1, command) : { so: "lost", at };
}
// A line of the task list or of what is remembered is a step as well: twice, it would be there twice.
// whole: the text of which only the rest is typed now.
const stepOf = ({ kind, whole, more, ahead, ...command }) => (kind === "task" || kind === "memory" ? { op: kind, does: command.op, id: command.id, text: command.request || command.text } : whole ? { ...command, text: whole } : command);
const listOf = (steps) => steps.map(({ label }) => label.slice(0, 160)).join("; ").slice(-1500);

// One answer, as it is carried out. guess: the same answer to half a sentence, read as one to all of it (see #read). half:
// what that one is a guess for. sure: it says what is left if they stop there.
const replyTo = (question) => ({
  abort: new AbortController(), chain: Promise.resolve(), running: 0, firstAt: null, taken: new Set(), guess: null, half: null, sure: true,
  ready: [], over: false, broke: null, kept: [], remarks: [], actions: 0, ran: 0, ranAt: [], shows: false, unseen: false, did: [], typed: "", ahead: 0, aimed: false, prose: null, shown: null, answered: false, ignored: false, remark: [],
  failure: null, ended: null, closed: false, interrupted: false, lost: false, cold: "", left: "", ...question,
});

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
    this.stats = { asked: 0, replies: 0, actions: 0, failures: 0, firstTokenMs: [], replyMs: [], actionMs: [], interruptions: 0, interruptionKinds: [] };

    this.task = "";
    this.taskId = null;
    this.next = null;         // the task that follows this one, once decided
    this.said = [];           // the user's words in this task, the request first
    this.links = [];          // addresses that were read
    this.notes = [];
    this.lines = [];          // what it told the user
    this.replies = [];        // the last ones, for whoever looks into a run

    this.lanes = model.lanes || 1;
    this.asked = [];          // the questions on their way and the replies nobody has looked at yet, oldest first
    this.last = null;         // the newest question about this task
    this.turn = null;         // the reply that is carried out now
    this.current = null;      // its line that is being carried out: { label, command }
    this.steps = [];          // what has been done for this task: { label, command, left, cold }
    this.putting = null;      // the question that is being put together
    this.trouble = null;      // what went wrong with that
    this.round = 0;           // goes up when nothing that was asked before counts any more
    this.vain = 0;            // questions about nothing but a new look of the screen since the last step
    this.moved = null;        // { seq, at }: when the screen was first seen to differ from that picture
    this.sent = null;         // the last reply that was carried out, and the picture it answered
    this.repeat = { text: "", count: 0, sent: 0 }; // sent in a row; count: without any effect
    this.idleReplies = 0;
    this.watching = 0;
    this.interjected = false; // the user has said something that no reply has dealt with
    this.doubted = false;     // an end was sent back once because nothing had happened
    this.unseenEnds = 0;      // so often "done" came right after a paste that nobody saw arrive
    this.talked = false;      // a reply of words only was asked about
    this.pending = [];        // lines for the next message
    this.answers = [];        // what inspect, read, copy and run found: { text, image? }
    this.page = null;         // the web page in front: { url, pid }
    this.endless = null;      // the address of a page that was waited for in vain
    this.front = "";          // the app in front
    this.unsure = null;       // { label, seq }: a command whose answer got lost
    this.writing = 0;         // so many answers are being written
    this.shortcuts = new Map(); // app -> promise of its shortcuts

    this.listening = false;   // the user is still saying what they want
    this.pausing = false;     // and pauses: this may be all of it
    this.resting = false;     // and has for so long that all of it is done now, though they may go on
    this.rested = null;       // how it ended then
    this.complete = null;     // how it came, { spoken, overheard }, once it is all there and until a reply has dealt with it
    this.aloud = false;       // the task was said, not typed
    this.nothing = false;     // the last reply found nothing in their words so far that was for it
    this.actedOn = null;      // the words the last thing was done for, while they were still being said
    this.overheard = "";      // the task came through the open microphone, and may not be for it: "room", or "playing" while the Mac plays sound
    this.aside = [];          // the same, for what was said during the work
    this.asking = null;       // resolves the question the user has not answered yet
    this.approving = false;   // a card asks whether the next step may go
    this.composing = false;   // the user is writing to it: nothing runs
    this.pausedMs = 0;        // time the user took, which the limit leaves out
    this.motion = false;      // two pictures per message
    this.held = new Set();    // keys and buttons it is holding down
    this.usesInput = false;   // it has moved, clicked or typed in this run
    this.lastActionT = 0;
    this.actedAt = 0;
    this.actedSeq = 0;        // the picture of that moment
    this.userInputAt = 0;
    this.disturbedAt = 0;
    this.stopped = null;      // reason once the session must end
    this.ending = false;      // the last task is over, only tidying up is left
    this.restarts = 0;
  }

  emit(event) { try { this.onEvent(event); } catch { /* the display never breaks the run */ } }
  tell(line) { this.pending.push({ line }); }
  answer(text, image = null) {
    this.links.push(...(text.match(/https?:\/\/[^\s"'<>)\]]+/g) || []).slice(0, 400));
    this.links = this.links.slice(-400);
    this.answers.push({ text, image });
  }

  get speaking() { return this.listening && !this.resting; }
  get interrupted() { return Boolean(this.turn?.interrupted); }
  // What the user took over since this reply was asked for: pointer, click, keyboard.
  get taken() { return (this.turn || this.asked.at(-1))?.taken; }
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
    this.#drop();
    this.turn?.abort.abort();
    this.asking?.(null);
    this.acts.end();
    this.desk.cancel();
  }

  // Something has happened that no reply knows of. The one that runs ends between two
  // commands: what is being typed or dragged is finished, only waiting is cut short.
  #interrupt() {
    this.#drop();
    this.#end(this.turn);
  }
  #end(turn) {
    if (!turn) return;
    turn.interrupted = true;
    turn.abort.abort();
    if (this.approving || WAITS.has(this.current?.command.op)) this.desk.cancel();
  }
  #drop(some = this.asked) {
    if (some === this.asked) this.round += 1;
    for (const one of some) one.abort.abort();
    this.asked = this.asked.filter((one) => !some.includes(one));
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

  // A yes or no said to the card, instead of a key or a click on it.
  allow(text, { spoken = false } = {}) {
    const yes = saysYes(text, spoken);
    if (!this.approving || !yes && !refuses(text)) return false;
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
  // `rest`: they pause for longer, but have not finished. It runs all the same, and goes on with what comes after.
  hear(text, { final = false, quiet = false, rest = false, spoken = false, overheard = "" } = {}) {
    if (!this.listening) return;
    const said = words(text);
    this.heardAt = this.now();
    if (rest || final) this.#decide(said);
    if (said && since(this.task, said) !== "same") {
      this.wordsAt = this.heardAt;
      Object.assign(this, { resting: false, rested: null, complete: null });
      this.asking?.({ goesOn: true }); // the answer is among these words
    }
    if (said) this.task = said;
    this.pausing = quiet;
    // Typed instead, it is no longer something that was only heard.
    this.#drop(this.asked.filter((one) => !this.#fits(one) || final && !overheard && one.overheard));
    if (this.actedOn != null && since(this.actedOn, this.task) === "changed") {
      this.tell(`You acted on words that were heard wrongly: "${this.actedOn.slice(-300)}". Go by the words as they are now: put right what you did for the wrong ones, and leave the rest as it is.`);
      this.actedOn = null;
    }
    if (rest) this.#rest();
    if (!final) return;
    if (!overheard) this.#takeOn();
    this.listening = false;
    if (!said) { this.stop("stopped"); return; }
    this.said = [said];
    if (!this.resting) this.complete = { spoken, overheard };
    this.resting = false;
    this.aloud = spoken;
    if (!this.overheard) this.#writeDown();
    this.#emitTasks();
  }

  // A card came up in the last pause: what was said since may be the yes or no to it.
  #decide(said) {
    const [before = ""] = this.said;
    if (since(before, said) === "more") this.allow(heardWords(said).slice(heardWords(before).length).join(" "), { spoken: true });
  }

  #rest() {
    if (this.resting) return;
    this.said = [this.task];
    this.complete = { spoken: true, overheard: this.overheard };
    this.resting = this.aloud = true;
  }

  // Whether the words a reply was asked about are still what they say. One about the whole of it
  // is wrong as soon as there is more.
  #fits(turn) {
    const now = turn.heard == null ? "same" : since(turn.heard, this.task);
    return now === "same" || now === "more" && !turn.whole;
  }

  #whole({ spoken, overheard }) {
    const { steps } = this;
    return `${this.overheard ? "Heard, and complete now" : steps.length ? "The user has finished speaking" : "New task"}: "${this.task}"${spoken ? ` ${SPOKEN}` : ""}${PLAYING[overheard] || ""}${steps.length ? ` What you did for it already stays done: ${listOf(steps)}. Do only the rest, or write done if nothing is left.` : this.last?.heard != null ? " Nothing has been done for it yet." : ""}`;
  }

  // Whether it may end the task or speak. Not when it was written for half a sentence that goes on.
  #counts(turn) { return turn.heard == null || !this.speaking && since(turn.heard, this.task) === "same"; }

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
    const replies = [this.turn, ...this.asked].filter(Boolean);
    if (TAKES[event?.kind] && replies.length) { for (const { taken } of replies) for (const scope of TAKES[event.kind]) taken.add(scope); return; }
    this.disturbedAt = this.now();
    // The page moved under what was outlined: those marks are wrong now.
    if (event?.kind === "scroll") for (const [id, mark] of [...this.acts.marks]) if (mark.pointed) void this.acts.eraseMark(id);
    if (replies.length) {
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
    if (said?.goesOn) this.tell(`You asked: "${text}" What the user says now may be the answer.`);
    else if (said != null) this.tell(`You asked: "${text}" The user answered: "${said.text}".${said.spoken ? ` ${SPOKEN}` : ""}${said.overheard ? " It was heard through the open microphone: if it is no answer to that, ask again." : ""}`);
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
    Object.assign(this, { next: null, steps: [], last: null, complete: null, nothing: false, vain: 0, sent: null, idleReplies: 0, watching: 0, interjected: false, doubted: false, unseenEnds: 0, talked: false, didSome: false, actedOn: null, repeat: { text: "", count: 0, sent: 0 } });
    this.said = this.task && !this.listening ? [this.task] : [];
    this.aloud = spoken;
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

  async run({ task, taskId = null, listening = false, quiet = false, rest = false, spoken = false, overheard = "", by = "", title = "", signal = null } = {}) {
    const { options, desk } = this;
    this.startedAt = this.now();
    this.heardAt = this.wordsAt = this.startedAt;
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
      if (rest) this.#rest();
      this.emit({ type: "status", status: "running", message: "Live control started." });
      this.home = (await desk.waitForFrame({ after: 0, timeoutMs: 3000 }))?.cursor || null;
      while (!this.stopped) {
        outcome = await this.#work();
        this.#drop();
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
      this.#drop();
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
    if (this.overheard || outcome.status === "ignored") { // nobody asked for anything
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
        questions: stats.asked,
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

  // One task. Two things go on beside each other: questions go out (#tend), and the reply that knows
  // what is next is carried out (#lead). Returns how it ended, or null when the run was stopped.
  async #work() {
    const { options } = this;
    let brokenSince = 0, failures = 0, limited = false;
    for (;;) {
      if (this.stopped) return null;
      if (this.trouble) throw this.trouble;
      if (this.rested && !this.listening) return this.rested;
      if (this.now() - this.taskStartedAt - (this.pausedMs - this.taskPausedMs) > options.maxSeconds * 1000) return { status: "timeout", summary: `Stopped after the ${options.maxSeconds} s limit.` };
      if (this.stats.replies - this.taskReplies >= options.maxReplies) return { status: "reply_limit", summary: `Stopped after ${options.maxReplies} replies.` };
      if (this.repeat.count >= 6) return { status: "failed", summary: "Stopped: the same commands kept repeating without any effect on the screen." };
      const turn = this.#ready();
      if (!turn) { this.#tend(); await pause(TICK_MS); continue; }
      try {
        const ended = await this.#lead(turn);
        if (brokenSince) {
          this.tell(limited ? "The service you run on answers only so many replies a minute. Put more into each reply." : `Your connection was lost for ${seconds(this.now() - brokenSince)} before that reply.`);
          this.emit({ type: "status", status: "running", message: "Connected again." });
        }
        brokenSince = failures = 0;
        limited = false;
        if (ended && this.#counts(turn)) {
          if (!this.listening) return ended;
          this.rested = ended;
          this.#drop();
        }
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

  // The user's hands are off the mouse and keyboard, and they are not writing to it.
  get #handsOff() {
    // Before it has touched them itself, only a screen the user is changing is worth a short wait.
    const at = this.usesInput ? this.userInputAt : this.disturbedAt, ms = this.usesInput ? this.options.resumeAfterMs : Math.min(400, this.options.resumeAfterMs);
    return !(at && this.now() - at < ms || this.composing);
  }
  // Waits for that. False when the run was stopped meanwhile.
  async quiet() {
    while (!this.stopped && !this.#handsOff) await pause(30);
    return !this.stopped;
  }

  // ── When it asks ──

  // Sends a question off as soon as there is something new, whatever else goes on.
  #tend() {
    if (this.speaking && this.now() - this.heardAt > this.options.silenceMs) { this.stop("stopped"); return; } // the microphone went away without a last word
    const why = this.putting || this.asking || this.approving || !this.#handsOff ? "" : this.#news();
    if (why) this.putting = this.#ask(why).catch((error) => { this.trouble = error; }).finally(() => { this.putting = null; });
  }

  // What there is that no reply on its way knows of: more "words", the "whole" sentence, the "next"
  // step, another "screen". Empty: nothing, or nobody is free.
  #news() {
    const { last, lanes, turn, asked, task, alone, speaking } = this, took = last ? this.now() - last.begun : Infinity, free = this.writing < lanes && (alone || lanes > 1);
    if (this.rested) return "";
    if (speaking && !this.pausing) {
      if (!free || heardWords(task).length < EARLY_WORDS) return "";
      const now = last ? since(last.heard, task) : "changed";
      if (now === "changed" || alone && this.sent?.ran && last.from < this.steps.length) return "words";
      if (now === "more" && task.length - last.heard.length >= (this.nothing ? TALK_CHARS : lanes > 1 ? 1 : MORE_CHARS) && (lanes === 1 || took >= PACE_MS)) return "words";
      if (this.nothing) return "";
    } else if ((speaking || this.complete) && ![turn, ...asked].some((one) => one?.whole && (one.sure || !one.over) && since(one.heard, task) === "same")) {
      if (free) return "whole";
      // One that has said nothing yet about less of it makes room.
      const silent = asked.find((one) => !one.over && one.firstAt == null);
      if (silent) this.#drop(asked.filter((one) => one === silent || one === silent.guess));
      else if (turn && !turn.actions) this.#end(turn);
      return "";
    }
    if (alone && !speaking) return asked.length ? "" : "next"; // what comes next may be on its way
    // The screen goes on while the reply only waits, or while there is none yet. The less comes of asking, the rarer.
    if (lanes === 1 || !free || turn && !this.#waits(turn) || took < PACE_MS * 2 ** Math.max(0, this.vain - VAIN)) return "";
    if (!this.answers.some((one) => !last.told.has(one)) && !this.#looksNew(last.seq)) return "";
    this.vain += 1;
    return "screen";
  }

  // Whether the screen has become another one since that picture, and has come to rest. One that never does is not waited for.
  #looksNew(seq) {
    const { desk } = this, frame = desk.latestFrame?.(), box = frame?.seq > seq && desk.changedBetween?.(seq, frame.seq);
    if (!box || box.w * box.h < NEW_PART * this.picture.w * this.picture.h) return false;
    if (this.moved?.seq !== seq) this.moved = { seq, at: this.now() };
    return Date.now() - frame.receivedAt >= STILL_MS || this.now() - this.moved.at >= PACE_MS;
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
    if (sent?.idle) for (const until = this.now() + Math.min(3000, 700 * this.idleReplies); this.now() < until && !this.stopped && !this.interjected && !this.answers.length && !this.speaking && desk.latestFrame()?.seq === sent.seq;) await pause(30);
    return this.#settled();
  }

  // The newest picture, a moment after the screen has reacted to the last action. No reaction
  // at all is waited for longer, and a page that still loads until it has something to show.
  async #settled(ending = false) {
    const { desk, options } = this;
    await this.#shown(options.frameWaitMs);
    if (await this.#answered() || await this.#loading(ending)) for (const until = this.now() + PAINT_MS; this.now() < until && !this.#looksNew(this.actedSeq);) await pause(TICK_MS);
    return desk.latestFrame();
  }

  #shown(timeoutMs) {
    const { lastActionT, options } = this;
    return this.desk.waitForFrame({ after: lastActionT + options.settleMs / 1000, stableAfter: lastActionT, timeoutMs });
  }

  // After a Return in a search or a form the old list stays for a while, beside the new words. True when
  // something changed outside that field only while it waited.
  async #answered() {
    const { desk, acts } = this, { sent } = acts;
    acts.sent = null;
    if (!sent || !desk.changedBetween || this.speaking) return false;
    const { x, y } = desk.toPicture(sent.frame), scale = 1 / (desk.pointsPerPixel() || 1), w = sent.frame.w * scale, h = sent.frame.h * scale;
    const beyond = (box) => box === undefined || box && (box.x < x - AROUND_PX || box.y < y - AROUND_PX || box.x + box.w > x + w + AROUND_PX || box.y + box.h > y + h + AROUND_PX);
    for (let waited = false, until = this.now() + SENT_MS; ; await pause(20)) {
      if (beyond(desk.changedBetween(sent.seq, desk.latestFrame()?.seq ?? 0))) return waited;
      if (this.stopped || this.interjected) return false;
      if (this.now() >= until) break;
      // The keyboard has gone on to something else: that Return ended a name or a cell. A page takes
      // it from a field while it searches, too.
      const next = (await desk.focus(200).catch(() => null))?.focused;
      if (next?.frame && !/WebArea/.test(next.role || "") && Math.hypot(next.frame.x - sent.frame.x, next.frame.y - sent.frame.y) > 4) return waited;
      waited = true;
    }
    this.tell("Nothing has changed since that Return, except in the field itself. What the picture shows may still be from before it: look until something new is there, or do it another way.");
    return false;
  }

  // Waits for the page in front. True when it had to: the picture from before shows no page yet.
  // While somebody speaks the next step comes from their words, not from the page.
  async #loading(ending) {
    const { desk, acts, page: from } = this, { leaves } = acts, begun = this.now(), again = leaves && place(leaves) === place(from?.url);
    acts.leaves = "";
    if (!desk.page || this.speaking || !leaves && !from) return false;
    for (let waited = false, gone = false; ; await pause(40)) {
      const page = await desk.page().catch(() => null), took = this.now() - begun;
      // Between two pages there is none. In a window that never had one that would be so for good.
      const between = page?.code === "no_page" && (leaves || page.pid === from.pid && took < BETWEEN_MS);
      const there = page?.ok ? (page.loaded || page.url === this.endless) && (!leaves || gone || page.url !== from?.url || again && took >= BETWEEN_MS) : !between;
      if (there || this.stopped || this.interjected) return waited;
      // A model that can be asked again meanwhile is shown what there is of it.
      if (!ending && this.lanes > 1 && this.#looksNew(this.actedSeq)) { if (!page?.ok || page.url === from?.url) acts.leaves = leaves; return false; }
      if (took >= this.options.loadMs) { if (page?.ok) this.endless = page.url; return waited; }
      waited = true;
      gone ||= !page.ok || !page.loaded;
    }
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

  // Puts a question together and sends it. Its words go in last: only the pictures take time, and
  // meanwhile more may have been said or done.
  async #ask(why) {
    const { desk, talk, round, alone } = this, { length: done } = this.steps;
    await this.#revive();
    const frame = alone && (this.lanes === 1 || why === "next") ? await this.#nextPicture() : await this.#shown(Math.max(0, GLANCE_MS - (this.now() - this.actedAt)));
    if (alone && talk.isFull) talk.afresh();
    void desk.page?.().then((page) => { this.page = page?.ok ? page : null; }, () => {});
    const seen = frame?.path && (this.lanes > 1 || frame.seq !== this.sent?.seq || !talk.turns.length), earlier = seen && this.motion ? desk.earlierFrame?.(300) : null;
    const [image, before] = await Promise.all([seen ? this.readImage(frame.path).catch(() => null) : null, earlier && earlier.seq !== frame.seq ? this.readImage(earlier.path).catch(() => null) : null, this.#lookFront()]);
    if (this.stopped || round !== this.round || done !== this.steps.length) return;
    if (alone) this.#judgeLast(frame);
    if (this.repeat.count >= 6) return;
    if (image) this.newestImage = image;
    // Places in the reply mean this picture, even if the main display switches meanwhile.
    this.layout = Array.isArray(frame?.layout) ? frame.layout : Array.isArray(desk.layout) ? desk.layout : undefined;
    const { speaking } = this, whole = speaking ? this.pausing : Boolean(this.complete), question = {
      lines: new LineStream(), begun: this.now(), seq: frame?.seq ?? 0, layout: frame?.layout, whole, part: speaking && !whole, heard: this.listening || whole ? this.task : null, overheard: Boolean(this.overheard),
      from: done, at: done, under: ANYWHERE.has(this.current?.command.op) ? done : -1, said: this.lines.length, told: new Set([...this.pending, ...this.answers]),
    }, turn = replyTo(question);
    if (turn.part) turn.guess = replyTo({ ...question, whole: true, part: false, half: turn, sure: false });
    const messages = talk.messages(this.#message(frame, image, before && [picture(before), seconds((frame.t - earlier.t) * 1000)], turn), this.turn && { user: this.turn.user, reply: this.turn.kept.join("\n") });
    this.stats.asked += 1;
    this.last = turn;
    for (const one of turn.guess ? [turn, turn.guess] : [turn]) { one.user = messages.at(-1); this.asked.push(one); }
    void this.#read(messages, turn);
  }

  #message(frame, image, earlier, { whole, under }) {
    const { talk, desk, turn, steps } = this;
    const header = [`Picture ${frame?.seq ?? "?"} (${this.picture.w}x${this.picture.h})${frame?.receivedAt ? `, taken ${seconds(this.now() - frame.receivedAt)} ago` : ""}; ${seconds(this.now() - this.taskStartedAt)} into the task. It is ${new Date().toLocaleString("en-GB", { weekday: "long", day: "numeric", month: "long", year: "numeric", hour: "2-digit", minute: "2-digit" })}.${this.front ? ` ${this.front} is in front.` : ""}`];
    if (frame && !image && frame.seq === this.sent?.seq) header.push("The screen still looks exactly as in the last picture.");
    if (!talk.turns.length && talk.before && !this.speaking) header.push(`The task now: "${this.task}"`);
    const now = under < 0 ? this.acts.seeking ? ` It is stuck at ${this.current.label}: those words are not there.` : "" : ` Being done at this moment, and not to be done again: ${this.current.label}.`;
    if (turn) header.push(`Your last reply is still at work. ${turn.did.length ? `Of it this has been done: ${turn.did.join("; ").slice(-1000)}.` : `Nothing of it has been ${under < 0 ? "done" : "finished"} yet.`}${now} Write what comes now, also what that one has not come to: this reply takes its place.`);
    if (whole) header.push(this.#whole(this.complete || { spoken: true, overheard: this.overheard }));
    else if (this.speaking) header.push(`${this.overheard ? "Heard, and somebody is STILL SPEAKING. The" : "The user is STILL SPEAKING. Their"} words so far: "${this.task}". First what can be done or got ready now and is not done yet, then rest, then what is left if this was all.${steps.length ? ` Done for it already, not to be done again: ${listOf(steps)}.` : ""}`);
    if (frame?.cursor) { const at = desk.toPicture(frame.cursor); header.push(`Pointer at ${Math.round(at.x)},${Math.round(at.y)}.`); }
    if (frame?.t != null) header.push(`Monotonic time ${this.helperNow().toFixed(2)} s; this picture was captured at ${Number(frame.t).toFixed(2)} s.`);
    const thumbs = (this.layout || []).filter((region) => region.kind === "thumb");
    if (thumbs.length) header.push(`Other displays (thumbnails, may be stale): ${thumbs.map(({ rect }, index) => `${index + 1} at ${Math.round(rect.x)},${Math.round(rect.y)} ${Math.round(rect.w)}x${Math.round(rect.h)}`).join("; ")}. The large view is the display with the pointer; peek N shows another.`);
    if (this.held.size) header.push(`Still held down: ${[...this.held].join(", ")}.`);
    const open = this.tasks?.list(["active", "queued"]) || [];
    if (open.length > 1) header.push(`Tasks: ${open.map((item) => `#${item.id} ${item.state === "active" ? "(now)" : "(queued)"} ${item.title.slice(0, 80)}`).join("; ")}. Work on the one marked now; the next starts by itself when you write done.`);
    header.push(...this.pending.map(({ line }) => line));
    const content = [{ type: "text", text: header.join("\n") }];
    if (earlier) content.push({ type: "text", text: `${earlier[1]} before the newest picture:` }, earlier[0], { type: "text", text: "The newest picture:" });
    if (image) content.push(picture(image));
    for (const { text, image: close } of this.answers) content.push({ type: "text", text }, ...(close ? [picture(close)] : []));
    return content;
  }

  // What the last reply did to the screen, judged only now, because an app needs a moment
  // to show it.
  #judgeLast(frame) {
    const { sent } = this;
    if (!sent || !frame) return;
    let box = frame.seq === sent.seq ? null : this.desk.changedBetween?.(sent.seq, frame.seq);
    if (box === undefined && (frame.change ?? 1) < 0.002) box = null; // an older helper tells only how much
    // Looking on while something moves is watching, not idling.
    if (sent.idle && box) { this.idleReplies = 0; this.watching += 1; } else this.watching = 0;
    if (this.speaking) return;
    const same = Boolean(sent.reply) && sent.reply === this.repeat.text;
    this.repeat = { text: sent.reply, count: same && box === null ? this.repeat.count + 1 : 1, sent: same ? this.repeat.sent + 1 : 1 };
    if (box) this.tell(`Changed on screen since your last picture: ${Math.round(box.w)}x${Math.round(box.h)} at ${Math.round(box.x)},${Math.round(box.y)}.`);
    else if (box === null) this.tell(`Nothing changed on screen since your last picture.${sent.reply && sent.idle ? " If the goal is reached, write done now; otherwise act." : ""}`);
    if (this.repeat.count >= 3) this.tell(`You have sent this exact reply ${this.repeat.count} times and the screen did not change. Do something different, or write fail.`);
    else if (box && !sent.idle && this.repeat.sent >= 8) this.tell(`You have sent this exact reply ${this.repeat.sent} times. Go on only if that change is the effect you want; several commands fit in one reply.`);
  }

  // ── One reply ──

  // The one to carry out next: the newest that knows a step, or else the oldest that is there.
  #ready() {
    // One that broke off before it said anything is not missed while others are on their way.
    for (const one of this.asked) if (this.asked.length > 1 && one.broke && !one.ready.length) this.#giveUp(one);
    return this.#ahead() || this.asked.find((one) => (one.over || one.firstAt != null) && !this.#early(one));
  }

  // One to the whole sentence waits until it is sure that it was all of it.
  #early(one) { return one.whole && this.speaking || !one.sure; }
  get alone() { return !this.turn && this.asked.every((one) => this.#early(one)); }

  #giveUp(turn) {
    if (Number(turn.broke.status) === 429) this.lanes = 1; // so many at once are too many for the service
    this.#drop([turn]);
  }

  // The newest reply that has something to do right now that nobody has done yet.
  #ahead() { return this.asked.findLast((one) => !this.#early(one) && this.#knows(one)); }
  #knows(turn) {
    let { at } = turn;
    for (const line of turn.ready) {
      const command = parseLine(line, { picture: this.picture });
      if (["answer", "done", "fail", "say", "ask"].includes(command.kind)) return this.#counts(turn);
      if (!["action", "task", "memory"].includes(command.kind)) continue;
      const step = stepOf(command), found = placeOf(this.steps, at, step, turn.under);
      // Waiting for the same words once more brings them no sooner.
      if (found.so !== "done") return found.so === "new" && !WAITS.has(command.op) && !(this.acts.seeking && !step.point && sameStep(step, this.current.command));
      ({ at } = found);
    }
    const { open } = turn.lines; // long text and answers are not waited for
    return at >= this.steps.length && partialText(open).length >= this.options.typeAheadChars || /^\s*answer\s+\S/i.test(open) && this.#counts(turn);
  }

  // Nothing of it is being done right now, or it only waits for something. One that is just saying how it ended does not.
  #waits(turn) {
    return !this.held.size && !this.asking && !this.approving && !turn.ahead && (turn.running ? WAITS.has(this.current?.command.op) || this.acts.seeking : !(turn.ended && this.#counts(turn)));
  }

  // Carries a reply out, until it is through or a newer one knows more. Returns how the task ended,
  // or null when it goes on.
  async #lead(turn) {
    this.#drop(this.asked.slice(0, this.asked.indexOf(turn))); // these knew less
    this.asked = this.asked.filter((one) => one !== turn);
    this.turn = turn;
    this.acts.see(turn.layout);
    turn.closed = false;
    turn.cold = this.steps[turn.under]?.cold || ""; // written while that app was still starting
    try {
      for (const line of turn.ready) this.#line(turn, line);
      while (!turn.over && !turn.closed && !turn.interrupted || turn.running) {
        this.#tend();
        this.#typeAhead(turn);
        this.#show(turn);
        if (!turn.interrupted && this.#waits(turn) && this.#ahead()) this.#end(turn);
        await pause(TICK_MS);
      }
      await turn.chain;
      if (turn.shown && (this.stopped || turn.interrupted)) this.emit({ type: "answer", text: "" });
      return await this.#record(turn);
    } finally { this.turn = null; }
  }

  // What a reply came to: it goes into the conversation, and the next question says what became of it.
  // Returns how the task ended, or null.
  async #record(turn) {
    const { options, desk, stats } = this, { failure, interrupted, broke } = turn;
    if (turn.prose) turn.ended.summary = visibleAnswer(turn.prose.join("\n"), true).slice(0, 4000);
    const reply = turn.kept.join("\n"), first = turn.firstAt == null ? null : turn.firstAt - turn.begun;
    const cut = turn.typed && `text ${turn.typed}`;
    if (cut) { turn.did.push(`${cut} (cut off there)`); this.tasks?.did(this.taskId, turn.did.at(-1)); }
    if (turn.heard != null) this.nothing = turn.ignored && !turn.actions;
    // "done" from before the user stepped in, or before a command failed, covers commands that never ran. And to half
    // a sentence, "done" says something only about what was done for it.
    let ended = failure || interrupted || turn.cold && turn.ran < turn.actions || !this.#counts(turn) ? null : turn.ended;
    if (ended && turn.part && !(ended.status === "done" && (turn.ran || ended.summary))) ended = null;
    // Nothing of it arrived, or nothing that is not known by now while another one is on its way, or half a
    // sentence held nothing to do yet. What it was told is told again.
    if (broke && !reply && !cut && !this.asked.length) { this.sent = null; throw broke; }
    const idle = !turn.did.length && !turn.answered && !ended;
    if (turn.lost || (broke || interrupted) && !reply && !turn.remarks.length && !cut || idle && (this.asked.length || turn.part && !failure)) return null;
    // The others do not know of what went wrong, or half of a text would be typed twice.
    if (cut || failure?.step) this.#drop();
    stats.replies += 1;
    stats.replyMs.push(this.now() - turn.begun);
    if (first != null) stats.firstTokenMs.push(first);
    this.talk.push(turn.user, reply || turn.remarks.join("\n"));
    this.pending = this.pending.filter((one) => !turn.told.has(one));
    this.answers = this.answers.filter((one) => !turn.told.has(one));
    if (turn.whole) {
      if (turn.half && this.complete) this.tell(this.#whole(this.complete)); // when it was asked they were still speaking
      this.complete = null;
    }
    this.replies = [...this.replies, reply.slice(0, 300)].slice(-4);
    if (turn.did.length) this.talk.note(this.taskId, "did", turn.did.join("; "));

    const lines = [`Your ${this.lanes > 1 ? `reply to picture ${turn.seq}` : "last reply"}: ${turn.ran === turn.actions ? `${turn.actions} command${turn.actions === 1 ? "" : "s"}` : `${turn.ran} of ${turn.actions} commands ran,`} in ${seconds(this.now() - turn.begun)}${first == null ? "" : ` (first token after ${seconds(first)})`}.`];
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

    if (!reply && !interrupted && !this.speaking && turn.remarks.length) {
      if (this.talked) ended = { status: "done", summary: visibleAnswer(turn.remarks.join("\n"), true).slice(0, 4000) };
      this.talked = true;
    }
    if (ended) ended = await this.#accepted(ended, turn, lines);
    if (turn.interrupted) ended = null; // said just now
    else if (turn.actions) this.interjected = false;
    this.didSome ||= turn.ran > 0;
    this.sent = { reply, seq: turn.seq, idle: turn.actions === 0 && !failure, ran: turn.ran > 0 && failure?.code !== "still_speaking" && reply !== this.sent?.reply };
    // A model that stops acting without saying done must not idle until the time limit.
    const busy = turn.actions || failure || ended || interrupted || this.speaking || turn.kept.some((line) => /^(?:task|remember|forget|motion|say)\b/i.test(line));
    this.idleReplies = busy ? 0 : this.idleReplies + 1;
    const stalled = this.idleReplies >= options.maxIdleReplies || this.watching >= options.maxWatching;
    if (stalled && this.overheard) return { status: "ignored", summary: "" };
    if (stalled) return { status: "stalled", summary: `The model sent ${Math.max(this.idleReplies, this.watching)} replies in a row without a command or done. Check the final picture: the goal may already be reached.` };
    if (this.idleReplies === options.maxIdleReplies - 1) lines.push("You sent no command in your last replies. Write done if the goal is reached, otherwise the next command.");
    this.pending.unshift({ line: lines.join("\n") });
    return ended;
  }

  // Whether this is really the end. Three things are often taken for it and are not: having
  // answered a question that came up during the work, having written the commands, and not
  // knowing at once how to do it.
  async #accepted(ended, turn, lines) {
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
    if (ended.status === "done" && turn.unseen) {
      this.unseenEnds += 1;
      if (this.unseenEnds > MAX_UNSEEN) return { status: "stalled", summary: "Stopped: it was never seen whether what was pasted arrived. Look whether it is there." };
      lines.push("You wrote done, but it was not seen whether what you pasted arrived. Look whether it stands where it belongs. If it does, write done and do not paste it again. If not, put it in now.");
      return null;
    }
    // What was opened may have been in the first half of this answer, which was a reply of its own, or in one before it.
    const acted = turn.shows || this.acts.leaves;
    if (ended.status === "done" && (acted || this.page?.loaded === false)) {
      const after = await this.#settled(true);
      if (!acted || this.doubted) return ended;
      if (after?.seq === turn.seq || desk.changedBetween?.(turn.seq, after?.seq) === null) {
        this.doubted = true;
        lines.push("You wrote done, but nothing at all changed on the screen after your commands. Look whether they worked. If they did, write done again.");
        return null;
      }
    }
    return ended;
  }

  // Reads the stream. A line of the reply that is carried out starts as it comes; the others keep theirs. An answer to
  // half a sentence says first what can be done now, and after the line "rest" what is left if this was all of it:
  // so it is two replies in one, and the second is there already when they stop.
  async #read(messages, turn) {
    const { options } = this, { lines, guess } = turn, both = guess ? [turn, guess] : [turn], cut = new AbortController(), wanted = () => both.some((one) => !one.over && !one.abort.signal.aborted);
    const drop = () => { if (!wanted()) cut.abort(); };
    for (const one of both) one.abort.signal.addEventListener("abort", drop, { once: true });
    // A model that never starts, or stops in the middle, is not waited for.
    let late = false, broke = null;
    let watch = setTimeout(() => { late = true; cut.abort(); }, options.replyTimeoutMs);
    this.writing += 1;
    try {
      for await (const { text } of this.model.stream({ messages, conversation: this.talk.conversation, maxTokens: options.maxTokens, signal: cut.signal })) {
        if (!text) continue;
        for (const one of both) one.firstAt ??= this.now();
        clearTimeout(watch);
        for (const line of lines.push(text)) this.#got(turn, line);
        if (!wanted()) break;
        // The rest of an answer comes at once, or not at all.
        watch = setTimeout(() => cut.abort(), both.some(({ prose }) => prose) ? Math.min(2500, options.stallMs) : options.stallMs);
      }
      if (wanted() && !late) for (const line of lines.flush()) this.#got(turn, line);
    } catch (error) {
      if (!cut.signal.aborted) broke = error;
    } finally { clearTimeout(watch); this.writing -= 1; }
    if (late && !this.stopped) broke = new Error("The model did not answer in time.");
    // Half of what is left is no use to anybody.
    if (guess && (broke || !guess.sure)) this.#drop([guess]);
    for (const one of both) if (!one.over) Object.assign(one, { over: true, broke: one.abort.signal.aborted ? null : broke });
  }

  #got(turn, line) {
    const { guess } = turn;
    if (guess && !turn.over && /^\s*rest\s*$/i.test(line)) { Object.assign(turn, { over: true, lines: new LineStream() }); return; }
    if (guess && turn.over && line.trim()) guess.sure = true;
    if (guess && (turn.over || !/^\s*(?:look|ignore)\s*$/i.test(line))) this.#keep(guess, line);
    if (!turn.over) this.#keep(turn, line);
  }
  #keep(turn, line) {
    if (turn === this.turn) { this.#line(turn, line); return; }
    turn.ready.push(line);
    if (/^\s*look\s*$/i.test(line)) this.#close(turn); // nothing follows it
  }

  // Nothing more of this reply is wanted.
  #close(turn) { turn.closed = true; turn.abort.abort(); }

  // step: something was tried, and the replies on their way would try it too.
  #fail(turn, line, { error, code }, step = false) {
    this.stats.failures += 1;
    turn.failure ||= { line, error: error || code || "failed", code, step };
    this.#close(turn);
  }

  // An answer is shown while it is still being written.
  #show(turn) {
    if (turn.over || this.interjected || !this.#counts(turn)) return;
    const { prose, lines, shown } = turn, begun = prose ? (prose.length > 1 || /^\s*answer\b/i.test(turn.kept.at(-1))) && [...prose, lines.open] : !turn.actions && /^\s*answer\s+(.+)/i.exec(lines.open)?.slice(1), text = begun && visibleAnswer(begun.join("\n"));
    if (!begun || text === shown?.text || this.now() - (shown?.at || 0) < 35) return;
    this.#takeOn();
    this.emit({ type: "answer", text });
    turn.shown = { text, at: this.now() };
  }

  // A long `text` line is typed as it is written, not after its newline, and the pointer sets off while the words of a click are still coming.
  #typeAhead(turn) {
    // What another reply may have typed already is compared as a whole.
    if (turn.closed || turn.prose || turn.at < this.steps.length) return;
    const { open } = turn.lines, to = !turn.aimed && !turn.running && partialPoint(open, { picture: this.picture });
    if (to) { turn.aimed = true; this.#inTurn(turn, () => this.#act(turn, open.trim(), { op: "move", ...to, ahead: true })); }
    const text = partialText(open), piece = text.slice(turn.ahead);
    if (piece.length < this.options.typeAheadChars) return;
    const more = Boolean(turn.ahead);
    turn.ahead = text.length;
    this.#inTurn(turn, () => this.#act(turn, `text ${piece}`, { op: "text", text: piece, more, ahead: true }));
  }

  // One after the other, each when the one before it is through.
  #inTurn(turn, work) {
    turn.running += 1;
    turn.chain = turn.chain.then(work).finally(() => { turn.running -= 1; });
  }

  #line(turn, line) {
    if (turn.closed) return;
    if (turn.prose) { if (!/^\s*look\s*$/i.test(line)) turn.prose.push(line.replace(/^\s*answer\s+/i, "")); return; } // the rest of an answer, whatever it says
    const command = parseLine(line, { picture: this.picture }), label = line.trim(), ahead = turn.ahead;
    turn.ahead = 0;
    turn.aimed = false;
    if (command.kind === "skip") return;
    // Words before the first command are a thought, and alone they may be the answer. Between
    // commands they are a step that was not understood: what follows would act on the wrong thing.
    if (!turn.kept.length && isRemark(label, command)) { turn.remarks.push(label); return; }
    turn.kept.push(label);
    const inTurn = (work) => this.#inTurn(turn, () => (this.#over ? null : work()));
    if (command.error) { this.#fail(turn, label, command); return; }
    if (command.kind === "ignore") {
      turn.ignored = true;
      this.said = this.said.filter((one) => !this.aside.includes(one)); // at once: it allows nothing that this reply still does
      // Once something was done or asked for it, it is a task, whatever is heard then.
      const begun = this.steps.length || this.didSome || this.interjected;
      if ((this.overheard || this.aloud && !begun) && !turn.actions) {
        turn.ended = { status: "ignored", summary: "" };
        this.#close(turn);
      }
      return;
    }
    // Nobody wants to be talked to in the middle of a sentence.
    if (command.kind === "say" && !this.#counts(turn)) return;
    // Another reply to the same words has said it.
    if (command.kind === "say" && turn.said < this.lines.length) { turn.said += 1; return; }
    // Before it is clear that the words were for it, a remark may be about leaving them out.
    if (this.overheard && command.kind === "say") { turn.remark.push(command.text); return; }
    if (!["look", "rest", "note", "noteClear", "motion"].includes(command.kind) && !WAITS.has(command.op) && (command.kind !== "done" || command.text || turn.actions)) this.#takeOn();
    switch (command.kind) {
      case "rest": return;
      case "look": this.#close(turn); return;
      case "answer": case "done": case "fail":
        turn.ended = { status: command.kind === "fail" ? "failed" : "done", summary: "" };
        turn.prose = [command.text];
        return;
      case "say":
        turn.answered = true;
        turn.said += 1;
        inTurn(() => this.#say(command.text, { answer: this.interjected }));
        return;
      case "ask":
        turn.actions += 1; // waiting for an answer is no idling
        inTurn(async () => { if (!this.#counts(turn)) return; this.#drop(); await this.#askUser(command); turn.ran += 1; });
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
      // In its turn: "done" for a task must not overtake its clicks.
      case "memory": case "task": inTurn(() => {
        if (!this.#counts(turn) || this.#passed(turn, stepOf(command))) return;
        const ended = command.kind === "memory" ? this.#memory(command) : this.#taskCommand(command);
        this.#took(turn, { label, command: stepOf(command) });
        if (ended) { turn.ended = ended; this.#close(turn); }
      }); return;
      default:
        turn.actions += 1;
        if (ahead) Object.assign(command, { whole: command.text, text: command.text.slice(ahead), more: true });
        this.#inTurn(turn, () => this.#act(turn, label, command));
        if (ASKS.has(command.op)) this.#close(turn);
    }
  }

  // Whether a command may go that was written for half a sentence. The words may have been heard
  // wrongly, and are taken back within a moment then; and what it would send off may be only the
  // beginning of what is meant: "neural" becomes "neural networks for beginners". Until that is
  // known it waits. Once another word has come after it, the model knows whether it goes on. An app or a page can be opened at once.
  async #meant(turn, label, command) {
    if (turn.heard == null || PASSIVE.has(command.op)) return true;
    const last = heardWords(turn.heard).at(-1), open = this.acts.sends(command).some((text) => heardWords(text).at(-1) === last);
    for (; !this.#over; await pause(10)) {
      const now = since(turn.heard, this.task);
      if (now === "changed") {
        this.tell(`Some words were heard wrongly at first, so "${label.slice(0, 80)}" and everything after it were skipped. Go by the words as they are now.`);
        this.#end(turn);
      } else if (now === "more" || !this.speaking) {
        if (!open || now === "same") return true;
        this.#fail(turn, label, stillSpeaking(label));
      } else if (!open && (command.op === "open" || this.now() - this.wordsAt >= this.options.sureMs)) return true;
    }
    return false;
  }

  // Others may have gone on since this reply was asked for. True when this line is done already, or when
  // they went another way: then nothing of the reply counts any more.
  #passed(turn, command) {
    const { so, at, step } = placeOf(this.steps, turn.at, command, turn.under);
    turn.at = at;
    if (so === "new") return false;
    if (so === "lost") { this.#letGo(turn); return true; }
    turn.ran += 1;
    if (step?.left) turn.left ||= step.left;
    if (step?.cold) turn.cold ||= step.cold;
    turn.unseen ||= Boolean(step?.unseen);
    return true;
  }
  #letGo(turn) { turn.lost = true; this.#end(turn); }

  #took(turn, step) {
    this.steps.push(step);
    turn.at = this.steps.length;
    this.vain = 0;
  }

  // Whether something else stands at that place by now, and a reply that has seen it is on its way.
  #outdated(turn, { point, words: called }) {
    if (!point || called || turn.did.length) return false;
    return this.asked.some(({ seq }) => {
      const box = seq > turn.seq && this.desk.changedBetween?.(turn.seq, seq);
      return box && point.x >= box.x - AROUND_PX && point.y >= box.y - AROUND_PX && point.x <= box.x + box.w + AROUND_PX && point.y <= box.y + box.h + AROUND_PX;
    });
  }

  // Carries one command out, when its turn comes. command.ahead: a piece of a line still being written.
  async #act(turn, label, command) {
    await this.#whileComposing();
    // Words that are found there show that an app which has just started is as the reply expected it.
    const step = stepOf(command), named = command.op === "waitFor" || command.op === "click" && command.words && !command.point;
    if (this.#over || turn.cold && !named || this.#passed(turn, step)) return;
    if (!command.ahead && this.#outdated(turn, command)) { this.#letGo(turn); return; }
    const needs = NEEDS.get(command.op) || [];
    if (!(await this.#meant(turn, label, command))) return;
    if (needs.some((scope) => turn.taken.has(scope))) { this.#giveWay(turn, label); return; }
    if (!this.usesInput && !PASSIVE.has(command.op)) {
      this.usesInput = true;
      if (this.userInputAt && this.now() - this.userInputAt < this.options.resumeAfterMs) {
        this.tell("The user was moving the mouse when you wanted to use it, so your commands from there on were skipped. Look at the new picture and continue.");
        this.emit({ type: "status", status: "paused", message: "Waiting for you to let go of the mouse." });
        this.#interrupt();
        return;
      }
    }
    // The click that follows says what became of it.
    if (command.ahead && command.op === "move") { if (!turn.left) await this.acts.do(command).catch(() => null); return; }
    // A place in a picture from before the last search or address: something else is there now.
    if (turn.left && (command.point || command.from || command.points) && command.op !== "ink") {
      if (command.op !== "click" || !command.words) { this.#fail(turn, label, { code: "unseen", error: `this place is from before "${turn.left}", which has brought something else there. Go by the new picture` }); return; }
      command.point = null;
    }
    // The answer to the same command was lost a moment ago.
    const { unsure } = this, before = this.desk.latestFrame()?.seq ?? 0;
    this.unsure = null;
    if (unsure?.label === label && this.desk.changedBetween?.(unsure.seq, before) !== null) { this.#fail(turn, label, { code: "unsure", error: "this was sent a moment ago, no answer came, and the screen has changed since: it did go through, as far as anybody can tell. Write it again only if the new picture shows that it did not, or if it is wanted once more" }); return; }
    const begin = this.now();
    this.current = { label: label.slice(0, 160), command: step };
    if (!command.more) this.emit({ type: "doing", command: step });
    let result = await this.acts.do(command).catch((error) => ({ ok: false, error: String(error?.message || error) }));
    this.current = null;
    // Only its waiting was cut short, for a reply that knows more.
    if (turn.interrupted && result?.ok === false && (WAITS.has(command.op) || named && ["not_there", "several"].includes(result.code))) return;
    if (result?.ok === false && LOST.has(result.code) && CHANGES.has(command.op)) {
      this.unsure = { label, seq: before };
      result = { ...result, error: "no answer came back, so nobody knows whether it went through. Look at the new picture whether it did before you do it again" };
    }
    this.actedAt = this.now();
    this.actedSeq = this.desk.latestFrame()?.seq ?? 0;
    if (result?.t) this.lastActionT = Math.max(this.lastActionT, result.t);
    if (command.ahead) {
      if (result?.ok === false) this.#fail(turn, label, result, true);
      else turn.typed += command.text;
      return;
    }
    this.stats.actionMs.push(this.now() - begin);
    this.stats.actions += 1;
    this.emit({ type: "action", line: label, ok: result?.ok !== false });
    if (result?.ok === false) { this.#fail(turn, label, result, !LOOKS.has(command.op) && result.code !== "still_speaking"); return; }
    turn.typed = "";
    turn.ran += 1;
    if (turn.heard != null && !PASSIVE.has(command.op)) this.actedOn = turn.heard;
    turn.ranAt.push(`${label.slice(0, 60)}${result?.checked ? ` (checked: ${result.checked})` : ""} at ${this.helperNow().toFixed(2)}`);
    turn.shows ||= SHOWS.has(command.op);
    turn.cold = result?.cold || "";
    turn.unseen ||= Boolean(result?.unseen);
    turn.left ||= result?.left ? label.slice(0, 60) : "";
    const did = `${label.slice(0, 160)}${result?.did ? ` (${result.did})` : ""}`;
    turn.did.push(did);
    if (!LOOKS.has(command.op)) this.#took(turn, { label: did, command: step, left: result?.left ? label.slice(0, 60) : "", cold: turn.cold, unseen: result?.unseen });
    if (CHANGES.has(command.op)) this.tasks?.did(this.taskId, did);
    if (command.op === "hold" && command.ms == null) for (const key of command.keys || [command.key]) this.held.add(key);
    else if (command.op === "down") this.held.add(`${command.button || "left"} mouse button`);
    else if (command.op === "let") this.held.delete(command.key);
    else if (command.op === "up") this.held.delete(`${command.button || "left"} mouse button`);
    else if (command.op === "release") this.held.clear();
  }

  // The user is using what this command needs: it and the rest are skipped.
  #giveWay(turn, label) {
    const typing = turn.taken.has("keyboard");
    this.disturbedAt = this.now();
    this.tell(`The user ${typing ? "was typing" : "moved the mouse"}, so "${label.slice(0, 80)}" and everything after it were skipped; what came before it ran. Look at the new picture and continue.`);
    this.emit({ type: "status", status: "paused", message: `Paused: you have the ${typing ? "keyboard" : "mouse"}. Glide continues when you stop.` });
    this.#interrupt();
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
