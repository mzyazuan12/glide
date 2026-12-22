"use strict";

const assert = require("node:assert/strict");
const test = require("node:test");
const fs = require("node:fs");
const path = require("node:path");
const { EventEmitter } = require("node:events");
const { spawnSync } = require("node:child_process");
const { Player, Play, playerFiles, unpack } = require("../src/player");
const { parseLine } = require("../src/grammar");
const { BINS, EACH } = require("../src/runner");
const { look, randomOf } = require("./fixtures/runner-course");

const TAIL = 1 + 3 * BINS * EACH;

// A run on an empty track with one low thing, as the sight would tell it.
function course(play, { seconds, from = 0, on = () => true, track = "empty" }) {
  const random = randomOf(3); const out = []; const me = { z: 0, x: 0, h: 0, speed: 120 };
  const things = track === "empty" ? [] : track === "low" ? [{ lane: 1, kind: "low", z0: 200, z1: 214, v: 0 }] : Array.from({ length: 40 }, (_, k) => ({ lane: 1, kind: "wall", z0: 300 + k * 260, z1: 340 + k * 260, v: 0 }));
  for (let t = from; t < from + seconds; t += 1 / 60) {
    me.z = (t - from) * me.speed;
    const numbers = look(things, me, 1 / 60, { random });
    if (!on(t)) numbers[TAIL] = 0.02;
    const said = play.see(numbers, t);
    if (said.key || said.event) out.push({ t: Number((t - from).toFixed(2)), ...said });
  }
  return out;
}

test("the player knows its kind of game and jumps over what is in the way", () => {
  const said = course(new Play(), { seconds: 1.62, track: "low" });
  assert.equal(said[0].event, "knows");
  assert.ok(said[0].t < 1, `after ${said[0].t} s`);
  assert.equal(said.find((item) => item.key).key, "up");
});

test("another picture is not played, and the place of the game is looked for again", () => {
  const said = course(new Play(), { seconds: 3, on: () => false });
  assert.ok(said.length >= 2);
  assert.ok(said.every((item) => item.event === "again"));
});

test("a lost run is told once with its length, and the next one started after the offers have passed", () => {
  const play = new Play(); course(play, { seconds: 1 });
  const said = course(play, { seconds: 14, from: 1, on: (t) => t < 4 }).filter((item) => item.event !== "again");
  const lost = said.filter((item) => item.event === "lost");
  assert.equal(lost.length, 1);
  assert.ok(Math.abs(lost[0].seconds - 3.4) < 0.7, `${lost[0].seconds} s`);
  const first = said.find((item) => item.key === "space");
  assert.ok(first.t > 10 && first.t < 12, `space at ${first.t}`);
});

test("where left and right move nothing it gives the game back", () => {
  const said = course(new Play(), { seconds: 25, track: "walls" });
  assert.ok(said.some((item) => item.event === "strange"));
});

test("the helper's packets come apart whatever way they arrive", () => {
  const numbers = new Float32Array([1.5, -2, 3]); const time = Buffer.alloc(8); time.writeDoubleLE(12.25);
  const packet = (kind, ...parts) => { const body = Buffer.concat([Buffer.from(kind), ...parts]); const head = Buffer.alloc(4); head.writeUInt32LE(body.length); return Buffer.concat([head, body]); };
  const all = Buffer.concat([packet("J", Buffer.from("{\"ev\":\"ready\"}")), packet("N", time, Buffer.from(numbers.buffer)), packet("J", Buffer.from("{\"ev\":\"stage\"}"))]);
  for (const size of [1, 7, all.length]) {
    const got = []; const take = unpack((message) => got.push(message.ev), (list, t) => got.push([...list, t]));
    for (let at = 0; at < all.length; at += size) take(all.subarray(at, at + size));
    assert.deepEqual(got, ["ready", [1.5, -2, 3, 12.25], "stage"]);
  }
});

test("play and play off are commands", () => {
  const picture = { w: 1000, h: 600 };
  assert.equal(parseLine("play", { picture }).op, "play");
  assert.equal(parseLine("play off", { picture }).op, "playOff");
});

test("the player tells how its runs go and lets go at the end", async () => {
  const worker = new EventEmitter(); worker.sent = []; worker.postMessage = (message) => worker.sent.push(message);
  const player = new Player({ helper: "h", model: "m", start: () => worker });
  const opened = player.open(500); worker.emit("message", { type: "ready" });
  assert.deepEqual(await opened, { ok: true });
  assert.equal(player.state, "looking");
  for (const message of [{ type: "knows" }, { type: "playing", on: true }, { type: "lost", seconds: 31.26 }, { type: "playing", on: false }]) worker.emit("message", message);
  assert.deepEqual([player.state, player.runs], ["between", [31.3]]);
  player.stop();
  assert.deepEqual(worker.sent, ["stop"]);
});

const files = playerFiles(path.join(__dirname, "..", "bin", "livedesk"));
test("the built helper finds the moving part of the screen and answers in the planner's shape", { skip: !files || !fs.existsSync(files.helper) }, () => {
  const [w, h] = [640, 400]; const parts = [];
  for (let n = 0; n < 40; n += 1) {
    const head = Buffer.alloc(16); head.writeUInt32LE(w, 0); head.writeUInt32LE(h, 4); head.writeDoubleLE(100 + n / 15, 8);
    const pixels = Buffer.alloc(w * h * 4, 200);
    for (let y = 64; y < 352; y += 1) for (let x = 96; x < 544; x += 1) pixels.fill(((x >> 5) + (y >> 5) + n) % 2 ? 230 : 30, (y * w + x) * 4, (y * w + x) * 4 + 4);
    parts.push(head, pixels);
  }
  const { stdout, status } = spawnSync(files.helper, [files.model, "pictures"], { input: Buffer.concat(parts), maxBuffer: 1e8, timeout: 60000 });
  const told = []; const looks = []; unpack((message) => told.push(message), (numbers) => looks.push(numbers))(stdout);
  assert.equal(status, 0);
  assert.deepEqual([told[0].ev, told[0].x, told[0].y, told[0].w, told[0].h], ["stage", 96, 64, 448, 288]);
  assert.ok(looks.length > 20);
  assert.ok(looks.every((numbers) => numbers.length === TAIL + 6 + 2 * BINS));
  assert.ok(looks.at(-1)[TAIL] < 0.5, "a checkerboard is no such game");
});
