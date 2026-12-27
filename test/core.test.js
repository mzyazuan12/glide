"use strict";

// What Glide is for: long tasks in one lasting conversation, questions in the middle of
// the work, work while somebody still speaks, nothing done twice, and a way back.

const assert = require("node:assert/strict");
const { EventEmitter } = require("node:events");
const test = require("node:test");
const { createLiveHost } = require("../src/host");
const { LiveControlSession } = require("../src/loop");
const { LiveDesk } = require("../src/desk");
const { cutOut } = require("../src/part");
const { Talk } = require("../src/talk");
const { LiveTasks } = require("../src/tasks");

const wait = (ms) => new Promise((resolve) => setTimeout(resolve, ms));
const until = async (check, ms = 3000) => { for (const end = Date.now() + ms; !check(); await wait(5)) if (Date.now() > end) throw new Error("It did not happen in time."); };

class Desk extends EventEmitter {
  constructor(options = {}) {
    super();
    Object.assign(this, { options, requests: [], clock: 0, picture: { w: 1000, h: 600 }, closed: false, board: { count: 1, text: "old" }, app: "Finder", browser: "Google Chrome", moves: true });
    this.frame = { seq: 1, t: 0, path: __filename, cursor: { x: 1, y: 1 }, change: 0.5, receivedAt: Date.now() };
    Desk.last = this;
  }
  start() { return Promise.resolve({ picture: this.picture }); }
  arm() {} cancel() {} stop() {} linger() {}
  latestFrame() { return this.frame; }
  changedBetween(from, to) { return to > from ? { x: 1, y: 1, w: 90, h: 90 } : null; }
  async waitForFrame() { if (this.moves) this.frame = { ...this.frame, seq: this.frame.seq + 1, t: ++this.clock, receivedAt: Date.now() }; return this.frame; }
  async request(payload) {
    this.requests.push(payload);
    if (payload.op === "app" && payload.do === "browser") return { ok: true, app: this.browser };
    if (payload.op === "menu") return { ok: true, app: this.app, items: [{ u: -1, t: "File" }, { u: 0, t: "New Tab", c: "T", m: 0 }] };
    return (await this.onRequest?.(payload)) || { ok: true, t: ++this.clock };
  }
  async front() { return { ok: true, app: this.app, pid: 1 }; }
  async focus() { return { ok: true, app: this.app, window: "w", focused: { role: "AXTextField", frame: { x: 0, y: 0, w: 10, h: 10 } } }; }
  async clipboard() { return { ok: true, count: this.board.count, text: this.board.text, length: this.board.text.length, types: ["text"] }; }
  async openApp(name) { this.requests.push({ op: "open", name }); return this.onOpen?.(name) || { ok: true, app: name }; }
  async paste(text) { this.requests.push({ op: "paste", text }); return { ok: true, t: ++this.clock }; }
  // The card, as the helper shows it: it waits for a yes or a no, and what comes of nobody answering depends on what it is.
  review(card) {
    this.requests.push({ op: "review", ...card });
    return new Promise((done) => {
      this.decide = async (yes) => done(yes ? { ok: true, result: "continue" } : { ok: false, code: "review_cancelled" });
      setTimeout(done, card.ms, card.approve ? { ok: false, code: "not_approved" } : { ok: true, result: "elapsed" });
    });
  }
  toPoint(x, y) { return { x, y }; } toPicture(point) { return point; } pointsPerPixel() { return 1; }
  did(...ops) { return this.requests.filter(({ op }) => ops.includes(op)); }
}

// replies: strings, or functions (what it was told, signal) -> async iterable of text.
function brain(replies) {
  const calls = [], told = [];
  return { calls, told, async *stream({ messages, signal }) {
    calls.push(messages);
    told.push(messages.at(-1).content.filter((part) => part.type === "text").map((part) => part.text).join("\n"));
    const reply = replies[Math.min(calls.length, replies.length) - 1];
    if (typeof reply === "function") { yield* reply(told.at(-1), signal); return; }
    for (const line of reply.split("\n")) { if (signal?.aborted) return; await wait(1); yield { text: `${line}\n` }; }
  } };
}
const session = (desk, model, { options = {}, ...rest } = {}) => new LiveControlSession({ desk, model, options: { maxSeconds: 10, resumeAfterMs: 20, commandMs: 100, ...options }, ...rest });
const pictures = (message) => message.content.filter((part) => part.type === "image_url").length;

test("a question that comes while the last commands of a task run still gets its answer", async () => {
  const desk = new Desk(), events = [];
  let live;
  desk.onRequest = async ({ op }) => { if (op === "click") live.steer("How many are left?"); return null; };
  const model = brain(["click 1,1\ndone All sorted.", "say Three are left.\ndone All sorted."]);
  live = session(desk, model, { onEvent: (event) => events.push(event) });
  assert.equal((await live.run({ task: "sort the mails" })).summary, "All sorted.");
  assert.ok(events.some(({ type, text }) => type === "say" && text === "Three are left."));
  // Also in the moment in which Glide looks whether the last commands worked.
  const late = new Desk(), again = brain(["click 1,1\ndone All sorted.", "say Three are left.\ndone All sorted."]), { waitForFrame } = late;
  let said = false;
  late.waitForFrame = function (...args) { if (late.did("click").length && !said) { said = true; live.steer("How many are left?"); } return waitForFrame.apply(late, args); };
  live = session(late, again);
  await live.run({ task: "sort the mails" });
  assert.equal(again.calls.length, 2);
  assert.match(again.told[1], /How many are left\?/);
});

test("a pause in the middle of a sentence: the same step is not done over and over", async () => {
  const desk = new Desk(), model = brain(["click 1,1"]), live = session(desk, model);
  const run = live.run({ task: "press it and then maybe", listening: true });
  await wait(250);
  assert.ok(desk.did("click").length <= 2, `${desk.did("click").length} clicks`);
  live.stop();
  await run;
});

test("a thought that begins like a command is not carried out, a short command with a capital is", async () => {
  const thought = new Desk();
  await session(thought, brain([async function* () { for (const piece of "Type the note text, then switch back to the mail tab.\n\ntext buy oat milk\n".match(/.{1,6}|\n/g)) { await wait(1); yield { text: piece }; } }, "done"])).run({ task: "write it down" });
  assert.equal(thought.did("text").map(({ text }) => text).join(""), "buy oat milk");
  const again = new Desk(), model = brain(["Open Notes again to check whether the note was written.\nkey cmd+n", "done"]);
  await session(again, model).run({ task: "look" });
  assert.equal(again.did("open").length, 0);
  assert.equal(again.did("key").length, 1);
  assert.doesNotMatch(model.told[1], /failed/);
  const command = new Desk();
  await session(command, brain(["Open Notes\nText Hello Sam.", "Done I wrote it."])).run({ task: "greet Sam" });
  assert.equal(command.did("open").length, 1);
  assert.equal(command.did("text")[0].text, "Hello Sam.");
});

test("words before the first command are a thought: the commands run, and nothing is asked again", async () => {
  const desk = new Desk(), model = brain(["The mail is open, so I copy the code.\n\nclick 1,1\ndone copied"]);
  assert.equal((await session(desk, model).run({ task: "copy the code" })).summary, "copied");
  assert.equal(desk.did("click").length, 1);
  assert.equal(model.calls.length, 1);
});

test("an answer that begins with the word rest is an answer", async () => {
  const said = "Rest is the most important thing.";
  const result = await session(new Desk(), brain([said, said])).run({ task: "how do I get over a cold" });
  assert.equal(result.summary, said);
});

test("a question in the middle of the work is answered, and the work goes on", async () => {
  const desk = new Desk(), events = [];
  let live;
  const model = brain([
    async function* (_told, signal) { yield { text: "click 1,1\n" }; await until(() => desk.did("click").length === 1); live.steer("What are you doing?"); while (!signal.aborted) await wait(2); },
    "done I am copying the second email.",
    "click 2,2\ndone copied and pasted",
  ]);
  live = session(desk, model, { onEvent: (event) => events.push(event) });
  const result = await live.run({ task: "copy the second email" });
  assert.equal(result.status, "done");
  assert.equal(result.summary, "copied and pasted", "the answer to the question did not end the task");
  assert.equal(desk.did("click").length, 2);
  assert.deepEqual(events.filter(({ type }) => type === "say"), [{ type: "say", text: "I am copying the second email.", answer: true }]);
  assert.match(model.told[1], /The user just said: "What are you doing\?"/);
  assert.match(model.told[2], /The task goes on: "copy the second email"/);
});

