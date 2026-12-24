"use strict";

// Speech arrives in pieces, gets revised, stops anywhere. Whatever happens, only
// opening something may come early, and what ran is what was finally said.
const assert = require("node:assert/strict");
const test = require("node:test");
const { readRequest } = require("../src/reflex");
const { Reflex } = require("../src/hands");

const names = ["Finder", "Notes", "Safari", "Google Chrome", "Mail", "Maps", "Calendar", "Music", "Messages", "Spotify", "Stocks", "System Settings", "TextEdit", "Preview", "Photos"];
const apps = new Map(names.map((name) => [name.toLowerCase(), name]));
let seed = 7;
const random = () => (seed = (seed * 48271) % 2147483647) / 2147483647, pick = (list) => list[Math.floor(random() * list.length)];
const parts = ["open Notes", "close Notes", "open Safari", "quit Spotify", "open a new tab", "close this tab", "close two tabs", "go to github.com", "mute", "set the volume to 40", "make a new note called Plans", "write a poem about the sea", "search for shoes", "click Sign in", "scroll down", "press enter", "delete everything", "open Mail or Maps", "tell Sam I am late", "undo that", "save it", "don't close Mail", "close all windows except Notes", "open the last file", "take a screenshot", "type hello there", "play some jazz", "close it if it is empty"];
const joins = [" and ", " and then ", ", then ", ", ", ". ", " then "];

test("2,000 sentences in pieces, with changed words and stops", async () => {
  for (let round = 0; round < 2000; round += 1) {
    const wanted = Array.from({ length: 1 + Math.floor(random() * 4) }, () => pick(parts));
    let sentence = pick(["", "Hey Glide, ", "Could you ", "okay so ", "please "]);
    wanted.forEach((part, index) => { sentence += (index ? pick(joins) : "") + part; });
    const early = [], all = [], timers = [];
    let clock = 0, over = false;
    const hands = { apps, part: async (part) => { all.push(part); if (!over) early.push([part, clock]); return random() < 0.03 ? { ok: false, error: "no" } : { ok: true }; } };
    const reflex = new Reflex({ hands, front: pick(["Safari", "Notes", ""]), now: () => clock, setTimer: (run, ms) => { const timer = { run, at: clock + ms }; timers.push(timer); return timer; }, clearTimer: (timer) => { const at = timers.indexOf(timer); if (at >= 0) timers.splice(at, 1); } });
    const words = sentence.split(" ");
    for (let count = 1; count <= words.length; count += 1) {
      const heard = words.slice(0, count);
      if (random() < 0.08) heard[heard.length - 1] = pick(["not", "nodes", "close", "male", "tap", "and", ""]); // misheard for a moment
      reflex.heard(heard.join(" "));
      const until = clock + 60 + random() * 400;
      for (let next; (next = timers.filter((timer) => timer.at <= until).sort((a, b) => a.at - b.at)[0]);) { timers.splice(timers.indexOf(next), 1); clock = next.at; next.run(); }
      clock = until;
      await null;
    }
    const wasEarly = reflex.done.slice();
    over = true;
    const front = reflex.front, { rest, ran, extra } = await reflex.finish(sentence);
    const final = readRequest(sentence, { apps, front, final: true });
    for (const part of wasEarly) assert.ok(part.early || part.closed, `${sentence} → ${part.key}`);
    for (const part of extra) assert.ok(part.early || wasEarly.includes(part), `${sentence} → extra ${part.key}`);
    if (!reflex.failed) {
      assert.equal(rest, final.rest, sentence);
      assert.deepEqual(ran.map((part) => part.key), final.parts.map((part) => part.key), sentence);
    }
    assert.equal(new Set(all).size, all.length, "nothing runs twice");
    if (/delete|don't|except|if it/.test(final.rest)) assert.ok(!ran.some((part) => final.rest.includes(part.text) && !sentence.slice(0, sentence.indexOf(final.rest)).includes(part.text)), sentence);
  }
});

test("no words can break the reader", () => {
  const odd = ["", " ", ".", "and", "open", "open and", "close close close", "open ".repeat(400), "é ü 日本語を開いて", "'; DROP TABLE", "open /etc/passwd", "open ~/.ssh", "go to javascript:alert(1)", "open file:///etc", "\u0000", "note called", "volume", "set the volume to minus 5", "close 999 tabs", "type"];
  for (const words of odd) for (const final of [true, false]) {
    const { parts: got } = readRequest(words, { apps, front: "Safari", final });
    for (const part of got) for (const step of part.steps) { assert.ok(!step.url || /^(?:https:\/\/|x-apple\.systempreferences:)/.test(step.url), words); assert.ok(part.steps.length <= 10); }
  }
});
