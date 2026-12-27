"use strict";

// A model that answers several questions at once: it is asked again while the last answer is still
// being written, because more was said or the screen has changed. What this must never cost is
// something done twice, or done for words or a screen that are gone.

const assert = require("node:assert/strict");
const { EventEmitter } = require("node:events");
const test = require("node:test");
const { LiveControlSession } = require("../src/loop");
const { LiveTasks } = require("../src/tasks");

const wait = (ms) => new Promise((resolve) => setTimeout(resolve, ms));
const until = async (check, ms = 3000) => { for (const end = Date.now() + ms; !check(); await wait(3)) if (Date.now() > end) throw new Error("It did not happen in time."); };

// A screen of 1000x600. It stands still until show() changes a part of it.
class Desk extends EventEmitter {
  constructor() {
    super();
    Object.assign(this, { requests: [], clock: 0, picture: { w: 1000, h: 600 }, closed: false, changes: [], app: "Finder" });
    this.frame = { seq: 1, t: 1, path: __filename, cursor: { x: 1, y: 1 }, change: 0.5, receivedAt: Date.now() };
  }
  start() { return Promise.resolve({ picture: this.picture }); }
  arm() {} cancel() { this.cancels = (this.cancels || 0) + 1; } stop() {} linger() {}
  latestFrame() { return this.frame; }
  show(box = { x: 0, y: 0, w: 1000, h: 600 }) { this.frame = { ...this.frame, seq: this.frame.seq + 1, t: this.clock = Math.max(this.clock, this.frame.t) + 1, receivedAt: Date.now() }; this.changes.push({ seq: this.frame.seq, box }); }
  changedBetween(from, to) {
    const boxes = this.changes.filter(({ seq }) => seq > from && seq <= to).map(({ box }) => box);
    if (!boxes.length) return null;
    const x = Math.min(...boxes.map((one) => one.x)), y = Math.min(...boxes.map((one) => one.y));
    return { x, y, w: Math.max(...boxes.map((one) => one.x + one.w)) - x, h: Math.max(...boxes.map((one) => one.y + one.h)) - y };
  }
  async waitForFrame({ after = 0, timeoutMs = 0 } = {}) { for (const end = Date.now() + timeoutMs; this.frame.t <= after && Date.now() < end;) await wait(3); return this.frame; }
  async request(payload) {
    if (payload.op !== "app") this.requests.push(payload);
    if (payload.op === "app") return { ok: true, app: this.app };
    if (payload.op === "sleep") { const { cancels } = this; for (const end = Date.now() + payload.ms; Date.now() < end && this.cancels === cancels;) await wait(3); }
    const t = this.clock;
    if (["click", "key", "text"].includes(payload.op)) this.show({ x: 0, y: 0, w: 40, h: 20 }); // every app shows a little of what was done
    return { ok: true, t };
  }
  async openApp(name) { this.requests.push({ op: "open", name }); return (await this.onOpen?.(name)) || { ok: true, app: name }; }
  toPoint(x, y) { return { x, y }; } toPicture(point) { return point; } pointsPerPixel() { return 1; }
  did(...ops) { return this.requests.filter(({ op }) => ops.includes(op)); }
}

// says(what it was told, which question): the reply, or { text, ms: how long it takes, status: it is refused }.
function brain(says, { lanes = 3, ms = 80 } = {}) {
  const told = [], asked = [];
  return { lanes, told, asked, async *stream({ messages, signal }) {
    const text = messages.at(-1).content.filter((part) => part.type === "text").map((part) => part.text).join("\n"), mine = { at: Date.now(), cut: false, messages };
    told.push(text);
    asked.push(mine);
    const said = await says(text, told.length), { ms: takes = ms, status, text: reply = String(said) } = said.text || said.status ? said : {};
    for (const end = Date.now() + takes; Date.now() < end; await wait(3)) if (signal.aborted) { mine.cut = true; return; }
    if (status) throw Object.assign(new Error("too many"), { status });
    for (const line of reply.split("\n")) { if (signal.aborted) return; yield { text: `${line}\n` }; }
  } };
}
const session = (desk, model, { options = {}, ...rest } = {}) => new LiveControlSession({ desk, model, options: { maxSeconds: 10, resumeAfterMs: 20, commandMs: 100, frameWaitMs: 60, settleMs: 0, ...options }, ...rest });
const speaking = (told) => /STILL SPEAKING/.test(told), over = (told) => /(?:finished speaking|New task|complete now): /.test(told);

