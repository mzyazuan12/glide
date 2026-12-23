const assert = require("node:assert/strict");
const test = require("node:test");
const { EventEmitter } = require("node:events");
const { parseLine, moveDurationMs } = require("../src/grammar");
const { LineStream } = require("../src/line-stream");
const { LiveControlSession } = require("../src/loop");

const PICTURE = { w: 1280, h: 800 };

test("grammar: moves, clicks and offsets in picture pixels", () => {
  assert.deepEqual(parseLine("move 640,300", { picture: PICTURE }), { kind: "action", op: "move", x: 640, y: 300, speed: null });
  assert.deepEqual(parseLine("move 640, 300 fast", { picture: PICTURE }), { kind: "action", op: "move", x: 640, y: 300, speed: Infinity });
  assert.deepEqual(parseLine("move +20,-5", { picture: PICTURE }), { kind: "action", op: "moveBy", dx: 20, dy: -5, speed: null });
  assert.match(parseLine("move 2000,10", { picture: PICTURE }).error, /outside the picture/);
  assert.deepEqual(parseLine("click 10,20 right", { picture: PICTURE }), { kind: "action", op: "click", point: { x: 10, y: 20 }, button: "right", count: 1 });
  assert.deepEqual(parseLine("double 5,5", { picture: PICTURE }), { kind: "action", op: "click", point: { x: 5, y: 5 }, button: "left", count: 2 });
  assert.deepEqual(parseLine("click", { picture: PICTURE }), { kind: "action", op: "click", point: null, button: "left", count: 1 });
  assert.deepEqual(parseLine("drag 1,2 3,4 100", { picture: PICTURE }), { kind: "action", op: "drag", from: { x: 1, y: 2 }, to: { x: 3, y: 4 }, ms: 100 });
  assert.deepEqual(parseLine("scroll 400 at 100,100", { picture: PICTURE }), { kind: "action", op: "scroll", dy: 400, dx: 0, at: { x: 100, y: 100 } });
  assert.deepEqual(parseLine("nudge 15,-3"), { kind: "action", op: "nudge", dx: 15, dy: -3 });
  assert.deepEqual(parseLine("scroll 0,3000", { picture: PICTURE }), { kind: "action", op: "scroll", dy: 3000, dx: 0, at: null });
  assert.deepEqual(parseLine("scroll -200", { picture: PICTURE }), { kind: "action", op: "scroll", dy: -200, dx: 0, at: null });
});

test("grammar: keys, holds, text and control lines", () => {
  assert.deepEqual(parseLine("key cmd+shift+t"), { kind: "action", op: "key", key: "t", mods: ["cmd", "shift"] });
  assert.deepEqual(parseLine("key enter"), { kind: "action", op: "key", key: "return", mods: [] });
  assert.deepEqual(parseLine("key esc"), { kind: "action", op: "key", key: "escape", mods: [] });
  assert.match(parseLine("key hyper+x").error, /Unknown modifier/);
  assert.deepEqual(parseLine("hold w 400"), { kind: "action", op: "hold", key: "w", ms: 400 });
  assert.deepEqual(parseLine("let w"), { kind: "action", op: "let", key: "w" });
  assert.deepEqual(parseLine("text hello, world\\n"), { kind: "action", op: "text", text: "hello, world\n" });
  assert.deepEqual(parseLine('text "  spaced  "'), { kind: "action", op: "text", text: "  spaced  " });
  assert.deepEqual(parseLine("sleep 250"), { kind: "action", op: "sleep", ms: 250 });
  assert.deepEqual(parseLine("look"), { kind: "look" });
  assert.deepEqual(parseLine("done Opened the page."), { kind: "done", text: "Opened the page." });
  assert.deepEqual(parseLine("fail confirm: send the email"), { kind: "fail", text: "confirm: send the email" });
  assert.deepEqual(parseLine("# thinking"), { kind: "skip" });
  assert.deepEqual(parseLine("```"), { kind: "skip" });
  assert.deepEqual(parseLine("1. key enter"), { kind: "action", op: "key", key: "return", mods: [] });
  assert.match(parseLine("I will click the button").error, /Unknown command/);
  assert.match(parseLine("release now").error, /no arguments/);
});

test("move timing: instant, preset and explicit speed", () => {
  assert.equal(moveDurationMs(500, Infinity), 0);
  assert.equal(moveDurationMs(500, 1000), 500);
  assert.ok(moveDurationMs(600, null, "balanced") <= 320);
  assert.equal(moveDurationMs(600, null, "fast"), 0);
  assert.equal(moveDurationMs(0.2, null), 0);
});

test("line stream yields each line as soon as its newline arrives", () => {
  const stream = new LineStream();
  assert.deepEqual(stream.push("move 1,"), []);
  assert.deepEqual(stream.push("2\nclick\nte"), ["move 1,2", "click"]);
  assert.deepEqual(stream.push("xt hi"), []);
  assert.deepEqual(stream.flush(), ["text hi"]);
  const think = new LineStream();
  assert.deepEqual(think.push("<think>\nplan\n</think>\nclick\n"), ["click"]);
});

