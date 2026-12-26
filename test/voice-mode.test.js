"use strict";

// Voice mode: the microphone is always open, and the model decides which words were meant
// for it. What people say to each other leaves no trace and stops nothing.

const assert = require("node:assert/strict");
const test = require("node:test");
const { Bar } = require("../src/bar");
const { createLiveHost } = require("../src/host");
const { modelSetting, needsYes } = require("../src/own");
const { LiveTasks } = require("../src/tasks");
const { Desk, wait } = require("./field-kit");

const until = async (check, ms = 3000) => { for (const end = Date.now() + ms; !check(); await wait(5)) if (Date.now() > end) throw new Error("It did not happen in time."); };

// The real engine on a pretended screen. reply: (what the model was told) -> its lines.
function room(reply, { listening = true } = {}) {
  const sent = [], told = [], tasks = new LiveTasks(), desks = [];
  const model = { async *stream({ messages, signal }) {
    const text = messages.at(-1).content.filter((part) => part.type === "text").map((part) => part.text).join("\n");
    told.push(text);
    for (const line of (text.includes("STILL SPEAKING") ? "ignore" : await reply(text, signal)).split("\n")) { if (signal?.aborted) return; await wait(1); yield { text: `${line}\n` }; }
  } };
  class Seen extends Desk { constructor() { super(); this.closed = this.gone = false; desks.push(this); } async draw() { return { ok: true }; } stop() { this.gone = true; } }
  let said = "";
  const bar = new Bar({
    createHost: (_message, onEvent) => { const host = createLiveHost({ helperPath: () => "/fake", createModel: () => model, tasks, privateApps: () => [], excludePids: () => [], Desk: Seen }); host.onEvent(onEvent); return { ...host, run: (args) => host.run(args, { model }), undo: (args) => host.undo(args, { model }) }; },
    send: (message) => { sent.push(message); if (message.type === "settle") setImmediate(() => bar.receive({ type: "settled", text: said })); },
  });
  bar.receive({ type: "setup", model: "x:y" });
  const say = (text, more = {}) => {
    said = text;
    bar.receive({ type: "voice", on: true, open: listening, ...more });
    bar.receive({ type: "words", text });
    bar.receive({ type: "voice", on: false, open: listening, ...more });
  };
  return { bar, sent, told, tasks, desks, say, did: (op) => desks.flatMap(({ requests }) => requests.filter((one) => one.op === op)), states: () => sent.filter(({ type }) => type === "state").map(({ state }) => state) };
}

// The bar alone, with an engine that only writes down what it is told.
function shell() {
  const sent = [], calls = [];
  let tell;
  const note = (name, answer) => (...args) => { calls.push([name, ...args]); return answer; };
  const bar = new Bar({
    createHost: (_message, onEvent) => { tell = onEvent; return { prewarm() {}, run: () => new Promise(() => {}), hear: note("hear"), steer: note("steer"), allow: (text) => note("allow", /^yes/i.test(text))(text), stop: note("stop"), dispose() {} }; },
    send: (message) => sent.push(message),
  });
  bar.receive({ type: "setup", model: "x:y" });
  return { bar, sent, calls, tell };
}

test("what somebody else is told is ignored: nothing is shown, done or kept", async () => {
  const { bar, sent, told, tasks, say, did, states } = room(() => "ignore");
  say("Could you bring some milk when you come home?");
  await until(() => sent.some(({ type }) => type === "clear"));
  assert.ok(told.some((text) => text.includes("Heard") && text.includes("bring some milk")));
  assert.deepEqual(states(), []);
  assert.deepEqual(tasks.list(), []);
  assert.equal(did("click").length + did("move").length, 0);
  // Not in the list of what was asked either, which a fresh conversation starts from.
  await until(() => !bar.running);
  say("Glide, what did I ask?");
  await until(() => told.at(-1).includes("what did I ask"));
  bar.dispose();
});

test("a remark about ignoring it is not shown either, and a remark before the work is", async () => {
  const quiet = room(() => "say That was said to somebody else.\nignore");
  quiet.say("Are you coming over for dinner tonight?");
  await until(() => quiet.sent.some(({ type }) => type === "clear"));
  assert.ok(!quiet.sent.some(({ type }) => type === "said"));
  assert.deepEqual(quiet.states(), []);
  quiet.bar.dispose();
  const busy = room(() => "say One moment.\nclick 1,1\ndone");
  busy.say("Please open the notes.");
  await until(() => busy.states().includes("finished"));
  const order = busy.sent.filter(({ type, state }) => type === "said" || state === "running").map(({ type }) => type);
  assert.deepEqual(order, ["state", "said"]);
  busy.bar.dispose();
  // Nothing but a remark is an answer.
  const short = room((text) => (text.includes("Heard") ? "say I am here." : "done"));
  short.say("Glide, are you there?");
  await until(() => short.sent.some(({ type }) => type === "said"));
  short.bar.dispose();
});

