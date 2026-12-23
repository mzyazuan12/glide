const assert = require("node:assert/strict");
const test = require("node:test");
const { EventEmitter } = require("node:events");
const { PassThrough, Writable } = require("node:stream");
const { LiveDesk } = require("../src/desk");

// A stand-in for `bin/livedesk`: records every line written to it
// and lets the test answer on its stdout.
function fakeHelper() {
  const written = [];
  const waiters = [];
  const child = new EventEmitter();
  child.exitCode = null;
  child.stdout = new PassThrough();
  child.stdin = new Writable({
    write(chunk, encoding, callback) {
      for (const line of chunk.toString().split("\n").filter(Boolean)) {
        const message = JSON.parse(line);
        written.push(message);
        for (const waiter of waiters.splice(0)) waiter(message);
      }
      callback();
    },
  });
  child.kill = () => { child.exitCode = 0; };
  const spawnImpl = (helperPath, args) => {
    spawnImpl.calls.push({ helperPath, args });
    return child;
  };
  spawnImpl.calls = [];
  return {
    child,
    written,
    spawnImpl,
    send(message) { child.stdout.write(`${JSON.stringify(message)}\n`); },
    last() { return written.at(-1); },
    nextWrite() { return new Promise((resolve) => waiters.push(resolve)); },
  };
}

const MAIN = { displayId: 1, kind: "main", rect: { x: 0, y: 0, w: 1050, h: 678 }, bounds: { x: 0, y: 0, w: 1728, h: 1117 }, stale: false, pointer: true };
const THUMB = { displayId: 2, kind: "thumb", rect: { x: 1056, y: 6, w: 218, h: 123 }, bounds: { x: 1728, y: -200, w: 1920, h: 1080 }, stale: false, pointer: false };
const TWO = [MAIN, THUMB];
const ONE = [{ displayId: 1, kind: "main", rect: { x: 0, y: 0, w: 1280, h: 826 }, bounds: { x: 0, y: 0, w: 1728, h: 1117 }, stale: false, pointer: true }];

async function startedDesk({ layout = TWO, picture = { w: 1280, h: 678 }, options = {} } = {}) {
  const helper = fakeHelper();
  const desk = new LiveDesk({ helperPath: "/fake/livedesk", spawnImpl: helper.spawnImpl });
  const ready = desk.start(options);
  const display = { id: 1, x: 0, y: 0, w: 1728, h: 1117, scale: 1 };
  helper.send({ ev: "started", display, picture, fps: 10, mode: "all", displays: [display], ...(layout ? { layout } : {}) });
  const info = await ready;
  return { desk, helper, info };
}

function near(actual, expected, message) {
  assert.ok(Math.abs(actual - expected) < 1e-6, `${message}: ${actual} != ${expected}`);
}

test("start passes the new options and stores the layout from started and frames", async () => {
  const { desk, helper, info } = await startedDesk({ options: { fps: 10, agentCursor: true, cursorColor: "#ff0000" } });
  const start = helper.written[0];
  assert.equal(start.op, "start");
  assert.equal(start.displays, "all");
  assert.equal(start.agentCursor, true);
  assert.equal(start.cursorColor, "#ff0000");
  assert.equal(start.fps, 10);
  assert.ok(start.dir);
  assert.deepEqual(helper.spawnImpl.calls[0].args, ["live"]);
  assert.deepEqual(info.layout, TWO);
  assert.equal(info.mode, "all");
  assert.deepEqual(desk.layout, TWO);
  helper.send({ ev: "frame", seq: 1, t: 5, w: 1280, h: 826, path: "/x.jpg", change: 1, cursor: { x: 1, y: 1 }, main: 1, layout: ONE });
  const frame = await desk.waitForFrame({ after: 0, timeoutMs: 500 });
  assert.equal(frame.seq, 1);
  assert.deepEqual(desk.layout, ONE);
  desk.stop();
});

