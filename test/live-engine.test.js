// What live control gained on top of the basic loop: tasks that outlive a
// run, preparing while the user still speaks, waiting while they write,
// recovery, close looks and window text, the safety check, the shared host.
const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const test = require("node:test");
const { EventEmitter } = require("node:events");
const { parseLine } = require("../src/grammar");
const { LiveControlSession, windowText, worthRetrying } = require("../src/loop");
const { LiveTasks, titleFrom } = require("../src/tasks");
const { riskyWord, createSafetyJudge } = require("../src/safety");
const { createHearing } = require("../src/hearing");
const { createLiveHost } = require("../src/host");

const wait = (ms) => new Promise((resolve) => setTimeout(resolve, ms));
const temp = () => fs.mkdtempSync(path.join(os.tmpdir(), "glide-test-"));

class FakeDesk extends EventEmitter {
  constructor() {
    super();
    this.requests = [];
    this.clock = 0;
    this.frame = { seq: 1, t: 0, path: null, cursor: { x: 7, y: 9 }, change: 0.5, receivedAt: Date.now() };
    this.picture = { w: 1000, h: 600 };
    this.closed = false;
    this.drawn = [];
  }
  start(options) { this.startedWith = options; return Promise.resolve({ picture: this.picture }); }
  arm() {}
  cancel() { this.cancels = (this.cancels || 0) + 1; }
  latestFrame() { return this.frame; }
  async waitForFrame() { return (this.frame = { ...this.frame, seq: this.frame.seq + 1, t: ++this.clock, receivedAt: Date.now() }); }
  async request(payload) {
    if (this.closed) return { ok: false, code: "helper_exited", error: "The live helper is not running." };
    this.requests.push(payload);
    return (await this.onRequest?.(payload)) || { ok: true, t: ++this.clock };
  }
  toPoint(x, y) { return { x: x * 2, y: y * 2 }; }
  toPicture(point) { return { x: point.x / 2, y: point.y / 2 }; }
  pointsPerPixel() { return 2; }
  async draw(spec) { this.drawn.push(spec); return { ok: true }; }
  async erase() { return { ok: true }; }
  async openApp(name) { this.requests.push({ op: "open", name }); return { ok: true }; }
  stop() { this.stopped = true; }
  linger(ms) { this.lingered = ms; }
  ops() { return this.requests.map((request) => request.op); }
}

// replies: strings, or functions (messages, signal) -> async iterable of text.
function model(replies, { lineDelayMs = 1 } = {}) {
  const calls = [];
  return {
    calls,
    told: (index) => calls[index].at(-1).content.filter((part) => part.type === "text").map((part) => part.text).join("\n"),
    async *stream({ messages, signal }) {
      calls.push(messages);
      const reply = replies[Math.min(calls.length - 1, replies.length - 1)];
      if (typeof reply === "function") { yield* reply(messages, signal); return; }
      for (const line of reply.split("\n")) {
        if (signal?.aborted) return;
        await wait(lineDelayMs);
        yield { text: `${line}\n` };
      }
    },
  };
}

const session = (desk, brain, { options = {}, ...rest } = {}) => new LiveControlSession({ desk, model: brain, options: { maxSeconds: 10, resumeAfterMs: 20, ...options }, ...rest });

test("grammar: the new commands", () => {
  const picture = { w: 1000, h: 600 };
  const read = (line) => parseLine(line, { picture });
  assert.deepEqual(read("system mission control"), { kind: "action", op: "system", name: "mission_control" });
  assert.deepEqual(read("key show_desktop"), { kind: "action", op: "system", name: "show_desktop" });
  assert.match(read("system make coffee").error, /Unknown system shortcut/);
  assert.deepEqual(read("open Visual Studio Code"), { kind: "action", op: "open", name: "Visual Studio Code" });
  assert.deepEqual(read("open https://example.com/a?b=1"), { kind: "action", op: "open", name: "https://example.com/a?b=1", url: "https://example.com/a?b=1" });
  assert.deepEqual(read("open example.com in Google Chrome"), { kind: "action", op: "open", name: "example.com", url: "https://example.com", with: "Google Chrome" });
  assert.deepEqual(read("open ~/Downloads"), { kind: "action", op: "open", name: "~/Downloads", file: "~/Downloads" });
  assert.match(read("open ../../bin/sh").error, /open takes an app/);
  assert.match(read("open report.pdf").error, /whole path/);
  assert.match(read("open javascript:alert(1)").error, /open takes an app/);
  assert.deepEqual(read("run ls -la ~/Downloads | head"), { kind: "action", op: "run", command: "ls -la ~/Downloads | head" });
  assert.deepEqual(read("wallpaper a mountain lake"), { kind: "action", op: "wallpaper", what: "a mountain lake" });
  assert.match(read("fetch two words").error, /one web address/);
  assert.deepEqual(read("paste two\\nlines"), { kind: "action", op: "paste", text: "two\nlines" });
  assert.deepEqual(read("inspect 200,50 100,10"), { kind: "action", op: "inspect", area: { x: 100, y: 10, w: 100, h: 40 } });
  assert.deepEqual(read("inspect"), { kind: "action", op: "inspect", area: null });
  assert.match(read("inspect 5,5").error, /two corners/);
  assert.deepEqual(read("read Total due"), { kind: "action", op: "read", words: "Total due" });
  assert.deepEqual(read("motion on"), { kind: "motion", on: true });
  assert.deepEqual(read("task add Book : a table for two"), { kind: "task", op: "add", title: "Book", request: "a table for two" });
  assert.deepEqual(read("task resume #4"), { kind: "task", op: "start", id: 4, text: "" });
  assert.deepEqual(read("task done 4 it is booked"), { kind: "task", op: "done", id: 4, text: "it is booked" });
  assert.match(read("task fly").error, /task add/);
  assert.deepEqual(read("forget 2"), { kind: "memory", op: "forget", index: 2 });
  assert.deepEqual(read("note clear 1"), { kind: "noteClear", index: 1 });
  assert.equal(read("arc 5,5 20 0 90").shape, "arc");
  assert.equal(read("pen 1,1 5,9 9,1 red").points.length, 3);
  assert.equal(read("label 5,5 plain size 18 : hi").size, 18);
  assert.equal(read("rect 1,1 9,9 fill blue").fill, "blue");
});