// A simulated screen: records every request with the time it ran.
class FakeDesk extends EventEmitter {
  constructor() {
    super();
    this.requests = [];
    this.clock = 0;
    this.frame = { seq: 1, t: 0, path: null, cursor: { x: 0, y: 0 }, change: 0.5, receivedAt: Date.now() };
    this.picture = { w: 1280, h: 800 };
    this.display = { x: 0, y: 0, w: 1280, h: 800 };
    this.armed = null;
  }
  start() { return Promise.resolve({ picture: this.picture, display: this.display }); }
  arm(on) { this.armed = on; }
  cancel() { this.cancelled = (this.cancelled || 0) + 1; }
  latestFrame() { return this.frame; }
  async waitForFrame() {
    this.frame = { ...this.frame, seq: this.frame.seq + 1, t: ++this.clock, receivedAt: Date.now() };
    return this.frame;
  }
  async request(payload) {
    this.requests.push({ ...payload, at: Date.now() });
    if (this.onRequest) return this.onRequest(payload);
    return { ok: true, t: ++this.clock };
  }
  toPoint(x, y) { return { x, y }; }
  toPicture(point) { return { x: point.x, y: point.y }; }
  pointsPerPixel() { return 1; }
}

function scriptedModel(replies, { lineDelayMs = 30 } = {}) {
  const calls = [];
  return {
    calls,
    async *stream({ messages, signal }) {
      calls.push(messages);
      const reply = replies[Math.min(calls.length - 1, replies.length - 1)];
      for (const line of reply.split("\n")) {
        if (signal?.aborted) return;
        await new Promise((resolve) => setTimeout(resolve, lineDelayMs));
        yield { text: `${line}\n` };
      }
    },
  };
}

test("loop runs the first command while the model is still writing", async () => {
  const desk = new FakeDesk();
  const model = scriptedModel(["click 100,100\nsleep 1\nsleep 1\nsleep 1\nsleep 1\ndone clicked"], { lineDelayMs: 60 });
  const session = new LiveControlSession({ desk, model, options: { maxSeconds: 10 } });
  const started = Date.now();
  const result = await session.run({ task: "click it" });
  assert.equal(result.status, "done");
  assert.equal(result.summary, "clicked");
  const click = desk.requests.find((request) => request.op === "click");
  assert.ok(click, "click ran");
  // The click ran long before the model finished its six lines (~360 ms).
  assert.ok(click.at - started < 250, `click ran after ${click.at - started} ms`);
  assert.equal(desk.armed, false, "user watch is disarmed at the end");
  assert.ok(desk.requests.some((request) => request.op === "release"), "holds released at the end");
});

test("a failed line skips the rest of the reply and reports it with the next picture", async () => {
  const desk = new FakeDesk();
  desk.onRequest = (payload) => payload.op === "key" ? { ok: false, code: "unknown_key", error: "Unknown key" } : { ok: true, t: ++desk.clock };
  const model = scriptedModel(["key nosuchkey\ntext should-not-type", "done ok"]);
  const session = new LiveControlSession({ desk, model, options: { maxSeconds: 10 } });
  const result = await session.run({ task: "t" });
  assert.equal(result.status, "done");
  assert.ok(!desk.requests.some((request) => request.op === "text"), "rest of the reply was skipped");
  const second = model.calls[1];
  const header = second.at(-1).content[0].text;
  assert.match(header, /failed: Unknown key/);
});

test("a parse error stops the reply and the model sees why", async () => {
  const desk = new FakeDesk();
  const model = scriptedModel(["I will now click\nclick 1,1", "done fine"]);
  const session = new LiveControlSession({ desk, model, options: { maxSeconds: 10 } });
  const result = await session.run({ task: "t" });
  assert.equal(result.status, "done");
  assert.ok(!desk.requests.some((request) => request.op === "click"));
  assert.match(model.calls[1].at(-1).content[0].text, /Unknown command "i"/);
});

test("the user's keyboard stops the reply; their mouse stops only what needs the pointer", async () => {
  const takenBy = async (kind) => {
    const desk = new FakeDesk();
    desk.onRequest = async (payload) => {
      if (payload.op === "key") desk.emit("user", { kind, t: 40 });
      return { ok: true, t: ++desk.clock };
    };
    const model = scriptedModel(["key a\ntext words it is typing\nclick 200,200\ntext more", "done resumed"], { lineDelayMs: 5 });
    const session = new LiveControlSession({ desk, model, options: { maxSeconds: 10, resumeAfterMs: 50 } });
    const result = await session.run({ task: "t" });
    assert.equal(result.status, "done");
    assert.equal(result.timing.interruptions, 1);
    return { ops: desk.requests.map((request) => request.text || request.op), told: model.calls[1].at(-1).content[0].text };
  };
  const typed = await takenBy("key");
  assert.ok(!typed.ops.some((op) => /words|more|click/.test(op)), "nothing queued ran after the user typed");
  assert.match(typed.told, /The user was typing, so "text words it is typing"/);
  const moved = await takenBy("mouse");
  assert.ok(moved.ops.includes("words it is typing"), "typing goes on under a moving mouse");
  assert.ok(!moved.ops.some((op) => /more|click/.test(op)), "the click and what follows give way");
  assert.match(moved.told, /The user moved the mouse, so "click 200,200"/);
  assert.match(moved.told, /2 of 3 commands ran|2 of 4 commands ran/);
});

