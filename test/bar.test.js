"use strict";

const assert = require("node:assert/strict");
const { EventEmitter } = require("node:events");
const test = require("node:test");
const { Bar, stepText, isStop, isFiller, isUnfinished } = require("../src/bar");
const { parseLine } = require("../src/grammar");
const { createLiveHost } = require("../src/host");

const wait = (ms) => new Promise((resolve) => setTimeout(resolve, ms));
const until = async (check, ms = 3000) => { const end = Date.now() + ms; while (!check()) { if (Date.now() > end) throw new Error("It did not happen in time."); await wait(5); } };

// A host that only writes down what it is asked.
function rig() {
  const calls = [];
  const sent = [];
  const timers = [];
  let clock = 0;
  let end;
  const host = {
    prewarm: () => calls.push(["prewarm"]),
    run: (args) => { calls.push(["run", args]); return new Promise((resolve) => { end = resolve; }); },
    hear: (text, options) => calls.push(["hear", text, options]),
    steer: (text, options) => calls.push(["steer", text, options]),
    allow: () => false, // no card is open
    queue: (text) => calls.push(["queue", text]),
    compose: (on) => calls.push(["compose", on]),
    stop: () => { calls.push(["stop"]); end?.({ status: "stopped", summary: "Stopped." }); },
    dispose() {},
  };
  const bar = new Bar({
    createHost: () => host,
    send: (message) => sent.push(message),
    setTimer: (run, ms) => { const timer = { run, ms }; timers.push(timer); return timer; },
    now: () => clock,
    clearTimer: (timer) => { const at = timers.indexOf(timer); if (at >= 0) timers.splice(at, 1); },
  });
  bar.receive({ type: "setup", model: "x:y" });
  // The app sends every guess at the sentence, and its final words when it is asked to close it.
  let last = "";
  const say = (words) => { bar.receive({ type: "voice", on: true }); for (const text of words) bar.receive({ type: "words", text }); last = words.at(-1); bar.receive({ type: "voice", on: false }); };
  const pause = () => { const timer = timers.shift(), before = sent.length; clock += timer.ms; timer.run(); if (sent.slice(before).some((message) => message.type === "settle")) bar.receive({ type: "settled", text: last }); };
  return { bar, calls, sent, timers, say, pause, finish: (result) => end(result), named: (name) => calls.filter((call) => call[0] === name) };
}

test("a task is made ready while it is said, and starts when the words are in", async () => {
  const { bar, named, sent, say, pause } = rig();
  say(["Open", "Open Mail", "Open Mail and write", "Open Mail and write to Sam."]);
  assert.deepEqual(named("run")[0][1], { task: "Open Mail", listening: true, spoken: false, maxSeconds: 3600 });
  assert.deepEqual(named("hear").at(-1), ["hear", "Open Mail and write to Sam.", { quiet: true }], "perhaps all of it, but not sure yet");
  pause();
  assert.deepEqual(named("hear").at(-1), ["hear", "Open Mail and write to Sam.", { final: true, spoken: true }]);
  assert.equal(named("run").length, 1);
  assert.equal(sent.at(-1).task, "Open Mail and write to Sam.");
  assert.equal(bar.words, "");
});

test("a pause in the middle of a sentence is not its end", () => {
  const { calls, timers, say, pause, named } = rig();
  say(["Open Safari", "Open Safari and"]);
  const before = calls.length;
  assert.equal(timers[0].ms > 1000, true, "it waits for the rest");
  say(["Open Safari and go to", "Open Safari and go to the news."]); // the same sentence goes on
  assert.equal(calls.length > before, true);
  assert.equal(timers.length, 1);
  assert.equal(timers[0].ms < 600, true);
  pause();
  assert.equal(named("hear").at(-1)[1], "Open Safari and go to the news.");
});

test("the last word can come a moment after the voice: then nobody waits for more", () => {
  const { bar, timers } = rig();
  bar.receive({ type: "voice", on: true });
  bar.receive({ type: "words", text: "Write a shopping list for" });
  bar.receive({ type: "voice", on: false });
  assert.ok(timers.at(-1).ms > 1000);
  bar.receive({ type: "words", text: "Write a shopping list for Sunday" });
  assert.equal(timers.length, 1);
  assert.ok(timers[0].ms < 600);
  // More of the same does not push the end further away.
  const [timer] = timers;
  bar.receive({ type: "words", text: "Write a shopping list for Sunday." });
  assert.equal(timers[0], timer);
});

