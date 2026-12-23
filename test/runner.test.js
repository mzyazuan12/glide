"use strict";

const test = require("node:test");
const assert = require("node:assert/strict");
const { makeRunner, plan, SHAPE, BINS, EACH } = require("../src/runner");
const { play, look, randomOf } = require("./fixtures/runner-course");

const thing = (lane, kind, z0, z1, v = 0) => ({ lane, kind, z0, z1, v, ...SHAPE[kind] });
const from = (lane) => ({ lane, dir: 0, slideLeft: 0 });

test("the planner jumps what is low, rolls under what hangs, and goes round what is neither", () => {
  assert.equal(plan([thing(1, "low", 40, 54), thing(0, "wall", -10, 200), thing(2, "wall", -10, 200)], from(1), 110).act, "up");
  assert.equal(plan([thing(1, "high", 40, 54), thing(0, "wall", -10, 200), thing(2, "wall", -10, 200)], from(1), 110).act, "down");
  assert.equal(plan([thing(1, "wall", 60, 80), thing(0, "wall", -10, 200)], from(1), 110).act, "right");
  assert.equal(plan([thing(0, "train", 60, 200)], from(1), 110).act, "stay");
});

test("a train that comes towards its is left in time", () => {
  const best = plan([thing(1, "train", 260, 380, -110), thing(0, "wall", -10, 400)], from(1), 110);
  assert.equal(best.act, "right");
  assert.equal(best.lives, 2.2);
});

test("the map keeps a thing that single looks miss, at its place", () => {
  const random = randomOf(4); const runner = makeRunner(); const things = [thing(2, "low", 200, 214)]; const me = { z: 0, x: 0, h: 0, speed: 120 };
  for (let n = 0; n < 60; n += 1) { me.z = n * 2; runner.see(look(things, me, 1 / 60, { random, miss: 0.3 }), n / 60); }
  const seen = runner.view().things;
  assert.equal(seen.length, 1);
  assert.equal(seen[0].kind, "low"); assert.equal(seen[0].lane, 2);
  assert.ok(Math.abs(seen[0].near - 82) < 5, `at ${seen[0].near}`);
});

test("it presses nothing while no such game is on the screen", () => {
  const runner = makeRunner(); const nothing = new Float32Array(1 + 3 * BINS * EACH + 6);
  for (let n = 0; n < 60; n += 1) { assert.equal(runner.see(nothing, n / 30), false); assert.equal(runner.next(n / 30), ""); }
  assert.equal(runner.sure(nothing), 0);
});

test("with every way shut it presses the game's own way out, once", () => {
  const things = [0, 1, 2].map((lane) => thing(lane, "wall", 300, 400)); const runner = makeRunner(); const pressed = [];
  for (let n = 0; n < 150; n += 1) { const me = { z: n * 2, x: 0, h: 0, speed: 120 }; runner.see(look(things, me, 1 / 60, { random: randomOf(4) }), n / 60); const key = runner.next(n / 60); if (key) { runner.did(key, n / 60); pressed.push([key, 300 - me.z]); } if (me.z > 285) break; }
  const boards = pressed.filter(([key]) => key === "space");
  assert.equal(boards.length, 1, JSON.stringify(pressed));
  assert.ok(boards[0][1] > 8 && boards[0][1] < 70, `at ${boards[0][1]}`);
});

test("when the way out only opens a shop, it is not pressed for ever", () => {
  const things = [0, 1, 2].map((lane) => thing(lane, "wall", 300, 400)); const runner = makeRunner(); let presses = 0; let t = 0;
  for (let run = 0; run < 4; run += 1) {
    let z = 0; let still = 0;
    for (let n = 0; n < 700; n += 1) { t += 1 / 60; const numbers = look(things, { z, x: 0, h: 0, speed: 120 }, 1 / 60, { random: randomOf(4) }); if (still) numbers[1 + 3 * BINS * EACH + 3] = 0; else z += 2; runner.see(numbers, t); const key = runner.next(t); if (key) runner.did(key, t); if (key === "space") { presses += 1; still = 1; } if (z > 292) break; }
  }
  assert.equal(presses, 2);
});

test("whole courses without a loss when it sees well, long runs when one look in five is wrong", () => {
  for (const seed of [1, 2, 3, 4]) { const run = play({ seed, seconds: 25, fps: 30 }); assert.equal(run.by, "", JSON.stringify(run)); }
  const noisy = [1, 2, 4, 5].map((seed) => play({ seed, seconds: 25, fps: 30, sight: { miss: 0.2, mix: 0.15, shift: 2 } }).lasted);
  assert.ok(noisy.reduce((a, b) => a + b, 0) > 70, noisy.join(" "));
});
