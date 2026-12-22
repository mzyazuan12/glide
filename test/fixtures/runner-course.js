"use strict";
// A three-lane course without pictures: obstacles, a body that jumps, rolls and
// changes lanes as in such games, and what a trained sight would say about
// every frame, with its mistakes. Runs hundreds of times faster than a game.
const { makeRunner, KINDS, EDGES, BINS, EACH, SHAPE } = require("../../src/runner");

function randomOf(seed) { let a = seed >>> 0; return () => { a = (a + 0x6d2b79f5) >>> 0; let t = a; t = Math.imul(t ^ (t >>> 15), t | 1); t ^= t + Math.imul(t ^ (t >>> 7), t | 61); return ((t ^ (t >>> 14)) >>> 0) / 4294967296; }; }

// Obstacles between z and far; one lane (which wanders) can always be passed.
function grow(course, far, random, speed, tunnels = false, steps = false) {
  while (course.z < far) {
    const gap = speed * (0.55 + random() * 0.5); // seconds to react and to move
    const way = Math.max(0, Math.min(2, course.way + Math.floor(random() * 3) - 1)); let long = 14;
    for (let lane = 0; lane < 3; lane += 1) {
      const dice = random(); const open = lane === way || lane === course.way;
      if (open) { if (dice < 0.45) { const kind = ["low", "either", "high"][Math.floor(random() * 3)]; course.things.push({ lane, kind, z0: course.z, z1: course.z + 14, v: 0 }); } continue; }
      if (dice < 0.6) { const size = 60 + Math.floor(random() * 3) * 60; const ramp = random() < 0.25; if (ramp) course.things.push({ lane, kind: "ramp", z0: course.z - 30, z1: course.z, v: 0 }); course.things.push({ lane, kind: "train", z0: course.z, z1: course.z + size, v: 0 }); long = Math.max(long, size); } else if (dice < 0.72 && course.z > 600) { const size = 120 + Math.floor(random() * 2) * 60; course.things.push({ lane, kind: "train", meets: course.z, pace: [1, 1.5, 2][Math.floor(random() * 3)], size, z0: 0, z1: 0, v: -1 }); long = Math.max(long, size / 2); } else if (dice < 0.8) course.things.push({ lane, kind: "low", z0: course.z, z1: course.z + 14, v: 0 });
    }
    course.way = way; course.z += long + gap;
    // One-lane tunnels: whoever is inside stays on its lane.
    if (tunnels && random() < 0.12) { course.tubes.push({ z0: course.z, z1: course.z + 132 }); course.z += 132 + gap * 0.8; } else if (steps && random() < 0.12) { for (const lane of [0, 2]) course.things.push({ lane, kind: "step", z0: course.z, z1: course.z + 180, v: 0 }); course.way = 1; course.z += 180 + gap * 0.8; }
  }
}