test("long text is typed while it is written, exactly once and in order", async () => {
  const desk = new FakeDesk();
  const words = "The quick brown fox jumps over the lazy dog. Then it \\\\ rests.  ";
  const model = { calls: 0, async *stream() {
    if (model.calls++) { yield { text: "done ok\n" }; return; }
    for (const piece of `text ${words}\ntext "quoted words stay whole"\nkey enter\n`.match(/[\s\S]{1,7}/g)) { await new Promise((resolve) => setTimeout(resolve, 2)); yield { text: piece }; }
  } };
  await new LiveControlSession({ desk, model, options: { typeAheadChars: 10 } }).run({ task: "t" });
  const sent = desk.requests.filter((request) => ["text", "key"].includes(request.op));
  const { parseLine } = require("../src/grammar");
  const typed = sent.filter((request) => request.op === "text").map((request) => request.text);
  assert.ok(typed.length >= 4, "in pieces");
  assert.equal(typed.join(""), `${parseLine(`text ${words}`, { picture: desk.picture }).text}quoted words stay whole`);
  assert.equal(sent.at(-1).op, "key");
});

test("a pause counts the time since the last command", async () => {
  const desk = new FakeDesk();
  const model = scriptedModel(["key a", "sleep 60\nsleep 5000\nkey b", "done ok"], { lineDelayMs: 80 });
  const began = Date.now();
  await new LiveControlSession({ desk, model }).run({ task: "t" });
  const sleeps = desk.requests.filter((request) => request.op === "sleep").map((request) => request.ms);
  assert.equal(sleeps.length, 1, "60 ms had passed while the reply was on its way");
  assert.ok(sleeps[0] > 4000 && sleeps[0] <= 5000);
  assert.ok(Date.now() - began < 2000);
});

test("Escape twice ends the session", async () => {
  const desk = new FakeDesk();
  const model = {
    async *stream({ signal }) {
      setTimeout(() => desk.emit("escape2", {}), 20);
      await new Promise((resolve) => { signal.addEventListener("abort", resolve, { once: true }); setTimeout(resolve, 2000); });
    },
  };
  const session = new LiveControlSession({ desk, model, options: { maxSeconds: 10 } });
  const result = await session.run({ task: "t" });
  assert.equal(result.status, "user_pressed_escape");
});

test("even explicitly requested repeats stop if the screen never changes", async () => {
  const desk = new FakeDesk();
  desk.frame.change = 0;
  const model = scriptedModel(["click 5,5"], { lineDelayMs: 1 });
  const session = new LiveControlSession({ desk, model, options: { maxSeconds: 10 } });
  const result = await session.run({ task: "click twelve times" });
  assert.equal(result.status, "failed");
  assert.match(result.summary, /repeating/);
  assert.match(model.calls[3].at(-1).content[0].text, /exact reply 3 times/);
});

test("a small effect, like a counter going up, is an effect", async () => {
  const desk = new FakeDesk();
  desk.frame.change = 0; // far too small for the coarse measure
  desk.changedBetween = () => ({ x: 604, y: 450, w: 9, h: 11 });
  const model = scriptedModel([...Array(12).fill("click 500,450"), "done twelve"], { lineDelayMs: 1 });
  const session = new LiveControlSession({ desk, model, options: { maxSeconds: 10 } });
  const result = await session.run({ task: "press +1 twelve times" });
  assert.equal(result.status, "done");
  assert.equal(desk.requests.filter((request) => request.op === "click").length, 12);
  const told = (call) => model.calls[call].at(-1).content[0].text;
  assert.match(told(1), /Changed on screen since your last picture: 9x11 at 604,450/);
  assert.doesNotMatch(told(9), /did not change/);
  assert.match(told(9), /exact reply 9 times\. Go on only if/);
});

test("the desk adds up what changed between two pictures", () => {
  const { LiveDesk } = require("../src/desk");
  const desk = new LiveDesk({ helperPath: "/nowhere" });
  desk.spots = [{ seq: 1, spot: { x: 0, y: 0, w: 900, h: 900 } }, { seq: 2, spot: null }, { seq: 3, spot: { x: 10, y: 20, w: 5, h: 5 } }, { seq: 4, spot: { x: 30, y: 10, w: 10, h: 4 } }];
  assert.deepEqual(desk.changedBetween(1, 4), { x: 10, y: 10, w: 30, h: 15 });
  assert.equal(desk.changedBetween(1, 2), null);
  assert.equal(desk.changedBetween(1, 6), undefined, "a picture is missing");
});

