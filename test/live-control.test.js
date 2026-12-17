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

test("user input pauses the loop and skips queued commands", async () => {
  const desk = new FakeDesk();
  let firstSleep = true;
  desk.onRequest = async (payload) => {
    if (payload.op === "sleep" && firstSleep) {
      firstSleep = false;
      desk.emit("user", { kind: "mouse" });
      return { ok: false, code: "cancelled", error: "Interrupted." };
    }
    return { ok: true, t: ++desk.clock };
  };
  const model = scriptedModel(["sleep 50\ntext typed-after-takeover\ntext more", "done resumed"], { lineDelayMs: 5 });
  const session = new LiveControlSession({ desk, model, options: { maxSeconds: 10, resumeAfterMs: 50 } });
  const result = await session.run({ task: "t" });
  assert.equal(result.status, "done");
  assert.ok(!desk.requests.some((request) => request.op === "text"), "queued text never ran after the takeover");
  assert.equal(result.timing.interruptions, 1);
  assert.match(model.calls[1].at(-1).content[0].text, /The user used the mouse/);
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

test("identical replies on an unchanging screen end the run", async () => {
  const desk = new FakeDesk();
  desk.frame.change = 0;
  const model = scriptedModel(["click 5,5"], { lineDelayMs: 1 });
  const session = new LiveControlSession({ desk, model, options: { maxSeconds: 10 } });
  const result = await session.run({ task: "t" });
  assert.equal(result.status, "failed");
  assert.match(result.summary, /repeating/);
  assert.match(model.calls[3].at(-1).content[0].text, /exact reply 3 times/);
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