test("a request is done at once, and shown as soon as the model has taken it on", async () => {
  const { bar, sent, tasks, say, did, states } = room((text) => (text.includes("open the notes") ? "click 10,10\ndone The notes are open." : "look"));
  say("Please open the notes.");
  await until(() => states().includes("finished"));
  assert.equal(did("click").length, 1);
  const running = sent.find(({ state }) => state === "running");
  assert.equal(running.task, "Please open the notes.");
  assert.equal(running.spoken, true);
  assert.equal(sent.find(({ state }) => state === "finished").text, "The notes are open.");
  const [task] = tasks.list();
  assert.equal(task.request, "Please open the notes.");
  assert.equal(task.state, "done");
  bar.dispose();
});

test("a question gets its answer, and it is no longer hidden while it is being written", async () => {
  const { bar, sent, say, states } = room(() => "answer It is Friday.");
  say("What day is it today?");
  await until(() => states().includes("finished"));
  assert.ok(states().includes("running"));
  assert.equal(sent.find(({ state }) => state === "finished").text, "It is Friday.");
  bar.dispose();
});

test("people who talk beside a task do not end or change it", async () => {
  let go;
  const held = new Promise((resolve) => { go = resolve; });
  const { bar, sent, tasks, told, say, did, states } = room(async (text, signal) => {
    if (text.includes("your tea is cold")) return "ignore";
    if (!did("click").length) return "click 10,10";
    await Promise.race([held, new Promise((resolve) => signal.addEventListener("abort", resolve))]);
    return "click 20,20\ndone Sorted.";
  });
  say("Sort my photos by year.");
  await until(() => did("click").length === 1);
  say("Honey, your tea is cold.");
  await until(() => told.some((one) => one.includes("your tea is cold")));
  go();
  await until(() => states().includes("finished"));
  assert.equal(sent.find(({ state }) => state === "finished").text, "Sorted.");
  assert.equal(did("click").length, 2);
  assert.ok(!sent.some(({ change }) => change), "nothing is called a change that was none");
  assert.ok(!JSON.stringify(tasks.list()).includes("tea"), "and it is not written down");
  bar.dispose();
});

test("a change said in voice mode changes the task and is written down", async () => {
  const { bar, tasks, told, say, did, states } = room(async (text) => { if (text.includes("the blue one")) return "click 20,20\ndone Took the blue one."; if (!did("click").length) return "click 10,10"; await wait(500); return "look"; });
  say("Pick a colour for the folder.");
  await until(() => did("click").length === 1);
  say("No, take the blue one.");
  await until(() => states().includes("finished"));
  assert.ok(told.some((text) => /Heard[^\n]*the blue one/.test(text)));
  assert.ok(JSON.stringify(tasks.list()).includes("the blue one"));
  bar.dispose();
});

test("a request right after something that was not for it is still done", async () => {
  const { bar, tasks, say, did, states, told } = room(async (text) => { if (text.includes("the notes")) return "click 10,10\ndone"; await wait(120); return "ignore"; });
  say("See you tomorrow then, bye bye.");
  await until(() => told.length > 0);
  say("Open the notes for me.");
  await until(() => states().includes("finished"));
  assert.equal(did("click").length, 1);
  assert.equal(tasks.list().length, 1);
  bar.dispose();
});

test("with the key held or typed it is meant for Glide, also in voice mode", async () => {
  const { bar, told, tasks } = room(async (text) => { if (text.includes("Heard")) await wait(200); return text.includes("tidy up") ? "click 1,1\ndone" : "ignore"; });
  bar.receive({ type: "submit", text: "tidy up the desktop" });
  await until(() => tasks.list("done").length === 1);
  assert.ok(!told[0].includes("Heard"));
  bar.dispose();
  // Typed while it still thinks about something it heard.
  const second = room(async (text) => { await wait(150); return text.includes("tidy up") ? "click 1,1\ndone" : "ignore"; });
  second.say("Did you see the game last night?");
  await until(() => second.told.length > 0);
  second.bar.receive({ type: "submit", text: "tidy up the desktop" });
  await until(() => second.states().includes("finished"));
  assert.ok(second.tasks.list("done")[0].request.includes("tidy up the desktop"));
  second.bar.dispose();
});