test("only the newest pictures stay in the model's context", async () => {
  const desk = new FakeDesk();
  desk.frame.path = __filename; // any readable file stands in for a JPEG
  const model = scriptedModel(["move 1,1", "move 2,2", "move 3,3", "done"], { lineDelayMs: 1 });
  const session = new LiveControlSession({ desk, model, options: { maxSeconds: 10, imagesKept: 2 } });
  await session.run({ task: "t" });
  const last = model.calls.at(-1);
  const images = last.filter((message) => Array.isArray(message.content) && message.content.some((part) => part.type === "image_url"));
  assert.equal(images.length, 2);
  assert.equal(last[0].role, "system");
  assert.match(last[0].content, /Task: t/);
});

test("replies that run no command end the run as stalled instead of idling", async () => {
  const desk = new FakeDesk();
  const model = scriptedModel(["click 5,5", "look", "note waiting", "look"], { lineDelayMs: 1 });
  const session = new LiveControlSession({ desk, model, options: { maxSeconds: 10 } });
  const result = await session.run({ task: "t" });
  assert.equal(result.status, "stalled");
  assert.equal(result.timing.replies, 4);
  assert.match(model.calls[3].at(-1).content[0].text, /Write done if the goal is reached/);
  assert.deepEqual(result.lastReplies.slice(-1), ["look"]);
});

test("a click on a Send button waits for a review, and Escape stops it", async () => {
  const desk = new FakeDesk();
  desk.axAt = async () => ({ ok: true, element: { role: "AXButton", title: "Send" } });
  const reviews = [];
  desk.review = async (spec) => { reviews.push(spec); return { ok: false, code: "review_cancelled" }; };
  const model = scriptedModel(["click 100,100", "done stopped"], { lineDelayMs: 1 });
  const session = new LiveControlSession({ desk, model, options: { maxSeconds: 10 } });
  const result = await session.run({ task: "write a reply to Sam" });
  assert.equal(result.status, "done");
  assert.equal(reviews.length, 1);
  assert.equal(reviews[0].ms, 4000, "the task never asked to send, so the review is long");
  assert.ok(!desk.requests.some((request) => request.op === "click"), "the cancelled click never ran");
  assert.match(model.calls[1].at(-1).content[0].text, /user stopped the click on "Send"/);
});

test("a send the task asked for gets a short review and then clicks", async () => {
  const desk = new FakeDesk();
  desk.axAt = async () => ({ ok: true, element: { role: "AXButton", title: "Send" } });
  const reviews = [];
  desk.review = async (spec) => { reviews.push(spec); return { ok: true, result: "elapsed" }; };
  const model = scriptedModel(["click 100,100\ndone sent"], { lineDelayMs: 1 });
  const session = new LiveControlSession({ desk, model, options: { maxSeconds: 10 } });
  await session.run({ task: "send Sam the file" });
  assert.equal(reviews[0].ms, 1500);
  assert.ok(desk.requests.some((request) => request.op === "click"));
});

test("steering interrupts the reply and reaches the next picture", async () => {
  const desk = new FakeDesk();
  let session;
  desk.onRequest = async (payload) => {
    if (payload.op === "sleep") { session.steer("use the blue one instead"); return { ok: false, code: "cancelled" }; }
    return { ok: true, t: ++desk.clock };
  };
  const model = scriptedModel(["sleep 100\ntext red", "done switched"], { lineDelayMs: 2 });
  session = new LiveControlSession({ desk, model, options: { maxSeconds: 10 } });
  const result = await session.run({ task: "pick the red one" });
  assert.equal(result.status, "done");
  assert.ok(!desk.requests.some((request) => request.op === "text"));
  assert.match(model.calls[1].at(-1).content[0].text, /use the blue one instead/);
});

test("clicking a display thumbnail peeks instead of clicking, and ink maps to desktop points", async () => {
  const desk = new FakeDesk();
  desk.layout = [
    { displayId: 1, kind: "main", rect: { x: 0, y: 0, w: 1000, h: 800 }, bounds: { x: 0, y: 0, w: 1000, h: 800 } },
    { displayId: 2, kind: "thumb", rect: { x: 1000, y: 0, w: 280, h: 160 }, bounds: { x: 1000, y: 0, w: 1920, h: 1080 } },
  ];
  desk.regionAt = (x, y) => desk.layout.find((region) => x >= region.rect.x && x < region.rect.x + region.rect.w && y >= region.rect.y && y < region.rect.y + region.rect.h) || null;
  const focused = [];
  desk.focusDisplay = async (id) => { focused.push(id); };
  const drawn = [];
  desk.draw = async (spec) => { drawn.push(spec); };
  const model = scriptedModel(["click 1100,50\nlabel 10,20 red : Here\ncircle 5,5 10\ndone ok"], { lineDelayMs: 1 });
  const session = new LiveControlSession({ desk, model, options: { maxSeconds: 10 } });
  await session.run({ task: "t" });
  assert.deepEqual(focused, [2]);
  assert.ok(!desk.requests.some((request) => request.op === "click"));
  assert.deepEqual(drawn[0], { id: "ink1", shape: "label", color: "red", x: 10, y: 20, text: "Here" });
  assert.equal(drawn[1].r, 10);
  assert.match(model.calls[0].at(-1).content[0].text, /Other displays .*1 at 1000,0 280x160/);
});