// miss: how often a barrier is not seen in one look. mix: how often its kind is
// taken for another. shift: error of distances in units.
// far: how far trains that come towards its are seen.
function look(things, me, dt, { random, miss = 0, mix = 0, shift = 0, far = 560, waver = 0 }, tubes = []) {
  const out = new Float32Array(1 + 3 * BINS * EACH + 6 + 2 * BINS); const mixed = random() < waver; out[0] = dt * 6;
  for (let lane = 0; lane < 3; lane += 1) {
    const seen = things.filter((thing) => thing.lane === lane && !(thing.v && thing.z0 - me.z > far) && random() >= (thing.z1 - thing.z0 < 20 ? miss : miss / 4)).map((thing) => { const off = (random() - 0.5) * 2 * shift * (1 + Math.max(0, thing.z0 - me.z) / 100); return { ...thing, z0: thing.z0 + off, z1: thing.z1 + off, kind: thing.z1 - thing.z0 < 20 && random() < mix ? ["low", "either", "high"][Math.floor(random() * 3)] : thing.kind }; });
    for (let bin = 0; bin < BINS; bin += 1) {
      const at = 1 + (lane * BINS + bin) * EACH; const near = me.z + EDGES[bin]; const far = me.z + EDGES[bin + 1];
      const thing = seen.find((item) => item.z1 > near + 1 && item.z0 < far - 1); const kind = thing ? KINDS.indexOf(thing.kind === "step" ? "low" : thing.kind) : 0;
      for (let k = 0; k < KINDS.length; k += 1) out[at + k] = k === kind ? 0.88 : 0.02;
      out[at + 8] = Boolean(thing?.v) !== mixed ? 0.95 : 0.03;
      out[at + 7] = thing ? Math.max(0, Math.min(1, (thing.z0 - near) / (far - near))) : 0.5;
    }
  }
  const tail = 1 + 3 * BINS * EACH; out[tail] = 0.99; out[tail + 1] = me.x; out[tail + 2] = me.h / 30; out[tail + 3] = me.speed * out[0] / 10 * (1 + (random() - 0.5) * 0.06);
  for (let side = 0; side < 2; side += 1) for (let bin = 0; bin < BINS; bin += 1) out[tail + 6 + side * BINS + bin] = tubes.some((tube) => tube.z1 > me.z + EDGES[bin] + 1 && tube.z0 < me.z + EDGES[bin + 1] - 1) ? 0.9 : 0.04;
  return out;
}