test("while the Mac plays something it waits for the whole sentence and says so to the model", async () => {
  const { bar, told, say, sent, tasks } = room(() => "ignore");
  bar.receive({ type: "voice", on: true, open: true, playing: true });
  bar.receive({ type: "words", text: "Open the door and let the dog out" });
  await wait(60);
  assert.equal(told.length, 0);
  say("Open the door and let the dog out.", { playing: true });
  await until(() => sent.some(({ type }) => type === "clear"));
  assert.match(told[0], /Heard: "Open the door and let the dog out\."[^\n]*playing sound/);
  assert.deepEqual(tasks.list(), []);
  bar.dispose();
});

test("a sound without words is closed too, so that it does not end up in front of the next request", async () => {
  const { bar, sent, told, say } = room(() => "ignore");
  bar.receive({ type: "voice", on: true, open: true });
  bar.receive({ type: "voice", on: false, open: true });
  await until(() => sent.some(({ type }) => type === "settle"));
  await wait(30);
  assert.equal(told.length, 0);
  say("Open the notes for me.");
  await until(() => told.length > 0, 2000);
  bar.dispose();
});

test("in a call nothing goes to the model, and a sentence that had begun is dropped", async () => {
  const { bar, told, say, sent, states } = room(() => "click 1,1\ndone");
  say("Can you open the report and share it?", { busy: true });
  await until(() => sent.some(({ type }) => type === "clear"));
  assert.equal(told.length, 0);
  // Which app has the microphone is known a moment after the first word.
  bar.receive({ type: "voice", on: true, open: true });
  bar.receive({ type: "words", text: "Can you open the" });
  say("Can you open the report and share it?", { busy: true });
  await until(() => !bar.running && !bar.words);
  await wait(60);
  assert.deepEqual(states(), []);
  bar.dispose();
});

test("an order that opens an app with a microphone of its own is still heard to its end", async () => {
  const { bar, sent, calls, tell } = shell();
  bar.receive({ type: "voice", on: true, open: true });
  bar.receive({ type: "words", text: "Open FaceTime and then" });
  tell({ type: "taken_on" });
  bar.receive({ type: "voice", on: false, open: true, busy: true });
  bar.receive({ type: "words", text: "Open FaceTime and then call Lena" });
  await until(() => sent.some(({ type }) => type === "settle"));
  bar.receive({ type: "settled", text: "Open FaceTime and then call Lena." });
  assert.deepEqual(calls.filter(([name, , more]) => name === "hear" && more?.final).map(([, text]) => text), ["Open FaceTime and then call Lena."]);
});

test("a yes that may come from a film allows nothing, one from the room does", async () => {
  for (const playing of [true, false]) {
    const { bar, sent, calls, tell } = shell();
    bar.receive({ type: "submit", text: "Send the letter to Sam" });
    tell({ type: "status", status: "approval", message: "Send?" });
    bar.receive({ type: "voice", on: true, open: true, playing });
    bar.receive({ type: "words", text: "Yes" });
    bar.receive({ type: "voice", on: false, open: true, playing });
    await until(() => sent.some(({ type }) => type === "settle"));
    bar.receive({ type: "settled", text: "Yes." });
    assert.equal(calls.filter(([name]) => name === "allow").length, playing ? 0 : 1);
  }
});

test("talk in the room that the model only looks at ends without a word", async () => {
  const { bar, sent, say, states } = room(() => "look");
  say("Well, that is how it goes sometimes.");
  await until(() => sent.some(({ type }) => type === "clear"), 12000);
  assert.deepEqual(states(), []);
  bar.dispose();
});

test("what Glide shows on the screen stays while people talk, and goes with the next task", async () => {
  const { bar, sent, say, states, desks } = room((text) => (text.includes("Where") ? "circle 5,5 4\ndone There." : text.includes("dinner") ? "ignore" : "click 1,1\ndone"));
  say("Where do I turn that off?");
  await until(() => states().includes("finished"));
  assert.equal(desks[0].gone, false);
  say("Are you coming over for dinner tonight?");
  await until(() => sent.some(({ type }) => type === "clear"));
  assert.equal(desks[0].gone, false);
  await until(() => !bar.running);
  say("Please open the notes.");
  await until(() => states().filter((state) => state === "finished").length === 2);
  assert.equal(desks[0].gone, true);
  bar.dispose();
});