test("somebody who speaks is asked about again before the last answer is there, and what both answers say is done once", async () => {
  const desk = new Desk();
  const model = brain((told) => (speaking(told) ? "open Notes\nlook" : "key cmd+n\ndone there"), { ms: 400 });
  const live = session(desk, model), run = live.run({ task: "open Notes and make", listening: true });
  await until(() => model.told.length === 1);
  live.hear("open Notes and make a new note");
  await until(() => model.told.length === 2);
  assert.equal(desk.did("open").length, 0, "the first answer is not there yet");
  live.hear("open Notes and make a new note", { quiet: true });
  live.hear("Open Notes and make a new note.", { final: true, spoken: true });
  assert.equal((await run).summary, "there");
  assert.equal(desk.did("open").length, 1);
  assert.equal(desk.did("key").length, 1);
});

test("an answer to half a sentence also says what is left if that was all, and it is done the moment that is sure", async () => {
  const desk = new Desk(), model = brain((told, count) => (count === 1 ? "open Notes\nrest\nkey cmd+n\nlook" : speaking(told) ? { text: "look", ms: 3000 } : { text: "done there", ms: 5 }), { ms: 100 });
  const live = session(desk, model), run = live.run({ task: "open Notes and make a new note", listening: true });
  await until(() => desk.did("open").length === 1);
  await until(() => model.told.length === 2); // with the notes on the screen
  live.hear("open Notes and make a new note", { quiet: true });
  await wait(50);
  assert.equal(desk.did("key").length, 0, "they may go on");
  live.hear("Open Notes and make a new note.", { final: true, spoken: true });
  await until(() => desk.did("key").length === 1);
  assert.ok(model.told.every(speaking), "nobody had to be asked about all of it first");
  assert.equal((await run).summary, "there");
  assert.equal(desk.did("open").length, 1);
  assert.match(model.told.at(-1), /The user has finished speaking: "Open Notes and make a new note\.".*stays done: open Notes; key cmd\+n\./);
  const talk = model.asked.at(-1).messages.slice(1).map(({ role, content }) => (role === "assistant" ? content : "?"));
  assert.deepEqual(talk, ["?", "open Notes\nkey cmd+n\nlook", "?"], "it knows what it wrote, once");
});

test("two answers that both say what is left are carried out one after the other", async () => {
  const desk = new Desk(), model = brain((told, count) => (count === 1 ? "open Notes\nrest\nkey cmd+n\nlook" : speaking(told) ? { text: "rest\nkey cmd+n\ntext milk\ndone there", ms: 400 } : { text: "done late", ms: 2000 }), { ms: 60 });
  const live = session(desk, model), run = live.run({ task: "open Notes and make a new note with milk", listening: true });
  await until(() => model.told.length === 2);
  live.hear("open Notes and make a new note with milk", { final: true, spoken: true });
  assert.equal((await run).summary, "there");
  assert.equal(desk.did("key").length, 1);
  assert.deepEqual(desk.did("text").map(({ text }) => text), ["milk"]);
});

test("nobody is asked for the next step while the answer that says it is still being written", async () => {
  const desk = new Desk(), told = [];
  const model = { lanes: 3, async *stream({ messages }) { told.push(messages.at(-1)); yield { text: "open Notes\nrest\n" }; await wait(500); yield { text: "key cmd+n\ndone there\n" }; } };
  const live = session(desk, model), run = live.run({ task: "open Notes and make a new note", listening: true });
  await until(() => told.length === 1);
  live.hear("open Notes and make a new note", { final: true, spoken: true });
  assert.equal((await run).summary, "there");
  assert.equal(desk.did("key").length, 1);
  assert.equal(told.length, 1);
});

test("what is left if they stop is dropped when they go on", async () => {
  const desk = new Desk(), model = brain((told) => `rest\ntext ${/words so far: "search for (.*?)"/.exec(told)?.[1]}\\n\ndone it`, { ms: 60 });
  const live = session(desk, model), run = live.run({ task: "search for neural", listening: true });
  await until(() => model.told.length === 1);
  await wait(320);
  live.hear("search for neural networks");
  await until(() => model.told.length === 2);
  live.hear("search for neural networks", { quiet: true });
  await wait(100);
  assert.equal(desk.did("text").length, 0);
  live.hear("search for neural networks", { final: true, spoken: true });
  assert.equal((await run).summary, "it");
  assert.deepEqual(desk.did("text").map(({ text }) => text), ["neural networks\n"]);
  assert.equal(model.told.length, 2);
});