test("start defaults: all displays, no agent cursor, one display when asked", async () => {
  const first = await startedDesk();
  assert.equal(first.helper.written[0].displays, "all");
  assert.equal(first.helper.written[0].agentCursor, false);
  assert.equal(first.helper.written[0].cursorColor, "#ffd60a");
  first.desk.stop();
  const second = await startedDesk({ options: { displays: "one", display: 7 } });
  assert.equal(second.helper.written[0].displays, "one");
  assert.equal(second.helper.written[0].display, 7);
  second.desk.stop();
});

test("regionAt finds the main region, a thumbnail, or nothing in gaps", async () => {
  const { desk } = await startedDesk();
  assert.equal(desk.regionAt(500, 300).displayId, 1);
  assert.equal(desk.regionAt(1100, 50).displayId, 2);
  assert.equal(desk.regionAt(1053, 300), null, "gap between main and strip");
  assert.equal(desk.regionAt(1100, 600), null, "strip below the thumbnails");
  assert.equal(desk.regionAt(1050, 10), null, "rect right edge is exclusive");
  assert.equal(desk.mainRegion().displayId, 1);
  desk.stop();
});

test("toPoint maps through the region the pixel falls in", async () => {
  const { desk } = await startedDesk();
  const center = desk.toPoint(525, 339);
  near(center.x, 864, "main x");
  near(center.y, 558.5, "main y");
  const thumbCenter = desk.toPoint(1056 + 109, 6 + 61.5);
  near(thumbCenter.x, 1728 + 960, "thumb x");
  near(thumbCenter.y, -200 + 540, "thumb y");
  // One pixel past the main region's right edge is clamped into it.
  const edge = desk.toPoint(1050, 100);
  assert.ok(edge.x < 1728 && edge.x > 1726, `edge x ${edge.x}`);
  // Far from any region: extrapolated from the main region.
  const outside = desk.toPoint(1053, 600);
  near(outside.x, (1053 * 1728) / 1050, "outside x");
  desk.stop();
});

test("toPicture maps into the main region, else the thumbnail of that display", async () => {
  const { desk } = await startedDesk();
  const main = desk.toPicture({ x: 864, y: 558.5 });
  near(main.x, 525, "main x");
  near(main.y, 339, "main y");
  const thumb = desk.toPicture({ x: 2688, y: 340 });
  near(thumb.x, 1165, "thumb x");
  near(thumb.y, 67.5, "thumb y");
  // Off every display: relative to the main region.
  const off = desk.toPicture({ x: -100, y: 50 });
  near(off.x, (-100 * 1050) / 1728, "off x");
  // Round trips.
  for (const [x, y] of [[10, 10], [1000, 600], [1100, 100], [1270, 120]]) {
    const back = desk.toPicture(desk.toPoint(x, y));
    near(back.x, x, `round trip x ${x}`);
    near(back.y, y, `round trip y ${y}`);
  }
  near(desk.pointsPerPixel(), 1728 / 1050, "points per pixel from the main region");
  desk.stop();
});

test("mapping uses an explicit layout when given (the picture the model saw)", async () => {
  const { desk } = await startedDesk();
  const swapped = [
    { ...THUMB, kind: "main", rect: { x: 0, y: 0, w: 1050, h: 591 } },
    { ...MAIN, kind: "thumb", rect: { x: 1056, y: 6, w: 218, h: 141 } },
  ];
  const point = desk.toPoint(525, 295.5, swapped);
  near(point.x, 1728 + 960, "swapped main x");
  near(point.y, -200 + 540, "swapped main y");
  near(desk.pointsPerPixel(swapped), 1920 / 1050, "swapped points per pixel");
  const back = desk.toPicture({ x: 100, y: 100 }, swapped);
  assert.ok(back.x >= 1056 && back.x < 1056 + 218, "display 1 lands in its thumbnail");
  // The stored layout is unchanged.
  assert.equal(desk.mainRegion().displayId, 1);
  desk.stop();
});