test("grammar: point takes words, a colour and an id, or nothing but the place", () => {
  assert.deepEqual(parseLine("point 640,300 : Save your work", { picture: PICTURE }), { kind: "action", op: "ink", shape: "point", points: [{ x: 640, y: 300 }], text: "Save your work", color: null, id: null });
  assert.deepEqual(parseLine("point at 10,20 red id a : Time: 12:30", { picture: PICTURE }), { kind: "action", op: "ink", shape: "point", points: [{ x: 10, y: 20 }], text: "Time: 12:30", color: "red", id: "a" });
  assert.equal(parseLine("highlight 10,20", { picture: PICTURE }).text, null);
  assert.match(parseLine("point the button", { picture: PICTURE }).error, /Use point/);
  assert.match(parseLine("point 5000,20 : far", { picture: PICTURE }).error, /outside the picture/);
});

class InkDesk extends FakeDesk {
  constructor(frames = []) { super(); this.frames = frames; this.drawn = new Map(); this.history = []; }
  async axAt(x, y) {
    const frame = this.frames.find((f) => x >= f.x && x < f.x + f.w && y >= f.y && y < f.y + f.h);
    return frame ? { ok: true, element: { role: "AXButton", frame } } : { ok: false, code: "ax_none" };
  }
  async draw(spec) { this.drawn.set(spec.id, spec); this.history.push(spec.id); return { ok: true }; }
  async erase(id) { if (id) this.drawn.delete(id); else this.drawn.clear(); return { ok: true }; }
}

test("point outlines the control under it, with its words beside it and clear of other marks", async () => {
  const buttons = [0, 1, 2, 3].map((n) => ({ x: 100 + n * 60, y: 100, w: 50, h: 24 }));
  const desk = new InkDesk(buttons);
  // Aimed a few pixels off centre on purpose.
  const model = scriptedModel([`${buttons.map((b, n) => `point ${b.x + 9},${b.y + 19} id b${n} : Button number ${n}`).join("\n")}\ndone Labelled four buttons.`], { lineDelayMs: 1 });
  const result = await new LiveControlSession({ desk, model }).run({ task: "label the buttons" });
  assert.equal(result.status, "done");
  assert.equal(result.marks, 4);
  assert.ok(result.marksStayMs >= 8000);
  assert.equal(desk.requests.some((request) => ["move", "click", "down"].includes(request.op)), false, "pointing never touches the mouse");
  const { labelSize, overlap } = require("../src/callouts");
  const boxes = [];
  buttons.forEach((button, n) => {
    const ring = desk.drawn.get(`b${n}:ring`);
    assert.deepEqual([ring.x1, ring.y1, ring.x2, ring.y2], [button.x - 4, button.y - 4, button.x + 54, button.y + 28]);
    const label = desk.drawn.get(`b${n}:label`);
    boxes.push({ x: label.x, y: label.y, ...labelSize(label.text) });
  });
  for (const box of boxes) {
    for (const button of buttons) assert.equal(overlap(box, button), 0, "a label covers no button");
    for (const other of boxes) if (other !== box) assert.equal(overlap(box, other), 0, "labels do not cover each other");
  }
});

test("point without a known control marks the spot, and labels stay on screen at the edges", () => {
  const { placeCallout, targetFrame } = require("../src/callouts");
  const bounds = { x: 0, y: 0, w: 1440, h: 900 };
  const loose = targetFrame({ x: 1430, y: 890 }, { element: { frame: { x: 0, y: 0, w: 1440, h: 900 } } }, bounds);
  assert.equal(loose.exact, false, "a whole window is not the thing pointed at");
  const { label } = placeCallout({ frame: loose, text: "Bottom right corner", bounds });
  assert.ok(label.x >= 0 && label.y >= 0 && label.x + label.w <= 1440 && label.y + label.h <= 900);
});

test("erase and scrolling take the marks of a point down whole", async () => {
  const desk = new InkDesk([{ x: 90, y: 90, w: 40, h: 20 }]);
  const model = scriptedModel(["point 100,100 id a : One\npoint 300,300 id b : Two\nerase a\nlook", "scroll 200\ndone ok"], { lineDelayMs: 1 });
  const session = new LiveControlSession({ desk, model });
  const result = await session.run({ task: "x" });
  assert.ok(desk.history.includes("a:ring") && desk.history.includes("b:label"));
  assert.equal(desk.drawn.size, 0);
  assert.equal(result.marks, 0);
  assert.equal(result.marksStayMs, 0);
});