test("an answer that says nothing of what is left leaves it to a question about all of it", async () => {
  const desk = new Desk(), model = brain((told) => (speaking(told) ? "rest" : "key cmd+n\ndone there"), { ms: 60 });
  const live = session(desk, model), run = live.run({ task: "make a new note", listening: true });
  await until(() => model.told.length === 1);
  await wait(100);
  live.hear("make a new note", { quiet: true });
  await until(() => model.told.length === 2);
  assert.ok(over(model.told[1]));
  live.hear("Make a new note.", { final: true, spoken: true });
  assert.equal((await run).summary, "there");
  assert.equal(model.told.length, 2);
});

test("a finished part is done while the sentence goes on, and no question waits for the one before it", async () => {
  const desk = new Desk(), model = brain((told) => (over(told) ? "text cats\ndone" : /and then/.test(told) ? "open Safari\nlook" : "look"), { ms: 300 });
  const live = session(desk, model), run = live.run({ task: "please open Safari", listening: true });
  for (const words of ["please open Safari and", "please open Safari and then", "please open Safari and then write"]) { await wait(120); live.hear(words); }
  await until(() => desk.did("open").length === 1);
  assert.equal(desk.did("text").length, 0);
  live.hear("please open Safari and then write cats", { quiet: true });
  live.hear("please open Safari and then write cats", { final: true, spoken: true });
  await run;
  assert.equal(desk.did("open").length, 1);
  assert.deepEqual(desk.did("text").map(({ text }) => text), ["cats"]);
});

test("the end of a sentence is asked about at once, also when everybody is busy with the half of it", async () => {
  const desk = new Desk(), model = brain((told) => (speaking(told) ? { text: "look", ms: 3000 } : { text: "open Notes\ndone", ms: 60 }));
  const live = session(desk, model, { options: { sureMs: 20 } }), run = live.run({ task: "one two three", listening: true });
  for (const words of ["one two three four", "one two three four five", "one two three four five six"]) { await wait(320); live.hear(words); }
  assert.equal(model.told.length, 3);
  const paused = Date.now();
  live.hear("one two three four five six", { quiet: true });
  await until(() => model.told.length === 4);
  assert.ok(Date.now() - paused < 100);
  live.hear("one two three four five six", { final: true, spoken: true });
  assert.equal((await run).status, "done");
  assert.ok(Date.now() - paused < 600);
  assert.ok(model.asked.slice(0, 3).every(({ cut }) => cut), "nobody waits for the others any more");
});

test("a page that appears while the answer is written is asked about at once, and the answer that did not see it does no harm", async () => {
  const desk = new Desk();
  let there = false;
  const model = brain(() => (there ? "click 300,200\ndone" : "look"), { ms: 400 });
  const run = session(desk, model).run({ task: "open the first one" }), begun = Date.now();
  await until(() => model.told.length === 1);
  await wait(320);
  there = true;
  desk.show();
  await until(() => model.told.length === 2);
  assert.ok(Date.now() - begun < 700, "before the first answer is there, or right after");
  assert.equal((await run).status, "done");
  assert.equal(desk.did("click").length, 1);
  assert.ok(Date.now() - begun < 1300, `${Date.now() - begun} ms`);
});

test("a small change on the screen is no reason to ask again", async () => {
  const desk = new Desk(), model = brain(() => ({ text: "done", ms: 700 }));
  const run = session(desk, model).run({ task: "wait for it" });
  await until(() => model.told.length === 1);
  for (let i = 0; i < 5; i += 1) { await wait(100); desk.show({ x: 10, y: 10, w: 100, h: 60 }); }
  await run;
  assert.equal(model.told.length, 1);
});

test("a reply that only waits is taken over by one that has seen the new screen", async () => {
  const desk = new Desk();
  let there = false;
  const model = brain(() => (there ? "click 300,200\ndone" : "wait 8000\nclick 9,9\ndone"));
  const run = session(desk, model).run({ task: "press the button when it comes" }), begun = Date.now();
  await until(() => desk.did("sleep").length === 1);
  await wait(250);
  there = true;
  desk.show();
  assert.equal((await run).status, "done");
  assert.ok(Date.now() - begun < 2500, `${Date.now() - begun} ms`);
  assert.deepEqual(desk.did("move").slice(0, 1).map(({ x }) => x), [300], "what came after the wait is left to the new one");
  assert.match(model.told.at(-1), /Your last reply is still at work\./);
  assert.match(JSON.stringify(model.asked.at(-1).messages), /wait 8000/, "it knows what was planned");
});