test("an answer and the next step fit in one reply, and what is being typed is finished first", async () => {
  const desk = new Desk(), events = [];
  let live;
  desk.onRequest = async ({ op }) => { if (op === "text") { live.steer("How long will it take?"); await wait(20); } };
  const model = brain(["text a whole line\nclick 9,9", "say Two more steps.\nclick 3,3", "done all of it"]);
  live = session(desk, model, { onEvent: (event) => events.push(event) });
  const result = await live.run({ task: "write it" });
  assert.equal(result.summary, "all of it");
  assert.deepEqual(desk.did("text").map(({ text }) => text), ["a whole line"]);
  assert.equal(desk.did("click").length, 1, "what followed the question in the old reply was dropped");
  assert.match(model.told[1], /1 of 2 commands ran/);
  assert.equal(events.find(({ type }) => type === "say").answer, true);
});

test("the same page is not opened a second time while it loads", async () => {
  const desk = new Desk();
  const model = brain(["open youtube.com", "open https://www.youtube.com/", "done open"]);
  const result = await session(desk, model).run({ task: "open YouTube" });
  assert.equal(result.status, "done");
  assert.equal(desk.did("address").length, 1);
  assert.match(model.told[2], /you opened youtube\.com .* ago/);
});

test("two of the same are opened when they are written together, or insisted on", async () => {
  const together = new Desk();
  await session(together, brain(["open a.com\nopen a.com\ndone"])).run({ task: "open it twice" });
  assert.equal(together.did("address").length, 2);
  const again = new Desk();
  await session(again, brain(["open a.com", "open a.com", "open a.com", "done"])).run({ task: "once more" });
  assert.equal(again.did("address").length, 2);
});