test("somebody who goes on while the sentence is being closed is heard to the end", () => {
  const { bar, timers, sent, named } = rig();
  bar.receive({ type: "voice", on: true });
  bar.receive({ type: "words", text: "Open Safari now" });
  bar.receive({ type: "voice", on: false });
  timers.shift().run();
  assert.equal(sent.at(-1).type, "settle");
  bar.receive({ type: "voice", on: true });
  bar.receive({ type: "settled", text: "Open Safari now" });
  assert.deepEqual(sent.at(-1), { type: "kept", text: "Open Safari now" });
  assert.equal(named("hear").some((call) => call[2]?.final), false);
  bar.receive({ type: "words", text: "and go to the news" });
  bar.receive({ type: "voice", on: false });
  timers.shift().run();
  bar.receive({ type: "settled", text: "and go to the news." });
  assert.equal(named("hear").at(-1)[1], "Open Safari now and go to the news.");
});

test("what is said during a task changes it; thanks and hums do not", () => {
  const { bar, named, say, pause } = rig();
  bar.receive({ type: "submit", text: "Sort the photos" });
  say(["Use the blue one instead."]);
  pause();
  assert.deepEqual(named("steer"), [["steer", "Use the blue one instead.", { spoken: true }]]);
  for (const words of ["Okay, thanks.", "Mm-hmm.", "Um"]) { say([words]); pause(); }
  assert.equal(named("steer").length, 1);
  assert.equal(named("run").length, 1);
});

test("thanks after a task start nothing, however many words they are", () => {
  const { named, sent, say, pause } = rig();
  for (const words of [["Okay", "Okay thanks", "Okay, thanks."], ["Oh nice", "Oh nice thanks", "Oh nice, thanks."]]) { say(words); pause(); }
  assert.equal(named("run").length, 0);
  assert.equal(sent.at(-1).type, "clear");
});

test("a noise that was no speech starts nothing", () => {
  const { bar, timers, sent, named } = rig();
  bar.receive({ type: "voice", on: true });
  bar.receive({ type: "voice", on: false });
  assert.equal(timers.length, 0, "nothing was heard");
  bar.receive({ type: "words", text: "And so on then" });
  timers.shift().run();
  assert.equal(sent.at(-1).type, "settle");
  bar.receive({ type: "settled", text: "" });
  assert.equal(named("stop").length, 1, "what was made ready for it goes away");
  assert.equal(named("hear").some((call) => call[2]?.final), false);
});

test("stop means stop, but a task about stopping is a task", () => {
  for (const words of ["Stop.", "stop it", "Okay, stop.", "No, wait, stop", "Never mind.", "Cancel that please"]) assert.equal(isStop(words), true, words);
  for (const words of ["Stop the timer in Clock", "Cancel my 3 o'clock meeting", "Don't stop", "Find the bus stop"]) assert.equal(isStop(words), false, words);
  const { bar, named, say, pause } = rig();
  bar.receive({ type: "submit", text: "Sort the photos" });
  say(["Stop."]);
  pause();
  assert.equal(named("stop").length, 1);
  assert.equal(named("steer").length, 0);
});

test("typing: Return changes the task, Option+Return adds one for later", async () => {
  const { bar, named, sent, finish } = rig();
  bar.receive({ type: "submit", text: "  " });
  assert.equal(named("run").length, 0);
  bar.receive({ type: "submit", text: "Sort the photos" });
  bar.receive({ type: "compose", on: true });
  bar.receive({ type: "submit", text: "only this year's" });
  bar.receive({ type: "submit", text: "then close Photos", later: true });
  assert.deepEqual([named("compose")[0], named("steer")[0], named("queue")[0]], [["compose", true], ["steer", "only this year's", undefined], ["queue", "then close Photos"]]);
  finish({ status: "done", summary: "Sorted.", timing: { elapsedMs: 4210, actions: 9 } });
  await wait(0);
  assert.deepEqual(sent.at(-1), { type: "state", state: "finished", outcome: "done", text: "Sorted.", code: "", seconds: 4.2, actions: 9, marks: 0, typed: [] });
});