test("one display: the single main region covers the picture like the old mapping", async () => {
  const { desk } = await startedDesk({ layout: ONE, picture: { w: 1280, h: 826 } });
  const point = desk.toPoint(640, 413);
  near(point.x, 864, "x");
  near(point.y, 558.5, "y");
  near(desk.pointsPerPixel(), 1728 / 1280, "points per pixel");
  assert.equal(desk.regionAt(1279, 825).displayId, 1);
  desk.stop();
});

test("without a layout (older helper) the display/picture mapping still works", async () => {
  const { desk } = await startedDesk({ layout: null, picture: { w: 1280, h: 826 } });
  assert.equal(desk.layout, null);
  assert.equal(desk.regionAt(10, 10), null);
  const point = desk.toPoint(640, 413);
  near(point.x, 864, "x");
  near(point.y, 558.5, "y");
  const back = desk.toPicture({ x: 864, y: 558.5 });
  near(back.x, 640, "back x");
  near(desk.pointsPerPixel(), 1728 / 1280, "points per pixel");
  desk.stop();
});

test("draw and erase: fire-and-forget by default, rid when a reply is wanted", async () => {
  const { desk, helper } = await startedDesk();
  const sent = await desk.draw({ shape: "label", x: 10, y: 20, text: "hi" });
  assert.deepEqual(sent, { ok: true, drawId: "ink1" });
  assert.deepEqual(helper.last(), { shape: "label", x: 10, y: 20, text: "hi", op: "draw", id: "ink1" });

  const replied = desk.draw({ id: "ring", shape: "circle", cx: 5, cy: 5, r: 3, rid: "ignored" }, { reply: true });
  const line = helper.last();
  assert.equal(line.id, "ring", "id names the drawing");
  assert.match(line.rid, /^l\d+$/, "rid carries the reply id");
  helper.send({ id: line.rid, ok: true, drawId: "ring", visible: true, drawings: 2 });
  const answer = await replied;
  assert.equal(answer.ok, true);
  assert.equal(answer.drawId, "ring");
  assert.equal(answer.drawings, 2);

  await desk.erase();
  assert.deepEqual(helper.last(), { op: "erase" });
  const erased = desk.erase("ring", { reply: true });
  const eraseLine = helper.last();
  assert.equal(eraseLine.id, "ring");
  helper.send({ id: eraseLine.rid, ok: true, erased: 1, drawings: 1 });
  assert.equal((await erased).erased, 1);
  desk.stop();
});

test("review clamps the time and resolves with the helper's answer", async () => {
  const { desk, helper } = await startedDesk();
  const pending = desk.review({ x: 5, y: 6, ms: 100, label: "Glide will click Send" });
  const line = helper.last();
  assert.equal(line.op, "review");
  assert.equal(line.ms, 500);
  assert.equal(line.label, "Glide will click Send");
  helper.send({ id: line.id, ok: true, result: "elapsed", waitedMs: 502 });
  assert.deepEqual(await pending, { id: line.id, ok: true, result: "elapsed", waitedMs: 502 });
  const long = desk.review({ x: 1, y: 1, ms: 99999 });
  assert.equal(helper.last().ms, 15000);
  const longLine = helper.last();
  helper.send({ id: longLine.id, ok: false, code: "review_cancelled" });
  assert.equal((await long).code, "review_cancelled");
  desk.stop();
});