test("an address after cmd+t goes into that tab, not into a second one", async () => {
  const desk = new Desk();
  desk.app = "Google Chrome";
  await session(desk, brain(["key cmd+t\nopen youtube.com\ndone"])).run({ task: "open YouTube in a new tab" });
  assert.equal(desk.did("address").length, 0);
  assert.deepEqual(desk.did("text").map(({ text }) => text.trim().replace(/^https:\/\//, "")), ["youtube.com"]);
  const other = new Desk(); // a Finder tab takes no address
  await session(other, brain(["key cmd+t\nopen youtube.com\ndone"])).run({ task: "t" });
  assert.equal(other.did("address").length, 1);
});

test("an app that was not running has a window of its own: what was written blindly is dropped", async () => {
  const desk = new Desk();
  desk.onOpen = (name) => ({ ok: true, app: name, cold: true });
  const model = brain(["open Safari\nkey cmd+t\ntext hello", "done"]);
  await session(desk, model).run({ task: "open a tab in Safari" });
  assert.equal(desk.did("key", "text").length, 0);
  assert.match(model.told[1], /Safari was not running and starts with a window of its own/);
});

test("an app that is slow to come is waited for: the window in front is still another one's", async () => {
  const desk = new Desk(), begun = Date.now(), front = () => (Date.now() - begun < 300 ? { ok: true, pid: 1, window: "Old" } : { ok: true, pid: 2, window: "Notes" });
  let typedInto = 0;
  desk.onOpen = (name) => ({ ok: true, app: name, pid: 2, front: false });
  desk.focus = async () => front();
  desk.onRequest = async ({ op }) => { if (op === "text") typedInto = front().pid; return { ok: true, t: 1 }; };
  await session(desk, brain(["open Notes\ntext milk\ndone"])).run({ task: "write milk into Notes" });
  assert.equal(typedInto, 2);
});

test("what is finished in a sentence is done while the sentence goes on", async () => {
  const desk = new Desk(), tasks = new LiveTasks();
  const model = brain([
    (told) => (async function* () { yield { text: /and then go to/.test(told) ? "open youtube.com\n" : "look\n" }; })(),
    "look",
    "text neural networks\ndone there",
  ]);
  const live = session(desk, model, { tasks });
  const run = live.run({ task: "open", listening: true });
  await wait(40);
  assert.equal(model.calls.length, 0, "one word is no order yet");
  live.hear("open YouTube and then go to");
  await until(() => desk.did("address").length === 1);
  await until(() => model.calls.length === 2);
  assert.match(model.told[0], /STILL SPEAKING\. Their words so far: "open YouTube and then go to"/);
  live.hear("open YouTube and then go to neural networks", { final: true, spoken: true });
  const result = await run;
  assert.equal(result.summary, "there");
  assert.equal(desk.did("address").length, 1, "opened once");
  assert.match(model.told[2], /The user has finished speaking: "open YouTube and then go to neural networks".*What you did for it already stays done/);
  assert.equal(tasks.get(result.taskId).request, "open YouTube and then go to neural networks");
});

test("the next question goes off as soon as the screen has reacted, not after the longest wait", async () => {
  // As the real helper: a picture comes when something changed, and then none for a while.
  const desk = Object.assign(new Desk(), { frameWaiters: new Set(), waitForFrame: LiveDesk.prototype.waitForFrame });
  const begun = Date.now(), at = () => (Date.now() - begun) / 1000;
  const show = (seq) => { desk.frame = { ...desk.frame, seq, t: at(), receivedAt: Date.now() }; for (const waiter of [...desk.frameWaiters]) waiter(desk.frame); };
  show(1);
  let clicked = 0, asked = 0;
  const awake = setInterval(() => {}, 1000); // the wait for a picture keeps no program open
  desk.onRequest = async ({ op }) => { if (op !== "click") return { ok: true, t: at() }; clicked = Date.now(); setTimeout(show, 30, 2); return { ok: true, t: at() }; };
  const model = brain(["click 5,5\nlook", (async function* () { asked = Date.now(); yield { text: "done opened\n" }; })]);
  const result = await session(desk, model).run({ task: "open it" });
  clearInterval(awake);
  assert.equal(result.summary, "opened");
  assert.ok(asked - clicked < 400, `${asked - clicked} ms after the click`);
});

test("a page that still loads is waited for, and the model is asked once it is there", async () => {
  // What a browser says about itself, one answer after the other; the last one stays.
  const none = { ok: false, code: "no_page", pid: 7 }, at = (url, loaded = true) => ({ ok: true, url, loaded, pid: 7 });
  const run = async (says, { reply = "open site.test/a\nlook", options = {}, before = at("https://old.test/") } = {}) => {
    const desk = new Desk(), left = [...says];
    let asked = 0, acted = false;
    const { request } = desk;
    desk.request = async function (payload) { if (["address", "click"].includes(payload.op)) acted = true; return request.call(this, payload); };
    desk.page = async () => { if (!acted) return before; asked += 1; return left.length > 1 ? left.shift() : left[0]; };
    const model = brain([reply, () => (async function* () { done = left.length; yield { text: "done there\n" }; })()]);
    let done = -1;
    const begun = Date.now();
    await session(desk, model, { options }).run({ task: "open it" });
    return { left: done, asked, ms: Date.now() - begun };
  };
  // The old page, then none, then one that loads, then the new one.
  assert.equal((await run([at("https://old.test/"), none, at("https://site.test/a", false), at("https://site.test/a")])).left, 1);
  // A new window: until the first word of its page has come, it has one without an address.
  assert.equal((await run([at("", false), at("", false), at("https://site.test/a", false), at("https://site.test/a")])).left, 1);
  // The same address once more: it has been away in between.
  assert.equal((await run([at("https://old.test/"), none, at("https://old.test/")])).left, 1);
  // A link that is clicked; and a click that leads nowhere costs one look.
  assert.equal((await run([none, at("https://site.test/b", false), at("https://site.test/b")], { reply: "click 5,5\nlook" })).left, 1);
  assert.equal((await run([at("https://old.test/")], { reply: "click 5,5\nlook" })).asked, 2, "after the click, and with the picture for the next question");
  // Another app came to the front, and a page that never ends: nobody waits for long.
  assert.ok((await run([{ ...none, pid: 8 }], { reply: "click 5,5\nlook" })).ms < 400);
  assert.ok((await run([at("https://site.test/a", false)], { options: { loadMs: 200 } })).ms < 900);
  // An app without pages, and a helper that knows nothing of them.
  assert.ok((await run([none], { reply: "click 5,5\nlook", before: none })).ms < 400);
  assert.ok((await run([{ ok: false, code: "unknown_op" }], { before: { ok: false, code: "unknown_op" } })).ms < 400);
  // The very page that is in front, back again before anybody could see it gone.
  const same = await run([at("https://www.site.test/a/")], { before: at("https://www.site.test/a/") });
  assert.ok(same.ms > 400 && same.ms < 1200, `${same.ms} ms`);
});

test("a page that never finishes loading is waited for once, not before every question", async () => {
  for (const url of ["https://site.test/a", ""]) {
    const desk = new Desk(), model = brain(["open site.test/a", "click 5,5", "click 6,6", "click 7,7", "done there"]), begun = Date.now();
    desk.page = async () => ({ ok: true, url, loaded: false, pid: 7 });
    await session(desk, model, { options: { loadMs: 400 } }).run({ task: "open it" });
    assert.ok(Date.now() - begun < 1100, `${Date.now() - begun} ms`);
  }
});

test("a command whose answer got lost may have been carried out: it is not simply done again", async () => {
  for (const code of ["timeout", "helper_exited"]) {
    const desk = new Desk(), model = brain(["key cmd+w\nkey cmd+w", "key cmd+w", "done closed"]);
    desk.onRequest = async ({ op }) => (op === "key" ? { ok: false, code, error: "key did not finish in time." } : null);
    assert.equal((await session(desk, model).run({ task: "close this tab" })).summary, "closed");
    assert.equal(desk.did("key").length, 1, "the screen has changed since: it did go through");
    assert.match(model.told[1], /nobody knows whether it went through/);
    assert.match(model.told[2], /has changed since/);
  }
  // The screen shows that nothing came of it, or the model insists: then it goes.
  for (const still of [true, false]) {
    const desk = new Desk(), model = brain(["key cmd+w", ...(still ? [] : ["key cmd+w"]), "key cmd+w", "done closed"]);
    if (still) desk.changedBetween = () => null;
    desk.onRequest = async ({ op }) => (op === "key" && desk.did("key").length === 1 ? { ok: false, code: "timeout", error: "late" } : null);
    await session(desk, model).run({ task: "close this tab" });
    assert.equal(desk.did("key").length, 2);
  }
  // What only looks can be asked again at once.
  const desk = new Desk(), model = brain(["run ls", "done"]);
  desk.onRequest = async ({ op }) => (op === "sleep" ? { ok: false, code: "timeout", error: "late" } : null);
  await session(desk, model, { options: { terminal: "off" } }).run({ task: "look" });
  assert.doesNotMatch(model.told[1], /nobody knows/);
});

// A window with a field to search in and a list under it.
const searching = () => {
  const desk = new Desk(), box = { x: 100, y: 20, w: 300, h: 30 }, shop = { list: ["old lamp", "red lamp"], typed: "" };
  desk.focus = async () => ({ ok: true, app: "Shop", window: "w", focused: { role: "AXTextField", frame: box } });
  desk.tree = async () => ({ ok: true, app: "Shop", elements: [{ role: "TextField", label: "Search", value: shop.typed, frame: box }, ...shop.list.map((label, index) => ({ role: "Link", label, frame: { x: 100, y: 100 + index * 40, w: 200, h: 20 } }))] });
  let spots = [];
  desk.show = (spot) => { spots.push({ seq: desk.frame.seq + 1, spot }); desk.frame = { ...desk.frame, seq: desk.frame.seq + 1, t: ++desk.clock, receivedAt: Date.now() }; };
  desk.changedBetween = (from, to) => spots.filter(({ seq }) => seq > from && seq <= to).reduce((all, { spot }) => (all ? { x: Math.min(all.x, spot.x), y: Math.min(all.y, spot.y), w: Math.max(all.x + all.w, spot.x + spot.w) - Math.min(all.x, spot.x), h: Math.max(all.y + all.h, spot.y + spot.h) - Math.min(all.y, spot.y) } : spot), null);
  desk.moves = false;
  return Object.assign(desk, { box, shop });
};

test("words that Glide has typed into a search are no sign that something was found", async () => {
  const desk = searching(), model = brain(["text blue lamp\\n\nwait \"blue lamp\" 3000\nclick \"blue lamp\"\ndone opened"]);
  desk.onRequest = async ({ op, text }) => {
    if (op !== "text") return null;
    desk.shop.typed = text.trim();
    desk.show(desk.box);
    setTimeout(() => { desk.shop.list = ["big blue lamp"]; desk.show({ x: 100, y: 100, w: 200, h: 60 }); }, 500);
    return null;
  };
  await session(desk, model).run({ task: "open the blue lamp" });
  assert.deepEqual(desk.did("move").slice(0, 1).map(({ y }) => y), [110], "the first of the new list, not the field");
});

test("after a search the model gets the picture with the new list, or is told that it may still be the old one", async () => {
  const run = async (after) => {
    const desk = searching(), model = brain(["text blue lamp\nkey enter\nlook", "done"]);
    let listed = false;
    desk.onRequest = async ({ op }) => {
      if (op === "text") desk.show(desk.box);
      if (op !== "key") return null;
      setTimeout(() => desk.show({ ...desk.box, x: 90, w: 330 }), 20); // the field itself lights up
      if (after) setTimeout(() => { listed = true; desk.show({ x: 100, y: 100, w: 200, h: 60 }); }, after);
      return null;
    };
    let seen = null;
    const { stream } = model;
    model.stream = async function* (args) { if (model.calls.length === 1) seen = listed; yield* stream.call(model, args); };
    await session(desk, model).run({ task: "find the blue lamp" });
    return { seen, told: model.told[1] };
  };
  const found = await run(600);
  assert.equal(found.seen, true);
  assert.doesNotMatch(found.told, /from before/);
  assert.match((await run(0)).told, /still be from before/);
});

test("a Return that ends a name or a cell is no search: nobody waits for a list", async () => {
  for (const after of [{ role: "AXOutline", frame: { x: 90, y: 10, w: 320, h: 400 } }, { role: "AXTextField", frame: { x: 100, y: 50, w: 300, h: 30 } }]) {
    const desk = searching(), model = brain(["text blue lamp\nkey enter\nlook", "done"]), { focus } = desk;
    let ended = 0, asked = 0;
    desk.focus = async () => (ended ? { ok: true, app: "Shop", focused: after } : focus());
    desk.onRequest = async ({ op }) => { if (op === "key") { ended = Date.now(); desk.show(desk.box); } return null; };
    const { stream } = model;
    model.stream = async function* (args) { if (model.calls.length === 1) asked = Date.now(); yield* stream.call(model, args); };
    await session(desk, model).run({ task: "call it blue lamp" });
    assert.ok(asked - ended < 500, `${asked - ended} ms`);
    assert.doesNotMatch(model.told[1], /from before/);
  }
});

test("a Return in another field than the one that was typed into last sends off nothing", async () => {
  const desk = searching(), model = brain(["text blue lamp\nclick 120,300\nkey enter\nclick 120,150", "done"]), { focus } = desk;
  desk.focus = async () => (desk.did("click").length ? { ok: true, app: "Shop", focused: { role: "AXTextArea", frame: { x: 100, y: 200, w: 300, h: 300 } } } : focus());
  await session(desk, model).run({ task: "write it" });
  assert.equal(desk.did("click").length, 2);
});

test("a field is clicked by its name, also when Glide has typed that word before", async () => {
  const desk = searching(), model = brain(["text search the shop\nclick \"Search\"\ndone"]);
  desk.onRequest = async ({ op, text }) => { if (op === "text") desk.shop.typed = text; return null; };
  await session(desk, model).run({ task: "search" });
  assert.deepEqual(desk.did("move").slice(0, 1).map(({ y }) => y), [35]);
});

test("a place from the old picture is not clicked once a search or an address has replaced what was there", async () => {
  for (const [lead, says] of [["open site.test/a", /place is from before/], ["text blue lamp\nkey enter", /place is from before/]]) {
    const desk = searching(), model = brain([`${lead}\nclick 120,110\nclick 120,150`, "done"]);
    await session(desk, model).run({ task: "open the second one" });
    assert.equal(desk.did("click").length, 0, lead);
    assert.match(model.told[1], says);
  }
  // With its words it is looked for on the new one.
  const desk = searching(), model = brain(["open site.test/a\nclick 120,500 \"red lamp\"\ndone"]);
  await session(desk, model).run({ task: "open the red lamp" });
  assert.deepEqual(desk.did("move").slice(0, 1).map(({ y }) => y), [150]);
});

test("while somebody speaks no page is waited for", async () => {
  const desk = new Desk(), model = brain(["open site.test/a", "look", "done"]), live = session(desk, model, { options: { loadMs: 5000 } });
  desk.page = async () => ({ ok: false, code: "no_page", pid: 7 });
  const run = live.run({ task: "open the site and then", listening: true });
  await until(() => desk.did("address").length === 1 && model.calls.length >= 2, 1000);
  live.stop("stopped");
  await run;
});

test("a look at a screen that stands still waits for something to happen, not for nothing", async () => {
  const desk = new Desk(), model = brain(["look", "done seen"]), live = session(desk, model);
  desk.moves = false;
  const begun = Date.now();
  setTimeout(() => { desk.moves = true; void desk.waitForFrame(); }, 250);
  await live.run({ task: "wait for the parcel" });
  const ms = Date.now() - begun;
  assert.ok(ms > 200 && ms < 650, `${ms} ms`);
});

test("the result of a slow command ends that wait too", async () => {
  const desk = new Desk(), model = brain(["look", "look", "done seen"]), live = session(desk, model);
  desk.moves = false;
  let came = 0, asked = 0;
  const { stream } = model;
  model.stream = async function* (args) {
    if (model.calls.length === 1)setTimeout(() => { came = Date.now(); live.answer("run make: It worked."); }, 100);
    if (came && !asked) asked = Date.now();
    yield* stream.call(model, args);
  };
  await live.run({ task: "make it" });
  assert.ok(came && asked - came < 1000, `${asked - came} ms`);
});

test("a pause that may be the end is used: the reply is written meanwhile and runs when the words are sure", async () => {
  const desk = new Desk(), model = brain(["click 7,7\ntext hello\ndone pressed"]);
  const live = session(desk, model);
  const run = live.run({ task: "press the button and write", listening: true });
  live.hear("press the button and write hello", { quiet: true });
  await until(() => model.calls.length === 1);
  await wait(60);
  assert.equal(desk.did("click").length + desk.did("text").length, 0, "nothing runs before the sentence is closed");
  assert.match(model.told[0], /"press the button and write hello"/);
  assert.doesNotMatch(model.told[0], /STILL SPEAKING/);
  live.hear("Press the button and write hello.", { final: true, spoken: true });
  const result = await run;
  assert.equal(result.summary, "pressed");
  assert.equal(model.calls.length, 1, "asked once");
  assert.equal(desk.did("click").length, 1);
});

test("somebody who goes on after a pause: nothing of what was written meanwhile runs", async () => {
  const desk = new Desk(), model = brain(["click 7,7\ndone", "look", "click 9,9\ndone right"]);
  const live = session(desk, model);
  const run = live.run({ task: "press the button", listening: true });
  live.hear("press the button", { quiet: true });
  await until(() => model.calls.length === 1);
  await wait(30);
  live.hear("press the button over there on the right");
  await until(() => model.calls.length === 2);
  assert.match(model.told[1], /STILL SPEAKING/);
  live.hear("press the button over there on the right", { quiet: true });
  live.hear("press the button over there on the right", { final: true, spoken: true });
  assert.equal((await run).summary, "right");
  assert.deepEqual(desk.did("click").map(({ x }) => x).length, 1, "the first button was left alone");
});

test("while somebody speaks it says nothing, and a reply that was cut off empty is not held against it", async () => {
  const desk = new Desk(), events = [];
  const model = brain(["say Still listening.\nlook", (async function* (_told, signal) { while (!signal.aborted) await wait(5); }), "done opened"]);
  const live = session(desk, model, { onEvent: (event) => events.push(event) });
  const run = live.run({ task: "open the letter from my", listening: true });
  await until(() => model.calls.length === 1);
  await wait(20);
  live.hear("open the letter from my sister and then");
  await until(() => model.calls.length === 2);
  live.hear("open the letter from my sister and then print it", { final: true, spoken: true });
  assert.equal((await run).status, "done");
  assert.ok(!events.some(({ type }) => type === "say"));
  assert.doesNotMatch(model.told[2], /words only|0 commands/);
});

test("final words that differ from those of the pause count", async () => {
  const desk = new Desk(), model = brain(["click 7,7\ndone wrong", "click 9,9\ndone right"]);
  const live = session(desk, model);
  const run = live.run({ task: "open the first letter", listening: true });
  live.hear("open the first letter", { quiet: true });
  await until(() => model.calls.length === 1);
  await wait(30);
  live.hear("open the third letter", { final: true, spoken: true });
  assert.equal((await run).summary, "right");
  assert.match(model.told[1], /"open the third letter"/);
  assert.equal(desk.did("click").length, 1);
});

test("a reply written in a pause does not keep a stopped task alive", async () => {
  const desk = new Desk(), model = brain(["click 7,7\ndone"]);
  const live = session(desk, model);
  const run = live.run({ task: "press the button", listening: true });
  live.hear("press the button", { quiet: true });
  await until(() => model.calls.length === 1);
  await wait(30);
  live.stop("stopped");
  assert.equal((await run).status, "stopped");
  assert.equal(desk.did("click").length, 0);
});

test("new words do not stop the reply that acts on the old ones", async () => {
  const desk = new Desk();
  let live;
  const model = brain([async function* () { yield { text: "click 1,1\n" }; live.hear("close this one here and then open the other one"); await wait(20); yield { text: "click 2,2\n" }; }, "look", "done"]);
  live = session(desk, model);
  const run = live.run({ task: "close this one here and then", listening: true });
  await until(() => desk.did("click").length === 2);
  live.hear("close this one here and then open the other one please", { final: true });
  assert.equal((await run).status, "done");
});

test("nothing is searched for with a word that may go on", async () => {
  for (const [reply, sent] of [
    ["open youtube.com/results?search_query=neural", (desk) => desk.did("address").length],
    ["open youtube.com/results?search_query=Open%20neural", (desk) => desk.did("address").length],
    ["text neural\\n", (desk) => desk.did("text").length],
    ["text neural\nkey enter", (desk) => desk.did("key").length],
  ]) {
    const whole = reply.replace("neural", reply.startsWith("open") ? "neural+network+basics" : "neural network basics");
    const says = async function* (told) { for (const line of (/finished speaking: /.test(told) ? "done there" : /neural network basics/.test(told) ? sent(desk) ? "look" : whole : reply).split("\n")) yield { text: `${line}\n` }; };
    const desk = new Desk(), model = brain([says]);
    const live = session(desk, model), run = live.run({ task: "open YouTube and search for neural", listening: true });
    await until(() => model.calls.length === 1);
    await wait(60);
    assert.equal(sent(desk), 0, reply);
    // More may still belong to it: "basics for beginners".
    live.hear("open YouTube and search for neural network basics");
    await until(() => model.calls.length === 2);
    await wait(60);
    assert.equal(sent(desk), 0, reply);
    assert.match(model.told[1], /waits until the user has finished speaking/, reply);
    // After another word the model knows, and nobody waits any longer.
    live.hear("open YouTube and search for neural network basics and open the");
    await until(() => sent(desk) === 1);
    assert.equal(model.calls.length, 3, reply);
    live.hear("open YouTube and search for neural network basics and open the first one", { final: true });
    await run;
  }
});

test("a word that was heard wrongly at first: what was written for it is not done", async () => {
  // Recognisers guess, and take guesses back: "the third" is "the first" a moment later.
  const says = async function* (told) { await wait(10); yield { text: /finished speaking: |New task: /.test(told) ? "click 9,1\ndone opened\n" : /open the third/.test(told) ? "click 9,3\n" : "look\n" }; };
  for (const guesses of [["open the first"], ["open the third name", "open the first"], ["open their", "open the first"]]) {
    const desk = new Desk(), model = brain([says]), live = session(desk, model);
    const run = live.run({ task: "go to my mail and open the third", listening: true });
    await until(() => model.calls.length === 1);
    for (const guess of guesses) live.hear(`go to my mail and ${guess}`);
    await wait(60);
    assert.deepEqual(desk.did("move").map(({ y }) => y), [], guesses.join());
    live.hear("go to my mail and open the first video", { final: true, spoken: true });
    assert.equal((await run).summary, "opened");
    assert.deepEqual(desk.did("move").map(({ y }) => y).slice(0, 1), [1], guesses.join());
    assert.equal(desk.did("click").length, 1, guesses.join());
  }
});

test("a click waits for the next word, or until the last one has stood for a moment, and goes without another question", async () => {
  for (const next of ["Go to my mail, and open the third mail", ""]) {
    const desk = new Desk(), model = brain(["click 9,3", "look", "done"]), live = session(desk, model, { options: { sureMs: next ? 60000 : 150 } });
    const run = live.run({ task: "go to my mail and open the third", listening: true });
    await until(() => model.calls.length === 1);
    await wait(60);
    assert.equal(desk.did("click").length, 0, "nobody knows yet whether that was the word");
    if (next) live.hear(next);
    await until(() => desk.did("click").length === 1);
    live.hear("go to my mail and open the third mail", { final: true, spoken: true });
    await run;
    assert.equal(desk.did("click").length, 1);
  }
});

test("what waits for the end of the sentence is done at its end, without asking again", async () => {
  for (const [reply, op] of [["open site.test/find?q=neural+networks\nlook", "address"], ["text neural networks\\n\nlook", "text"], ["click 9,3\nlook", "click"]]) {
    const desk = new Desk(), model = brain([reply, "done found"]), live = session(desk, model);
    const run = live.run({ task: "search for neural networks", listening: true });
    await until(() => model.calls.length === 1);
    await wait(40);
    assert.equal(desk.did(op).length, 0, reply);
    live.hear("search for neural networks", { quiet: true });
    await wait(20);
    assert.equal(desk.did(op).length, 0, "a pause may be one in the middle");
    live.hear("Search for neural networks.", { final: true, spoken: true });
    assert.equal((await run).summary, "found");
    assert.equal(desk.did(op).length, 1, reply);
    assert.equal(model.calls.length, 2, "the second question is only whether anything is left");
    assert.match(model.told[1], /1 command in/, reply);
  }
});

test("half a search is not sent when the rest of it is the end of the sentence", async () => {
  const desk = new Desk(), model = brain(["open site.test/find?q=neural\nlook", "open site.test/find?q=neural+networks\ndone found"]), live = session(desk, model);
  const run = live.run({ task: "search for neural", listening: true });
  await until(() => model.calls.length === 1);
  live.hear("search for neural networks", { final: true, spoken: true });
  await run;
  assert.deepEqual(desk.did("address").map(({ url }) => url), ["https://site.test/find?q=neural+networks"]);
});

test("what was done for words that were heard wrongly is told, so that it can be put right", async () => {
  const desk = new Desk(), model = brain(["open Numbers", "look", "open Notes\ndone"]), live = session(desk, model);
  const run = live.run({ task: "please open Numbers and", listening: true });
  await until(() => desk.did("open").length === 1 && model.calls.length >= 1);
  live.hear("please open Notes and write");
  live.hear("please open Notes and write", { final: true, spoken: true });
  await run;
  assert.ok(model.told.some((told) => /heard wrongly[^\n]*"please open Numbers and"/.test(told)));
});

test("the words it was told count, also those that came while the picture was on its way", async () => {
  const desk = new Desk(), front = desk.front.bind(desk);
  let live, late = false;
  desk.front = async () => { if (!late) { late = true; live.hear("open YouTube and search for neural"); } return front(); };
  const model = brain(["open youtube.com/results?search_query=neural", "done"]);
  live = session(desk, model);
  const run = live.run({ task: "open YouTube and search", listening: true });
  await until(() => model.calls.length >= 1);
  await wait(60);
  assert.match(model.told[0], /search for neural"/);
  assert.equal(desk.did("address").length, 0);
  live.hear("open YouTube and search for neural networks", { final: true });
  await run;
});

test("what was left out as talk in the room is no permission for a risky click", async () => {
  const desk = new Desk();
  desk.axAt = async () => ({ ok: true, element: { role: "AXButton", title: "Send", frame: { x: 0, y: 0, w: 60, h: 20 }, appName: "Mail" } });
  let live;
  desk.onRequest = async ({ op }) => { if (op === "text") live.steer("oh just send it", { spoken: true, overheard: "room" }); };
  const model = brain(["text Dear Sam", "ignore\nclick 5,5", "done"]);
  live = session(desk, model, { options: { permission: "auto", approveMs: 20 } });
  await live.run({ task: "write to Sam" });
  assert.match(model.told[1], /Heard just now: "oh just send it"/);
  assert.deepEqual(desk.did("review").map(({ approve }) => approve), [true], "their yes, as for something nobody asked for");
  assert.equal(desk.did("click").length, 0);
});

test("nothing is sent before the sentence is over", async () => {
  const desk = new Desk();
  desk.axAt = async () => ({ ok: true, element: { role: "AXButton", title: "Send", frame: { x: 0, y: 0, w: 60, h: 20 }, appName: "Mail" } });
  desk.review = async () => ({ ok: true });
  const model = brain(["click 5,5", "click 5,5\ndone sent"]);
  const live = session(desk, model, { options: { permission: "bypass" } });
  const run = live.run({ task: "send this mail and then open", listening: true });
  await until(() => desk.did("move").length === 1);
  await wait(60);
  assert.equal(desk.did("click").length, 0);
  live.hear("send this mail and then open Notes", { final: true });
  await run;
  assert.match(model.told[1], /"Send" waits until the user has finished speaking/);
  assert.equal(desk.did("click").length, 1);
});

test("the conversation goes on from one task to the next", async () => {
  const model = brain(["click 1,1\ndone opened the mail from Ada", "done opened"]), desks = [];
  class Kept extends Desk { constructor(options) { super(options); desks.push(this); } }
  const host = createLiveHost({ helperPath: () => "/fake", createModel: () => model, tasks: new LiveTasks(), privateApps: () => [], Desk: Kept });
  await host.run({ task: "open my second mail" }, { model });
  await host.run({ task: "now the one after it" }, { model });
  assert.deepEqual(model.calls[1].map(({ role }) => role), ["system", "user", "assistant", "user"]);
  assert.match(model.calls[1][1].content[0].text, /New task: "open my second mail"/);
  assert.match(model.told[1], /New task: "now the one after it"/);
  assert.equal(model.calls[0][0].content, model.calls[1][0].content, "the rules stay the same, so they come from the cache");
  assert.doesNotMatch(model.calls[0][0].content, /second mail/);
});

test("after a restart it still knows what was asked before", async () => {
  const tasks = new LiveTasks(), model = brain(["done"]);
  const old = tasks.create({ request: "open my second mail" });
  tasks.setState(old.id, "done", { summary: "It is the one from Ada." });
  const host = createLiveHost({ helperPath: () => "/fake", createModel: () => model, tasks, privateApps: () => [], Desk });
  await host.run({ task: "answer it" }, { model });
  assert.match(model.told[0], /The user: open my second mail\nIt ended: done: It is the one from Ada\./);
});

test("a conversation that is full begins again with everything the user said", async () => {
  const talk = new Talk({ system: "rules", full: 3000 }), desk = new Desk(), tasks = new LiveTasks();
  let live;
  const model = brain(["click 1,1\nnote the code is 4411", async function* () { live.steer("use the blue one"); yield { text: "" }; }, "click 2,2", "done all"]);
  live = session(desk, model, { talk, tasks });
  assert.equal((await live.run({ task: "fill in the long form" })).status, "done");
  const fresh = model.calls.filter((messages) => messages.length === 2).at(-1).at(-1).content.filter((part) => part.type === "text").map((part) => part.text).join("\n");
  for (const words of [/The user: fill in the long form/, /The user: use the blue one/, /You noted: the code is 4411/, /You did: click 1,1/, /The task now: "fill in the long form"/]) assert.match(fresh, words);
});

test("the log of a full conversation keeps the newest, and always what is wanted now", () => {
  const talk = new Talk({ system: "" });
  for (let task = 1; task <= 40; task += 1) { talk.note(task, "user", `request ${task} ${"x".repeat(900)}`); talk.note(task, "did", "y".repeat(3000)); talk.note(task, "end", `done: ${"z".repeat(900)}`); }
  talk.note(41, "user", "the one that counts");
  for (let step = 0; step < 60; step += 1) { talk.note(41, "did", `step ${step} ${"w".repeat(400)}`); talk.note(41, "say", `said ${step}`); }
  talk.afresh();
  assert.ok(talk.before.length < 16000, String(talk.before.length));
  assert.match(talk.before, /The user: the one that counts/);
  assert.match(talk.before, /You said: said 59/);
  assert.equal(talk.size < 100, true);
});

test("a copy that took nothing is said, and one that worked tells what it took", async () => {
  const desk = new Desk();
  let selected = "";
  desk.onRequest = async ({ op, key, mods }) => { if (op === "key" && key === "c" && mods === "cmd" && selected) desk.board = { count: desk.board.count + 1, text: selected }; };
  const model = brain(["copy\npaste wrong thing", () => (async function* () { selected = "Dear Ada, see you on Friday."; yield { text: "key cmd+c\n" }; })(), "done"]);
  await session(desk, model).run({ task: "copy it" });
  assert.match(model.told[1], /nothing was copied: nothing is selected/);
  assert.equal(desk.did("paste").length, 0, "the old clipboard is not pasted");
  assert.match(model.told[2], /Copied 28 characters .*"Dear Ada, see you on Friday\."/);
});

test("done is not believed when nothing at all has happened on the screen, once", async () => {
  const desk = new Desk();
  desk.moves = false;
  const model = brain(["click 5,5\ndone clicked", "done it was already so"]);
  const result = await session(desk, model).run({ task: "t" });
  assert.equal(result.summary, "it was already so");
  assert.match(model.told[1], /You wrote done, but nothing at all changed/);
  assert.equal(pictures(model.calls[1].at(-1)), 0, "the same picture is not sent twice");
});

test("keys wait until an app that runs without a window has one again", async () => {
  const desk = new Desk();
  let window = "", early = 0;
  desk.onOpen = () => { setTimeout(() => { window = "Notes"; }, 250); return { ok: true, app: "Notes" }; };
  desk.focus = async () => ({ ok: true, app: "Notes", window });
  desk.onRequest = async ({ op }) => { if (op === "key" && !window) early += 1; };
  await session(desk, brain(["open Notes\nkey cmd+n\ndone"])).run({ task: "a new note" });
  assert.equal(early, 0, "nothing is pressed before there is a window");
  assert.equal(desk.did("key").length, 1);
});

test("an app that never shows a window holds up the work only for a moment", async () => {
  const desk = new Desk(), begun = Date.now();
  desk.focus = async () => ({ ok: true, app: "Menu Thing", window: "" });
  await session(desk, brain(["open Menu Thing\nkey cmd+n\ndone"])).run({ task: "t" });
  assert.equal(desk.did("key").length, 1);
  assert.ok(Date.now() - begun < 2500);
});

// A field that takes a paste, or loses it.
function pasteInto(desk, takes) {
  let text = "";
  desk.field = async () => ({ ok: true, text, at: text.length });
  desk.onRequest = async ({ op, key }) => { if (op === "key" && key === "v" && takes()) text += desk.board.text; };
  const paste = desk.paste.bind(desk);
  desk.paste = async (words) => { if (takes()) text += words; return paste(words); };
}

for (const [name, line] of [["what was copied", "paste"], ["words of its own", "paste Buy milk"]]) {
  test(`done right after pasting ${name} counts when the words stand there`, async () => {
    const desk = new Desk();
    pasteInto(desk, () => true);
    const model = brain([`key cmd+n\n${line}\ndone It is in the note`]);
    assert.equal((await session(desk, model).run({ task: "note it" })).summary, "It is in the note");
    assert.equal(model.calls.length, 1, "no second look is paid for");
  });

  test(`done right after pasting ${name} is sent back once when nobody has seen it arrive`, async () => {
    const desk = new Desk();
    let ready = false;
    pasteInto(desk, () => ready);
    const model = brain([`key cmd+n\n${line}\ndone It is in the note`, async function* () { ready = true; yield { text: `${line}\ndone Now it is there` }; }]);
    assert.equal((await session(desk, model).run({ task: "note it" })).summary, "Now it is there");
    assert.match(model.told[1], /not seen whether what you pasted arrived/);
  });
}

test("an earlier doubt in the same task does not let an unseen paste pass", async () => {
  const model = brain(["fail I cannot", "paste Buy milk\ndone Written", "done It stands there"]);
  assert.equal((await session(new Desk(), model).run({ task: "write it" })).summary, "It stands there");
});

test("an app that never takes a paste does not keep the work going for ever, and is not called done", async () => {
  const desk = new Desk();
  pasteInto(desk, () => false);
  const model = brain(["key cmd+n\npaste Buy milk\ndone Written"]);
  const { status } = await session(desk, model).run({ task: "write it" });
  assert.equal(status, "stalled");
  assert.equal(model.calls.length, 4);
});

test("a sign in front of the first word or behind the last one is copied when it was named", () => {
  const cut = (text, first, last, html) => cutOut({ text, html }, first, last);
  assert.equal(cut("Phone +44 527 885 2580 Opening hours", "+44 527 885", "527 885 2580").text, "+44 527 885 2580");
  assert.equal(cut("Total: $ 1,200 to 30 € a day", "$1,200", "30 €").text, "$ 1,200 to 30 €");
  assert.equal(cut("It was -5 degrees in C++ land", "-5 degrees", "C++").text, "-5 degrees in C++");
  assert.equal(cut("Phone +44 527", "44", "527").text, "44 527", "what was not named stays out");
  assert.equal(cut("a - 44 527", "+44", "527").text, "44 527", "another sign than the one named stays out");
  assert.match(cut("Price +44 & more", "+44", "more", "<b>Price</b> <i>&#43;44 &amp; more</i>").html, /<i>&#43;44 &amp; more$/);
});

test("a page that cannot tell its text gets one more look after a paste, not two", async () => {
  const desk = new Desk();
  const model = brain(["paste Buy milk\ndone Written", "done It stands there"]);
  assert.equal((await session(desk, model).run({ task: "write it" })).summary, "It stands there");
  assert.equal(model.calls.length, 2);
});

test("the shortcuts of an app are told once, when it first comes to the front", async () => {
  const desk = new Desk();
  const model = brain(["click 1,1", "click 2,2", "done"]);
  await session(desk, model).run({ task: "t" });
  assert.match(model.told[0], /Shortcuts of Finder, from its menus: New Tab cmd\+t/);
  assert.doesNotMatch(model.told[1], /Shortcuts of/);
});

test("undo: what a task did is kept, taken back by a run of its own, and only once", async () => {
  const tasks = new LiveTasks();
  const model = brain(["click 1,1\ntext hello there\nscroll 200\ndone written", "key cmd+z\ndone it is as before"]);
  const host = createLiveHost({ helperPath: () => "/fake", createModel: () => model, tasks, privateApps: () => [], Desk });
  assert.equal(host.undo({}, { model }), null, "nothing was done yet");
  await host.run({ task: "write hello" }, { model });
  assert.deepEqual(tasks.undoable().did, ["[Finder is in front]", "click 1,1", "text hello there"]);
  const undo = host.undo({}, { model });
  assert.equal(undo.title, "Undo: write hello");
  assert.equal((await undo.over).status, "done");
  assert.match(model.told[1], /Undo everything you did for "write hello".*\n1\. \[Finder is in front\]\n2\. click 1,1\n3\. text hello there/);
  assert.equal(tasks.undoable(), null, "neither the task nor its undoing is offered again");
});

test("undo is offered for the task that has just ended, never for an older one", async () => {
  const tasks = new LiveTasks(), model = brain(["click 1,1\ndone sorted"]);
  const start = (Kind) => createLiveHost({ helperPath: () => "/fake", createModel: () => model, tasks, privateApps: () => [], Desk: Kind });
  const host = start(Desk);
  await host.run({ task: "sort the files" }, { model });
  assert.equal(host.canUndo(), true);
  class Denied extends Desk { constructor(options) { super(options); this.accessibility = false; } }
  class Blind extends Desk { start() { return Promise.reject(new Error("Screen Recording is off.")); } }
  for (const Kind of [Denied, Blind]) {
    const other = start(Kind);
    assert.equal((await other.run({ task: "open the calendar" }, { model })).status, "error");
    assert.equal(other.canUndo(), false, "nothing of this request has run");
  }
  // One that waited behind it and never began does not hide it.
  const waits = tasks.create({ request: "and then the photos", state: "queued" });
  tasks.pauseQueued("The run before it was stopped.");
  assert.equal(tasks.get(waits.id).state, "paused");
  assert.equal(tasks.undoable()?.request, "sort the files");
});

test("undo knows the text that was cut off in the middle", async () => {
  const desk = new Desk(), tasks = new LiveTasks();
  let live;
  const model = brain([async function* (_told, signal) { yield { text: "text Dear Ada, this is a long letter about " }; await until(() => desk.did("text").length === 1); live.stop(); while (!signal.aborted) await wait(2); }]);
  live = session(desk, model, { tasks });
  await live.run({ task: "write a letter" });
  assert.match(tasks.undoable().did.at(-1), /^text Dear Ada, this is a long letter about/);
});

test("a connection that breaks while text is typed does not type it twice", async () => {
  const desk = new Desk();
  const model = brain([async function* () { yield { text: "text Dear Ada, this is a long letter about " }; await until(() => desk.did("text").length === 1); throw new Error("connection reset"); }, "text the garden\ndone written"]);
  await session(desk, model).run({ task: "write a letter" });
  assert.match(model.told[1], /this much was typed: "Dear Ada, this is a long letter about"/);
});

test("done does not count when the commands before it were left out", async () => {
  const desk = new Desk();
  desk.onOpen = (name) => ({ ok: true, app: name, cold: true });
  const model = brain(["open Notes\nkey cmd+n\ntext Buy milk\ndone Note written", "key cmd+n\ntext Buy milk\ndone Written now"]);
  assert.equal((await session(desk, model).run({ task: "note that I need milk" })).summary, "Written now");
  assert.deepEqual(desk.did("text").map(({ text }) => text), ["Buy milk"]);
});

test("a line of an answer that begins with Type is not typed", async () => {
  const desk = new Desk();
  const model = brain([async function* () { yield { text: "answer Two steps:\n" }; yield { text: "Type the new name of the file and press Return" }; await wait(20); yield { text: " to keep it\n" }; }]);
  assert.match((await session(desk, model).run({ task: "how do I rename a file?" })).summary, /Type the new name .* to keep it/);
  assert.equal(desk.did("text").length, 0);
});

test("a request that fails loses nothing of what the model was to be told", async () => {
  const desk = new Desk();
  desk.onRequest = async ({ op, key }) => { if (op === "key" && key === "c") desk.board = { count: 2, text: "the code is 4411" }; };
  const broken = async function* () { throw Object.assign(new Error("busy"), { status: 503 }); };
  const model = brain([broken, "copy", broken, "done"]);
  await session(desk, model).run({ task: "First line\nsecond line\nthird line" });
  assert.match(model.told[1], /New task: "First line\nsecond line\nthird line"/);
  assert.match(model.told[1], /Shortcuts of Finder/);
  assert.match(model.told[3], /Copied 16 characters .*the code is 4411/);
  assert.equal(model.told[3].split("the code is 4411").length, 2, "and nothing comes twice");
});

test("a spoken yes to the card counts, a typed ok too, and a spoken ok does not", async () => {
  for (const [reply, spoken, opened, taken = true] of [["Yes.", true, 1], ["ok", false, 1], ["okay", true, 0, false], ["no", true, 0]]) {
    const desk = new Desk(), long = `example.com/?q=${"secret".repeat(60)}`, heard = [];
    let live;
    live = session(desk, brain([`open ${long}\ndone`, "done"]), { options: { permission: "auto", approveMs: 200 }, onEvent: ({ status }) => { if (status === "approval") setTimeout(() => heard.push(live.allow(reply, { spoken })), 5); } });
    await live.run({ task: "open it" });
    assert.deepEqual([heard, desk.did("address").length], [[taken], opened], reply);
    assert.equal(live.allow("yes"), false, "nothing is asked any more");
  }
});

test("Ask waits for a yes each time, Auto only where nobody asked for it, Bypass never", async () => {
  const button = { role: "AXButton", title: "Send", frame: { x: 0, y: 0, w: 60, h: 20 }, appName: "Mail" };
  for (const [permission, task, card] of [["ask", "send it", true], ["auto", "send it", false], ["auto", "read it", true], ["bypass", "read it", null]]) {
    const desk = new Desk();
    desk.axAt = async () => ({ ok: true, element: button });
    await session(desk, brain(["click 5,5\ndone", "done"]), { options: { permission, reviewMs: 20, approveMs: 20 } }).run({ task });
    assert.deepEqual(desk.did("review").map(({ label, approve = false }) => [label, approve]), card == null ? [] : [["Send", card]], `${permission}: ${task}`);
    assert.equal(desk.did("click").length, card ? 0 : 1, `${permission}: ${task}`);
  }
});

test("a command that cannot be taken back is asked about like its button, by its name, its shortcut and its place", async () => {
  for (const [line, op] of [["menu Message > Send", "menu"], ["key cmd+shift+d", "key"], ["confirm 5,5 Send it to everybody\nclick 5,5", "click"]]) for (const yes of [true, false]) {
    const desk = new Desk(), { request } = desk, asked = [];
    desk.request = async function (payload) { return payload.op === "menu" && payload.do === "list" ? { ok: true, app: "Mail", pid: 7, items: [{ u: -1, t: "Message" }, { u: 0, t: "Send", c: "D", m: 1 }] } : request.call(this, payload); };
    const live = session(desk, brain([`${line}\ndone`, "done"]), { options: { permission: "ask" }, onEvent: ({ status, message }) => { if (status === "approval") { asked.push(message); setTimeout(() => live.allow(yes ? "yes" : "no"), 5); } } });
    await live.run({ task: "send it" });
    assert.equal(asked.length, 1, line);
    assert.equal(desk.did(op).length, yes ? 1 : 0, `${line}: ${yes}`);
  }
});

test("a yes counts only for what is still there", async () => {
  for (const [later, clicked] of [["Send", 1], ["Send to all", 0]]) {
    const desk = new Desk();
    let title = "Send";
    desk.axAt = async () => ({ ok: true, element: { role: "AXButton", title } });
    const live = session(desk, brain(["click 5,5\ndone", "done"]), { options: { permission: "ask" }, onEvent: ({ status }) => { if (status === "approval") setTimeout(() => { title = later; live.allow("yes"); }, 5); } });
    await live.run({ task: "send it" });
    assert.equal(desk.did("click").length, clicked, later);
  }
});

test("something else said to the card takes it away and changes the task", async () => {
  const desk = new Desk();
  desk.axAt = async (x) => ({ ok: true, element: { role: "AXButton", title: x < 50 ? "Send" : "Subject" } });
  desk.cancel = () => desk.closeCard?.();
  const { review } = desk;
  desk.review = function (card) { return Promise.race([review.call(desk, card), new Promise((done) => { desk.closeCard = () => done({ ok: false, code: "cancelled" }); })]); };
  const model = brain(["click 5,5\ndone sent", "click 90,5\ndone changed"]);
  const live = session(desk, model, { options: { permission: "ask" }, onEvent: ({ status }) => { if (status === "approval") setTimeout(() => { assert.equal(live.allow("change the subject first", { spoken: true }), false); live.steer("change the subject first", { spoken: true }); }, 5); } });
  const result = await live.run({ task: "send it" });
  assert.equal(result.summary, "changed");
  assert.match(model.told[1], /change the subject first/);
  assert.deepEqual(desk.did("click").length, 1);
});

test("a shortcut that sends waits for the end of the sentence like the button does", async () => {
  const desk = new Desk(), { request } = desk;
  desk.request = async function (payload) { return payload.op === "menu" ? { ok: true, app: "Mail", items: [{ u: -1, t: "Message" }, { u: 0, t: "Send", c: "D", m: 1 }, { u: 0, t: "New Message", c: "N", m: 0 }] } : request.call(this, payload); };
  const model = brain(["key cmd+n\nkey cmd+shift+d", "key cmd+shift+d\ndone sent"]), live = session(desk, model, { options: { permission: "bypass" } });
  const run = live.run({ task: "send this mail and then open", listening: true });
  await until(() => desk.did("key").length === 1);
  await wait(60);
  assert.deepEqual(desk.did("key").map(({ key }) => key), ["n"]);
  live.hear("send this mail and then open Notes", { final: true });
  await run;
  assert.deepEqual(desk.did("key").map(({ key }) => key), ["n", "d"]);
});

test("what a password manager copies stays between it and the clipboard", async () => {
  const desk = new Desk(), tasks = new LiveTasks();
  let copied = false;
  desk.onRequest = async ({ op, key }) => { if (op === "key" && key === "c") copied = true; };
  desk.clipboard = async () => (copied ? { ok: true, count: 2, text: "hunter2-hunter2", length: 15, types: ["public.utf8-plain-text", "org.nspasteboard.ConcealedType"] } : { ok: true, count: 1, text: "", length: 0, types: [] });
  const model = brain(["copy", "done"]);
  await session(desk, model, { tasks }).run({ task: "copy the Wi-Fi password" });
  assert.doesNotMatch(model.told.join("\n") + JSON.stringify(tasks.data), /hunter2/);
  assert.match(model.told[1], /secret/);
});

test("what is said once the work is over is not taken in silence", async () => {
  const desk = new Desk();
  let live, late = null;
  desk.onRequest = async ({ op }) => { if (op === "release") late = live.steer("now open the second one"); };
  live = session(desk, brain(["click 1,1\ndone first one is open"]));
  await live.run({ task: "open the first one" });
  assert.equal(late, false);
});

test("waiting for words that do not come ends when the screen has come to rest, and with a time of its own it takes that long", async () => {
  const desk = new Desk(), rows = [];
  desk.words = async () => ({ ok: true, lines: [{ text: "Blank document", frame: { x: 10, y: 10, w: 90, h: 14 } }] });
  const model = brain(["click 1,1\nwait \"New\"", "wait \"New\" 2600", "done"]), live = session(desk, model, { onEvent: (event) => { if (event.type === "action" && /^wait/.test(event.line)) rows.push(Date.now()); } });
  const began = Date.now();
  await live.run({ task: "make a document" });
  assert.ok(rows[0] - began < 2400, `${rows[0] - began} ms on a screen where nothing moves`);
  assert.match(model.told[1], /"New" is not there/);
  assert.ok(rows[1] - rows[0] >= 2500, "the second time it is meant");
});

test("waiting goes on while the page still changes, and finds words across the end of a line", async () => {
  const desk = new Desk();
  let texts = ["Loading"];
  desk.words = async () => ({ ok: true, lines: texts.map((text, index) => ({ text, frame: { x: 10, y: 10 + index * 20, w: 200, h: 14 } })) });
  const moving = setInterval(() => { desk.frame = { ...desk.frame, seq: desk.frame.seq + 1 }; }, 200);
  setTimeout(() => { texts = ["It is standing at last. Below is", "everything we decided"]; }, 2300);
  const model = brain(["wait \"Below is everything\"\nclick 5,5", "done"]);
  await session(desk, model).run({ task: "read it" });
  clearInterval(moving);
  assert.equal(desk.did("click").length, 1);
});

test("a whole web page is not taken for the part that was wanted, a text field is", async () => {
  for (const [role, opened] of [["AXWebArea", 0], ["AXTextArea", 1]]) {
    const desk = new Desk();
    desk.focus = async () => ({ ok: true, app: "Browser", window: "w", focused: { role, frame: { x: 0, y: 0, w: 900, h: 500 } } });
    desk.onRequest = async ({ op, key }) => { if (op === "key" && key === "c") desk.board = { count: desk.board.count + 1, text: "Inbox Sent Dear Ada, yours Bo" }; };
    const model = brain(["key cmd+a\ncopy\nopen Notes", "done"]);
    await session(desk, model).run({ task: "copy the letter" });
    assert.equal(desk.did("open").length, opened, role);
    if (!opened) assert.match(model.told[1], /whole page[\s\S]*Dear Ada, yours Bo/, "it hears what stands there, to name both ends");
  }
});

test("copy takes exactly the part between two places, says how the page goes on, and stops when it is not there", async () => {
  const page = "Inbox\nSent\nDear Ada,\nhow are you?\nThe roses stand and the shed has a new door.\n\nYours, Bo Lind\nReply Forward";
  const letter = (role) => {
    const desk = new Desk();
    desk.focus = async () => ({ ok: true, app: "Mail", window: "w", focused: { role } });
    desk.onRequest = async ({ op, key }) => { if (op === "key" && key === "c") desk.board = { count: desk.board.count + 1, text: page }; };
    desk.putClipboard = async ({ text, html }) => { desk.board = { count: desk.board.count + 1, text, html }; return { ok: true }; };
    return desk;
  };
  const desk = letter("AXWebArea"), model = brain(["copy \"Dear Ada\" to \"Bo Lind\"\nopen Notes", "done"]);
  await session(desk, model).run({ task: "copy it" });
  assert.equal(desk.board.text, "Dear Ada,\nhow are you?\nThe roses stand and the shed has a new door.\n\nYours, Bo Lind");
  assert.match(model.told[1], /Copied \d+ characters[\s\S]*Bo Lind"\. Not copied, right after it: "Reply Forward"/);
  assert.equal(desk.did("open").length, 1);
  // An end that comes too early is asked about once.
  const early = letter("AXWebArea"), said = brain(["copy \"Dear Ada\" to \"Ada\"\nopen Notes", "copy \"Dear Ada\" to \"Ada\"\nopen Notes", "done"]);
  await session(early, said).run({ task: "copy it" });
  assert.match(said.told[1], /goes on after "Ada": "how are you[\s\S]*Bo Lind/);
  assert.equal(early.did("open").length, 1);
  assert.equal(early.board.text, "Dear Ada,");
  // A piece of a line is what was wanted, however much comes after it.
  const piece = letter("AXWebArea");
  await session(piece, brain(["copy \"how are\" to \"you?\"\nopen Notes\ndone"])).run({ task: "copy the question" });
  assert.equal(piece.board.text, "how are you?");
  assert.equal(piece.did("open").length, 1);
  assert.deepEqual(desk.did("key").map(({ key }) => key), ["a", "c"]);
  // Where one can write, nothing stays marked for the next key to replace.
  const field = letter("AXTextArea");
  await session(field, brain(["copy \"Dear Ada\" to \"Bo Lind\"", "done"])).run({ task: "copy it" });
  assert.deepEqual(field.did("key").map(({ key }) => key), ["a", "c", "right"]);
  for (const [first, last, said] of [["Dear Bob", "Bo Lind", /"Dear Bob" does not stand there\. /], ["how are you", "Dear Ada", /"Dear Ada" does not stand there after "how are you"/]]) {
    const other = letter("AXWebArea"), told = brain([`copy "${first}" to "${last}"\nopen Notes`, "fail no"]);
    await session(other, told).run({ task: "copy it" });
    assert.match(told.told[1], said);
    assert.match(told.told[1], /The roses stand/, "it hears what is there");
    assert.equal(other.did("open").length, 0);
  }
});

test("a part is cut out of formatted text with its look, whatever stands between the words", () => {
  const html = "<meta charset='utf-8'><style>.a{color:Dear}</style><nav><a href=\"x>y\">Dear me</a></nav><div style=\"font-family:Georgia\"><h2><b>De</b>ar&nbsp;Ada,</h2><p>1 &lt; 2 &amp; caf&#233; <img src=x> <i>Yours</i>,<br>Bo&#160;Lind.</p></div><button>Reply</button>";
  const { text, html: rich, after } = cutOut({ text: "Dear me\nDear Ada,\n1 < 2 & café Yours,\nBo Lind.\nReply", html }, "dear ada", "Yours, Bo Lind");
  assert.equal(text, "Dear Ada,\n1 < 2 & café Yours,\nBo Lind.");
  assert.equal(after, "Reply");
  assert.match(rich, /^<meta charset="utf-8"><div style="font-family:Georgia"><h2><b>De<\/b>ar&nbsp;Ada/);
  assert.match(rich, /Bo&#160;Lind\.$/);
  // Formatted text that says something else is left out; there may be none.
  assert.equal(cutOut({ text: "a b c d", html: "<p>other" }, "b", "c").html, "");
  assert.equal(cutOut({ text: "a b c d" }, "b", "c").text, "b c");
  assert.deepEqual(cutOut({ text: "" }, "b", "c"), { missing: "b" });
  assert.deepEqual(cutOut({ text: "a b" }, "…", "b"), { missing: "…" });
  // Characters that take two places, and other scripts.
  assert.equal(cutOut({ text: "😀 Привет, 世界 👍 end" }, "Привет", "世界").text, "Привет, 世界");
  const long = `${"<p>word and <b>more</b></p>".repeat(40000)}<p>Last line</p>`, began = Date.now();
  assert.ok(cutOut({ text: `${"word and more\n".repeat(40000)}Last line`, html: long }, "word and", "Last line").html.length > 900000);
  assert.ok(Date.now() - began < 2500);
});

test("what was typed is read back from the field, so nobody has to go and look", async () => {
  const typing = (shows) => {
    const desk = new Desk();
    let text = "";
    desk.onRequest = async (request) => { if (request.op === "text") { text += request.text; desk.typedAt = Date.now(); } return { ok: true, t: ++desk.clock }; };
    desk.field = async () => { const got = shows(text, Date.now() - desk.typedAt); return { at: got.text?.length, ...got }; };
    return desk;
  };
  const told = async (desk, reply) => { const model = brain([reply, "done"]); await session(desk, model).run({ task: "write it down" }); return model.told[1]; };
  assert.match(await told(typing((text) => ({ ok: true, text: `Shopping\n${text}` })), "text buy milk and bread\nopen youtube.com"), /text buy milk and bread \(checked: it stands there, in Finder\)/);
  // An app may need a moment to show it.
  assert.match(await told(typing((text, ms) => ({ ok: true, text: ms > 40 ? text : "" })), "text buy milk and bread\nopen youtube.com"), /checked: it stands there/);
  // A field that says nothing, or something else, is no reason to claim anything, or to wait for long.
  for (const shows of [() => ({ ok: false }), () => ({ ok: true, text: "something else" })]) {
    const began = Date.now(), said = await told(typing(shows), "text buy milk and bread\nopen youtube.com");
    assert.doesNotMatch(said, /checked/);
    assert.ok(Date.now() - began < 1500);
  }
  // macOS turns quotes into round ones while they are typed.
  assert.match(await told(typing(() => ({ ok: true, text: "it’s “fine”" })), "text it's \"fine\"\nopen youtube.com"), /checked/);
  // The same words further up prove nothing: only what stands before the caret does.
  assert.doesNotMatch(await told(typing(() => ({ ok: true, text: "buy milk and bread\nShopping", at: 27 })), "text buy milk and bread\nopen youtube.com"), /checked/);
  assert.match(await told(typing((text) => ({ ok: true, text: `Shopping\n${text}\nEnd`, at: 9 + text.length })), "text buy milk and bread\nopen youtube.com"), /checked/);
  // A long text comes in pieces, and is looked at once, at its end.
  let looks = 0;
  const long = typing((text) => { looks += 1; return { ok: true, text }; }), letter = "Dear Ada, the roses stand and the shed has a new door. Yours, Bo Lind";
  const pieces = brain([async function* () { for (const piece of `text ${letter}\n`.match(/.{1,9}|\n/g)) { await wait(1); yield { text: piece }; } }, "done"]);
  await session(long, pieces).run({ task: "write it down" });
  assert.ok(long.did("text").length > 1, "in pieces");
  assert.equal(looks, 1);
  assert.match(pieces.told[1], /checked: it stands there/);
  // A line that sends itself empties its field.
  assert.doesNotMatch(await told(typing(() => ({ ok: true, text: "" })), "text neural networks\\n"), /checked/);
});

test("an answer may have many lines, and is shown while it is written", async () => {
  const events = [];
  const model = brain([async function* () { yield { text: "answer Three things:\n" }; await wait(40); yield { text: "open the window\nclick 5,5\n" }; await wait(40); yield { text: "done" }; }]);
  const desk = new Desk(), result = await session(desk, model, { onEvent: (event) => events.push(event) }).run({ task: "what helps against heat?" });
  assert.equal(result.summary, "Three things:\nopen the window\nclick 5,5\ndone");
  assert.equal(desk.did("click", "open").length, 0);
  assert.ok(events.filter(({ type }) => type === "answer").length >= 2);
});