test("somebody types while a video talks: only what is typed counts", () => {
  const { bar, named, timers, say } = rig();
  say(["And in", "And in other news", "And in other news today."]);
  assert.equal(named("run").length, 1, "it sounded like a task");
  bar.receive({ type: "typing" });
  assert.equal(bar.words, "");
  assert.equal(timers.length, 0, "the video's words never start anything");
  assert.equal(named("stop").length, 0);
  bar.receive({ type: "submit", text: "open Chrome" });
  assert.deepEqual(named("hear").at(-1), ["hear", "open Chrome", { final: true }]);
  assert.equal(named("run").length, 1, "the screen that was made ready is used");
});

test("switching the microphone off drops a task that was only half said", () => {
  const { bar, named } = rig();
  bar.receive({ type: "voice", on: true });
  bar.receive({ type: "words", text: "Open Mail and" });
  bar.receive({ type: "quiet" });
  assert.equal(named("stop").length, 1);
  assert.equal(bar.words, "");
});

test("a question from the model is answered by typing or talking, even with one small word", () => {
  for (const reply of ["typed", "spoken"]) {
    let tell;
    const sent = [], steered = [], timers = [];
    const bar = new Bar({ createHost: (_message, onEvent) => { tell = onEvent; return { prewarm() {}, run: () => new Promise(() => {}), steer: (text, options) => steered.push([text, options]), allow: () => false, compose() {}, dispose() {} }; }, send: (message) => sent.push(message), setTimer: (run) => { timers.push(run); return run; }, clearTimer() {}, now: () => 1e6 * timers.length });
    bar.receive({ type: "setup", model: "x:y" });
    bar.receive({ type: "submit", text: "Tell Sam" });
    tell({ type: "question", text: "Should I add the photos?", choices: ["Yes", "No"] });
    assert.deepEqual(sent.at(-1), { type: "state", state: "question", text: "Should I add the photos?", choices: ["Yes", "No"] });
    if (reply === "typed") bar.receive({ type: "submit", text: "Yes" });
    else { bar.receive({ type: "voice", on: true }); bar.receive({ type: "words", text: "Yeah" }); bar.receive({ type: "voice", on: false }); timers.at(-1)(); bar.receive({ type: "settled", text: "Yeah." }); }
    assert.deepEqual(steered, [reply === "typed" ? ["Yes", undefined] : ["Yeah.", { spoken: true }]]);
    assert.equal(sent.at(-1).state, "running");
  }
});

test("the last words of a sentence that come after Stop start nothing", async () => {
  const { bar, timers, named } = rig();
  bar.receive({ type: "submit", text: "Sort the photos" });
  bar.receive({ type: "voice", on: true });
  bar.receive({ type: "words", text: "and open the calendar" });
  bar.receive({ type: "voice", on: false });
  timers.shift().run();
  bar.receive({ type: "stop" });
  await wait(0);
  bar.receive({ type: "settled", text: "And open the calendar." });
  assert.equal(named("run").length, 1);
  assert.equal(named("steer").length, 0);
});

test("words sent while a sentence is being closed do not leave it deaf", () => {
  for (const open of ["task", "question"]) {
    const { bar, sent, timers, say } = rig();
    bar.receive({ type: "submit", text: "Sort the photos" });
    if (open === "question") bar.asking = true;
    say(["use the blue one"]);
    timers.shift().run(); // the key went down just now, so the app never answers this
    bar.receive({ type: "submit", text: "use the blue one please" });
    sent.length = 0;
    say(["and the red one too."]);
    timers.shift().run();
    assert.equal(sent.at(-1).type, "settle", open);
  }
});

