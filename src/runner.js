// What the game player knows in a game where you run or drive away from the camera on
// three lanes and things come at you: a map of what stands where, and the key
// that keeps you going longest. Plain JavaScript without requires.
//
// The picture is read by a small trained network (native/player.m, a few
// milliseconds a frame). One look can be wrong; the map keeps what many looks
// agreed on, at the place in the world where it stands.
//
// makeRunner() -> { see(numbers, t), view(t), next(t), did(key, t), reset() }
//   numbers  what one look gave: [seconds between the two pictures compared,
//            3 lanes x 50 distances x 9, then playing, x, height, moved, roll, air,
//            2 x 50: a wall between the left and middle, middle and right lane]
// Distances are in units of the world: a lane is 20 wide.
(function attach(root) {
  "use strict";
  const { abs, max, min, floor, round, exp } = Math;

  const EDGES = [];
  for (let z = -16; z < 80; z += 4) EDGES.push(z);
  for (let z = 80; z < 200; z += 10) EDGES.push(z);
  for (let z = 200; z < 360; z += 20) EDGES.push(z);
  for (let z = 360; z <= 600; z += 40) EDGES.push(z);
  const BINS = EDGES.length - 1;
  const KINDS = ["free", "low", "either", "high", "ramp", "train", "wall"];
  const EACH = KINDS.length + 2;             // and: how far into the bin its front is, does it come towards its
  // How tall they are: jump over what is under 21, roll under what has a gap.
  // (step: a platform beside the track, seen as something low that goes on and on)
  const SHAPE = { low: { y0: 0, y1: 12.6 }, either: { y0: 7.5, y1: 15.4 }, high: { y0: 7.5, y1: 30 }, ramp: { y0: 0, y1: 29, ramp: true, roof: true }, train: { y0: 0, y1: 29, roof: true }, wall: { y0: 0, y1: 90 }, step: { y0: 0, y1: 8.4, roof: true } };

  // ------------------------------------------------------------- planning
  // How it moves: jump speed and gravity, the fast way down, how long a roll
  // and a change of lane take, how tall it is standing and rolling.
  const BODY = { v0: 96, g: 211, dive: -140, roll: 0.36, slide: 0.3, tall: 11, low: 4.5, half: 5, back: 3, margin: 7, tail: 14, lead: 26, step: 0.05, horizon: 2.2, beam: 220 };

  const rampAt = (thing, z, z0, z1) => thing.y1 * min(1, max(0, (z - z0 + 3) / max(1, z1 - z0)));
  // Between two lanes: s.lane is where it is going, s.dir from which side, and
  // s.slideLeft how long it still takes (p.slide for a whole lane; two changes
  // in a row are one long one).
  const across = (s, p) => (s.slideLeft > 0 ? s.lane - s.dir * s.slideLeft / p.slide : s.lane);
  // 2 when it hits its; else the price of how close or how doubtful it is.
  // While it changes lanes it wants more room ahead: nothing is timed to the
  // millisecond, and what is squeezed into is hit sooner or later.
  function touch(things, s, z, t, p) {
    const at = across(s, p); const top = s.h + (s.roll > 0 ? p.low : p.tall); const moving = s.slideLeft > 0; const ahead = moving ? p.lead : p.margin;
    let close = 0;
    for (const thing of things) {
      const z0 = thing.z0 + thing.v * t; const z1 = thing.z1 + thing.v * t;
      if (z1 < z - p.back - (moving ? p.tail : p.margin) || z0 > z + p.half + ahead || abs(thing.lane - at) > 0.76) continue;
      // Up a ramp only from its front: it has sides, like the wagon it is.
      if (thing.ramp && (moving ? s.h >= thing.y1 - 8 || z + p.half < z0 : s.h >= rampAt(thing, z, z0, z1) - 9)) { if (moving && z > z0 - 4) close = max(close, 0.6); continue; }
      const passes = s.h >= thing.y1 - 1 || top <= thing.y0; const behind = z1 < z - p.back; const before = z0 > z + p.half;
      if (behind || before) {
        if (passes || (thing.ramp && before)) continue;
        close = max(close, behind ? (moving ? 1.6 * (1 - (z - p.back - z1) / p.tail) : 0.05) : moving ? 0.6 * (1 - (z0 - z - p.half) / (ahead + 1)) : 0.12);
        continue;
      }
      if (passes) {
        if (thing.doubt) close = max(close, 0.35);
        if (top <= thing.y0) { if (s.roll < 0.1) close = max(close, 0.5); } // about to stand up under it
        else if (s.h < thing.y1 + 5 && thing.y1 < 20) close = max(close, s.h < thing.y1 + 2 ? 1 : 0.4);
        // Onto a roof with little to spare over its edge.
        else if (thing.roof && !thing.ramp && s.vy < 0 && z < z0 + (thing.v ? 16 : 9) && s.h < thing.y1 + 10) { if (s.h < thing.y1 + 3) return 2; close = max(close, 1.2); }
        continue;
      }
      if (!thing.soft) return 2;
      close = max(close, 3 * thing.sure);
    }
    return close;
  }
  function floorAt(things, s, z, t, p) {
    let y = 0; const under = round(across(s, p));
    for (const thing of things) {
      if (!thing.roof || thing.lane !== under) continue;
      const z0 = thing.z0 + thing.v * t; const z1 = thing.z1 + thing.v * t;
      if (z < z0 - 2 || z > z1 + 2) continue;
      const height = thing.ramp ? rampAt(thing, z, z0, z1) : thing.y1;
      if (height > y && s.h >= height - (thing.ramp ? 12 : 3)) y = height;
    }
    return y;
  }
  // Every state it could be in goes forward together, one step of time at a
  // time, so waiting is weighed as fairly as acting.
  // dividers: walls between two lanes (side 0: left and middle, 1: middle and
  // right); as long as one stands beside its, nobody changes there.
  function plan(things, start, speed, p = BODY, dividers = []) {
    const shut = (side, z) => { let dear = 0; for (const wall of dividers) if (wall.side === side && wall.z0 < z + speed * p.slide + p.half && wall.z1 > z - p.half) { if ((wall.sure ?? wall.z1) > z - p.half) return Infinity; dear = 2.5; } return dear; };
    // Nothing in its own way at all: no need to think.
    if (!p.first && !start.slideLeft && !start.vy && start.h < 1 && !things.some((thing) => thing.lane === start.lane && thing.z1 > -p.half - p.margin && thing.z0 + min(0, thing.v) * p.horizon < speed * p.horizon + p.half + p.margin)) return { score: p.horizon * 10, lives: p.horizon, act: "stay", at: 0, cost: 0 };
    const near = things.filter((thing) => thing.z1 > -p.half - p.margin - 5 && thing.z0 + min(0, thing.v) * p.horizon < speed * p.horizon + 15);
    let layer = [{ dir: 0, slideLeft: 0, h: 0, vy: 0, roll: 0, wait: 0, ...start, cost: 0, act: null, at: 0 }];
    let best = null;
    const keep = (s, t, extra) => { const score = t * 10 - s.cost - extra; if (!best || score > best.score) best = { score, lives: t, act: s.act || "stay", at: s.act ? s.at : 0, cost: s.cost + extra }; };
    for (let t = 0, z = 0; t < p.horizon - 1e-6; t += p.step, z += speed * p.step) {
      const next = new Map();
      const put = (s) => {
        const d = p.step;
        s.slideLeft = max(0, s.slideLeft - d); if (!s.slideLeft) s.dir = 0;
        s.roll = max(0, s.roll - d); s.wait -= d;
        const ground = floorAt(near, s, z + speed * d, t + d, p);
        if (s.vy !== 0 || s.h > ground + 0.5) { s.h += s.vy * d - p.g * d * d / 2; s.vy -= p.g * d; if (s.h <= ground) { s.h = ground; if (s.vy < -125) s.wait = 0.08; s.vy = 0; } } else s.h = ground;
        const was = touch(near, s, z + speed * d, t + d, p);
        if (was === 2) { keep(s, t, 2); return; }
        s.cost += was;
        const key = s.lane + 3 * (s.dir + 1) + 9 * round(s.slideLeft / 0.05) + 180 * round(s.roll * 10) + 1800 * (s.wait > 0 ? 1 : 0) + 3600 * round(s.h / 3) + 144000 * (round(s.vy / 25) + 20);
        const old = next.get(key);
        if (!old || old.cost > s.cost) next.set(key, s);
      };
      for (const s of layer) {
        if (s.wait <= 0) {
          const act = (name, change, price) => (p.first && !s.act && name !== p.first ? 0 : put({ ...s, ...change, wait: 0.06, cost: s.cost + price + again, act: s.act || name, at: s.act ? s.at : t }));
          // What has to be done anyway is done early, not at the last moment.
          const later = s.act ? 0 : t; const again = s.act ? 0 : max(0, (p.busy || 0) - t) * 4;
          const pos = across(s, p);
          for (const way of [-1, 1]) {
            const lane = s.lane + way; if (lane < 0 || lane > 2) continue; const wall = shut(way < 0 ? lane : s.lane, z); if (wall === Infinity) continue;
            act(way < 0 ? "left" : "right", { lane, dir: lane > pos ? 1 : -1, slideLeft: abs(lane - pos) * p.slide }, 0.4 + (p.chase || 0) + 0.25 * later + wall + (s.dir === -way ? 3 : 0) + (!s.act && way === p.undo && t < 0.5 ? 1 : 0)); // half way back again: only when nothing else is left
          }
          if (!s.vy) act("up", { vy: p.v0, roll: 0 }, 0.35 + 0.05 * later);
          if (!s.roll) act("down", { vy: s.vy ? p.dive : 0, roll: p.roll }, (s.vy ? 0.9 : 0.3) + 0.05 * later);
        }
        if (!p.first || s.act) put({ ...s });
      }
      if (!next.size) return best;
      layer = [...next.values()];
      if (layer.length > p.beam) { layer.sort((a, b) => a.cost - b.cost); layer.length = p.beam; }
    }
    // The middle has two ways out; a roof has no barriers.
    for (const s of layer) keep(s, p.horizon, (s.lane === 1 ? 0 : 0.1) - (s.h > 20 && !s.vy ? 0.12 : 0));
    return best;
  }

  // ------------------------------------------------------------------ map
  const CELL = 2; const CELLS = 512; const AHEAD = 580; const BEHIND = 16;
  // One map in the world, and one that travels with what comes towards its for
  // every pace such things have: as fast as it runs, half as fast again, twice.
  const PACES = [1, 1.5, 2];
  function makeMap(size) { return { p: new Float32Array(3 * CELLS * size), stamp: new Float64Array(3 * CELLS).fill(-1), seen: new Uint16Array(3 * CELLS), size }; }
  function blend(map, lane, place, from, at, rate) {
    const cell = lane * CELLS + ((place % CELLS) + CELLS) % CELLS; const to = cell * map.size;
    if (map.stamp[cell] !== place) { map.stamp[cell] = place; map.seen[cell] = 1; for (let k = 0; k < map.size; k += 1) map.p[to + k] = from[at + k]; return; }
    if (map.seen[cell] < 1000) map.seen[cell] += 1;
    const share = max(rate, 1 / map.seen[cell]);
    for (let k = 0; k < map.size; k += 1) map.p[to + k] += (from[at + k] - map.p[to + k]) * share;
  }

  root.makeRunner = function makeRunner({ body = BODY, late: first = 0.07 } = {}) {
    // From a picture to the moment a key pressed on it shows: measured from its own moves.
    let late = first; let waiting = null;
    const still = makeMap(KINDS.length); const coming = PACES.map(() => makeMap(1)); const walls = makeMap(1);
    // Whether a train comes towards its is told less surely than where it is
    // (a jump looks alike), so that is asked over more looks.
    const stillComes = makeMap(1); const comingComes = PACES.map(() => makeMap(1));
    const row = new Float32Array(KINDS.length); const one = new Float32Array(1); const comes = new Float32Array(1); const none = new Float32Array(1); const clear = new Float32Array(KINDS.length); clear[0] = 1;
    const me = { t: -1, playing: 0, going: 1, x: 0, height: 0, speed: 110, sure: 0, z: 0, looks: 0, since: -1 };
    const keys = { target: 1, lanes: 0, slideAt: -9, lastAt: -9, upAt: -9, name: "" };

    function reset() { for (const map of [still, ...coming, walls, stillComes, ...comingComes]) map.stamp.fill(-1); for (const list of [...fronts, ...known]) list.length = 0; tracks.fill([]); me.looks = 0; me.sure = 0; me.speed = 110; me.since = -1; keys.target = clampLane(me.x + 1); keys.slideAt = keys.lastAt = keys.upAt = -9; rest(); }
    const clampLane = (value) => max(0, min(2, round(value)));

    let bins = BINS;
    function see(numbers, t) {
      const dt = me.t >= 0 ? t - me.t : 0;
      bins = min(BINS, round((numbers.length - 7) / (3 * EACH + 2))); // how far this sight looks
      const tail = 1 + 3 * bins * EACH;
      const playing = numbers[tail];
      // A picture of the game that stands still (it was caught, a box is in
      // front) is not being played: no key belongs there.
      const goes = numbers[0] > 0.02 && numbers[0] < 0.6 ? numbers[tail + 3] * 10 / numbers[0] > 35 ? 1 : 0 : me.going; me.going += (goes - me.going) * min(1, max(dt, 0.004) * 7);
      // The way out was pressed and the game stood still at once: there is none
      // left (it opens a shop instead). Twice in a row, and it is not tried again.
      if (doom.watch && t - doom.at > 1.5) { doom.watch = false; doom.empty = 0; } else if (doom.watch && me.going < 0.3) { doom.watch = false; doom.empty += 1; }
      me.playing += ((me.going < 0.3 ? 0 : playing) - me.playing) * 0.3;
      if (dt > 0.6 || dt < 0) reset();
      me.t = t;
      if (me.playing < 0.5) { if (me.since >= 0) reset(); return false; }
      if (me.since < 0) { me.since = t; me.height = numbers[tail + 2] * 30; rest(); keys.target = clampLane(numbers[tail + 1] + 1); me.x = numbers[tail + 1]; }
      // How fast the ground goes by, from the two pictures of one look.
      if (numbers[0] > 0.04) { const speed = numbers[tail + 3] * 10 / numbers[0]; if (speed > 40 && speed < 420) { me.sure += 1; me.speed += (speed - me.speed) * max(0.04, 1 / (1 + me.sure)); } }
      if (dt > 0) me.z += me.speed * dt;
      me.x += (numbers[tail + 1] - me.x) * 0.6; me.height += (numbers[tail + 2] * 30 - me.height) * 0.6;
      me.looks += 1;
      const { asked } = answers; if (asked) { if ((me.x - asked.x) * asked.way > 0.45) { answers.yes += 1; answers.asked = null; } else if (t - asked.t > late + 0.7) { answers.no += 1; answers.asked = null; } }
      settle(numbers); mark(numbers, t); react(numbers[tail + 1], numbers[tail + 2] * 30, t);
      for (let lane = 0; lane < 3; lane += 1) {
        for (let bin = 0; bin < bins; bin += 1) {
          const at = 1 + (lane * bins + bin) * EACH; const near = EDGES[bin]; const far = EDGES[bin + 1];
          for (let k = 0; k < KINDS.length; k += 1) row[k] = numbers[at + k];
          one[0] = numbers[at + 5]; comes[0] = numbers[at + 8]; const train = numbers[at + 5] > 0.4;
          const rate = near < 60 ? 0.22 : near < 150 ? 0.14 : 0.08;
          // Where something begins, the network also says how far into the bin.
          const starts = bin > 0 && numbers[at] < 0.5 && numbers[at - EACH] > 0.5; const front = starts ? near + max(0, min(1, numbers[at + 7])) * (far - near) : near;
          for (let place = Math.ceil((me.z + near) / CELL); place * CELL < me.z + far; place += 1) if (place * CELL + CELL / 2 < me.z + front) blend(still, lane, place, clear, 0, rate); else { blend(still, lane, place, row, 0, rate); if (train) blend(stillComes, lane, place, comes, 0, 0.07); }
          for (let k = 0; k < PACES.length; k += 1) {
            const own = (1 + PACES[k]) * me.z;
            for (let place = Math.ceil((own + near) / CELL); place * CELL < own + far; place += 1) if (place * CELL + CELL / 2 < own + front) blend(coming[k], lane, place, none, 0, rate); else { blend(coming[k], lane, place, one, 0, rate); if (train) blend(comingComes[k], lane, place, comes, 0, 0.07); }
          }
        }
      }
      const sides = tail + 6;
      for (let side = 0; side < 2; side += 1) for (let bin = 0; bin < bins && EDGES[bin] < 200; bin += 1) {
        one[0] = numbers[sides + side * bins + bin] || 0;
        for (let place = Math.ceil((me.z + EDGES[bin]) / CELL); place * CELL < me.z + EDGES[bin + 1]; place += 1) blend(walls, side, place, one, 0, 0.2);
      }
      fly(dt, numbers[tail + 2] * 30);
      return true;
    }

    // Where the newest looks see things begin (places in the world). The map
    // knows best that something stands there, these know best where exactly.
    // Do its own keys move the figure? Where they never do, it is another game.
    const answers = { asked: null, yes: 0, no: 0 };
    const RESCUE = 0.3; const doom = { looks: 0, at: -9, watch: false, empty: 0 };
    const LOOKBACK = 1; const WAYS = [-1, 0, ...PACES];
    const fronts = [[], [], []]; const known = [[], [], []]; const tracks = [[], [], []];
    function mark(numbers, t) {
      for (let lane = 0; lane < 3; lane += 1) {
        const list = fronts[lane]; while (list.length && t - list[0].t > LOOKBACK) list.shift();
        for (let bin = 1; bin < bins; bin += 1) {
          const at = 1 + (lane * bins + bin) * EACH; if (numbers[at] >= 0.5 || numbers[at - EACH] <= 0.5) continue;
          const ahead = EDGES[bin] + max(0, min(1, numbers[at + 7])) * (EDGES[bin + 1] - EDGES[bin]);
          list.push({ t, i: me.looks, ahead, z: me.z, comes: numbers[at + 8], long: numbers[at + 4] + numbers[at + 5] > numbers[at + 1] + numbers[at + 2] + numbers[at + 3] });
        }
        tracks[lane] = follow(lane);
      }
    }

    // The things whose beginnings the last looks agree on, and how each moves.
    // Every beginning seen just now is followed back in time at every pace: the
    // right one passes through the earlier looks as well, a wrong one misses
    // them. (-1: it keeps its distance; the edge of what hides it, no thing.)
    function follow(lane) {
      const list = fronts[lane]; const found = []; if (me.t - me.since < 1.2) return found;
      const { looks } = me; const used = new Set();
      for (let round = 0; round < 3; round += 1) {
        let best = null;
        for (let k = list.length - 1; k >= 0 && me.t - list[k].t < 0.12; k -= 1) {
          if (used.has(list[k])) continue;
          for (const pace of WAYS) {
            const now = list[k].ahead - (1 + pace) * (me.z - list[k].z); let sum = 0; let first = looks; let deep = me.z; let kinds = 0; let count = 0; let last = -1;
            for (let n = list.length - 1; n >= 0; n -= 1) {
              const front = list[n]; if (front.i === last || used.has(front)) continue; const wide = 5 + front.ahead * 0.035; const off = (front.ahead - now - (1 + pace) * (me.z - front.z)) / wide; if (abs(off) > 2) continue;
              sum += exp(-off * off / 1.5) * (0.6 + (pace > 0 ? front.comes : 1 - front.comes) * 0.8); kinds += front.long ? 1 : 0; count += 1; first = front.i; deep = front.z; last = front.i;
            }
            if (count < 6 || me.z - deep < 14) continue;
            const share = sum / (looks - first + 4); const score = sum * min(1, share + 0.35); if (!best || score > best.score) best = { near: now, pace, score, share, count, run: me.z - deep, long: kinds > count / 2 };
          }
        }
        if (!best) break;
        for (const front of list) if (abs(front.ahead - best.near - (1 + best.pace) * (me.z - front.z)) < 2 * (5 + front.ahead * 0.035)) used.add(front);
        if (best.share > 0.3) found.push(best);
      }
      return found;
    }
    // How does the thing that begins there move? 0: it stands and keeps its
    // place in the world while it runs; else its pace, as many times hers;
    // -1: cannot be told yet. Once told, it holds until the thing is past its.
    function motion(lane, near) {
      if (me.t - me.since < 1.2) return -1;
      const list = known[lane]; for (let i = list.length - 1; i >= 0; i -= 1) if (me.t - list[i].t > 0.3) list.splice(i, 1);
      // The front is past its (or cannot be told now): it is still the same thing as a moment ago.
      const old = () => {
        let found = null;
        for (const item of list) { const front = item.place - (1 + item.pace) * me.z; if ((abs(front - near) < 26 || (near < 6 && (front < 10 || item.beside))) && (!found || item.beside || !found.beside)) found = item; }
        if (!found) return -1;
        found.t = me.t; if (near < -6) found.beside = true; return found.pace;
      };
      if (near < 4) return old();
      let track = null; for (const item of tracks[lane]) if (abs(item.near - near) < 14 + near * 0.05 && (!track || item.score > track.score)) track = item;
      if (!track || track.run < 20) return old();
      const pace = max(0, track.pace); const same = list.findIndex((item) => abs(item.place - (1 + item.pace) * me.z - near) < 26);
      if (same >= 0) list.splice(same, 1); list.push({ pace, place: track.near + (1 + pace) * me.z, t: me.t, beside: false }); return pace;
    }
    function exact(run) {
      const pace = 1 + (run.pace || 0); const place = run.near + pace * me.z; const seen = []; for (const front of fronts[run.lane]) if (me.t - front.t < 0.22 && abs(pace * front.z + front.ahead - place) < 20) seen.push(pace * front.z + front.ahead);
      if (seen.length < 3) return;
      seen.sort((a, b) => a - b); run.near = seen[seen.length >> 1] - pace * me.z;
    }

    // Walls that stand between two lanes, beside its and ahead.
    function dividers() {
      const out = [];
      for (let side = 0; side < 2; side += 1) {
        let run = null;
        for (let place = floor((me.z - 12) / CELL); place * CELL < me.z + 200; place += 1) {
          const cell = side * CELLS + ((place % CELLS) + CELLS) % CELLS; const z = place * CELL - me.z;
          if (walls.stamp[cell] === place && walls.p[cell] > 0.4) { if (run && z - run.z1 < 16) run.z1 = z + CELL; else { run = { side, z0: z, z1: z + CELL }; out.push(run); } }
        }
      }
      // (its far end is told least well: a little more of it is assumed)
      return out.filter((wall) => wall.z1 - wall.z0 >= 8).map((wall) => ({ ...wall, sure: wall.z1, z1: wall.z1 + 10 }));
    }

    // The last key and what it does to it: how long until that was seen?
    function react(x, height, t) {
      if (!waiting) return;
      const since = t - waiting.t; let took = -1;
      if (waiting.key === "up") { if (height > waiting.height + 7) took = since - 0.079; } else if ((x - waiting.x) * waiting.way > 0.2) took = since - 0.2 * slideOf();
      if (took > 0 || since > 0.6) waiting = null;
      if (took > 0) late += (max(0.02, min(0.22, took)) - late) * 0.35;
    }
    const slideOf = () => max(0.16, min(0.34, 32 / me.speed)); // the faster it runs, the quicker it is on the next lane

    // Where things begin in this look and where the map has them: the middle
    // difference is how far it has really come more or less than reckoned.
    const EDGES_USED = [];
    function settle(numbers) {
      const { list, listZ } = flight; if (!list) return;
      EDGES_USED.length = 0;
      for (let lane = 0; lane < 3; lane += 1) for (let bin = 1; bin < bins && EDGES[bin] < 160; bin += 1) {
        const at = 1 + (lane * bins + bin) * EACH; if (EDGES[bin] < 2 || numbers[at] >= 0.4 || numbers[at - EACH] <= 0.6 || numbers[at + 8] > 0.3) continue;
        const front = EDGES[bin] + max(0, min(1, numbers[at + 7])) * (EDGES[bin + 1] - EDGES[bin]); let least = 14;
        for (const thing of list) if (thing.lane === lane && !thing.v) { const off = thing.first + listZ - me.z - front; if (abs(off) < abs(least)) least = off; }
        if (abs(least) < 14) EDGES_USED.push(least);
      }
      if (EDGES_USED.length) { EDGES_USED.sort((a, b) => a - b); me.z += EDGES_USED[EDGES_USED.length >> 1] * 0.35; }
    }

    // What stands on the lanes, nearest first, distances from it.
    function things() {
      const out = [];
      for (let lane = 0; lane < 3; lane += 1) {
        let run = null; let moves = null;
        const close = () => {
          if (!run) return; run.first = run.near;
          // The same train is on both maps: it belongs to one of them.
          if (run.kind === "ramp" && motion(lane, run.near) > 0) { moves = run.near; run = null; return; }
          if (run.kind === "train") {
            if (moves !== null && run.near - moves < 90) { run.near = moves; run.joined = false; } moves = null;
            let how = run.joined ? 0 : motion(lane, run.near); const guess = how < 0; if (guess) how = run.comes > run.told * (run.near < 6 ? 0.75 : 0.5) ? 1.5 : 0;
            if (how !== run.pace) { run = null; return; }
            if (guess && !how && run.near > 60 && run.far - run.near > 30) out.push({ ...run, first: run.near, v: -1.5 * me.speed, pace: 1.5, sure: 0.35, soft: true, ghost: true });
          }
          const size = run.far - run.near; if (run.kind === "low" && size > 40) run.kind = "step"; const { kind } = run; const barrier = kind === "low" || kind === "either" || kind === "high"; if (size >= (barrier ? 4 : 5) || run.near < 6) { if (barrier) { run.doubt = min(run.low, run.high) > 0.45 * max(run.low, run.high) && kind !== "either"; const { near } = run; exact(run); if (run.near === near && size < 13) run.near = (run.near + run.far) / 2 - 7; run.far = run.near + 14; } else if (run.near > -10) exact(run); if (run.near > 240 && run.sure < 0.62) { run.soft = true; run.sure *= 0.4; } out.push(run); } run = null; };
        for (let place = floor((me.z - BEHIND) / CELL); place * CELL < me.z + AHEAD; place += 1) {
          const cell = lane * CELLS + ((place % CELLS) + CELLS) % CELLS;
          let kind = "free"; let sure = 0;
          if (still.stamp[cell] === place) {
            const at = cell * KINDS.length; let most = still.p[at] * 0.9; let which = 0;
            for (let k = 1; k < KINDS.length; k += 1) if (still.p[at + k] > most) { most = still.p[at + k]; which = k; }
            // Several kinds together may outweigh "free" though none does alone.
            if (!which && still.p[at] < 0.42) { most = 0; for (let k = 1; k < KINDS.length; k += 1) if (still.p[at + k] > most) { most = still.p[at + k]; which = k; } }
            kind = KINDS[which]; sure = most;
          }
          const z = place * CELL - me.z;
          if (kind === "free") close(); else if (run && run.kind === kind) { run.far = z + CELL; run.sure = max(run.sure, sure); } else { close(); run = { lane, kind, near: z, far: z + CELL, sure, v: 0, pace: 0, low: 0, high: 0, told: 0, comes: 0, joined: out.length && out[out.length - 1].lane === lane && out[out.length - 1].kind === "ramp" && z - out[out.length - 1].far < 5 }; }
          // Jump over it or roll under it: how much speaks for each.
          if (run && kind === "train" && stillComes.stamp[cell] === place) { run.told += 1; run.comes += stillComes.p[cell]; }
          if (run && kind !== "free") { const at = cell * KINDS.length; run.low += still.p[at + 1]; run.high += still.p[at + 3]; }
        }
        close();
        for (let k = 0; k < PACES.length; k += 1) {
          const own = (1 + PACES[k]) * me.z; const map = coming[k]; const told = comingComes[k];
          for (let place = floor((own - BEHIND) / CELL); place * CELL < own + AHEAD; place += 1) {
            const cell = lane * CELLS + ((place % CELLS) + CELLS) % CELLS; const z = place * CELL - own;
            if (map.stamp[cell] === place && map.p[cell] > 0.45 && told.stamp[cell] === place) { if (run) { run.far = z + CELL; run.sure = max(run.sure, map.p[cell]); } else run = { told: 0, comes: 0, lane, kind: "train", near: z, far: z + CELL, sure: map.p[cell], v: -PACES[k] * me.speed, pace: PACES[k] }; run.told += 1; run.comes += told.p[cell]; } else close();
          }
          close();
        }
      }
      for (let lane = 0; lane < 3; lane += 1) for (const track of tracks[lane]) {
        if (track.pace <= 0 || !track.long || track.near < 6 || track.run < 20 || track.share < 0.36) continue;
        const has = out.find((thing) => thing.lane === lane && thing.v && abs(thing.near - track.near) < 24 + track.near * 0.06);
        const k = PACES.indexOf(track.pace); const own = (1 + track.pace) * me.z; let far = track.near + 60;
        for (let place = floor((own + track.near) / CELL), gap = 0; place * CELL < own + AHEAD && gap < 12; place += 1) { const cell = lane * CELLS + ((place % CELLS) + CELLS) % CELLS; if (coming[k].stamp[cell] === place && coming[k].p[cell] > 0.4) { far = max(far, place * CELL + CELL - own); gap = 0; } else gap += CELL; }
        // Beyond 300 the pictures tell that something comes, but not well how far off it is.
        const hint = track.near > 300; const sure = hint ? track.share * 0.3 : min(0.95, 0.35 + track.share * 0.7);
        if (has) { has.near = has.first = track.near; has.far = max(has.far, track.near + 60); has.v = -track.pace * me.speed; has.pace = track.pace; if (!hint) { has.sure = max(has.sure, sure); has.soft = false; } } else out.push({ lane, kind: "train", near: track.near, first: track.near, far, sure, v: -track.pace * me.speed, pace: track.pace, soft: hint, told: 0, comes: 0 });
        // What it left behind on the map of standing things.
        for (let i = out.length - 1; i >= 0; i -= 1) { const thing = out[i]; if (thing.lane === lane && !thing.v && thing.kind === "train" && thing.near > track.near - 40 && thing.near < far && !tracks[lane].some((item) => item.pace === 0 && abs(item.near - thing.near) < 30)) out.splice(i, 1); }
      }
      return out.sort((a, b) => a.near - b.near);
    }

    // Where it is in a jump or a roll at the moment the next key will act,
    // carried forward from its own keys over the roofs on the map. When the
    // pictures keep saying otherwise, they win.
    const flight = { h: 0, vy: 0, roll: 0, wait: 0, past: [], wrong: 0, off: 0, stands: -9, top: Infinity, list: null };
    function rest() { Object.assign(flight, { h: me.height > 20 ? 29 : 0, vy: 0, roll: 0, wait: 0, past: [], wrong: 0, off: 0, stands: -9, list: null }); }
    function fly(dt, seen) {
      flight.list = things(); flight.listZ = me.z;
      const lane = clampLane(me.x + 1); const here = me.speed * late; let ground = 0;
      for (const thing of flight.list) {
        const shape = SHAPE[thing.kind]; if (!shape.roof || thing.lane !== lane || here < thing.near - 2 || here > thing.far + 2) continue;
        const height = shape.ramp ? rampAt(shape, here, thing.near, thing.far) : shape.y1;
        if (flight.h >= height - (shape.ramp ? 14 : thing.kind === "step" ? 3 : 6)) ground = max(ground, height);
      }
      // The roof under its feet hides under the picture: it stands, so it is there.
      if (me.t - flight.stands < 0.25 && seen > 22) ground = max(ground, 29);
      flight.roll = max(0, flight.roll - dt); flight.wait = max(0, flight.wait - dt);
      if (flight.vy !== 0 || flight.h > ground + 0.5) { flight.h += flight.vy * dt - body.g * dt * dt / 2; flight.vy -= body.g * dt; if (flight.h <= ground && flight.vy < 0) { flight.h = ground; flight.vy = 0; flight.wait = 0.05; } } else flight.h = ground;
      const { past } = flight; past.push([me.t + late, flight.h, seen, me.t]); if (past.length > 40) past.shift();
      // What it should have looked like now, by what was reckoned a delay ago.
      // (a little earlier or later is as good: the delay is not the same every time)
      let low = Infinity; let high = -Infinity; for (const item of past) if (item[0] > me.t - 0.05 && item[0] < me.t + 0.05) { low = min(low, item[1]); high = max(high, item[1]); }
      const off = high < 0 ? 0 : seen > high ? seen - high : seen < low ? seen - low : 0;
      if (off && flight.vy && me.t - keys.upAt > late + 0.15 && abs(off) < 14) flight.h = max(ground, flight.h + off * 0.07);
      const recent = past.slice(-5); const heights = recent.map((item) => item[2]); const middle = heights.slice().sort((a, b) => a - b)[heights.length >> 1];
      const steady = recent.length === 5 && max(...heights) - min(...heights) < 6 && me.t - keys.upAt > late + 0.2;
      // Higher than reckoned: only after a jump, or on a roof. (Under a barrier it looks higher than it is.)
      const could = off < 0 || me.t - keys.upAt < late + 1.05 || flight.h > 20 || flight.stands > me.t - 0.5;
      // A jump goes as jumps go; how high it looks is told less well than that.
      const flying = me.t - keys.upAt < 0.95;
      flight.wrong = abs(off) > (flying ? 11 : 6) + max(0, seen - 20) * 0.25 && off * (flight.off || off) > 0 ? flight.wrong + 1 : 0; flight.off = off;
      if (flight.wrong < (flying ? 6 : could ? 4 : 12)) return;
      if (!could && !(steady && middle > 24)) return;
      // It stands, on a roof or on the ground, or it flies otherwise than thought.
      if (steady && middle > 5.5 && middle < 12 && flight.list.some((thing) => thing.kind === "step" && thing.lane === lane && thing.near < 4)) land(8.4); else if (steady && middle > 24 && middle < 38) { land(29); flight.stands = me.t; } else if (steady && middle < 5) land(0);
      else {
        const first = recent[0]; const span = me.t - first[3]; const way = span > 0 ? (seen - first[2]) / span - body.g * span / 2 : 0;
        const vy = max(-160, min(body.v0, way)); const { roll, top } = flight; rest(); flight.roll = roll; flight.top = top;
        flight.h = max(0, min(me.t - keys.upAt < 1 ? top : Infinity, middle + vy * late - body.g * late * late / 2)); flight.vy = flight.h > 0.5 ? vy - body.g * late || -1 : 0;
      }
    }
    function land(h) { const { roll, stands, top } = flight; rest(); flight.h = h; flight.roll = roll; flight.stands = stands; flight.top = top; }

    function view(t = me.t) { return { playing: me.playing > 0.5, looks: me.looks, x: me.x, lane: clampLane(me.x + 1), height: me.height, speed: me.speed, things: flight.list || things(), walls: dividers(), h: flight.h, vy: flight.vy, roll: flight.roll }; }

    const intent = { act: "", due: 0, put: 0 };
    // The key to press now, or "" to go on as it is.
    function next(t = me.t) {
      if (me.playing < 0.5 || me.looks < 4) return "";
      const at = me.x + 1; const lane = clampLane(at); const slide = slideOf();
      // A change that did not happen (a wall, a key lost) is given up.
      if (t - keys.slideAt > late + 0.2 + slide * keys.lanes) keys.target = lane;
      // How long it is still on its way when the next key acts.
      const off = keys.target - at; const since = t - keys.slideAt;
      const left = since < late + slide * keys.lanes ? max(0, slide * keys.lanes - since) : abs(off) > 0.12 ? min(2, abs(off)) * slide : 0; const state = flight; const ahead = me.speed * late;
      // In the first seconds whoever chases its is close behind: a scrape ends it.
      const young = max(0, 1 - max(0, t - me.since - 4) / 2);
      const moves = { ...body, slide, tail: body.tail + 8 * young, chase: 0.7 * young, undo: t - keys.slideAt < 0.7 ? -keys.way : 0, half: body.half + me.speed * 0.035, back: body.back + me.speed * 0.02, lead: max(body.lead, me.speed * 0.24) + 8 * young, busy: max(0, 0.22 - (t - keys.lastAt)) }; // one key right after the other only in need
      const list = (flight.list || things()).map((thing) => ({ lane: thing.lane, z0: thing.near - (1 + (thing.pace || 0)) * ahead, z1: thing.far - (1 + (thing.pace || 0)) * ahead, v: thing.v, doubt: thing.doubt, sure: thing.sure, soft: thing.soft, ...SHAPE[thing.kind] }));
      const start = { lane: keys.target, dir: left ? Math.sign(off) : 0, slideLeft: left, h: state.h, vy: state.vy, roll: state.roll, wait: state.wait };
      const sides = dividers().map((wall) => ({ side: wall.side, z0: wall.z0 - ahead, z1: wall.z1 - ahead, sure: wall.sure - ahead }));
      let used = list; let best = plan(list, start, me.speed, moves, sides);
      // No way through: something seen only faintly or far off is not there,
      // then. The way through what is least sure is taken.
      if (best && best.lives < moves.horizon - 0.3 && best.lives > 0.25) {
        const soft = list.map((thing) => (thing.sure < 0.9 && thing.z0 > 40 && !thing.soft ? { ...thing, soft: true } : thing)); const other = plan(soft, start, me.speed, moves, sides);
        if (other && other.lives > best.lives + 0.3) { best = other; used = soft; }
      }
      root.lastPlan = best;
      // No way out at all: whatever the game keeps for such a moment (a board
      // that takes the blow). Looked at twice, so one bad look spends nothing.
      if (best && best.lives < RESCUE) { doom.looks += 1; if (doom.looks >= 3 && t - doom.at > 2 && doom.empty < 2) { doom.at = t; doom.looks = 0; doom.watch = true; return "space"; } } else doom.looks = 0;
      if (!best || best.act === "stay") { intent.act = ""; return ""; }
      // What was to be done in a moment is done then, though every new look
      // may find that a moment later would do as well.
      const due = t + best.at;
      if (intent.act !== best.act || abs(due - intent.due) > 0.15) { intent.act = best.act; intent.due = due; intent.put = 0; } else if (due < intent.due) intent.due = due;
      if (t < intent.due - 0.008 || t - keys.lastAt < 0.05) return "";
      // Its moment has come: is it as good now as it would be a little later?
      if (best.at > 0.001) { const now = plan(used, start, me.speed, { ...moves, first: best.act }, sides); root.lastNow = { now, best, state: { ...state, list: null, past: null }, left, off }; if (now && now.score < best.score - 0.45 && (intent.put += 1) < 6) { intent.due = due; return ""; } }
      intent.act = "";
      return best.act;
    }
    function did(key, t = me.t) {
      if (key === "space") return;
      if (key === "left" || key === "right") { const way = key === "left" ? -1 : 1; answers.asked = answers.asked ? null : abs(me.x + way) < 1.2 ? { t, x: me.x, way } : null; }
      keys.lastAt = t; keys.name = key;
      if (key === "up" ? !flight.vy : key !== "down" && abs(me.x + 1 - keys.target) < 0.12) waiting = { key, t, x: me.x, height: me.height, way: key === "left" ? -1 : 1 };
      if (key === "left" || key === "right") { keys.target = clampLane(keys.target + (key === "left" ? -1 : 1)); keys.lanes = min(2, abs(keys.target - me.x - 1)); keys.slideAt = t; keys.way = key === "left" ? -1 : 1; } else if (key === "up") { keys.upAt = t; flight.top = flight.h + 22; flight.vy = body.v0; flight.h += 0.01; flight.roll = 0; } else if (key === "down") { if (flight.vy) flight.vy = body.dive; flight.roll = body.roll; }
    }
    // How sure one look is that such a game is being played there: the ground
    // has to go by as well (a picture of the game is not the game).
    const sure = (numbers) => { const tail = 1 + 3 * round((numbers.length - 7) / (3 * EACH + 2)) * EACH; return numbers[0] > 0.02 && numbers[tail + 3] * 10 / numbers[0] > 40 ? numbers[tail] : 0; };
    const strange = () => answers.no >= 4 && answers.yes * 4 < answers.no;
    return { see, view, next, did, reset, things, sure, strange, me, keys, late: () => late };
  };
  root.runnerParts = { plan, BODY, SHAPE, KINDS, EDGES, BINS, EACH };
  if (typeof module !== "undefined" && module.exports) module.exports = { makeRunner: root.makeRunner, ...root.runnerParts };
})(typeof globalThis !== "undefined" ? globalThis : this);