// Plays one course; returns how long it lasted and what ended it.
function play({ seed = 1, seconds = 60, fps = 60, delay = 0.04, jitter = 0, late, speed: first = 110, grows = 1, sight = {}, tunnels = false, steps = false, body } = {}) {
  const random = randomOf(seed); const course = { z: 260, way: 1, things: [], tubes: [] }; const runner = makeRunner({ ...(late === undefined ? {} : { late }), ...(body ? { body } : {}) });
  const me = { z: 0, x: 0, lane: 1, from: 0, moving: 0, h: 0, vy: 0, roll: 0, speed: first }; const keys = []; const did = []; const step = 1 / 240;
  for (let n = 0, t = 0; t < seconds; n += 1, t = n * step) {
    if (process.env.TRACE && n % 16 === 0 && t > Number(process.env.TRACE) && t < Number(process.env.TRACE) + 2) console.log(t.toFixed(2), 'h', me.h.toFixed(1), 'vy', me.vy.toFixed(0), 'lane', me.lane, 'thinks', (globalThis.lastPlan ? `${globalThis.lastPlan.act}@${globalThis.lastPlan.at.toFixed(2)}/${globalThis.lastPlan.lives.toFixed(1)} ${globalThis.lastPlan.cost.toFixed(1)}` : ''), JSON.stringify(runner.view(t), (k, v) => (k === 'things' ? undefined : typeof v === 'number' ? +v.toFixed(1) : v)), course.things.filter((q) => q.z1 > me.z - 20 && q.z0 < me.z + 200).map((q) => `${q.lane}${q.kind}${Math.round(q.z0 - me.z)}..${Math.round(q.z1 - me.z)}`).join(' '), '| map', runner.view(t).things.filter((q) => q.near < 200).map((q) => `${q.lane}${q.kind}${Math.round(q.near)}..${Math.round(q.far)}`).join(' '));
    // They run as fast as it does, half as fast again, or twice as fast.
    for (const thing of course.things) if (thing.v) { thing.z0 = thing.meets + thing.pace * (thing.meets - me.z); thing.z1 = thing.z0 + thing.size; }
    if (n % Math.round(240 / fps) === 0) {
      course.things = course.things.filter((thing) => thing.z1 > me.z - 40); grow(course, me.z + 640, random, me.speed, tunnels, steps); for (const thing of course.things) if (thing.v) { thing.z0 = thing.meets + thing.pace * (thing.meets - me.z); thing.z1 = thing.z0 + thing.size; }
      runner.see(look(course.things, me, 1 / fps, { random, ...sight }, course.tubes), t); const key = runner.next(t);
      if (key) { runner.did(key, t); keys.push([t + delay + random() * jitter, key]); did.push(`${t.toFixed(2)} ${key}`); }
    }
    while (keys.length && keys[0][0] <= t) {
      const [, key] = keys.shift();
      if (key === "left" || key === "right") { const lane = Math.max(0, Math.min(2, me.lane + (key === "left" ? -1 : 1))); if (lane !== me.lane) { if (course.tubes.some((tube) => tube.z0 < me.z + 4 && tube.z1 > me.z)) return { lasted: t, by: "tunnel wall", z: 0, x: me.x, h: me.h, speed: me.speed, did: did.slice(-4) }; me.lane = lane; } } else if (key === "up") { if (!me.vy) { me.vy = 96; me.h += 0.01; me.roll = 0; } } else { me.roll = 0.38; if (me.h > 1 && me.vy) me.vy = -140; }
    }
    me.speed = Math.min(260, first + t * grows); me.z += me.speed * step;
    const goal = me.lane - 1; const stride = me.speed / 30 * step; me.x = Math.abs(goal - me.x) < stride ? goal : me.x + Math.sign(goal - me.x) * stride;
    me.roll = Math.max(0, me.roll - step);
    const under = course.things.filter((thing) => SHAPE[thing.kind].roof && Math.abs(thing.lane - 1 - me.x) < 0.5 && me.z > thing.z0 - 1 && me.z < thing.z1 + 1).map((thing) => (thing.kind === "ramp" ? 29 * (me.z - thing.z0) / (thing.z1 - thing.z0) : SHAPE[thing.kind].y1)).filter((y) => me.h >= y - 6); const ground = Math.max(0, ...under);
    if (me.vy || me.h > ground + 0.2) { me.h += me.vy * step; me.vy -= 211 * step; if (me.h <= ground) { me.h = ground; me.vy = 0; } } else me.h = ground;
    for (const thing of course.things) {
      if (Math.abs(thing.lane - 1 - me.x) > 0.62 || me.z < thing.z0 - 3 || me.z > thing.z1 + 3) continue;
      const shape = SHAPE[thing.kind]; if (thing.kind === "ramp" && Math.abs(goal - me.x) > 0.3 && me.h < 18 && me.z > thing.z0 + 2 && me.z < thing.z1 - 4) return { lasted: t, by: "ramp side", z: thing.z0 - me.z, x: me.x, h: me.h, speed: me.speed, did: did.slice(-4) }; if (thing.kind === "ramp" || me.h >= shape.y1 - 3 || me.h + (me.roll ? 4.5 : 11) <= shape.y0 + 0.5) continue;
      return { lasted: t, by: thing.kind, z: thing.z0 - me.z, x: me.x, h: me.h, speed: me.speed, did: did.slice(-4) };
    }
  }
  return { lasted: seconds, by: "", did: did.slice(-4) };
}
module.exports = { play, look, grow, randomOf };
if (require.main === module) {
  const [count = "20", seconds = "60", json = "{}"] = process.argv.slice(2); const runs = [];
  for (let seed = 1; seed <= Number(count); seed += 1) runs.push({ seed, ...play({ seed, seconds: Number(seconds), ...JSON.parse(json) }) });
  const sorted = runs.map((run) => run.lasted).sort((a, b) => a - b); const lost = runs.filter((run) => run.by);
  console.log(`${json}: middle ${sorted[sorted.length >> 1].toFixed(1)} s, whole course ${runs.length - lost.length}/${runs.length}, all ${sorted.reduce((a, b) => a + b, 0).toFixed(0)} s, one loss in ${(sorted.reduce((a, b) => a + b, 0) / Math.max(1, lost.length)).toFixed(0)} s`);
  for (const run of lost.slice(0, 6)) console.log(" ", JSON.stringify({ ...run, lasted: +run.lasted.toFixed(2), z: +run.z.toFixed(1), x: +run.x.toFixed(2), h: +run.h.toFixed(1), speed: Math.round(run.speed) }));
}