test("axAt resolves with the element, or times out after 800 ms", async () => {
  const { desk, helper } = await startedDesk();
  const found = desk.axAt(100, 200);
  const line = helper.last();
  assert.deepEqual({ op: line.op, x: line.x, y: line.y }, { op: "axAt", x: 100, y: 200 });
  helper.send({ id: line.id, ok: true, element: { role: "AXButton", title: "Send", pid: 42 } });
  assert.equal((await found).element.title, "Send");
  // desk.js unrefs its timers (they never hold the app open); a real helper
  // process keeps the loop alive, the fake does not.
  const keepAlive = setTimeout(() => {}, 5000);
  const started = Date.now();
  const silent = await desk.axAt(1, 2);
  const waited = Date.now() - started;
  clearTimeout(keepAlive);
  assert.equal(silent.ok, false);
  assert.equal(silent.code, "timeout");
  assert.ok(waited >= 700 && waited < 2000, `timed out after ${waited} ms`);
  desk.stop();
});

test("focusDisplay sends the display id; pending requests end when the helper exits", async () => {
  const { desk, helper } = await startedDesk();
  const focus = desk.focusDisplay(2);
  const line = helper.last();
  assert.deepEqual({ op: line.op, displayId: line.displayId }, { op: "focusDisplay", displayId: 2 });
  helper.send({ id: line.id, ok: true, main: 2, pinned: true });
  assert.equal((await focus).main, 2);
  desk.focusDisplay();
  assert.equal(helper.last().displayId, 0);
  const review = desk.review({ x: 1, y: 1, ms: 3000 });
  helper.child.emit("close", 1);
  assert.equal((await review).code, "helper_exited");
  assert.deepEqual(await desk.draw({ shape: "line", x1: 0, y1: 0, x2: 1, y2: 1 }), { ok: false, code: "helper_exited", error: "The live helper is not running.", drawId: "ink1" });
  desk.stop();
});

test("linger keeps the helper for the marks until a click, a changed screen or the time is up", async () => {
  const ended = (desk) => desk.child === null;
  const moved = await startedDesk();
  moved.desk.linger(5000);
  moved.helper.send({ ev: "user", kind: "mouse", t: 1 });
  moved.helper.send({ ev: "frame", seq: 1, t: 5, w: 1280, h: 826, path: "/x.jpg", change: 0.05 });
  await new Promise((resolve) => setImmediate(resolve));
  assert.equal(ended(moved.desk), false, "moving the mouse to look at a mark keeps it");
  assert.equal(moved.helper.written.some((line) => line.op === "erase"), false);
  moved.helper.send({ ev: "user", kind: "click", t: 2 });
  await new Promise((resolve) => setImmediate(resolve));
  assert.equal(ended(moved.desk), true);

  const changed = await startedDesk();
  changed.desk.linger(5000);
  changed.helper.send({ ev: "frame", seq: 2, t: 6, w: 1280, h: 826, path: "/x.jpg", change: 0.9 });
  await new Promise((resolve) => setImmediate(resolve));
  assert.equal(ended(changed.desk), true);

  const timed = await startedDesk();
  timed.desk.linger(20);
  await new Promise((resolve) => setTimeout(resolve, 60));
  assert.equal(ended(timed.desk), true);
});

test("a settled post-action frame avoids the timeout, never returning a pre-action frame early", async () => {
  const { desk, helper } = await startedDesk();
  helper.send({ ev: "frame", seq: 1, t: 3.9 });
  const pending = desk.waitForFrame({ stableAfter: 4, after: 4.12, timeoutMs: 1200 });
  assert.equal(desk.frameWaiters.size, 1);
  helper.send({ ev: "frame", seq: 2, t: 4.02 });
  helper.send({ ev: "frame", seq: 3, t: 4.05 });
  const began = Date.now();
  const result = await pending;
  assert.equal(result.seq, 3);
  assert.ok(Date.now() - began < 700, "did not hit the fallback timeout");
  assert.equal(desk.frameWaiters.size, 0);
  const next = desk.waitForFrame({ stableAfter: 5, after: 5.12 });
  helper.send({ ev: "frame", seq: 4, t: 5.01 });
  helper.send({ ev: "frame", seq: 5, t: 5.14 });
  assert.equal((await next).seq, 5);
  assert.equal(desk.frameWaiters.size, 0);
  desk.stop();
});