test("the screen that is being read for a reply that only waits holds up nobody", async () => {
  for (const line of ["wait \"Results\"", "click \"Results\""]) {
    const desk = new Desk();
    let there = false, read = 0, clicked = 0;
    desk.tree = async () => ({ ok: true, elements: [] });
    desk.words = async () => { read += 1; await wait(900); return { ok: true, lines: [] }; };
    desk.request = ((request) => (payload) => { if (payload.op === "click") clicked = Date.now(); return request.call(desk, payload); })(desk.request);
    const model = brain(() => (there ? { text: "click 300,200\ndone", ms: 100 } : line)), run = session(desk, model).run({ task: "open the first one" });
    await until(() => read === 1);
    await wait(250);
    there = true;
    desk.show();
    assert.equal((await run).status, "done");
    assert.ok(clicked - model.asked[1].at < 250, `${clicked - model.asked[1].at} ms after ${line}`);
  }
});

test("while a key is held down nobody takes over", async () => {
  const desk = new Desk();
  const model = brain((_told, count) => (count === 1 ? "hold shift\nwait 700\nlet shift\nclick 5,5\ndone first" : "click 300,200\ndone second"));
  const run = session(desk, model).run({ task: "hold it for a moment" });
  await until(() => desk.did("sleep").length === 1);
  await wait(300);
  desk.show();
  assert.equal((await run).summary, "first");
  assert.equal(desk.did("keyup").length, 1);
});

test("a screen that never stands still is asked about less and less while nothing comes of it", async () => {
  const desk = new Desk(), model = brain((_told, count) => (count === 1 ? "wait 2500\ndone" : "look"), { ms: 20 });
  const moving = setInterval(() => desk.show(), 40);
  await session(desk, model).run({ task: "watch the film for a moment" });
  clearInterval(moving);
  assert.ok(model.told.length <= 5, `${model.told.length} questions in 2.5 s`);
});

test("a reply written for a screen on which another one has gone on is thrown away, not carried out", async () => {
  const desk = new Desk();
  const says = (told, count) => {
    if (count === 1) return { text: "click 100,100\nlook", ms: 600 };
    if (count === 2) return { text: "click 800,500\ndone wrong", ms: 500 }; // it does not know of the click
    return "done right";
  };
  const model = brain(says), run = session(desk, model).run({ task: "open it" });
  await until(() => model.told.length === 1);
  await wait(310);
  desk.show({ x: 0, y: 400, w: 1000, h: 200 });
  await until(() => model.told.length === 2);
  assert.equal(desk.did("click").length, 0);
  const result = await run;
  assert.deepEqual(desk.did("move").map(({ x }) => x).filter((x) => x > 1), [100]);
  assert.equal(result.summary, "right");
});

test("a place that looks different by now is left to the reply that has seen it", async () => {
  const desk = new Desk();
  let list = "old";
  const model = brain(() => (list === "old" ? { text: "click 500,300\ndone old", ms: 450 } : { text: "click 500,420\ndone new", ms: 450 }));
  const run = session(desk, model).run({ task: "open the red shoes" });
  await until(() => model.told.length === 1);
  await wait(310);
  list = "new";
  desk.show();
  assert.equal((await run).summary, "new");
  assert.deepEqual(desk.did("move").map(({ y }) => y).filter((y) => y > 1), [420]);
});

test("nothing is said twice, and nothing is put on the list twice", async () => {
  const desk = new Desk(), tasks = new LiveTasks(), events = [];
  let live;
  const model = brain((told, count) => (count === 1 ? "wait 500\nclick 1,1" : /How many/.test(told) ? { text: `say There are ${count}.\ntask add Water : water the plants\nlook`, ms: 380 } : "done"));
  live = session(desk, model, { tasks, onEvent: (event) => events.push(event) });
  const run = live.run({ task: "sort the mails" });
  await until(() => desk.did("sleep").length === 1);
  live.steer("How many are there? And water the plants later.");
  await until(() => model.told.length === 2);
  await wait(320);
  desk.show();
  await until(() => model.told.length === 3);
  await run;
  assert.equal(events.filter(({ type }) => type === "say").length, 1);
  assert.equal(tasks.list(["queued", "active", "done", "paused"]).filter(({ title }) => title === "Water").length, 1);
});