test("what comes when the run is already over is the next task", async () => {
  const { bar, named, finish } = rig();
  bar.receive({ type: "submit", text: "Open the first one" });
  bar.host.steer = bar.host.queue = () => false;
  bar.receive({ type: "submit", text: "now the second one" });
  assert.equal(named("run").length, 1);
  finish({ status: "done", summary: "Open." });
  await wait(0);
  assert.equal(named("run").at(-1)[1].task, "now the second one");
  // Stop also drops what was to come.
  bar.receive({ type: "submit", text: "and the third", later: true });
  bar.receive({ type: "stop" });
  await wait(0);
  assert.equal(named("run").length, 2);
});

test("without a usable model it asks for one", () => {
  const sent = [];
  const bar = new Bar({ createHost: () => { throw new Error("Set ANTHROPIC_API_KEY"); }, send: (message) => sent.push(message) });
  bar.receive({ type: "setup", model: "" });
  bar.receive({ type: "submit", text: "Open Mail" });
  assert.deepEqual(sent.at(-1), { type: "state", state: "setup", text: "Set ANTHROPIC_API_KEY" });
});

test("command lines are shown in plain words", () => {
  const shown = (line, name) => stepText(parseLine(line, { picture: { w: 1000, h: 600 } }), name);
  for (const [line, text] of [
    ["click 412,233", "Clicking"], ["click 412,233 \"Send\"", "Clicking Send"], ["click right", "Right-clicking"], ["click 5,5 x2", "Double-clicking"], ["scroll -400 at 5,5", "Scrolling"],
    ["text Hi Sam", "Typing “Hi Sam”"], ["text \" and bread\"", "Typing “and bread”"], ["text lamps\\n", "Typing “lamps”"], ["text \\n", "Typing"], [`text ${"long ".repeat(30)}`, "Typing “long long long long long lo…”"],
    ["open Mail", "Opening Mail"], ["open https://www.example.com/search?q=lamps", "Opening example.com"], ["open ~/Documents/Plan B.pdf", "Opening Plan B.pdf"], ["menu File > Export as PDF", "Choosing Export as PDF"],
    ["key cmd+shift+n", "Pressing ⌘⇧N"], ["paste", "Pasting"], ["wait \"Results\"", "Waiting for “Results”"], ["move 5,5", ""], ["look", ""],
  ]) assert.equal(shown(line), text, line);
  assert.equal(shown("click 412,233", "Reply all"), "Clicking Reply all");
  assert.equal(isFiller("Okay, thanks."), true);
  assert.equal(isFiller("Okay, open Mail"), false);
  assert.equal(isUnfinished("Rename it to"), true);
  assert.equal(isUnfinished("Rename it to report."), false);
});

test("with the real engine: words, task, change and end, on a pretend screen", async () => {
  class Desk extends EventEmitter {
    constructor(options) { super(); Object.assign(this, { options, requests: [], seq: 1, picture: { w: 1000, h: 600 }, closed: false }); Desk.last = this; }
    start() { return Promise.resolve({ picture: this.picture }); }
    arm() {} cancel() {} stop() {} linger() {}
    latestFrame() { return { seq: this.seq, t: this.seq, path: null, cursor: { x: 1, y: 1 }, change: 0.5, receivedAt: Date.now() }; }
    async waitForFrame() { this.seq += 1; return this.latestFrame(); }
    async request(payload) { this.requests.push(payload); return { ok: true, t: this.seq }; }
    async openApp(name) { this.requests.push({ op: "open", name }); return { ok: true }; }
    toPoint(x, y) { return { x, y }; } toPicture(point) { return point; } pointsPerPixel() { return 1; }
  }
  const told = [];
  let changed = false;
  const model = { async *stream({ messages, signal }) {
    const text = messages.at(-1).content.filter((part) => part.type === "text").map((part) => part.text).join("\n");
    told.push(text);
    if (text.includes("STILL SPEAKING")) { yield { text: "open Mail\nclick 1,1\n" }; return; }
    if (text.includes("blue one")) { changed = true; yield { text: "click 20,20\ndone Used the blue one.\n" }; return; }
    yield { text: "click 10,10\n" };
    while (!signal?.aborted) await wait(5);
  } };
  const sent = [];
  let said = "";
  const bar = new Bar({
    createHost: (_message, onEvent) => { const host = createLiveHost({ helperPath: () => "/fake", createModel: () => model, excludePids: () => [42], Desk }); host.onEvent(onEvent); return { ...host, run: (args) => host.run(args, { model }) }; },
    send: (message) => { sent.push(message); if (message.type === "settle") setImmediate(() => bar.receive({ type: "settled", text: said })); },
  });
  bar.receive({ type: "setup", model: "x:y" });
  bar.receive({ type: "voice", on: true });
  bar.receive({ type: "words", text: "Open Mail and pick" });
  await until(() => Desk.last?.requests.some((request) => request.op === "open"));
  await until(() => Desk.last.requests.some((request) => request.op === "click")); // the user is still speaking
  bar.receive({ type: "words", text: said = "Open Mail and pick a colour." });
  bar.receive({ type: "voice", on: false });
  await until(() => sent.some((message) => message.type === "step" && message.text === "Clicking"));
  await until(() => told.some((text) => text.includes("finished speaking")));
  assert.match(told.find((text) => text.includes("finished speaking")), /may be misheard/);
  Desk.last.emit("cursor", { x: 10, y: 12, press: true });
  assert.deepEqual(sent.at(-1), { type: "cursor", x: 10, y: 12, press: true });
  bar.receive({ type: "voice", on: true });
  bar.receive({ type: "words", text: said = "No, the blue one." });
  bar.receive({ type: "voice", on: false });
  await until(() => sent.some((message) => message.state === "finished"));
  assert.equal(changed, true);
  assert.deepEqual(Desk.last.options.excludePids, [42]);
  const last = sent.findLast((message) => message.state === "finished");
  assert.deepEqual([last.outcome, last.text], ["done", "Used the blue one."]);
  bar.dispose();
});

