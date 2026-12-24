"use strict";

// Speed and care around the end of a task: done in one reply when it worked,
// asked once more when it did not, and nothing done twice because an app is slow.
const assert = require("node:assert/strict");
const test = require("node:test");
const { EventEmitter } = require("node:events");
const { LiveControlSession } = require("../src/loop");

const wait = (ms) => new Promise((resolve) => setTimeout(resolve, ms));

// An app whose window shows what a key did only after `lag` ms.
class SlowApp extends EventEmitter {
  constructor({ lag = 0, dead = false } = {}) {
    super();
    Object.assign(this, { lag, dead, tabs: 7, keys: [], started: Date.now(), closed: false });
    this.frame = { seq: 1, t: 0.001, path: null, cursor: { x: 0, y: 0 }, change: 0.5, receivedAt: Date.now() };
    this.shown = 7;
  }
  get clock() { return (Date.now() - this.started) / 1000; }
  start() { return Promise.resolve({ picture: { w: 1000, h: 600 } }); }
  arm() {} cancel() {} stop() {} erase() {} draw() {} linger() {}
  latestFrame() { return this.frame; }
  #next() { this.frame = { ...this.frame, seq: this.frame.seq + 1, t: this.clock, receivedAt: Date.now() }; }
  async waitForFrame({ after = 0, timeoutMs = 800 } = {}) { const end = Date.now() + timeoutMs; while (Date.now() < end && !(this.frame.t > after)) await wait(5); return this.frame; }
  changedBetween(from, to) { return from === to ? null : { x: 0, y: 0, w: 100, h: 20 }; }
  async request({ op, key, mods }) {
    if (op === "key") {
      this.keys.push(mods ? `${mods}+${key}` : key);
      if (key === "w" && !this.dead) { this.tabs -= 1; setTimeout(() => { this.shown -= 1; this.#next(); }, this.lag); }
      else if (!this.dead) setTimeout(() => this.#next(), this.lag);
    }
    return { ok: true, t: this.clock };
  }
  toPoint(x, y) { return { x, y }; }
  toPicture(point) { return point; }
  axAt() { return Promise.resolve({ ok: true, element: { role: "AXGroup" } }); }
  focus() { return Promise.resolve({ ok: true, app: "Safari", pid: 9, window: "Start", focused: null }); }
  tree() { return Promise.resolve({ ok: true, elements: [] }); }
  words() { return Promise.resolve({ ok: true, lines: [] }); }
}

const run = async (desk, reply, task = "close this tab in a clever way") => {
  const asked = [];
  const model = { label: "fake", async *stream({ messages }) { const last = messages.at(-1).content.find((part) => part.type === "text").text; asked.push(last); yield { text: reply(asked.length, last, desk) }; } };
  const session = new LiveControlSession({ desk, model, options: { maxSeconds: 20, reviewRisky: false, settleMs: 40 } });
  return { result: await session.run({ task }), asked };
};

test("commands and done in one reply: one question to the model, no more", async () => {
  const desk = new SlowApp({ lag: 30 });
  const { result, asked } = await run(desk, () => "key cmd+w\ndone Closed the tab.\n");
  assert.deepEqual([result.status, result.summary, asked.length, desk.keys], ["done", "Closed the tab.", 1, ["cmd+w"]]);
});

test("done without any effect is questioned once, and then believed", async () => {
  const desk = new SlowApp({ dead: true });
  const { result, asked } = await run(desk, (turn) => (turn === 1 ? "key cmd+l\ndone Went there.\n" : "done It was there already.\n"));
  assert.deepEqual([result.status, result.summary, asked.length], ["done", "It was there already.", 2]);
  assert.match(asked[1], /nothing on the screen changed after your commands/);
});

test("a model that repeats on an old picture still closes one tab in a slow app", async () => {
  for (const lag of [30, 500, 1100, 2100]) {
    const desk = new SlowApp({ lag });
    // As seen with small models: while the picture shows seven tabs, close one.
    const { result } = await run(desk, (turn, _text, app) => (app.shown === 7 && turn < 9 ? "key cmd+w\n" : "done Closed the tab.\n"));
    assert.deepEqual([result.status, desk.keys.length, desk.tabs], ["done", 1, 6], `lag ${lag} ms`);
  }
});

test("asking for the same thing again and again is not a repeat", async () => {
  const desk = new SlowApp({ lag: 20 });
  const { result } = await run(desk, (turn) => (turn <= 4 ? "key cmd+w\n" : "done Closed four tabs.\n"));
  assert.deepEqual([result.status, desk.keys.length], ["done", 4]);
  const many = new SlowApp({ lag: 20 });
  const together = await run(many, () => "key cmd+w\nkey cmd+w\nkey cmd+w\ndone Closed three.\n");
  assert.deepEqual([together.result.status, many.keys.length, together.asked.length], ["done", 3, 1]);
});

test("a key that really did not work runs when it is asked for again", async () => {
  const desk = new SlowApp({ dead: true });
  const { result } = await run(desk, (turn) => (turn <= 3 ? "key cmd+t\n" : "done Gave it another go.\n"));
  assert.equal(result.status, "done");
  assert.deepEqual(desk.keys, ["cmd+t", "cmd+t"], "left out once, then done as asked");
});
