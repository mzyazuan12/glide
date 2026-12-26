"use strict";

// Glide as a tool in a chat: the chat model writes the commands, the live loop
// runs them. A pretend screen, so nothing moves.
const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const test = require("node:test");
const { PassThrough } = require("node:stream");
const { EventEmitter } = require("node:events");
const { createGlideTools, createLock, serve } = require("../src/mcp");

const wait = (ms) => new Promise((resolve) => setTimeout(resolve, ms));
const temp = () => fs.mkdtempSync(path.join(os.tmpdir(), "glide-test-"));
const words = (result) => result.content.filter((part) => part.type === "text").map((part) => part.text).join("\n");

function world({ element = null, accessibility = true, startError = null, options = {}, idleMs } = {}) {
  const desks = [];
  const folder = temp();
  const shot = path.join(folder, "shot.jpg");
  fs.writeFileSync(shot, "picture");
  class Desk extends EventEmitter {
    constructor() {
      super();
      this.requests = []; this.reviews = []; this.clock = 0; this.accessibility = accessibility;
      this.picture = { w: 1000, h: 600 };
      this.frame = { seq: 1, t: 0, path: shot, cursor: { x: 7, y: 9 }, change: 0.5, receivedAt: Date.now() };
      desks.push(this);
    }
    start() { return startError ? Promise.reject(startError) : Promise.resolve({ picture: this.picture }); }
    arm() {}
    cancel() { this.wake?.(false); }
    latestFrame() { return this.frame; }
    async waitForFrame() { return (this.frame = { ...this.frame, seq: this.frame.seq + 1, t: ++this.clock, receivedAt: Date.now() }); }
    async request(payload) {
      this.requests.push(payload);
      // Like the helper: waiting takes its time, and cancel ends it.
      if (payload.op === "sleep" || payload.op === "wait") {
        const slept = await new Promise((resolve) => { this.wake = resolve; setTimeout(() => resolve(true), payload.ms).unref(); });
        if (!slept) return { ok: false, code: "cancelled", error: "cancelled" };
      }
      return { ok: true, t: ++this.clock };
    }
    toPoint(x, y) { return { x: x * 2, y: y * 2 }; }
    toPicture(point) { return { x: point.x / 2, y: point.y / 2 }; }
    pointsPerPixel() { return 2; }
    async axAt() { return element ? { ok: true, element } : { ok: false }; }
    async review(spec) { this.reviews.push(spec); return spec.approve ? { ok: false, code: "not_approved" } : { ok: true, result: "elapsed" }; }
    async openApp(name) { this.requests.push({ op: "open", name }); return { ok: true }; }
    stop() { this.stopped = true; }
    linger(ms) { this.lingered = ms; }
    ops() { return this.requests.map((request) => request.op); }
  }
  const lockFile = path.join(folder, "chat.lock");
  const tools = createGlideTools({ Desk, helperExists: () => true, lockFile, idleMs, options: { resumeAfterMs: 20, settleMs: 0, ...options } });
  return { tools, desks, lockFile };
}

test("a task from start to done: picture out, commands in", async () => {
  const { tools, desks, lockFile } = world();
  const first = await tools.call("start", { task: "Write hello in Notes" });
  assert.equal(first.isError, undefined);
  assert.match(words(first), /New task: "Write hello in Notes"/);
  assert.match(words(first), /click X,Y/);
  assert.deepEqual(first.content.find((part) => part.type === "image"), { type: "image", data: Buffer.from("picture").toString("base64"), mimeType: "image/jpeg" });
  assert.ok(fs.existsSync(lockFile));

  const second = await tools.call("act", { commands: "open Notes\nclick 100,50\ntext hello\nlook" });
  assert.match(words(second), /3 commands/);
  assert.doesNotMatch(words(second), /click X,Y/, "the commands are explained once");
  const desk = desks[0];
  assert.ok(desk.ops().includes("open"));
  const at = desk.requests.find((request) => request.op === "click" || request.op === "move");
  assert.deepEqual([at.x, at.y], [200, 100]);

  const last = await tools.call("act", { commands: "done Wrote hello." });
  assert.match(words(last), /Finished: Wrote hello\./);
  assert.match(words(last), /Look whether it really is done/);
  assert.ok(desk.stopped);
  assert.ok(!fs.existsSync(lockFile));
  assert.equal(tools.running(), false);
  assert.match(words(await tools.call("act", { commands: "click 1,1" })), /Call start first/);
});

test("a wrong line is reported and the rest of that call is skipped", async () => {
  const { tools, desks } = world();
  await tools.call("start", { task: "x" });
  const answer = await tools.call("act", { commands: "dance\nclick 5,5" });
  assert.match(words(answer), /"dance" failed/);
  assert.ok(!desks[0].ops().includes("click"));
  await tools.stop();
});

test("commands planned before the user clicked are not run", async () => {
  const { tools, desks } = world();
  await tools.call("start", { task: "x" });
  desks[0].emit("user", { kind: "click", t: 1 });
  await wait(20);
  desks[0].emit("user", { kind: "scroll", t: 2 });
  await wait(80);
  const answer = await tools.call("act", { commands: "click 5,5" });
  assert.match(words(answer), /NOT run/);
  assert.ok(!desks[0].ops().includes("click"));
  await wait(40);
  await tools.call("act", { commands: "click 5,5\nlook" });
  assert.ok(desks[0].ops().includes("click"), "after a new picture they do");
  await tools.stop();
});