test("talk in the room is not asked about again for every word", async () => {
  const desk = new Desk(), model = brain(() => "ignore", { ms: 60 });
  const live = session(desk, model), run = live.run({ task: "so I told her", listening: true, overheard: "room" });
  let said = "so I told her";
  for (const word of "that we would never go to that place again because of the food and the noise in there".split(" ")) { await wait(60); live.hear(said += ` ${word}`, { overheard: "room" }); }
  live.hear(said, { quiet: true, overheard: "room" });
  live.hear(said, { final: true, spoken: true, overheard: "room" });
  assert.equal((await run).status, "ignored");
  assert.ok(model.told.length <= 5, `${model.told.length} questions about ${said.length} letters`);
  assert.equal(desk.requests.filter(({ op }) => !["release", "move"].includes(op)).length, 0);
});

test("a service that takes only one question at a time is asked one at a time, and the task goes on", async () => {
  const desk = new Desk();
  const model = brain((told, count) => (count === 2 ? { status: 429, ms: 10 } : speaking(told) ? { text: "look", ms: 500 } : "open Notes\ndone"));
  const live = session(desk, model), events = [];
  live.onEvent = (event) => events.push(event);
  const run = live.run({ task: "one two three", listening: true });
  await wait(330);
  live.hear("one two three four");
  await until(() => model.told.length === 2);
  await wait(60);
  live.hear("one two three four five");
  await wait(100);
  assert.equal(model.told.length, 2, "only one is on its way from now on");
  live.hear("one two three four five", { quiet: true });
  live.hear("one two three four five", { final: true, spoken: true });
  assert.equal((await run).status, "done");
  assert.ok(!events.some(({ status }) => status === "reconnecting"), "nobody has to know");
});

test("what the user says or does in between counts for all of them", async () => {
  const desk = new Desk();
  let live, changed = false;
  const model = brain((told) => (changed ? (/not that one/.test(told) ? "click 700,100\ndone right" : "look") : { text: "click 100,100\ndone wrong", ms: 500 }));
  live = session(desk, model);
  const run = live.run({ task: "open the first one" });
  await until(() => model.told.length === 1);
  await wait(320);
  desk.show();
  await until(() => model.told.length === 2);
  changed = true;
  live.steer("no, not that one, the last one");
  assert.equal((await run).summary, "right");
  assert.deepEqual(desk.did("move").map(({ x }) => x).filter((x) => x > 1), [700]);
});

test("an app that starts cold is opened once, and what was written for its window waits for the picture of it", async () => {
  const desk = new Desk(), opened = [];
  desk.onOpen = async (name) => { opened.push(name); await wait(300); desk.show(); return { ok: true, app: name, cold: true }; };
  const model = brain((told) => (speaking(told) ? "open Notes\nlook" : /What you did for it already/.test(told) || /was not running/.test(told) ? "key cmd+n\ntext milk\ndone written" : "open Notes\nkey cmd+n\ntext milk\ndone early"));
  const live = session(desk, model), run = live.run({ task: "open Notes and write", listening: true });
  await until(() => opened.length === 1);
  live.hear("open Notes and write milk", { quiet: true });
  live.hear("open Notes and write milk", { final: true, spoken: true });
  const result = await run;
  assert.deepEqual(opened, ["Notes"]);
  assert.equal(result.summary, "written");
  assert.deepEqual(desk.did("text").map(({ text }) => text), ["milk"]);
});

const thing = (role, label, x, value = "") => ({ role: `AX${role}`, label, value, frame: { x, y: 100, w: 80, h: 30 } });
const ADDRESS = thing("TextField", "Address and Search", 10, "https://shop.test/");