test("undo works while it thinks about something it heard", async () => {
  const { bar, tasks, say, told, states } = room(async (text) => {
    if (text.includes("Undo") || text.includes("Take back")) return "click 5,5\ndone Taken back.";
    if (text.includes("rename it")) return "click 1,1\ndone Renamed.";
    await wait(300);
    return "ignore";
  });
  say("Please rename it for me.");
  await until(() => states().includes("finished"));
  say("Shall we eat something soon?");
  await until(() => told.some((text) => text.includes("eat something")));
  bar.receive({ type: "undo" });
  await until(() => tasks.list().some(({ title }) => title.startsWith("Undo")) && states().filter((state) => state === "finished").length === 2);
  bar.dispose();
});

test("without voice mode words are a task, and those that hold nothing to do end without a word", async () => {
  const { bar, sent, tasks, told, states, say, did } = room((text) => (text.includes("notes") ? "click 1,1\ndone" : "ignore"), { listening: false });
  say("Blah blah the of a.");
  await until(() => states().includes("finished"));
  assert.equal(sent.find(({ state }) => state === "finished").outcome, "ignored");
  assert.deepEqual(tasks.list(), []);
  assert.equal(did("click").length, 0);
  say("Open the notes for me.");
  await until(() => states().filter((state) => state === "finished").length === 2);
  assert.ok(!told.some((text) => text.includes("Heard")));
  assert.equal(did("click").length, 1);
  bar.dispose();
});

test("words that hold nothing to do end without a word, also when the model looks once more before it says so", async () => {
  const { bar, told, sent, states, say } = room(() => (told.filter((text) => !text.includes("STILL SPEAKING")).length > 1 ? "ignore" : "look"), { listening: false });
  say("Blah blah the of a.");
  await until(() => states().includes("finished"));
  assert.equal(sent.find(({ state }) => state === "finished").outcome, "ignored");
  bar.dispose();
});

test("what somebody else says instead of an answer does not end the task that asked", async () => {
  const { bar, told, sent, states, say, did } = room((text) => (text.includes("The user answered") ? "ignore" : text.includes("left out") ? "click 7,7\ndone" : "ask Which Sam? | Miller | Jones"), { listening: false });
  say("Write a letter to Sam.");
  await until(() => states().includes("question"));
  say("And then he was like whatever.");
  await until(() => states().includes("finished"));
  assert.ok(told.at(-1).includes("The task goes on"));
  assert.equal(sent.find(({ state }) => state === "finished").outcome, "done");
  assert.equal(did("click").length, 1);
  bar.dispose();
});

test("an answer that finds nothing to do yet does not take on what was only heard", async () => {
  const { bar, sent, tasks, states, say } = room((text) => (text.includes("Heard") && !text.includes("last reply") ? "rest" : "ignore"));
  say("We should eat something before the film starts.");
  await until(() => sent.some(({ type }) => type === "clear"));
  assert.deepEqual(states(), []);
  assert.deepEqual(tasks.list(), []);
  bar.dispose();
});

test("what somebody else says while a spoken task has only begun is ignored, and the task goes on", async () => {
  const { bar, told, sent, states, say, did } = room(async (text, signal) => { if (!text.includes("Heard just now")) await until(() => signal.aborted); return "ignore\nclick 7,7\ndone Opened."; });
  say("Please open the notes.");
  await until(() => told.length && !bar.listening);
  bar.receive({ type: "submit", text: "the ones from Monday" }); // it is a task now, with nothing done yet
  await until(() => states().includes("running"));
  say("And then he was like whatever.");
  await until(() => states().includes("finished"));
  assert.equal(sent.find(({ state }) => state === "finished").outcome, "done");
  assert.equal(did("click").length, 1);
  bar.dispose();
});

test("Glide can switch voice mode itself when it is asked to", () => {
  assert.deepEqual(modelSetting("voice off"), { name: "voice", value: "off" });
  assert.deepEqual(modelSetting("voice on"), { name: "voice", value: "on" });
  assert.ok(needsYes({ name: "voice", value: "on" }), "an open microphone takes a yes");
  assert.ok(!needsYes({ name: "voice", value: "off" }));
});