test("tasks: kept on disk, paused with the reason after a crash, searchable", () => {
  const file = path.join(temp(), "tasks.json");
  const store = new LiveTasks({ file });
  const first = store.create({ request: "Rename the holiday photos. Use the date.", state: "queued" });
  assert.equal(first.title, "Rename the holiday photos");
  store.setState(first.id, "active");
  const second = store.create({ request: "Book a table", state: "queued" });
  store.setState(second.id, "active");
  assert.equal(store.get(first.id).state, "queued", "one task is active at a time");
  store.note(second.id, "The restaurant wants a phone number");
  store.remember("Uses Arc for web pages");
  assert.equal(fs.statSync(file).mode & 0o777, 0o600);

  const again = new LiveTasks({ file });
  assert.equal(again.get(second.id).state, "paused");
  assert.match(again.get(second.id).reason, /closed while this was running/);
  assert.match(again.get(first.id).reason, /before this started/);
  assert.deepEqual(again.preferences(), ["Uses Arc for web pages"]);
  assert.equal(again.search("phone restaurant")[0].task.id, second.id);
  assert.deepEqual(again.search("nothing like it"), []);
  assert.ok(again.create({ request: "x" }).id > second.id);
  assert.equal(again.forget(9), false);
  assert.equal(again.forget(1), true);

  fs.writeFileSync(file, "{broken");
  assert.deepEqual(new LiveTasks({ file }).list(), []);
  assert.ok(fs.readdirSync(path.dirname(file)).some((name) => name.includes("unreadable")), "a broken file is set aside, not overwritten");
});

test("tasks: finished ones go after their days, open ones stay", () => {
  const file = path.join(temp(), "tasks.json");
  let now = Date.now() - 40 * 86400000;
  const store = new LiveTasks({ file, now: () => now });
  store.setState(store.create({ request: "old and done" }).id, "done", { summary: "ok" });
  store.setState(store.create({ request: "old and paused" }).id, "paused", { reason: "later" });
  now = Date.now();
  assert.deepEqual(new LiveTasks({ file, retentionDays: 30 }).list().map((task) => task.request), ["old and paused"]);
  assert.equal(new LiveTasks({ file, retentionDays: 0 }).list().length, 2);
  assert.equal(titleFrom("a ".repeat(90)).length <= 71, true);
});

