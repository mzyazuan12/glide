"use strict";
// Too many requests in one minute is no broken connection: the minute passes, and the task goes on.
const assert = require("node:assert/strict"), test = require("node:test");
const { Desk, brain, go } = require("./field-kit");

const refusing = (times, status, more = {}) => {
  const model = brain("key down", "done Moved."), { stream } = model; let left = 0; model.tries = [];
  model.stream = async function* (request) { model.tries.push(Date.now()); if (left < times) { left += 1; throw Object.assign(new Error("no answer"), { status, ...more }); } yield* stream(request); };
  return model;
};

test("a limit for one minute is waited out for longer than a connection that is gone", async () => {
  const options = { outageMs: 120, busyMs: 3000, busyTryMs: 60 };
  assert.equal((await go(new Desk(), refusing(8, 429), options)).status, "done");
  assert.equal((await go(new Desk(), refusing(8, 503), options)).status, "error");
  assert.equal((await go(new Desk(), refusing(1000, 429), { ...options, busyMs: 300 })).status, "error", "but not for ever");
  const hours = refusing(1000, 429, { retryAfterMs: 3600000 }); assert.equal((await go(new Desk(), hours, options)).status, "error"); assert.equal(hours.tries.length, 1, "a limit for hours is told at once");
});

test("while it lasts Glide asks at an even pace, or when it was told to", async () => {
  const model = refusing(8, 429); await go(new Desk(), model, { outageMs: 120, busyMs: 5000, busyTryMs: 60 });
  const gaps = model.tries.slice(1, 9).map((t, i) => t - model.tries[i]); assert.ok(Math.max(...gaps) < 400, gaps.join(" "));
  const told = refusing(1, 429, { retryAfterMs: 500 }); await go(new Desk(), told, { outageMs: 120, busyMs: 5000, busyTryMs: 60 });
  assert.ok(told.tries[1] - told.tries[0] >= 490, "as long as the service said");
});

test("after such a wait the model hears to put more into each reply; after a lost connection it does not", async () => {
  const options = { outageMs: 2000, busyMs: 3000, busyTryMs: 40 }, heard = async (status) => { const model = refusing(1, status); await go(new Desk(), model, options); return model.told(0) + model.told(1); };
  const limited = await heard(429); assert.match(limited, /answers only so many replies a minute.*Put more into each reply/); assert.doesNotMatch(limited, /connection was lost/);
  const mixed = brain("key down", "done Moved."), { stream } = mixed; let n = 0; mixed.stream = async function* (request) { n += 1; if (n < 3) throw Object.assign(new Error("no"), { status: n === 1 ? 429 : 503 }); yield* stream(request); };
  await go(new Desk(), mixed, options); assert.match(mixed.told(0) + mixed.told(1), /replies a minute/, "also when the last try failed in another way");
  const lost = await heard(503); assert.match(lost, /connection was lost/); assert.doesNotMatch(lost, /replies a minute/);
});