test("a click by name waits for the page that was just opened, and does not take a name that only half fits meanwhile", async () => {
  const desk = new Desk();
  let page = { ok: true, url: "https://old.test/", loaded: true }, things = [ADDRESS, thing("TextField", "Search", 200)]; // the old page has one, too
  desk.page = async () => page;
  desk.tree = async () => ({ ok: true, elements: things });
  desk.request = ((request) => async (payload) => {
    if (payload.op === "address") {
      setTimeout(() => { page = { ok: true, url: "https://shop.test/", loaded: false }; things = [ADDRESS]; desk.show(); }, 80);
      setTimeout(() => { page = { ...page, loaded: true }; things = [ADDRESS, thing("TextField", "Search", 500), thing("Button", "Search", 700)]; desk.show(); }, 450);
    }
    return request.call(desk, payload);
  })(desk.request);
  await session(desk, brain(() => "open shop.test\nclick \"Search\"\ntext lamps\ndone")).run({ task: "look for lamps in the shop" });
  assert.deepEqual(desk.did("move").map(({ x }) => x).filter((x) => x > 1), [540], "the field of the new page, not the address, the old page or the button beside it");
  assert.deepEqual(desk.did("text").map(({ text }) => text), ["lamps"]);
});

test("on a page that calls its search by another word, the browser's address field is not taken for it", async () => {
  for (const line of ["click \"Search\"", "click 230,150 \"Search\""]) {
    const desk = new Desk(), field = thing("TextField", "Suchen", 200);
    desk.page = async () => ({ ok: true, url: "https://shop.test/", loaded: true });
    desk.tree = async () => ({ ok: true, page: { url: "https://shop.test/", frame: { x: 0, y: 130, w: 1000, h: 470 } }, elements: [ADDRESS, { ...field, frame: { ...field.frame, y: 140 } }] });
    await session(desk, brain((_told, count) => (count === 1 ? `${line}\ntext lamps\ndone` : "done"))).run({ task: "look for lamps" });
    assert.deepEqual(desk.did("move").filter(({ x, y }) => x > 1 && y < 130), [], line);
  }
});

test("a search field beside a page is found by a part of its name", async () => {
  const desk = new Desk(), page = { url: "https://news.test/", frame: { x: 300, y: 130, w: 700, h: 470 } };
  desk.page = async () => ({ ok: true, url: page.url, loaded: true });
  desk.tree = async () => ({ ok: true, page, elements: [thing("SearchField", "Search all letters", 10)] });
  await session(desk, brain((_told, count) => (count === 1 ? "click \"Search\"\ntext lamps\ndone" : "done"))).run({ task: "look for lamps in my letters" });
  assert.deepEqual(desk.did("move").map(({ x }) => x).filter((x) => x > 1), [50]);
});

test("the pointer sets off while the words of a click are still being written", async () => {
  const desk = new Desk();
  let clicks = null;
  const model = { lanes: 1, async *stream() { yield { text: "click 300,200 \"Red " }; await until(() => desk.did("move").length); await wait(30); clicks = desk.did("click").length; yield { text: "shoes\"\ndone" }; } };
  assert.equal((await session(desk, model).run({ task: "open the red shoes" })).status, "done");
  assert.equal(desk.did("move")[0].x, 300);
  assert.equal(clicks, 0);
  assert.equal(desk.did("click").length, 1);
});

test("back on the page before the one that was opened, a name is taken at once", async () => {
  const desk = new Desk(), old = { ok: true, url: "https://old.test/", loaded: true };
  let page = old, things = [thing("Button", "Orders", 200)];
  desk.page = async () => page;
  desk.tree = async () => ({ ok: true, elements: things });
  desk.request = ((request) => async (payload) => {
    if (payload.op === "address") setTimeout(() => { page = { ...old, url: "https://shop.test/" }; things = [thing("Button", "Lamps", 500)]; desk.show(); }, 60);
    if (payload.op === "key") { page = old; things = [thing("Button", "Orders", 200)]; desk.show(); }
    return request.call(desk, payload);
  })(desk.request);
  await session(desk, brain(() => "open shop.test\nclick \"Lamps\"\nkey cmd+[\nclick \"Orders\"\ndone")).run({ task: "see the lamps, then my orders" });
  assert.deepEqual(desk.did("move").map(({ x }) => x).filter((x) => x > 1), [540, 240]);
});

test("when a field and its button share a name, the button is meant once something stands in the field", async () => {
  for (const [value, x] of [["", 540], ["lamps", 740]]) {
    const desk = new Desk();
    desk.tree = async () => ({ ok: true, elements: [thing("TextField", "Search", 500, value), thing("Button", "Search", 700)] });
    await session(desk, brain(() => "click \"Search\"\ndone")).run({ task: "search" });
    assert.deepEqual(desk.did("move").map((one) => one.x).filter((one) => one > 1), [x]);
  }
});