test("moving the mouse does not hold up pointing, but still comes before its first click", async () => {
  const pointing = new InkDesk();
  const marks = scriptedModel(["point 100,100 : One\npoint 300,300 : Two\npoint 500,500 : Three\ndone ok"], { lineDelayMs: 20 });
  const timer = setInterval(() => pointing.emit("user", { kind: "mouse" }), 5);
  const first = await new LiveControlSession({ desk: pointing, model: marks }).run({ task: "x" });
  clearInterval(timer);
  assert.equal(first.status, "done");
  assert.equal(first.timing.replies, 1);
  assert.equal(first.marks, 3);
  assert.ok(first.timing.elapsedMs < 1000);

  const clicking = new InkDesk();
  const model = scriptedModel(["point 100,100 : One\nclick 200,200\ndone early", "click 200,200\ndone clicked"], { lineDelayMs: 10 });
  const session = new LiveControlSession({ desk: clicking, model, options: { resumeAfterMs: 200 } });
  setTimeout(() => clicking.emit("user", { kind: "mouse" }), 8);
  const second = await session.run({ task: "x" });
  assert.match(JSON.stringify(model.calls[1] || []), /user was moving the mouse/);
  assert.equal(second.summary, "clicked");
  assert.equal(clicking.requests.filter((request) => request.op === "click").length, 1);
});

test("scrolling while it points: one fresh reply once it settles, and no marks left from before", async () => {
  const desk = new InkDesk();
  const model = scriptedModel(["point 100,100 id old : Old place\npoint 300,300 : B\npoint 500,500 : C\ndone early", "point 100,200 id new : New place\ndone ok"], { lineDelayMs: 15 });
  const timer = setInterval(() => desk.emit("user", { kind: "scroll" }), 20);
  setTimeout(() => clearInterval(timer), 300);
  const result = await new LiveControlSession({ desk, model }).run({ task: "x" });
  assert.equal(result.summary, "ok");
  assert.equal(model.calls.length, 2);
  assert.equal(result.marks, 1);
  assert.deepEqual([...desk.drawn.keys()], ["new:ring", "new:label"]);
});

// A screen that can read what is written on it, like the real helper.
class ReadingDesk extends InkDesk {
  constructor(lines) { super([]); this.lines = lines; this.flights = []; }
  async words({ x, y, w, h, find }) {
    const inside = this.lines.filter((line) => line.frame.x < x + w && line.frame.x + line.frame.w > x && line.frame.y < y + h && line.frame.y + line.frame.h > y);
    return { ok: true, lines: inside.map((line) => (find && line.text.toLowerCase().includes(find.toLowerCase()) ? { ...line, found: line.text, hit: line.frame } : line)) };
  }
  async fly(x, y, ms) { this.flights.push({ x, y, ms }); return { ok: true }; }
}

test("point and click go to the words they name, not to where the model guessed", async () => {
  const frame = { x: 420, y: 700, w: 118, h: 14 };
  const desk = new ReadingDesk([{ text: "Bypass permissions", frame }, { text: "Ask permissions", frame: { x: 300, y: 700, w: 96, h: 14 } }]);
  const model = scriptedModel(['point 402,712 "Bypass permissions" : This turns the questions off.\nclick 395,690 "Bypass permissions"\ndone There.'], { lineDelayMs: 1 });
  const result = await new LiveControlSession({ desk, model }).run({ task: "point to bypass permissions" });
  assert.equal(result.status, "done");
  const ring = [...desk.drawn.values()].find((spec) => spec.shape === "mark");
  assert.deepEqual([ring.x1 < 420, ring.x2 > 538, ring.x1 > 400, ring.y1 < 700, ring.y2 > 714], [true, true, true, true, true]);
  assert.equal(desk.flights.length, 1, "the pointer flies there first");
  assert.ok(desk.flights[0].x >= 420 && desk.flights[0].x <= 540);
  const moved = desk.requests.filter((request) => request.op === "move")[0]; // the last one brings the mouse back
  assert.deepEqual([moved.x, moved.y], [479, 707]);
});

// ---------------------------------------------------------------- the game player

function fakePlayer(script) {
  const player = new EventEmitter();
  Object.assign(player, { state: "starting", runs: [], why: "", startedAt: Date.now(), changedAt: Date.now(), stopped: 0, again() { player.searched = true; },
    set(state, run) { player.state = state; if (run) player.runs.push(run); player.changedAt = Date.now(); },
    async open() { player.set("looking"); script(player); return { ok: true }; },
    stop() { player.stopped += 1; player.state = "over"; } });
  return player;
}