test("with the key held down a pause does what was said so far, and only letting go ends it", () => {
  const { bar, named, sent, timers, pause } = rig();
  const say = (text) => { bar.receive({ type: "voice", on: true, held: true }); bar.receive({ type: "words", text }); bar.receive({ type: "voice", on: false, held: true }); };
  say("Open Mail");
  pause();
  assert.deepEqual(named("hear").at(-1), ["hear", "Open Mail", { quiet: true, rest: true }]);
  say("Open Mail and write to Sam");
  assert.deepEqual(named("hear").at(-1), ["hear", "Open Mail and write to Sam", { quiet: true }]);
  pause();
  assert.deepEqual(named("hear").at(-1), ["hear", "Open Mail and write to Sam", { quiet: true, rest: true }], "after every pause");
  assert.ok(!sent.some(({ type }) => type === "settle"), "the sentence goes on");
  bar.receive({ type: "submit", text: "Open Mail and write to Sam." });
  assert.deepEqual(named("hear").at(-1), ["hear", "Open Mail and write to Sam.", { final: true }]);
  assert.equal(named("run").length, 1);
  assert.equal(timers.length, 0);
});

test("what is said with the key held down while a task runs reaches it in every pause", () => {
  const { bar, named, sent, timers } = rig();
  bar.receive({ type: "submit", text: "Open Mail" });
  for (const text of ["use the blue one", "and close it then"]) {
    bar.receive({ type: "voice", on: true, held: true });
    bar.receive({ type: "words", text });
    bar.receive({ type: "voice", on: false, held: true });
    timers.shift().run();
    assert.equal(sent.at(-1).type, "settle");
    bar.receive({ type: "settled", text });
  }
  assert.deepEqual(named("steer").map(([, text]) => text), ["use the blue one", "and close it then"]);
});

test("letting go while a question is open ends the sentence and does not answer it", () => {
  const { bar, named, sent } = rig();
  bar.receive({ type: "voice", on: true, held: true });
  bar.receive({ type: "words", text: "Open the report" });
  bar.receive({ type: "voice", on: false, held: true });
  bar.asking = true;
  const before = sent.length;
  bar.receive({ type: "submit", text: "Open the report.", spoken: true });
  assert.deepEqual(named("hear").at(-1), ["hear", "Open the report.", { final: true }]);
  assert.equal(named("steer").length, 0);
  assert.equal(sent.length, before, "the question stays where it is");
  bar.receive({ type: "submit", text: "the blue one" });
  assert.equal(named("steer").at(-1)[1], "the blue one");
});
