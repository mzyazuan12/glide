"use strict";

const assert = require("node:assert/strict");
const { EventEmitter } = require("node:events");
const test = require("node:test");
const { Bar, stepText, isStop, isFiller, isUnfinished, voiceMode } = require("../src/bar");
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
  const say = (words, more = {}) => { bar.receive({ type: "voice", on: true, ...more }); for (const text of words) bar.receive({ type: "words", text }); last = words.at(-1); bar.receive({ type: "voice", on: false }); };
  const pause = () => { const timer = timers.shift(), before = sent.length; clock += timer.ms; timer.run(); if (sent.slice(before).some((message) => message.type === "settle")) bar.receive({ type: "settled", text: last }); };
  return { bar, calls, sent, timers, say, pause, finish: (result) => end(result), named: (name) => calls.filter((call) => call[0] === name) };
}

test("a task is made ready while it is said, and starts when the words are in", async () => {
  const { bar, named, sent, say, pause } = rig();
  say(["Open", "Open Mail", "Open Mail and write", "Open Mail and write to Sam."]);
  assert.deepEqual(named("run")[0][1], { task: "Open Mail", listening: true, spoken: false, maxSeconds: 300 });
  assert.equal(named("hear").at(-1)[2], undefined, "still only getting ready");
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

test("a noise that was no speech starts nothing", () => {
  const { bar, timers, sent, named } = rig();
  bar.receive({ type: "voice", on: true });
  bar.receive({ type: "voice", on: false });
  assert.equal(timers.length, 1, "short speech gets a chance to return final words");
  timers.shift().run();
  bar.receive({ type: "settled", text: "" });
  assert.equal(named("run").length, 0);
  bar.receive({ type: "voice", on: true });
  bar.receive({ type: "voice", on: false });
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
    const bar = new Bar({ createHost: (_message, onEvent) => { tell = onEvent; return { prewarm() {}, run: () => new Promise(() => {}), steer: (text, options) => steered.push([text, options]), compose() {}, dispose() {} }; }, send: (message) => sent.push(message), setTimer: (run) => { timers.push(run); return run; }, clearTimer() {}, now: () => 1e6 * timers.length });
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

test("without a usable model it asks for one", () => {
  const sent = [];
  const bar = new Bar({ createHost: () => { throw new Error("Set ANTHROPIC_API_KEY"); }, send: (message) => sent.push(message) });
  bar.receive({ type: "setup", model: "" });
  bar.receive({ type: "submit", text: "Open Mail" });
  assert.deepEqual(sent.at(-1), { type: "state", state: "setup", text: "Set ANTHROPIC_API_KEY" });
});

test("command lines are shown in plain words", () => {
  const shown = ["click 412,233", "click right", "click 5,5 x2", "text Hi Sam", "open Mail", "key cmd+shift+n", "scroll -400 at 5,5", "look", "move 5,5"].map(stepText);
  assert.deepEqual(shown, ["Click", "Right-click", "Double-click", "Type “Hi Sam”", "Open Mail", "Press ⌘⇧N", "Scroll", "", ""]);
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
  assert.equal(Desk.last.requests.some((request) => request.op === "click"), false, "no clicks before the sentence is over");
  bar.receive({ type: "words", text: said = "Open Mail and pick a colour." });
  bar.receive({ type: "voice", on: false });
  await until(() => sent.some((message) => message.type === "step" && message.text === "Click"));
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

test("music that never stops does not keep a sentence open", () => {
  const { bar, named, sent, timers } = rig();
  bar.receive({ type: "voice", on: true });
  for (const text of ["Open", "Open Mail and", "Open Mail and write to Sam."]) bar.receive({ type: "words", text });
  assert.equal(timers.length, 1, "one timer, begun again with every new word");
  assert.ok(timers[0].ms >= 1200 && timers[0].ms <= 1500);
  timers.shift().run();
  assert.equal(sent.at(-1).type, "settle");
  bar.receive({ type: "settled", text: "Open Mail and write to Sam." });
  assert.deepEqual(named("hear").at(-1), ["hear", "Open Mail and write to Sam.", { final: true, spoken: true }]);
  // The next thing somebody says over the same music.
  bar.receive({ type: "words", text: "Oh, and tell him they are early." });
  timers.shift().run();
  bar.receive({ type: "settled", text: "Oh, and tell him they are early." });
  assert.equal(named("steer").at(-1)[1], "Oh, and tell him they are early.");
});

test("a sentence that clearly goes on gets more time, also over music", () => {
  const { bar, timers } = rig();
  bar.receive({ type: "voice", on: true });
  bar.receive({ type: "words", text: "Open Mail and" });
  assert.ok(timers[0].ms > 2000);
});

test("two words start a known launch but ambiguous requests and fillers wait", () => {
  for (const [text, ready] of [["Open Notes", true], ["Open Chrome", true], ["Open", false], ["Open a", false], ["Close it", false], ["okay yeah thanks", false]]) {
    const { say, named, timers } = rig();
    say([text]);
    assert.equal(named("run").length, Number(ready), text);
    if (ready) assert.equal(timers[0].ms, 230);
  }
});

test("late words after voice detection change the pause only when the sentence boundary changes", () => {
  const { bar, named, say, timers } = rig();
  say(["Open Mail"]);
  const first = timers[0];
  bar.receive({ type: "words", text: "Open Mail" });
  assert.equal(timers[0], first);
  assert.equal(named("hear").length, 0);
  bar.receive({ type: "words", text: "Open Mail and" });
  assert.equal(timers.length, 1);
  assert.ok(timers[0].ms > 1000);
  bar.receive({ type: "words", text: "Open Mail and check the inbox." });
  assert.equal(timers.length, 1);
  assert.equal(timers[0].ms, first.ms);
});

test("typing stop during a voice launch cancels the pending task", () => {
  const { bar, named, say, timers } = rig();
  say(["Open Notes"]);
  bar.receive({ type: "submit", text: "Stop." });
  assert.equal(named("stop").length, 1);
  assert.equal(named("hear").length, 0);
  assert.equal(timers.length, 0);
});

test("a short utterance with no interim transcript still gets its final words", () => {
  const { bar, timers, named } = rig();
  bar.receive({ type: "voice", on: true });
  bar.receive({ type: "voice", on: false });
  timers.shift().run();
  bar.receive({ type: "settled", text: "Search" });
  assert.equal(named("run")[0][1].task, "Search");
});

test("a new phrase can end before the previous recogniser returns", () => {
  const { bar, say, named, timers } = rig();
  say(["Open Notes and write"]);
  timers.shift().run();
  say(["my", "my packing list"]);
  bar.receive({ type: "settled", text: "Open Notes and write" });
  assert.equal(bar.words, "Open Notes and write my packing list");
  assert.equal(timers.length, 1);
  assert.equal(timers[0].ms, 520);
  timers.shift().run();
  bar.receive({ type: "settled", text: "my packing list." });
  assert.deepEqual(named("hear").filter(x => x[2]?.final).map(x => x[1]), ["Open Notes and write my packing list."]);
  assert.equal(named("run").length, 1);
});

test("a stale final transcript cannot restart a stopped task", () => {
  const { bar, say, named, timers } = rig();
  say(["Read"]);
  timers.shift().run();
  bar.receive({ type: "stop" });
  bar.receive({ type: "settled", text: "Read my calendar" });
  assert.equal(named("run").length, 0);
});

test("only direct navigation clicks are prepared on a partial command", () => {
  for (const [words, n] of [["Click Settings",1], ["tap on the search box",1], ["click on the",0],
    ["click the Send button",0], ["click the Close tab button",0], ["click Settings or Help",0]]) {
    const { say, named } = rig();
    say([words]);
    assert.equal(named("run").length, n, words);
  }
});

test("standalone spoken questions use the final transcript once, without an early screen turn", () => {
  const { say, pause, named } = rig();
  say(["What", "What is", "What is photo", "What is photosynthesis?"]);
  assert.deepEqual(named("run"), []);
  pause();
  assert.deepEqual(named("run"), [["run", { task: "What is photosynthesis?", listening: false, spoken: true, maxSeconds: 300 }]]);
});

test("the Mac gets a preview before completion and ignores late answer events", async () => {
  const sent = [];
  let fire, finish;
  const bar = new Bar({ createHost(_settings, emit) {
    fire = emit;
    return { run: () => new Promise(resolve => { finish = resolve; }), dispose() {} };
  }, send: message => sent.push(message) });
  bar.receive({ type: "setup", model: "fake:model" });
  bar.receive({ type: "submit", text: "What is gravity?" });
  fire({ type: "answer", text: "Gravity" });
  assert.deepEqual(sent.at(-1), { type: "answer", text: "Gravity" });
  finish({ status: "done", summary: "Gravity attracts masses." });
  await until(() => sent.at(-1).state === "finished");
  fire({ type: "answer", text: "late" });
  assert.equal(sent.at(-1).text, "Gravity attracts masses.");
  bar.dispose();
});

// While the shortcut is held the app sends no pause and answers no "settle": only letting go
// ends the sentence, and then all of it is submitted.
test("a held shortcut sends everything that was said when it is let go, whatever pauses there were", () => {
  const { bar, named, timers, sent } = rig();
  bar.receive({ type: "voice", on: true });
  bar.receive({ type: "words", text: "Open Notes and write" });
  assert.equal(named("run").length, 1, "it gets ready while somebody talks");
  while (timers.length) timers.shift().run(); // thinking for a while: the engine wants to close the sentence
  assert.equal(sent.at(-1).type, "settle");
  bar.receive({ type: "voice", on: true });
  bar.receive({ type: "words", text: "Open Notes and write a list for the sea" });
  bar.receive({ type: "submit", text: "Open Notes and write a list for the sea", later: false });
  assert.deepEqual(named("hear").at(-1), ["hear", "Open Notes and write a list for the sea", { final: true }]);
  assert.equal(named("run").length, 1, "one task, not two");
  assert.equal(sent.at(-1).task, "Open Notes and write a list for the sea");
  assert.equal(bar.words, "");
});

test("a held shortcut changes a task that runs, and answers a question", () => {
  const { bar, named, sent } = rig();
  bar.receive({ type: "submit", text: "Open Mail" });
  bar.receive({ type: "voice", on: true });
  bar.receive({ type: "words", text: "use the work account" });
  bar.receive({ type: "submit", text: "use the work account", later: false });
  assert.deepEqual(named("steer").at(-1).slice(0, 2), ["steer", "use the work account"]);
  assert.equal(sent.at(-1).change, "use the work account");
  assert.equal(named("run").length, 1);
});

const grow = (words) => words.split(" ").map((_, index, all) => all.slice(0, index + 1).join(" ")); // word by word, as it is heard

test("voice mode: what people say to each other is left alone, a request starts at the pause", () => {
  const { bar, calls, sent, timers, say, pause, named } = rig();
  const always = { always: true };
  for (const words of ["We had lunch at the lake", "How are you doing today", "Do you want some tea", "And then she laughed so much", "Are we late for the train", "That was a really good movie"]) {
    calls.length = 0;
    say(grow(words), always);
    pause();
    assert.deepEqual(calls, [], words);
    assert.equal(sent.at(-1).type, "clear", words);
  }
  assert.equal(sent.some((message) => message.type === "meant"), false);
  say(["Open", "Open Mail and write to Sam"], always);
  assert.equal(sent.filter((message) => message.type === "meant").length, 1, "said once, with the first word that tells");
  while (timers.length) pause();
  assert.deepEqual(named("hear").at(-1), ["hear", "Open Mail and write to Sam", { final: true, spoken: true }]);
});

test("voice mode: while another app has the microphone only Glide's name counts", () => {
  const always = { always: true }, { bar, say, pause, sent } = rig(), counted = () => sent.filter((message) => message.type === "meant").length;
  bar.receive({ type: "busy" });
  say(["Open the report and send it to Sam"], always);
  pause();
  assert.equal(counted(), 0);
  bar.receive({ type: "busy" });
  say(["Glide, open the report and read it"], always);
  pause();
  assert.equal(counted(), 1);
  const later = rig();
  later.bar.receive({ type: "busy" });
  later.say(["Open the report and send it"], always);
  later.pause();
  later.say(["Open the report and read it"], always);
  assert.equal(later.sent.filter((message) => message.type === "meant").length, 1, "not once the other app has let go");
});

test("voice mode: its name, the shortcut and the time after a task make any words count", async () => {
  const always = { always: true };
  const named = rig();
  named.say(["Glide, the weather in Oslo"], always);
  assert.equal(named.sent.at(-1).type === "meant" || named.sent.some((message) => message.type === "meant"), true);
  const pressed = rig();
  pressed.bar.receive({ type: "attend", on: true });
  pressed.say(["the weather in Oslo"], always);
  pressed.pause();
  assert.equal(pressed.named("run").length, 1);
  const after = rig();
  after.bar.receive({ type: "submit", text: "Sort the photos" });
  for (const words of ["We had lunch at the lake", "Then we went home", "And she said no"]) { after.say(grow(words), always); after.pause(); }
  assert.equal(after.named("steer").length, 0, "talk in the room does not change a task");
  after.say(["No, the blue one instead"], always);
  after.pause();
  assert.equal(after.named("steer").length, 1);
  after.finish({ status: "done", summary: "Sorted." });
  await wait(0);
  after.say(["and the green one"], always);
  assert.equal(after.sent.at(-1).type !== "clear", true);
  assert.equal(after.sent.filter((message) => message.type === "meant").length, 2);
});

test("voice mode is switched by voice, and yes or no answers what waits", async () => {
  for (const [words, on] of [["Turn off voice mode.", false], ["Glide, stop listening", false], ["Turn on voice mode", true], ["Stop the music", null], ["Start listening to the podcast", null]]) assert.equal(voiceMode(words), on, words);
  const { bar, sent, say, pause, named } = rig();
  say(["Turn off voice", "Turn off voice mode"], { always: true });
  pause();
  assert.deepEqual(sent.findLast((message) => message.type === "voice_mode"), { type: "voice_mode", on: false });
  assert.equal(named("hear").some((call) => call[2]?.final), false, "it is no task");
  await wait(0);
  bar.receive({ type: "submit", text: "Send it" });
  const heard = [];
  bar.host.allow = (words) => { heard.push(words); return words === "Yes."; };
  say(["Yes."]);
  pause();
  assert.deepEqual([heard, named("steer").length, sent.at(-1).state], [["Yes."], 0, "running"]);
});