test("while the game player plays, the model is not asked; it hears how the runs went", async () => {
  const desk = new FakeDesk();
  const player = fakePlayer((mine) => { setTimeout(() => mine.set("between"), 60); setTimeout(() => mine.set("playing"), 90); setTimeout(() => mine.set("between", 42.5), 500); });
  desk.player = () => player;
  const model = scriptedModel(["play\nkey space", "look", "done it lasted 42 seconds"], { lineDelayMs: 1 });
  const session = new LiveControlSession({ desk, model, options: { maxSeconds: 10, playWakeMs: 250 } });
  const result = await session.run({ task: "play the game" });
  assert.equal(result.status, "done");
  assert.ok(player.searched, "the start key makes it look for the game afresh");
  assert.ok(model.calls.length <= 4, `asked ${model.calls.length} times`);
  const last = model.calls.at(-1).at(-1).content[0].text;
  assert.match(last, /no new run has begun[\s\S]*42\.5 s/);
  assert.equal(player.stopped, 1, "it ends with the task");
});

test("the user's own key or click stops the game player, moving the mouse does not", async () => {
  const desk = new FakeDesk();
  const player = fakePlayer((mine) => { mine.set("playing"); setTimeout(() => desk.emit("user", { kind: "mouse", t: 0 }), 80); setTimeout(() => { player.after = player.stopped; desk.emit("user", { kind: "key", t: 0 }); }, 220); });
  desk.player = () => player;
  const model = scriptedModel(["play", "done stopped"], { lineDelayMs: 1 });
  const session = new LiveControlSession({ desk, model, options: { maxSeconds: 10, resumeAfterMs: 30 } });
  await session.run({ task: "play the game" });
  assert.equal(player.after, 0);
  assert.equal(player.stopped, 1);
  assert.match(model.calls.at(-1).at(-1).content[0].text, /pressed a key or clicked, so the game player stopped/);
});

test("without a game player in the build, play says so and the run goes on", async () => {
  const model = scriptedModel(["play", "done"], { lineDelayMs: 1 });
  const session = new LiveControlSession({ desk: new FakeDesk(), model, options: { maxSeconds: 10 } });
  await session.run({ task: "play the game" });
  assert.match(model.calls[1].at(-1).content[0].text, /no game player here/);
});

test("a burst of duplicate commands cannot run past a single request, even with done in the same packet", async () => {
  for (const [first, second, effect] of [
    ["key cmd+w", "press command+w", "key"],
    ["key cmd+t", "key ctrl+t", "key"],
    ["key cmd+w", "window close", "key"],
    ["key cmd+w", "hold cmd+w 100", "key"],
    ["key cmd+w", "hold cmd\nkey w", "key"],
    ["click 100,100", "click 104,102", "click"],
    ["click 100,100", "click", "click"],
    ["text hello", "paste hello", "text"],
    ["key backspace", "key delete", "key"],
    ["key enter", "key return", "key"],
    ["key cmd+v", "hotkey command+v", "key"],
    ["drag 10,10 30,30", "drag 10,10 30,30", "down"],
  ]) {
    const desk = new FakeDesk();
    const model = { async *stream() { yield { text: [first, "sleep 1", second, "text should never run", "done success"].join("\n") + "\n" }; } };
    const result = await new LiveControlSession({ desk, model }).run({ task: "Do it once" });
    assert.equal(result.code, "repeat_blocked", second);
    assert.equal(result.status, "paused");
    assert.equal(desk.requests.filter(a => a.op === effect).length, 1, second);
    assert.ok(!desk.requests.some(a => a.text === "should never run"));
    assert.equal(result.timing.actions, second.startsWith("hold cmd\n") ? 3 : 2, "the modifier can go down but the next key must not run: " + second);
    assert.ok(desk.requests.some(a => a.op === "release"));
  }
});

test("a changing picture and a different reply cannot reset close or new-tab counts", async () => {
  for (const [task, key, allowed] of [
    ["Could you close shorts?", "w", 1],
    ["Close one tab and scroll three times", "w", 1],
    ["Close two tabs", "w", 2],
    ["Open 3 new tabs", "t", 3],
  ]) {
    const desk = new FakeDesk();
    desk.changedBetween = () => ({ x: 0, y: 0, w: 990, h: 600 });
    const replies = Array.from({ length: allowed + 1 }, (_, i) => "note frame " + i + "\nkey cmd+" + key + "\nlook");
    const model = scriptedModel(replies, { lineDelayMs: 1 });
    const result = await new LiveControlSession({ desk, model, options: { maxReplies: 6 } }).run({ task });
    assert.equal(desk.requests.filter(a => a.op === "key").length, allowed, task);
    assert.equal(result.code, "repeat_blocked");
  }
});

test("a tab close cannot turn into a window close, a second close click, or a double click", async () => {
  for (const [commands, expected] of [
    ["key cmd+shift+w", 0], ["key cmd+q", 0], ["window close", 0], ["double 4,5", 0],
    ["key cmd+w\nclick 5,5", 1], ["click 5,5\nclick 250,120", 1],
  ]) {
    const desk = new FakeDesk();
    desk.axAt = async () => ({ ok: true, element: { title: "Close tab" } });
    const model = scriptedModel([commands + "\ndone"], { lineDelayMs: 1 });
    const result = await new LiveControlSession({ desk, model }).run({ task: "Close this tab" });
    assert.equal(result.code, "repeat_blocked");
    assert.equal(desk.requests.filter(a => ["key", "click"].includes(a.op)).length, expected);
  }
});