test("a queued task starts by itself after the first, with a clean context", async () => {
  const desk = new FakeDesk();
  const tasks = new LiveTasks();
  const brain = model(["click 1,1\ntask add Second : write the report", "done first is finished", "click 2,2\ndone report written"]);
  const result = await session(desk, brain, { tasks }).run({ task: "do the first thing" });
  assert.equal(result.status, "done");
  assert.deepEqual(result.tasks.map((item) => [item.title, item.status, item.summary]), [["do the first thing", "done", "first is finished"], ["Second", "done", "report written"]]);
  assert.match(brain.calls[2][0].content, /Task: write the report/);
  assert.equal(brain.calls[2].length, 2, "system and the new picture only");
  assert.match(brain.told(2), /The task before this one ended \(done\): first is finished/);
  assert.match(brain.told(1), /Tasks: #1 \(now\) .*#2 \(queued\) Second/);
  assert.deepEqual(tasks.list().map((task) => task.state), ["done", "done"]);
});

test("the user can queue a task, and the model can start another one first", async () => {
  const desk = new FakeDesk();
  const tasks = new LiveTasks();
  let live;
  const brain = model([async function* () { live.queue("water the plants"); yield { text: "note queued\n" }; }, "task start 2", "done watered", "done first too"]);
  live = session(desk, brain, { tasks });
  const result = await live.run({ task: "first" });
  assert.deepEqual(result.tasks.map((item) => item.title), ["water the plants", "first"]);
  assert.equal(result.status, "done");
});

test("a stopped run leaves its task paused, and it goes on with what it knew", async () => {
  const desk = new FakeDesk();
  const tasks = new LiveTasks();
  let live;
  const first = model(["note the file is called plan.txt\nclick 3,3", async function* () { live.stop("user_pressed_escape"); yield { text: "" }; }]);
  live = session(desk, first, { tasks });
  const stopped = await live.run({ task: "edit the plan" });
  assert.equal(stopped.status, "user_pressed_escape");
  assert.equal(tasks.get(stopped.taskId).state, "paused");

  const second = model(["done edited"]);
  const resumed = await session(new FakeDesk(), second, { tasks }).run({ task: "", taskId: stopped.taskId });
  assert.equal(resumed.status, "done");
  assert.match(second.calls[0][0].content, /You worked on this task before and stopped: The user pressed Escape twice/);
  assert.match(second.calls[0][0].content, /Task: edit the plan/);
  assert.match(second.told(0), /plan\.txt/);
  assert.equal(tasks.get(stopped.taskId).state, "done");
});

test("needing the user's yes pauses the task; giving up marks it failed", async () => {
  const tasks = new LiveTasks();
  await session(new FakeDesk(), model(["fail confirm: send the mail to Sam"]), { tasks }).run({ task: "answer Sam" });
  await session(new FakeDesk(), model(["fail the app is not installed"]), { tasks }).run({ task: "open Foo" });
  assert.deepEqual(tasks.list().map((task) => task.state), ["paused", "failed"]);
});

test("remembered lines, instructions and the save folder reach the next run", async () => {
  const tasks = new LiveTasks();
  const events = [];
  await session(new FakeDesk(), model(["remember prefers dark mode\ndone ok"]), { tasks, onEvent: (event) => events.push(event) }).run({ task: "remember I prefer dark mode" });
  assert.ok(events.some((event) => event.type === "remembered" && event.text === "prefers dark mode"), "the user sees what was kept");
  const brain = model(["done"]);
  await session(new FakeDesk(), brain, { tasks, options: { instructions: "Use Arc.", saveFolder: "/tmp/x/Out" } }).run({ task: "t" });
  assert.match(brain.calls[0][0].content, /1\. prefers dark mode/);
  assert.match(brain.calls[0][0].content, /standing instructions: Use Arc\./);
  assert.match(brain.calls[0][0].content, /Save new files in \/tmp\/x\/Out/);
});

test("while the user writes to it its commands wait, and go on if nothing is sent", async () => {
  const desk = new FakeDesk();
  let live;
  desk.onRequest = async ({ op }) => { if (op === "keydown") live.compose(true); };
  const run = (live = session(desk, model(["hold a\ntext one two\ndone typed"]))).run({ task: "t" });
  await wait(150);
  assert.ok(!desk.ops().includes("text"), "nothing runs while they write");
  live.compose(false);
  const result = await run;
  assert.equal(result.status, "done");
  assert.ok(desk.ops().includes("text"), "the rest of the reply went on");
});

test("what they wrote replaces the rest of the reply", async () => {
  const desk = new FakeDesk();
  let live;
  desk.onRequest = async ({ op }) => { if (op === "keydown") { live.compose(true); setTimeout(() => live.steer("use the other window"), 40); } };
  const brain = model(["hold a\ntext wrong\ndone", "done right"]);
  live = session(desk, brain);
  const result = await live.run({ task: "t" });
  assert.equal(result.summary, "right");
  assert.ok(!desk.ops().includes("text"));
  assert.match(brain.told(1), /The user just said: "use the other window"/);
});

test("a task still being spoken is only prepared: apps open, nothing is clicked or typed", async () => {
  const desk = new FakeDesk();
  const tasks = new LiveTasks();
  const brain = model(["open Notes\nclick 5,5\ntext too early\ndone", "look", "text milk and eggs\ndone written"]);
  const live = session(desk, brain, { tasks });
  const run = live.run({ task: "open my notes and", listening: true });
  await wait(120);
  assert.deepEqual(desk.ops().filter((op) => op !== "release"), ["open"]);
  assert.match(brain.told(0), /STILL SPEAKING\. So far: "open my notes and"/);
  assert.equal(brain.calls.length, 1, "no new reply until there are more words");
  live.hear("open my notes and write a list with milk");
  await wait(120);
  assert.equal(brain.calls.length, 2);
  live.hear("open my notes and write a list with milk and eggs", { final: true });
  const result = await run;
  assert.equal(result.summary, "written");
  assert.match(brain.calls[2][0].content, /Task: open my notes and write a list with milk and eggs/);
  assert.deepEqual(desk.requests.filter(({ op }) => op === "text").map(({ text }) => text), ["milk and eggs"]);
  assert.equal(tasks.get(result.taskId).title, "open my notes and write a list with milk and eggs");
});

test("a spoken task whose microphone went away is dropped", async () => {
  const result = await session(new FakeDesk(), model(["look"]), { options: { silenceMs: 80 } }).run({ task: "open my", listening: true });
  assert.equal(result.status, "stopped");
});

test("done does not cover a command that failed", async () => {
  const desk = new FakeDesk();
  desk.onRequest = async ({ op }) => (op === "text" ? { ok: false, code: "paste_unread", error: "no field" } : null);
  const brain = model(["text hello\ndone typed", "fail there is no field"]);
  const result = await session(desk, brain).run({ task: "t" });
  assert.equal(result.status, "failed");
});

test("their typing stops its keys and clicks but not its pointer or its drawing", async () => {
  const desk = new FakeDesk();
  desk.onRequest = async ({ op }) => { if (op === "move" && !desk.typed) { desk.typed = true; desk.emit("user", { kind: "key", t: 1 }); } };
  const brain = model(["move 5,5\nscroll 100\ncircle 9,9 4\ntext hers", "done"]);
  await session(desk, brain, { options: { returnPointer: false } }).run({ task: "t" });
  assert.ok(desk.ops().includes("scroll"));
  assert.equal(desk.drawn.length, 1);
  assert.ok(!desk.ops().includes("text"));
  assert.match(brain.told(1), /The user was typing, so "text hers"/);
});

test("typing in its own field is a message, not a takeover", async () => {
  const desk = new FakeDesk();
  desk.onRequest = async ({ op }) => { if (op === "move") desk.emit("user", { kind: "key", own: true, t: 1 }); };
  await session(desk, model(["move 5,5\ntext hers\ndone"]), { options: { returnPointer: false } }).run({ task: "t" });
  assert.ok(desk.ops().includes("text"));
});

test("a lost connection is retried and said; a refused key is not", async () => {
  const brain = model([async function* () { throw new TypeError("fetch failed"); }, async function* () { throw Object.assign(new Error("overloaded"), { status: 529 }); }, "done"]); // eslint-disable-line require-yield
  const events = [];
  const result = await session(new FakeDesk(), brain, { onEvent: (event) => events.push(event.status) }).run({ task: "t" });
  assert.equal(result.status, "done");
  assert.ok(events.includes("reconnecting"));

  const refused = model([async function* () { throw Object.assign(new Error("invalid x-api-key"), { status: 401 }); }]); // eslint-disable-line require-yield
  const stopped = await session(new FakeDesk(), refused).run({ task: "t" });
  assert.deepEqual([stopped.status, stopped.code, refused.calls.length], ["error", "auth", 1]);

  const offline = model([async function* () { throw new TypeError("fetch failed"); }]); // eslint-disable-line require-yield
  const gone = await session(new FakeDesk(), offline, { options: { outageMs: 300 } }).run({ task: "t" });
  assert.deepEqual([gone.status, gone.code], ["error", "offline"]);
  assert.equal(worthRetrying({ status: 400 }), false);
});

test("a reply that breaks off in the middle counts for what it did", async () => {
  const desk = new FakeDesk();
  const brain = model([async function* () { yield { text: "key a\nkey" }; await wait(20); throw new TypeError("terminated"); }, "done"]);
  const result = await session(desk, brain).run({ task: "t" });
  assert.equal(result.status, "done");
  assert.match(brain.told(1), /connection broke in the middle/);
  assert.match(brain.told(1), /Ran \(monotonic time\): key a at/);
  assert.deepEqual(brain.calls[1].at(-2), { role: "assistant", content: "key a" });
});

test("a model that never answers is asked again", async () => {
  const brain = model([async function* (_messages, signal) { await new Promise((resolve) => signal.addEventListener("abort", resolve, { once: true })); yield* []; }, "done"]);
  const result = await session(new FakeDesk(), brain, { options: { replyTimeoutMs: 60 } }).run({ task: "t" });
  assert.equal(result.status, "done");
  assert.equal(brain.calls.length, 2);
});

test("a crashed helper is started again and the model is told", async () => {
  const desk = new FakeDesk();
  desk.restart = async () => { desk.closed = false; desk.restarts = (desk.restarts || 0) + 1; return { picture: desk.picture }; };
  desk.onRequest = async ({ op }) => { if (op === "key" && !desk.restarts) { desk.closed = true; return { ok: false, code: "helper_exited", error: "The live helper exited." }; } return null; };
  const brain = model(["key a", "done"]);
  const result = await session(desk, brain).run({ task: "t" });
  assert.equal(result.status, "done");
  assert.equal(desk.restarts, 1);
  assert.match(brain.told(1), /helper stopped and was started again/);

  desk.restarts = 0;
  desk.onRequest = async () => { desk.closed = true; return { ok: false, code: "helper_exited", error: "gone" }; };
  const dead = await session(desk, model(["key a"])).run({ task: "t" });
  assert.deepEqual([dead.status, dead.code], ["error", "helper_exited"]);
});

test("a change of displays interrupts the reply and is told", async () => {
  const desk = new FakeDesk();
  desk.onRequest = async ({ op }) => { if (op === "key") desk.emit("displays", { count: 2 }); };
  const brain = model(["key a\nclick 5,5", "done"]);
  await session(desk, brain).run({ task: "t" });
  assert.ok(!desk.ops().includes("click"));
  assert.match(brain.told(1), /displays just changed/);
});

test("inspect, read and recall answer with the next picture", async () => {
  const desk = new FakeDesk();
  desk.frame.path = __filename;
  desk.zoom = async (area) => { desk.zoomed = area; return { ok: true, path: __filename, w: 400, h: 200 }; };
  desk.tree = async () => ({ ok: true, app: "Mail", window: "Inbox", elements: [{ role: "Button", label: "Save", frame: { x: 100, y: 50, w: 20, h: 10 } }, { role: "StaticText", label: "Total 12", frame: { x: 0, y: 0, w: 10, h: 10 } }] });
  const tasks = new LiveTasks();
  tasks.setState(tasks.create({ request: "Book flight to Oslo" }).id, "done", { summary: "Booked for May" });
  const brain = model(["inspect 10,10 110,60\nclick 1,1", "read", "recall oslo", "done"]);
  await session(desk, brain, { tasks }).run({ task: "t" });
  assert.deepEqual(desk.zoomed, { x: 20, y: 20, w: 199.98, h: 99.98 });
  assert.ok(!desk.ops().includes("click"), "the reply ends at the question");
  assert.match(brain.told(1), /Close-up of picture area 10,10 to 110,60, shown 400x200/);
  assert.equal(brain.calls[1].at(-1).content.filter((part) => part.type === "image_url").length, 2);
  assert.match(brain.told(2), /Mail, window "Inbox".*\nButton "Save" at 55,28\nText "Total 12"/);
  assert.match(brain.told(3), /Book flight to Oslo: Booked for May/);
  assert.match(windowText({ app: "A", elements: [] }, "", (point) => point), /describes no text or controls/);
  assert.match(windowText({ app: "A", elements: [{ role: "Button", label: "OK", frame: { x: 0, y: 0, w: 2, h: 2 } }] }, "save", (point) => point), /nothing in this window contains "save"/);
});

test("motion: two pictures a moment apart, only when asked for", async () => {
  const desk = new FakeDesk();
  desk.frame.path = __filename;
  desk.earlierFrame = () => ({ seq: 0, path: __filename, t: desk.frame.t - 0.3 });
  const brain = model(["motion on\nkey a", "motion off\nkey b", "done"]);
  await session(desk, brain).run({ task: "t" });
  const pictures = (call) => brain.calls[call].at(-1).content.filter((part) => part.type === "image_url").length;
  assert.deepEqual([pictures(0), pictures(1), pictures(2)], [1, 2, 1]);
  assert.match(brain.told(1), /0\.30 s before the newest picture/);
});

test("the pointer goes back to where the user had it, unless they took it", async () => {
  const desk = new FakeDesk();
  await session(desk, model(["click 50,50\ndone"])).run({ task: "t" });
  assert.deepEqual(desk.requests.at(-1), { op: "move", x: 7, y: 9, ms: 0 });
  const taken = new FakeDesk();
  taken.onRequest = async ({ op }) => { if (op === "key") taken.emit("user", { kind: "mouse", t: 1 }); };
  await session(taken, model(["click 50,50\nkey a\ndone"])).run({ task: "t" });
  assert.equal(taken.ops().at(-1), "release");
});

test("new ink: filled shapes, arcs, pen lines, cards and plain text", async () => {
  const desk = new FakeDesk();
  await session(desk, model(["rect 1,1 9,9 fill blue\narc 50,50 10 0 90 green\npen 1,1 5,9 9,1\nplatter 10,10 90,60\nlabel 12,12 plain size 10 white : Hi [[sf:star]]\ndone"])).run({ task: "t" });
  const [rect, arc, pen, platter, label] = desk.drawn;
  assert.equal(rect.fill, "blue");
  assert.deepEqual([arc.r, arc.start, arc.end, arc.color], [20, 0, 90, "green"]);
  assert.deepEqual([pen.shape, pen.smooth, pen.points[1]], ["polyline", true, [10, 18]]);
  assert.deepEqual([platter.x1, platter.y2], [20, 120]);
  assert.deepEqual([label.size, label.plain], [20, true]);
});

// ---- safety

test("risky words in several languages, whole words only", () => {
  for (const [label, word] of [["Send", "send"], ["Enviar", "enviar"], ["Löschen", "löschen"], ["送信する", "送信"], ["Удалить", "удалить"]]) assert.equal(riskyWord(label), word);
  for (const label of ["Sender", "Postpone", "Resend code", "Cancel", ""]) assert.equal(riskyWord(label), "");
});

test("a click the safety check stops needs the user's own yes", async () => {
  const run = async (verdict, approval) => {
    const desk = new FakeDesk();
    desk.axAt = async () => ({ ok: true, element: { role: "AXButton", title: "Delete all" } });
    desk.reviews = [];
    desk.review = async (spec) => { desk.reviews.push(spec); return spec.approve ? approval : { ok: true, result: "elapsed" }; };
    const asked = [];
    const judge = async (facts) => { asked.push(facts); return verdict; };
    const brain = model(["click 5,5", "done"]);
    await session(desk, brain, { judge }).run({ task: "tidy the list" });
    return { clicked: desk.ops().includes("click"), reviews: desk.reviews, asked, told: brain.told(1) };
  };
  const fine = await run({ verdict: "ok", reason: "" });
  assert.equal(fine.clicked, true);
  assert.equal(fine.reviews.length, 1);
  assert.match(fine.asked[0].action, /click "Delete all"/);
  const refused = await run({ verdict: "stop", reason: "You only asked to tidy." }, { ok: false, code: "not_approved" });
  assert.equal(refused.clicked, false);
  assert.match(refused.reviews[1].label, /Allow Glide to click "Delete all"\? You only asked to tidy\./);
  assert.match(refused.told, /safety check stopped the click/);
  const allowed = await run({ verdict: "stop", reason: "" }, { ok: true, result: "continue" });
  assert.equal(allowed.clicked, true);
});

test("the user moves the mouse to the card: their yes still counts, for that control only", async () => {
  const run = async (later) => {
    const desk = new FakeDesk();
    let label = "Delete all";
    desk.axAt = async () => ({ ok: true, element: { role: "AXButton", title: label } });
    desk.review = async (spec) => {
      if (!spec.approve) return { ok: true, result: "elapsed" };
      desk.emit("user", { kind: "mouse", t: 1 });
      label = later;
      return { ok: true, result: "continue" };
    };
    const brain = model(["click 5,5", "done"]);
    await session(desk, brain, { judge: async () => ({ verdict: "stop", reason: "" }), options: { resumeAfterMs: 60 } }).run({ task: "tidy the list" });
    return { ops: desk.ops(), moves: desk.requests.filter((request) => request.op === "move"), told: brain.told(1) };
  };
  const same = await run("Delete all");
  assert.ok(same.ops.includes("click"));
  assert.deepEqual([same.moves[1].x, same.moves[1].y], [same.moves[0].x, same.moves[0].y], "back to the control first");
  const other = await run("Delete account");
  assert.equal(other.ops.includes("click"), false);
  assert.match(other.told, /not at that place any more/);
});

test("after a no, a bare click is not aimed at the control the card asked about", async () => {
  const desk = new FakeDesk();
  const asked = [];
  desk.axAt = async (x, y) => { asked.push([x, y]); return { ok: true, element: { role: "AXButton", title: x > 100 ? "Plain" : "Delete all" } }; };
  desk.review = async (spec) => (spec.approve ? { ok: false, code: "review_cancelled", pointer: { x: 300, y: 200 } } : { ok: true, result: "elapsed" });
  await session(desk, model(["click 5,5", "click", "done"]), { judge: async () => ({ verdict: "stop", reason: "" }) }).run({ task: "tidy the list" });
  assert.deepEqual(asked.at(-1), [300, 200], "the next click is checked where the pointer really is");
});

test("an allowed Return is pressed only while the same button is still the default", async () => {
  const run = async (later) => {
    const desk = new FakeDesk();
    let title = "Empty Trash";
    desk.focus = async () => ({ ok: true, app: "Finder", defaultButton: title ? { role: "AXButton", title, frame: { x: 10, y: 10, w: 20, h: 10 } } : null });
    desk.review = async (spec) => {
      if (!spec.approve) return { ok: true, result: "elapsed" };
      title = later;
      return { ok: true, result: "continue" };
    };
    await session(desk, model(["key enter", "done"]), { judge: async () => ({ verdict: "stop", reason: "" }), options: { resumeAfterMs: 60 } }).run({ task: "look around" });
    return desk.ops().includes("key");
  };
  assert.equal(await run("Empty Trash"), true);
  assert.equal(await run("Delete Disk"), false);
  assert.equal(await run(null), false);
});

test("a spoken yes or no answers the card; other words change the task", async () => {
  const run = async (words) => {
    const desk = new FakeDesk();
    let settle, control;
    const decided = [];
    desk.axAt = async () => ({ ok: true, element: { role: "AXButton", title: "Delete all" } });
    desk.decide = async (yes) => { decided.push(yes); settle(yes ? { ok: true, result: "continue" } : { ok: false, code: "review_cancelled" }); return { ok: true }; };
    desk.review = async (spec) => {
      if (!spec.approve) return { ok: true, result: "elapsed" };
      setTimeout(() => { control.steer(words, { spoken: true }); if (!decided.length) settle({ ok: false, code: "not_approved" }); }, 5);
      return new Promise((resolve) => { settle = resolve; });
    };
    control = session(desk, model(["click 5,5", "done"]), { judge: async () => ({ verdict: "stop", reason: "" }) });
    await control.run({ task: "tidy the list" });
    return { decided, clicked: desk.ops().includes("click") };
  };
  for (const words of ["Yes.", "Yeah, go ahead", "Sure, do it please"]) assert.deepEqual(await run(words), { decided: [true], clicked: true }, words);
  for (const words of ["No.", "No, don't do that", "Not now"]) assert.deepEqual(await run(words), { decided: [false], clicked: false }, words);
  for (const words of ["Okay", "Yes but only the old ones", "No, the other list"]) assert.deepEqual((await run(words)).decided, [], words);
});

test("Return on a dialog with a risky default button is reviewed like a click", async () => {
  const desk = new FakeDesk();
  desk.focus = async () => ({ ok: true, app: "Finder", defaultButton: { role: "AXButton", title: "Empty Trash", frame: { x: 10, y: 10, w: 20, h: 10 } } });
  desk.review = async (spec) => { desk.reviewed = spec; return { ok: false, code: "review_cancelled" }; };
  const brain = model(["key enter", "done"]);
  await session(desk, brain).run({ task: "look around" });
  assert.deepEqual([desk.reviewed.x, desk.reviewed.y], [20, 15]);
  assert.ok(!desk.ops().includes("key"));
  desk.focus = async () => ({ ok: true });
  await session(desk, model(["key enter\ndone"])).run({ task: "t" });
  assert.ok(desk.ops().includes("key"));
});

test("the safety judge reads OK and STOP, and an answer that never comes decides nothing", async () => {
  const judge = (answer, timeoutMs = 500) => createSafetyJudge({ timeoutMs, async *stream({ messages }) { judge.asked = messages; if (answer == null) await wait(2000); yield { text: answer }; } });
  assert.deepEqual(await judge("OK")({ request: "send it", action: "click Send" }), { verdict: "ok", reason: "" });
  assert.deepEqual(await judge("STOP: This deletes the folder.")({ request: "x", action: "y" }), { verdict: "stop", reason: "This deletes the folder." });
  assert.equal((await judge("maybe")({ request: "x", action: "y" })).verdict, "unknown");
  assert.equal((await judge(null, 30)({ request: "x", action: "y" })).verdict, "unknown");
  assert.match(judge.asked[1].content[0].text, /What the user asked for: x/);
});

// ---- hearing and host

test("sound is cut at pauses, and silence is never sent on", async () => {
  const pieces = [];
  const hearing = createHearing({ transcribe: async (pcm) => { pieces.push(pcm.length); return `piece ${pieces.length}`; }, onText: (text) => pieces.push(text) });
  const chunk = (level) => { const pcm = Buffer.alloc(3200); for (let index = 0; index < 1600; index += 1) pcm.writeInt16LE(Math.round(Math.sin(index / 5) * level), index * 2); return pcm.toString("base64"); };
  for (let index = 0; index < 20; index += 1) hearing.push(chunk(0));
  for (let index = 0; index < 8; index += 1) hearing.push(chunk(6000));
  for (let index = 0; index < 7; index += 1) hearing.push(chunk(0));
  await hearing.idle();
  assert.equal(pieces.length, 2);
  assert.equal(pieces[1], "piece 1");
  hearing.close();
});

test("ask: the run waits for the user's answer, and the model gets it with the next picture", async () => {
  const desk = new FakeDesk();
  const brain = model(["click 1,1\nask Which Sam? | Sam Rivera | Sam Lee\nclick 9,9", "done Wrote to him"]);
  const events = [];
  const live = session(desk, brain, { onEvent: (event) => { events.push(event); if (event.type === "question") setTimeout(() => live.steer("Rivera", { spoken: true }), 60); } });
  const result = await live.run({ task: "tell Sam" });
  assert.equal(result.status, "done");
  assert.deepEqual(events.find((event) => event.type === "question"), { type: "question", text: "Which Sam?", choices: ["Sam Rivera", "Sam Lee"] });
  assert.match(brain.told(1), /You asked: "Which Sam\?" The user answered: "Rivera"\. \(These words were spoken/);
  assert.equal(desk.ops().filter((op) => op === "click").length, 1, "nothing after the question runs");
});

test("ask: with nobody there it goes on at once and is told so", async () => {
  const brain = model(["ask Which Sam?", "fail Which Sam do you mean?"]);
  const result = await session(new FakeDesk(), brain, { options: { askMs: 0 } }).run({ task: "tell Sam" });
  assert.equal(result.status, "failed");
  assert.match(brain.told(1), /Nobody can answer now/);
});

function host(extra = {}) {
  const desks = [];
  const brain = extra.brain || model(["click 1,1\ndone did it"]);
  const made = createLiveHost({
    helperPath: () => "/fake/helper",
    createModel: () => ({ ...brain, warm: async () => { made.warmed = (made.warmed || 0) + 1; } }),
    Desk: class extends FakeDesk { constructor(options) { super(); this.options = options; desks.push(this); Object.assign(this, extra.desk); } },
    ...extra.host,
  });
  return { host: made, desks, brain };
}

test("host: the screen is ready before the run, and one run at a time", async () => {
  const { host: live, desks, brain } = host();
  assert.equal(live.prewarm(), true);
  live.prewarm();
  assert.equal(desks.length, 1);
  assert.equal(live.warmed, 1);
  const events = [];
  live.onEvent((event) => events.push(event.type));
  let picture = null;
  const run = live.run({ task: "t" }, { model: brain, beforeRelease: (result) => { picture = [result.status, desks[0].stopped]; } });
  assert.equal(live.active(), true);
  assert.equal((await live.run({ task: "u" }, { model: brain })).status, "already_running");
  const result = await run;
  assert.equal(result.status, "done");
  assert.equal(desks.length, 1, "the warm helper is the one used");
  assert.deepEqual(picture, ["done", undefined], "the last picture is still there for the caller");
  assert.equal(desks[0].stopped, true);
  assert.deepEqual([events[0], events.at(-1)], ["started", "finished"]);
  assert.equal(live.active(), false);
  assert.equal(live.steer("x"), false);
});

test("host: an unused helper is let go, and marks stay after a run", async () => {
  const { host: live, desks } = host();
  live.prewarm();
  live.cool();
  assert.equal(desks[0].stopped, true);
  const pointing = host({ brain: model(["circle 5,5 4\ndone"]) });
  await pointing.host.run({ task: "show me" }, { model: pointing.brain });
  assert.ok(pointing.desks[0].lingered > 1000);
  pointing.host.clearMarks();
  assert.equal(pointing.desks[0].stopped, true);
});

test("host: a recorded run leaves a movie and its log", async () => {
  const folder = temp();
  const desk = { async record(file) { fs.writeFileSync(file, "movie"); return { ok: true, path: file }; }, async stopRecording() { return { ok: true }; } };
  const { host: live, brain } = host({ desk, host: { getSettings: () => ({ liveRecordings: true, liveRecordingFolder: folder, liveSafetyCheck: false }) } });
  const result = await live.run({ task: "record me" }, { model: brain });
  assert.ok(fs.existsSync(result.recording.file));
  const log = fs.readFileSync(result.recording.log, "utf8").trim().split("\n").map((line) => JSON.parse(line));
  assert.deepEqual(log.filter((entry) => ["task", "action", "end"].includes(entry.type)).map((entry) => entry.text || entry.line || entry.status), ["record me", "click 1,1", "done"]);
  assert.equal(fs.statSync(result.recording.log).mode & 0o777, 0o600);
});

test("host: typing for it arrives as events, and stops with the run", async () => {
  const calls = [];
  const { host: live, desks, brain } = host({ desk: { async captureKeys(on) { calls.push(on); return { ok: true }; } }, brain: model(["sleep 60\ndone"], { lineDelayMs: 40 }) });
  const typed = [];
  live.onEvent((event) => { if (event.type === "typed") typed.push(event.text); });
  const run = live.run({ task: "t" }, { model: brain });
  await wait(10);
  assert.equal(await live.captureKeys(true), true);
  desks[0].emit("typed", { text: "h" });
  await run;
  assert.deepEqual(typed, ["h"]);
  assert.deepEqual(calls, [true, false]);
  assert.equal(await live.captureKeys(true), false, "nothing to type to without a run");
});

test("host: with Accessibility off nothing starts, and the run says which switch it is", async () => {
  const { host: live, brain } = host({ desk: { accessibility: false } });
  const events = [];
  live.onEvent((event) => events.push(event.type));
  const result = await live.run({ task: "t" }, { model: brain });
  assert.deepEqual([result.status, result.code], ["error", "accessibility"]);
  assert.deepEqual(events, ["started", "finished"]);
  assert.equal(live.active(), false);
  assert.equal(brain.calls?.length || 0, 0, "the model is never asked");
});


test("local launches accept known app names, not paths, conditions or ambiguous prefixes", () => {
  const { launchRequest } = require("../src/launch");
  for (const phrase of ["Open", "Open a tab", "Open Notes or Safari", "Open Notes if it is installed", "Open Notes.txt", "Open Notes/recipes", "Open -a Terminal", "Don't open Mail", "Open Notes and actually wait", "Open Safari; close it", "Open https://example.org"]) {
    assert.equal(launchRequest(phrase), null, phrase);
  }
  assert.deepEqual(launchRequest("Could you please open Chrome?"), { name: "Google Chrome", only: true });
  assert.deepEqual(launchRequest("Open Visual Studio Code and find settings"), { name: "Visual Studio Code", only: false });
});

test("a direct launch needs neither a picture nor a model answer, and reports OS failures", async () => {
  for (const ok of [true, false]) {
    const desk = new FakeDesk(), brain = model(["fail unexpected"]);
    let opened = 0;
    desk.waitForFrame = () => { throw Error("unexpected capture"); };
    desk.latestFrame = () => null;
    desk.openApp = async name => { opened++; assert.equal(name, "Google Chrome"); return ok ? { ok } : { ok, code: "app_missing", error: "Missing app" }; };
    const result = await session(desk, brain, { options: { quickLaunch: true } }).run({ task: "Open Chrome" });
    assert.equal(result.status, ok ? "done" : "error");
    assert.equal(result.summary, ok ? "Opened Google Chrome." : "Missing app");
    assert.equal(opened, 1);
    assert.equal(brain.calls.length, 0);
  }
});

test("open the app during speech, wait for the final words, then keep working without relaunching", async () => {
  const desk = new FakeDesk(), tasks = new LiveTasks();
  const brain = model(["open Notes\ntext milk and eggs\ndone written"]);
  const live = session(desk, brain, { tasks, options: { quickLaunch: true } });
  const run = live.run({ task: "Open Notes", listening: true });
  await wait(155);
  assert.deepEqual(desk.ops(), ["open"]);
  live.hear("Open Notes and write milk");
  await wait(25);
  assert.equal(brain.calls.length, 0);
  live.hear("Open Notes and write milk and eggs", { final: true, spoken: true });
  const result = await run;
  assert.equal(result.status, "done");
  assert.equal(result.timing.actions, 2);
  assert.deepEqual(desk.ops().filter(op => op !== "release"), ["open", "text"]);
  assert.match(brain.told(0), /already opened Notes/);
  assert.equal(tasks.get(result.taskId).request, "Open Notes and write milk and eggs");
});

test("a changed transcript, stop or silence during preparation never sends the stale request", async () => {
  for (const action of ["correct", "stop", "silence"]) {
    const desk = new FakeDesk(), brain = model(["fail unexpected"]);
    const live = session(desk, brain, { options: { quickLaunch: true, silenceMs: 200 } });
    const run = live.run({ task: "Open Notes", listening: true });
    await wait(10);
    if (action === "correct") live.hear("Open Calendar", { final: true });
    if (action === "stop") live.stop();
    const result = await run;
    assert.equal(brain.calls.length, 0);
    assert.equal(result.status, action === "correct" ? "done" : "stopped");
    assert.deepEqual(desk.requests.filter(q => q.op === "open").map(q => q.name), action === "stop" ? [] : [action === "correct" ? "Calendar" : "Notes"]);
  }
});

test("final speech received during helper startup wins over an old guess", async () => {
  let start;
  const ready = new Promise(resolve => { start = resolve; });
  const { host: live, desks, brain } = host({ desk: { start() { return ready; } }, host: { getSettings: () => ({ quickLaunch: true }) } });
  const run = live.run({ task: "Open Notes", listening: true }, { model: brain });
  live.hear("Open Calendar");
  live.hear("Open Mail", { final: true, spoken: true });
  start({ picture: desks[0].picture });
  const result = await run;
  assert.equal(result.summary, "Opened Mail.");
  assert.equal(brain.calls.length, 0);
  assert.deepEqual(desks[0].requests.filter(q => q.op === "open").map(q => q.name), ["Mail"]);
});

test("a late recognizer correction during launch uses the final task and never repeats the open", async () => {
  const desk = new FakeDesk(), brain = model(["text actual answer\ndone written"]);
  const live = session(desk, brain, { options: { quickLaunch: true } });
  desk.openApp = async name => {
    desk.requests.push({ op: "open", name });
    live.hear("Open Notes and write the actual answer", { final: true });
    return { ok: true };
  };
  const result = await live.run({ task: "Open Notes and", listening: true });
  assert.equal(result.status, "done");
  assert.match(brain.calls[0][0].content, /write the actual answer/);
  assert.deepEqual(desk.ops().filter(op => op !== "release"), ["open", "text"]);
});

test("a local launch accounts for the first matching open and later commands can repeat", async () => {
  const desk = new FakeDesk();
  const brain = model(["open Chrome\nopen Chrome\nkey cmd+w\ndone finished"]);
  const result = await session(desk, brain, { options: { quickLaunch: true } }).run({ task: "Open Chrome and read the title" });
  assert.equal(result.status, "done");
  assert.deepEqual(desk.ops().filter(op => op !== "release"), ["open", "open", "key"]);
});

test("a compound launch permits repeated closes on changing screens", async () => {
  const desk = new FakeDesk();
  const brain = model(["open Chrome\nkey cmd+w\nlook", "key cmd+w\nkey cmd+w\ndone closed"]);
  const result = await session(desk, brain, { options: { quickLaunch: true } }).run({ task: "Open Chrome and close one tab" });
  assert.equal(result.status, "done");
  assert.deepEqual(desk.ops().filter(op => op !== "release"), ["open", "key", "key", "key"]);
});

function liveTarget() {
  const desk = new FakeDesk(), brain = model(["done finished"]);
  const frame = { x: 10, y: 20, w: 60, h: 20 };
  const element = { role: "Button", label: "Settings", frame };
  const tree = { ok: true, pid: 42, app: "Mail", elements: [element] };
  desk.tree = async () => tree;
  desk.axAt = async () => ({ ok: true, element: { role: "AXButton", pid: 42, title: "Settings", frame } });
  const live = session(desk, brain, { options: { quickLaunch: true, silenceMs: 2000 } });
  return { desk, brain, live, element, tree, clicks: () => desk.requests.filter(a => a.op === "click") };
}

test("one exact speech click before the final words across model adapters, no second dispatch", async () => {
  for (const task of ["Click Settings", "Open Mail and click Settings"]) {
    const { desk, brain, live, clicks } = liveTarget();
    const run = live.run({ task, listening: true });
    for (let i = 0; !clicks().length && i < 100; ++i) await wait(5);
    assert.equal(clicks().length, 1);
    assert.equal(clicks()[0].expectedX, 40);
    assert.equal(clicks()[0].expectedY, 30);
    live.hear(task + " button.", { final: true, spoken: true });
    assert.equal((await run).status, "done");
    assert.equal(brain.calls.length, 0);
    assert.equal(clicks().length, 1);
    assert.equal(desk.ops().includes("open"), task.startsWith("Open"));
  }
});

test("ambiguous, disabled, clipped, changed or dangerous controls never get an early click", async () => {
  for (const set of [
    ({ tree, element }) => tree.elements.push({ ...element }),
    ({ tree }) => tree.cut = true,
    ({ element }) => element.disabled = true,
    ({ element }) => element.label = "Settings for Mail",
    ({ element }) => element.frame.w = 0,
    ({ desk }) => desk.axAt = async () => ({ ok: true, element: { pid: 77, role: "AXButton", title: "Settings" } }),
    ({ desk }) => desk.axAt = async () => ({ ok: true, element: { pid: 42, role: "AXButton", title: "Delete" } }),
    ({ desk }) => desk.tree = async () => { throw Error("offline") },
  ]) {
    const t = liveTarget();
    set(t);
    const run = t.live.run({ task: "Click Settings", listening: true });
    await wait(145);
    assert.equal(t.clicks().length, 0);
    assert.equal(t.brain.calls.length, 0);
    t.live.hear("Click Settings", { final: true, spoken: true });
    await run;
    assert.equal(t.brain.calls.length, 1, "ordinary model fallback");
  }
});

test("correction, mouse takeover and stop during lookup cancel a pending speech click", async () => {
  for (const action of ["correction","mouse","stop"]) {
    const { desk, live, clicks } = liveTarget();
    const run = live.run({ task: "Click Settings", listening: true });
    await wait(20);
    if (action === "correction") live.hear("Click Settings, actually don't");
    if (action === "mouse") desk.emit("user", { kind: "mouse" });
    if (action === "stop") live.stop();
    await wait(115);
    live.stop();
    await run;
    assert.equal(clicks().length, 0, action);
  }
});

test("after a layout shift, reacquire once and only click the newly verified center", async () => {
  const { desk, live, element, clicks } = liveTarget();
  let moves = 0;
  desk.onRequest = action => { if (action.op === "move" && ++moves === 1) element.frame.x += 80 };
  const run = live.run({ task: "Click Settings", listening: true });
  await wait(270);
  live.hear("Click Settings", { final: true });
  await run;
  assert.deepEqual(desk.requests.filter(a => a.op === "move").map(a => a.x), [40, 120, 7], "re-aim and restore the pointer");
  assert.deepEqual(clicks().map(a => a.expectedX), [120]);
});

test("a missed click is retryable while a lost close acknowledgement pauses", async () => {
  for (const [command, op, code, attempts] of [["click 80,70","click","target_moved",2],["key cmd+w","key","timeout",1]]) {
    let count = 0;
    const desk = new FakeDesk(), brain = model([command, command + "\ndone ok"]);
    desk.onRequest = a => a.op === op && ++count === 1 ? { ok: false, code, error: code } : undefined;
    const result = await session(desk, brain).run({task: op === "key" ? "Close one tab" : "Click once"});
    assert.equal(count, attempts);
    assert.equal(result.status, attempts === 1 ? "paused" : "done");
  }
});

test("a complete direct navigation click needs no model, partial speech or extra frame wait", async () => {
  const { desk, brain, live, clicks } = liveTarget();
  desk.waitForFrame = async () => { throw Error("unnecessary capture") };
  const result = await live.run({task:"Click Settings"});
  assert.equal(result.status,"done");
  assert.equal(brain.calls.length,0);
  assert.equal(clicks().length,1);
});

test("a verified click followed by a longer spoken instruction runs the remaining steps once", async () => {
  const { desk, live, clicks, brain } = liveTarget();
  brain.stream = model(["text travel\ndone typed"]).stream;
  const run = live.run({task:"Click Settings",listening:true});
  await wait(140);
  live.hear("Click Settings and type travel", {final:true,spoken:true});
  assert.equal((await run).status,"done");
  assert.equal(clicks().length,1);
  assert.deepEqual(desk.requests.filter(a => a.op === "text").map(a=>a.text),["travel"]);
});

test("standalone answers arrive before capture starts and cannot become input", async () => {
  const events = [], tasks = new LiveTasks();
  tasks.remember("Use short answers.");
  let start;
  const ready = new Promise(resolve => { start = resolve; });
  const brain = model([async function* (messages) {
    assert.equal(messages.length, 2);
    assert.match(messages[0].content, /Use short answers/);
    assert.match(messages[0].content, /Give examples/);
    assert.deepEqual(messages[1].content, [{ type: "text", text: "Explain photosynthesis." }]);
    yield { text: "<thi" };
    yield { text: "nk>hidden\nkey cmd+w</thi" };
    assert.deepEqual(events, []);
    yield { text: "nk>Plants" };
    assert.deepEqual(events, ["Plants"]);
    yield { text: " use light.\nkey cmd+w\nclick 5,5" };
  }]);
  const { host: live, desks } = host({
    desk: { start: () => ready, waitForFrame: () => assert.fail("unnecessary capture") },
    host: { tasks, getSettings: () => ({ quickLaunch: true, liveInstructions: "Give examples." }) },
  });
  const result = await live.run({ task: "Explain photosynthesis." }, {
    model: brain, onEvent: e => { if (e.type === "answer") events.push(e.text); },
  });
  start({ picture: desks[0].picture });
  assert.equal(result.summary, "Plants use light.\nkey cmd+w\nclick 5,5");
  assert.equal(result.timing.actions, 0);
  assert.deepEqual(desks[0].requests, []);
  assert.equal(tasks.get(result.taskId).state, "done");
  assert.doesNotMatch(JSON.stringify(tasks.list()), /hidden/);
  live.dispose();
});

test("quick answers stay away from personal, screen, live and multi-part requests", () => {
  const { directQuestion, arithmetic } = require("../src/answers");
  for (const q of ["What is photosynthesis?", "Explain gravity.", "How does a compass work?", "Why is the sky blue?", "What’s 6 times 7?"]) {
    assert.equal(directQuestion(q), true, q);
  }
  for (const q of ["What is my name?", "What is this?", "What's on the screen?", "Explain the selected code", "Close one tab",
    "What is the latest score?", "Explain physics then open Notes", "What is 2+2 and write the answer in Notes?",
    "What is 2 + 2? Send the result", "Explain what they said", "Open Mail", "What time is it?", "How do I change the volume?"]) {
    assert.equal(directQuestion(q), false, q);
  }
  assert.equal(arithmetic("what's 5 times -7?"), "-35");
  assert.equal(arithmetic("12 ÷ 3"), "4");
  for (const text of ["1/0", "3 ÷ 2", "1+2; click 10,20", "1/2/2026", "3 + 4 then 5"]) assert.equal(arithmetic(text), null);
});

test("exact arithmetic uses neither the screen nor a model call", async () => {
  const desk = new FakeDesk();
  desk.waitForFrame = () => assert.fail("no frame needed");
  const brain = model(["key cmd+w"]);
  const result = await session(desk, brain, { options: { quickLaunch: true } }).run({ task: "What is 21 plus 21?" });
  assert.equal(result.summary, "42");
  assert.equal(brain.calls.length, 0);
  assert.deepEqual(desk.ops(), []);
});

test("stopping an answer clears any partial text and cannot report a success", async () => {
  let run;
  const events = [];
  const brain = model([async function* () {
    yield { text: "Halfway" };
    run.stop();
    yield { text: " not shown" };
  }]);
  run = session(new FakeDesk(), brain, { options: { quickLaunch: true }, onEvent: e => { if (e.type === "answer") events.push(e.text); } });
  const result = await run.run({ task: "What is gravity?" });
  assert.equal(result.status, "stopped");
  assert.deepEqual(events, ["Halfway", ""]);
});

test("steering an answer starts desktop control only after the helper is ready", async () => {
  let run;
  const desk = new FakeDesk();
  const brain = model([async function* () {
    yield { text: "Partial" };
    run.steer("Open Mail instead");
  }, "open Mail\ndone Opened."]);
  run = session(desk, brain, { options: { quickLaunch: true } });
  const result = await run.run({ task: "What is gravity?" });
  assert.equal(result.summary, "Opened.");
  assert.match(brain.told(1), /Open Mail instead/);
  assert.deepEqual(desk.ops(), ["open", "release"]);
});

test("a question about the screen keeps vision and previews terminal prose only", async () => {
  const desk = new FakeDesk(), events = [];
  desk.frame.path = "synthetic.jpg";
  const brain = model([async function* (messages) {
    assert.ok(messages.at(-1).content.some(p => p.type === "image_url"));
    yield { text: "do" };
    yield { text: "ne The filename" };
    assert.deepEqual(events, ["The filename"]);
    yield { text: " is demo.txt.\n" };
  }]);
  const result = await session(desk, brain, { readImage: async () => Buffer.from("synthetic"),
    options: { quickLaunch: true }, onEvent: e => { if (e.type === "answer") events.push(e.text); } }).run({ task: "What is on my screen?" });
  assert.equal(result.summary, "The filename is demo.txt.");
});

test("scrolling the answer does not restart a model or leak queued actions into a text stream", async () => {
  const desk = new FakeDesk(), tasks = new LiveTasks();
  let run;
  const brain = model([async function* () {
    yield { text: "Answer" };
    desk.emit("user", { kind: "scroll" });
    run.queue("Open Mail");
    yield { text: " continues." };
  }, "open Mail\ndone Opened."]);
  run = session(desk, brain, { tasks, options: { quickLaunch: true } });
  const result = await run.run({ task: "Explain a rainbow." });
  assert.deepEqual(result.tasks.map(task => task.summary), ["Answer continues.", "Opened."]);
  assert.equal(brain.calls.length, 2);
  assert.deepEqual(desk.ops(), ["open", "release"]);
});

test("a failed answer clears its preview before reporting an error", async () => {
  const events = [];
  const brain = model([async function* () {
    yield { text: "Partial" };
    throw Object.assign(new Error("invalid account"), { status: 401 });
  }]);
  const result = await session(new FakeDesk(), brain, { options: { quickLaunch: true },
    onEvent: e => { if (e.type === "answer") events.push(e.text); } }).run({ task: "What is gravity?" });
  assert.equal(result.code, "auth");
  assert.deepEqual(events, ["Partial", ""]);
});