test("a click whose words are nowhere gives way at once to a reply that knows another place", async () => {
  const desk = new Desk();
  desk.tree = async () => ({ ok: true, elements: [thing("TextField", "Suchen", 500)] });
  const model = brain((told) => (speaking(told) && !/lamps/.test(told) ? "look" : speaking(told) ? { text: "click \"Search\"\ntext lamps\\n\nlook", ms: 60 } : { text: "click 540,115 \"Suchen\"\ntext lamps\\n\ndone found", ms: 150 }));
  const live = session(desk, model, { options: { sureMs: 20 } }), run = live.run({ task: "please look for", listening: true });
  await wait(320);
  live.hear("please look for lamps and");
  await until(() => live.acts.seeking);
  live.hear("please look for lamps and lights", { quiet: true });
  live.hear("please look for lamps", { final: true, spoken: true });
  const begun = Date.now(), result = await run;
  assert.equal(result.summary, "found");
  assert.ok(Date.now() - begun < 1200, `${Date.now() - begun} ms`);
  assert.equal(desk.did("click").length, 1);
  assert.equal(result.timing.failedCommands, 0);
});

test("while an app starts the model hears that, and what it goes on with by name is done as soon as the window is there", async () => {
  const desk = new Desk(), opened = [];
  let things = [];
  desk.tree = async () => ({ ok: true, elements: things });
  desk.onOpen = async (name) => { opened.push(name); await wait(700); things = [thing("TextField", "Search", 500)]; desk.show(); return { ok: true, app: name, cold: true }; };
  // Blindly it goes no further: nobody knows what that window looks like.
  for (const [first, questions] of [["click \"Search\"", 2], ["key cmd+f", 3]]) {
    opened.length = things.length = desk.requests.length = 0;
    const model = brain((told) => (/not to be done again: open Shop/.test(told) ? `${first}\ntext lamps\ndone typed` : /was not running/.test(told) ? "click 540,115\ntext lamps\ndone seen" : "open Shop\nlook"), { ms: 100 });
    const live = session(desk, model, { options: { sureMs: 20 } }), run = live.run({ task: "open Shop and look", listening: true });
    await until(() => opened.length === 1);
    await wait(320);
    live.hear("open Shop and look for lamps", { quiet: true });
    live.hear("open Shop and look for lamps", { final: true, spoken: true });
    const result = await run;
    assert.deepEqual(opened, ["Shop"]);
    assert.deepEqual(desk.did("text").map(({ text }) => text), ["lamps"]);
    assert.equal(desk.did("key").length, 0);
    assert.equal(result.summary, questions === 2 ? "typed" : "seen");
    assert.equal(model.told.length, questions);
  }
});

test("it says done when the page is there, also when the end was written before they stopped speaking", async () => {
  const atOnce = () => "open site.test/a\nrest\ndone there", looksFirst = (told, count) => (count === 1 ? "open site.test/a\nrest\nlook" : "done there");
  for (const [lanes, says] of [[1, atOnce], [3, atOnce], [3, looksFirst]]) {
    const desk = new Desk(), model = brain(says, { lanes }), live = session(desk, model);
    let opened = 0, loaded = 0;
    const { request } = desk;
    desk.request = async function (payload) { if (payload.op === "address") { opened = Date.now(); setTimeout(() => this.show(), 30); } return request.call(this, payload); };
    desk.page = async () => {
      if (!opened) return { ok: true, url: "https://old.test/", loaded: true, pid: 7 };
      if (Date.now() - opened < 400) return { ok: true, url: "https://site.test/a", loaded: false, pid: 7 };
      loaded ||= Date.now();
      return { ok: true, url: "https://site.test/a", loaded: true, pid: 7 };
    };
    const run = live.run({ task: "open site.test/a", listening: true });
    await until(() => opened);
    live.hear("open site.test/a", { final: true, spoken: true });
    const result = await run;
    assert.equal(result.summary, "there");
    assert.ok(loaded, "the page had come");
  }
});