test("changing screens do not permit repeated streamed text or replay of the same multi-step edit", async () => {
  const desk = new FakeDesk();
  const words = "The same text must not leak in twice";
  let calls = 0;
  const model = { async *stream() {
    if (calls++ >= 2) { yield { text: "done\n" }; return; }
    for (const text of ("key cmd+l\ntext " + words + "\nkey enter\n").match(/[\s\S]{1,6}/g)) yield { text };
  } };
  const result = await new LiveControlSession({ desk, model, options: { typeAheadChars: 6 } }).run({ task: "Look this up" });
  assert.equal(result.code, "repeat_blocked");
  assert.equal(desk.requests.filter(a => a.op === "text").map(a => a.text).join(""), words);
  assert.equal(desk.requests.filter(a => a.key === "return").length, 1);
});

test("a broken stream after typing some words cannot cause a replay", async () => {
  const desk = new FakeDesk();
  let calls = 0;
  const model = { async *stream() {
    if (calls++) { yield { text: "done\n" }; return; }
    yield { text: "text long enough to have been typed" };
    throw new Error("disconnected");
  } };
  const result = await new LiveControlSession({ desk, model }).run({ task: "type a sentence" });
  assert.equal(calls, 1);
  assert.equal(result.code, "repeat_blocked");
  assert.equal(desk.requests.filter(a => a.op === "text").length, 1);
});

test("different controls, explicit double-clicks and different form entries still work", async () => {
  const desk = new FakeDesk();
  const model = scriptedModel(["double 130,40\nclick 200,80\ntext first\nkey return\nclick 200,180\ntext second\nkey enter\ndone filled"], { lineDelayMs: 1 });
  const result = await new LiveControlSession({ desk, model }).run({ task: "Double click the file and fill in both values" });
  assert.equal(result.status, "done");
  assert.deepEqual(desk.requests.filter(a => a.op === "click").map(a => a.count), [2, 1, 1]);
  assert.equal(desk.requests.filter(a => a.op === "key").length, 2);
});

test("blocked repeats cancel the rest of the queue and log counts without typed content", async () => {
  const { LiveTasks } = require("../src/tasks");
  const tasks = new LiveTasks();
  const desk = new FakeDesk();
  const model = scriptedModel(["task add Next : another thing\ntext private-value\ntext private-value\ndone", "key cmd+w\ndone"], { lineDelayMs: 1 });
  const result = await new LiveControlSession({ desk, model, tasks }).run({ task: "type it" });
  assert.equal(result.code, "repeat_blocked");
  assert.ok(!desk.requests.some(a => a.op === "key"));
  const log = tasks.get(result.taskId).log;
  assert.ok(log.some(entry => entry.kind === "actions" && entry.text === "text 1"));
  assert.ok(!JSON.stringify(log).includes("private-value"));
  assert.equal(tasks.get(2).state, "paused");
});

test("DeepSeek streaming: only one close is sent when the provider streams four commands", async () => {
  const { createModel } = require("../src/model");
  for (const batch of [true, false]) {
    const desk = new FakeDesk();
    desk.changedBetween = () => ({ x: 0, y: 0, w: 990, h: 600 });
    let calls = 0;
    const model = createModel({ spec: "deepseek:deepseek-flash", apiKey: "test", fetchImpl: async () => {
      const content = ++calls > (batch ? 1 : 4) ? "done finished\n" : "key cmd+w\n".repeat(batch ? 4 : 1);
      const packets = content.match(/[\s\S]{1,4}/g).map(piece => "data: " + JSON.stringify({ choices: [{ delta: { content: piece } }] }));
      return new Response(packets.join("\n\n") + "\n\ndata: [DONE]\n\n");
    } });
    const result = await new LiveControlSession({ desk, model }).run({ task: "close the current tab" });
    assert.equal(result.code, "repeat_blocked");
    assert.equal(desk.requests.filter(a => a.op === "key").length, 1);
    assert.equal(calls, batch ? 1 : 2);
  }
});

test("failed commands can be retried and an explicit repeat count is a limit", async () => {
  const desk = new FakeDesk();
  let attempts = 0;
  desk.onRequest = async payload => {
    if (payload.op === "click" && !attempts++) return { ok: false, error: "not dispatched" };
    return { ok: true, t: ++desk.clock };
  };
  const model = scriptedModel(["click 5,5", "click 5,5\nclick 6,6\nclick 5,5\ndone"], { lineDelayMs: 1 });
  const result = await new LiveControlSession({ desk, model }).run({ task: "click twice" });
  assert.equal(result.code, "repeat_blocked");
  assert.equal(attempts, 3, "one failure and two successful clicks");
});