test("pressing Allow in the chat does not cancel the call it allows", async () => {
  const { tools, desks } = world();
  await tools.call("start", { task: "x" });
  desks[0].emit("user", { kind: "click", t: 1 });
  const answer = await tools.call("act", { commands: "click 5,5\nlook" });
  assert.doesNotMatch(words(answer), /NOT run/);
  assert.ok(desks[0].ops().includes("click"));
  await tools.stop();
});

test("a mouse brushed while the chat was thinking is no takeover", async () => {
  const { tools, desks } = world();
  await tools.call("start", { task: "x" });
  await tools.call("act", { commands: "click 1,1\nlook" });
  const before = desks[0].ops().filter((op) => op === "click").length;
  desks[0].emit("user", { kind: "mouse", t: 1 });
  await wait(450);
  await tools.call("act", { commands: "click 5,5\nlook" });
  assert.equal(desks[0].ops().filter((op) => op === "click").length, before + 1);
  await tools.stop();
});

test("a risky button nobody asked for needs the user's yes", async () => {
  const element = { role: "AXButton", title: "Send" };
  const refused = world({ element });
  await refused.tools.call("start", { task: "Write to Sam" });
  const answer = await refused.tools.call("act", { commands: "click 5,5\nlook" });
  assert.match(words(answer), /did not say yes to "Send"/);
  assert.ok(refused.desks[0].reviews.some((review) => review.approve));
  assert.ok(!refused.desks[0].ops().includes("click"));
  await refused.tools.stop();

  const asked = world({ element });
  await asked.tools.call("start", { task: "Send the note to Sam" });
  await asked.tools.call("act", { commands: "click 5,5\nlook" });
  assert.equal(asked.desks[0].reviews.length, 1, "only the countdown");
  assert.ok(asked.desks[0].ops().includes("click"));
  await asked.tools.stop();

  const later = world({ element });
  await later.tools.call("start", { task: "Write to Sam" });
  await later.tools.call("act", { commands: "click 5,5\nlook", user_added: "you can send it" });
  assert.ok(later.desks[0].ops().includes("click"), "said in the chat afterwards");
  await later.tools.stop();
});

test("Esc twice ends it, and stop lets go", async () => {
  const { tools, desks } = world();
  await tools.call("start", { task: "x" });
  desks[0].emit("escape2");
  await wait(30);
  assert.match(words(await tools.call("act", { commands: "click 5,5" })), /pressed Esc twice/);
  assert.ok(!desks[0].ops().includes("click"));
  assert.ok(desks[0].ops().includes("release"));

  await tools.call("start", { task: "y" });
  assert.match(words(await tools.call("stop")), /Stopped/);
  assert.ok(desks[1].stopped);
  assert.match(words(await tools.call("stop")), /not running/);
});

test("a chat that goes quiet lets go of the screen", async () => {
  const { tools, desks, lockFile } = world({ idleMs: 60 });
  await tools.call("start", { task: "x" });
  await wait(200);
  assert.ok(desks[0].stopped);
  assert.ok(!fs.existsSync(lockFile));
  assert.match(words(await tools.call("act", { commands: "look" })), /nothing came/);
});

test("missing permissions are named, and one chat at a time holds the mouse", async () => {
  const blind = world({ startError: Object.assign(new Error("no"), { code: "screen_recording" }) });
  const answer = await blind.tools.call("start", { task: "x" });
  assert.ok(answer.isError);
  assert.match(words(answer), /Screen Recording/);
  assert.ok(!fs.existsSync(blind.lockFile));
  assert.match(words(await world({ accessibility: false }).tools.call("start", { task: "x" })), /Accessibility/);

  const { tools, lockFile } = world();
  fs.writeFileSync(lockFile, String(process.ppid));
  assert.match(words(await tools.call("start", { task: "x" })), /Another chat/);
  fs.writeFileSync(lockFile, "999999");
  assert.equal(createLock(lockFile).take(), true, "a chat that is gone holds nothing");
});

test("the protocol: hello, the tools, a call, an unknown method, and a cancelled call", async () => {
  const { tools, desks } = world();
  const input = new PassThrough();
  const output = new PassThrough();
  const got = [];
  let rest = "";
  output.on("data", (chunk) => { rest += chunk; const lines = rest.split("\n"); rest = lines.pop(); got.push(...lines.map((line) => JSON.parse(line))); });
  const { closed } = serve({ input, output, tools });
  const say = (message) => input.write(`${JSON.stringify({ jsonrpc: "2.0", ...message })}\n`);
  say({ id: 1, method: "initialize", params: { protocolVersion: "2025-03-26" } });
  say({ method: "notifications/initialized" });
  say({ id: 2, method: "tools/list" });
  say({ id: 3, method: "nothing/here" });
  say({ id: 4, method: "tools/call", params: { name: "start", arguments: { task: "x" } } });
  await wait(100);
  const answer = (id) => got.find((message) => message.id === id);
  assert.equal(answer(1).result.protocolVersion, "2025-03-26");
  assert.equal(answer(1).result.serverInfo.name, "glide");
  assert.deepEqual(answer(2).result.tools.map((tool) => tool.name), ["start", "act", "stop"]);
  assert.equal(answer(3).error.code, -32601);
  assert.ok(answer(4).result.content.some((part) => part.type === "image"));
  say({ id: 5, method: "tools/call", params: { name: "act", arguments: { commands: "sleep 3000\nclick 5,5" } } });
  await wait(50);
  say({ method: "notifications/cancelled", params: { requestId: 5 } });
  await wait(150);
  assert.ok(!desks[0].ops().includes("click"));
  input.end();
  await closed;
  assert.ok(desks[0].stopped);
});