test("with the key held down, all that was said is done in a pause, and what comes after goes on from there", async () => {
  const desk = new Desk(), model = brain((told) => (speaking(told) ? /cats/.test(told) ? "text cats\nrest\ndone both" : "rest" : "key cmd+n\ndone the note"), { ms: 30 });
  const live = session(desk, model), run = live.run({ task: "make a new note", listening: true });
  live.hear("make a new note", { quiet: true });
  await wait(150);
  assert.equal(desk.did("key").length, 0, "it is not sure yet that this was all");
  live.hear("make a new note", { quiet: true, rest: true });
  await until(() => desk.did("key").length === 1);
  await until(() => live.rested);
  const asked = model.told.length;
  desk.show();
  await wait(300);
  assert.equal(model.told.length, asked, "all is done: nobody has to be asked while the key is still down");
  live.hear("make a new note and write cats then");
  await until(() => desk.did("text").length === 1);
  assert.match(model.told.at(-1), /STILL SPEAKING.*Done for it already.*key cmd\+n/);
  live.hear("make a new note and write cats then", { quiet: true, rest: true });
  live.hear("Make a new note and write cats then.", { final: true, spoken: true });
  assert.equal((await run).status, "done");
  assert.equal(desk.did("key").length, 1);
  assert.equal(desk.did("text").length, 1);
});

test("letting go after all was done in a pause ends the task at once, with what it said then", async () => {
  const desk = new Desk(), model = brain((told) => (speaking(told) ? "rest" : "key cmd+n\ndone the note is there"), { ms: 30 });
  const live = session(desk, model), run = live.run({ task: "make a new note", listening: true, quiet: true, rest: true });
  await until(() => live.rested);
  const asked = model.told.length;
  live.hear("Make a new note.", { final: true, spoken: true });
  assert.equal((await run).summary, "the note is there");
  assert.equal(model.told.length, asked);
});

test("words that come while the end is being checked take the end back", async () => {
  const desk = new Desk(), model = brain((told) => (speaking(told) ? "rest" : /cats/.test(told) ? "text cats\ndone with cats" : "open Notes\ndone the note"), { ms: 30 });
  const live = session(desk, model, { options: { frameWaitMs: 200, settleMs: 5000 } }), run = live.run({ task: "open the notes", listening: true, quiet: true, rest: true });
  await until(() => desk.did("open").length === 1);
  live.hear("open the notes and write cats");
  await wait(400);
  assert.equal(live.rested, null);
  live.hear("open the notes and write cats", { final: true, spoken: true });
  assert.equal((await run).summary, "with cats");
  assert.equal(desk.did("open").length, 1);
});

test("a page that arrives while they still speak is looked at, also without a new word", async () => {
  const desk = new Desk(), model = brain((told, count) => (count === 1 ? "rest" : "click 500,300\nrest\ndone it"), { ms: 30 });
  const live = session(desk, model), run = live.run({ task: "open the first result and", listening: true });
  await until(() => model.told.length === 1);
  await wait(100);
  desk.show();
  await until(() => desk.did("click").length === 1);
  live.hear("", { final: true });
  await run;
});

test("once all is done in a pause, an answer that is still on its way does nothing more", async () => {
  const desk = new Desk(), model = brain((told, count) => (count === 1 ? { text: "key cmd+n\nwait 400\ndone the note", ms: 30 } : { text: "click 500,300\ndone it", ms: 700 }));
  const live = session(desk, model), run = live.run({ task: "make a new note", listening: true, quiet: true, rest: true });
  await until(() => model.told.length === 1);
  await wait(100);
  desk.show();
  await until(() => model.told.length === 2);
  await until(() => live.rested);
  await wait(800);
  assert.equal(desk.did("click").length, 0);
  live.hear("make a new note", { final: true, spoken: true });
  assert.equal((await run).summary, "the note");
});

test("with the key held down, a yes said to the card counts in the next pause, and not before", async () => {
  const desk = new Desk(), model = brain(() => "key cmd+n\ndone", { ms: 30 }), decided = [];
  desk.decide = (yes) => decided.push(yes);
  const live = session(desk, model), run = live.run({ task: "send it to Bob", listening: true, quiet: true, rest: true });
  await until(() => live.rested);
  live.approving = true;
  live.hear("Send it to Bob, yes");
  assert.deepEqual(decided, [], "it may become yesterday");
  live.hear("Send it to Bob, yes.", { quiet: true, rest: true });
  assert.deepEqual(decided, [true]);
  live.hear("Send it to Bob, yes. No, don't.", { final: true, spoken: true });
  assert.deepEqual(decided, [true, false]);
  live.approving = false;
  live.stop();
  await run;
});
