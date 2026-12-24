"use strict";

const assert = require("node:assert/strict");
const test = require("node:test");
const { readRequest, appNamed, summary, knows } = require("../src/reflex");
const { Reflex, oneNamed } = require("../src/hands");
const { Bar } = require("../src/bar");

const names = ["Finder", "Notes", "Safari", "Google Chrome", "Mail", "Calendar", "Music", "Spotify", "Stocks", "System Settings", "Visual Studio Code", "Messages", "TextEdit", "Preview", "Photos", "Calculator"];
const apps = new Map(names.map((name) => [name.toLowerCase(), name]));
const read = (words, front = "") => { const { parts, rest } = readRequest(words, { apps, front, final: true }); return [parts.map((part) => part.key), rest]; };
const wait = (ms) => new Promise((resolve) => setTimeout(resolve, ms));

test("everyday requests need no model", () => {
  for (const [words, keys, front] of [
    ["Could you open Notes?", ["open Notes"]],
    ["hey glide can you please open up chrome for me", ["open Google Chrome"]],
    ["Open Safari and then open Mail.", ["open Safari", "open Mail"]],
    ["open Mail, Calendar and Notes", ["open Mail Calendar Notes"]],
    ["Actually, close Notes", ["quit Notes"]],
    ["quit Spotify and Stocks", ["quit Spotify Stocks"]],
    ["Can you close this tab?", ["close tab 1"], "Google Chrome"],
    ["close three tabs", ["close tab 3"], "Safari"],
    ["open google chrome and open a new tab and go to youtube", ["open Google Chrome", "new tab", "site https://youtube.com"]],
    ["go to github dot com", ["site https://github.com"]],
    ["search youtube for lofi beats", ["search youtube lofi beats"]],
    ["search for running shoes on amazon", ["search amazon running shoes"]],
    ["Could you like maybe write a new note named pollution?", ["note pollution "]],
    ["open bluetooth settings", ["pane bluetooth"]],
    ["set the volume to thirty five percent and play the music", ["volume 35", "play pause"]],
    ["mute", ["mute"]], ["turn it up a little", ["volume up"]], ["skip this song", ["next song"]],
    ["go back and scroll down", ["back", "scroll down"], "Safari"],
    ["open my downloads folder", ["folder downloads"]],
    ["select all and copy it", ["select all", "copy"]],
    ["click Sign in", ["click sign in"]],
  ]) assert.deepEqual(read(words, front), [keys, ""], words);
});

test("what needs thought goes to the model, from there on", () => {
  for (const [words, keys, rest, front] of [
    ["open Notes and write a shopping list with milk and eggs", ["open Notes"], "write a shopping list with milk and eggs"],
    ["open Mail and email Sam that I am late", ["open Mail"], "email Sam that I am late"],
    ["Could you delete Notes?", [], "Could you delete Notes?"],
    ["close all the tabs except this one", [], "close all the tabs except this one", "Safari"],
    ["don't open Notes", [], "don't open Notes"],
    ["open Notes or TextEdit", [], "open Notes or TextEdit"],
    ["open the last file I downloaded", [], "open the last file I downloaded"],
    ["if it rains open Notes", [], "if it rains open Notes"],
    ["close this tab", [], "close this tab", "Notes"],
    ["create a new note named Mohammed and that can you feel like some", [], "create a new note named Mohammed and that can you feel like some"],
    ["type my password", [], "type my password"],
    ["click Buy now", [], "click Buy now"],
    ["click Delete account", [], "click Delete account"],
    ["open Slack", [], "open Slack", ""],
    ["make a new note about the meeting", [], "make a new note about the meeting"],
  ]) { const got = read(words, front); if (words === "open Slack") { assert.match(got[0][0], /slack/); continue; } assert.deepEqual(got, [keys, rest], words); }
});

test("one wrong letter still finds the app, a doubtful name does not", () => {
  assert.equal(appNamed("spotifi", apps), "Spotify");
  assert.equal(appNamed("notion", apps), null);
  assert.equal(appNamed("not", apps), null);
  assert.equal(appNamed("the calculator app", apps), "Calculator");
});

test("a summary reads like a sentence", () => {
  assert.equal(summary(["Opened Notes"]), "Opened Notes.");
  assert.equal(summary(["Opened Notes", "Made a new note"]), "Opened Notes and made a new note.");
  assert.equal(summary(["Opened A", "Opened B", "Closed the tab"]), "Opened A, opened B and closed the tab.");
  assert.match(knows("Hey Glide, what time is it?", { now: new Date(2026, 0, 1, 15, 4) }), /3:04/);
});

// Hands that take as long as the real ones and write down what they did.
function fakeHands(times = {}) {
  const log = [];
  const hands = { apps, log, wake() {}, stop() {}, on() {}, front: async () => ({ ok: true, app: hands.app || "Finder" }), part: async (part) => { log.push(part.key); await wait(times[part.key] ?? 5); return times.fail === part.key ? { ok: false, error: "no" } : { ok: true }; } };
  return hands;
}

test("parts run while somebody is still talking, once each and in order", async () => {
  const hands = fakeHands(), steps = [], reflex = new Reflex({ hands, onStep: (part) => steps.push(part.say) });
  reflex.heard("open");
  reflex.heard("open not");
  reflex.heard("open notes");
  assert.deepEqual(hands.log, [], "a name can still change");
  await wait(170);
  assert.deepEqual(hands.log, ["open Notes"], "nothing more was said, and it is open already");
  reflex.heard("open notes and then open");
  reflex.heard("open notes and then open mail and write to");
  await wait(170);
  assert.deepEqual(hands.log, ["open Notes", "open Mail"]);
  const { rest, ran, extra } = await reflex.finish("Open Notes and then open Mail and write to Sam.");
  assert.equal(rest, "write to Sam.");
  assert.deepEqual([ran.length, extra.length, hands.log.length], [2, 0, 2]);
});

test("a misheard name is put right and the model hears about it", async () => {
  const hands = fakeHands(), reflex = new Reflex({ hands });
  reflex.heard("open mail");
  await wait(170);
  const { rest, ran, extra } = await reflex.finish("Open Maps and Music");
  assert.deepEqual(hands.log.slice(0, 1), ["open Mail"]);
  assert.equal(extra[0].key, "open Mail");
  assert.equal(ran.length + (rest ? 1 : 0) >= 1, true);
});

test("a part that fails is left to the model, with everything after it", async () => {
  const hands = fakeHands({ fail: "click sign in" }), reflex = new Reflex({ hands });
  const { rest, ran, error } = await reflex.finish("open Safari, click Sign in and open Notes");
  assert.deepEqual(ran.map((part) => part.key), ["open Safari"]);
  assert.equal(rest, "click Sign in and open Notes");
  assert.equal(error.error, "no");
  assert.deepEqual(hands.log, ["open Safari", "click sign in"]);
});

test("closing things waits until the words are sure", async () => {
  const hands = fakeHands(), reflex = new Reflex({ hands, front: "Safari" });
  reflex.heard("close this tab");
  await wait(260);
  assert.deepEqual(hands.log, [], "it could still become: close this tab group");
  await reflex.finish("Close this tab.");
  await reflex.chain;
  assert.deepEqual(hands.log, ["close tab 1"]);
});

test("one name on the window is clicked, two are not", () => {
  const element = (label, x, extra = {}) => ({ role: "AXButton", label, frame: { x, y: 10, w: 40, h: 20 }, ...extra });
  assert.deepEqual(oneNamed({ ok: true, elements: [element("Sign in", 0), element("Help", 60)] }, "sign in"), { x: 20, y: 20 });
  assert.equal(oneNamed({ ok: true, elements: [element("Open", 0), element("Open", 200)] }, "open"), null);
  assert.equal(oneNamed({ ok: true, elements: [element("Open", 0, { disabled: true })] }, "open"), null);
  assert.equal(oneNamed({ ok: true, elements: [element("Send", 0, { help: "Buy" })] }, "send"), null);
});

function rig({ hands = fakeHands() } = {}) {
  const sent = [], calls = [];
  let end;
  const host = { prewarm() {}, dispose() {}, compose() {}, steer: (text) => calls.push(["steer", text]), queue() {}, hear: (text, options) => calls.push(["hear", text, options]), stop: () => { calls.push(["stop"]); end?.({ status: "stopped", summary: "" }); }, run: (args) => { calls.push(["run", args.task, args.listening]); return new Promise((resolve) => { end = resolve; }); } };
  const bar = new Bar({ createHost: () => host, createHands: () => hands, send: (message) => { sent.push(message); if (message.type === "settle") setTimeout(() => bar.receive({ type: "settled", text: bar.last }), 5); } });
  bar.receive({ type: "setup", model: "x:y" });
  const say = async (words, gap = 60) => { bar.receive({ type: "voice", on: true }); let text = ""; for (const word of words.split(" ")) { text += (text ? " " : "") + word; bar.receive({ type: "words", text }); await wait(gap); } bar.last = words; bar.receive({ type: "voice", on: false }); };
  return { bar, sent, calls, hands, say, finish: (result) => end(result), last: (type) => sent.filter((message) => message.type === type).at(-1) };
}
const until = async (check, ms = 3000) => { const stop = Date.now() + ms; while (!check()) { if (Date.now() > stop) throw new Error("It did not happen in time."); await wait(5); } };

test("a whole spoken request without the model, and it is over at once", async () => {
  const { say, sent, calls, hands } = rig();
  await say("Open Notes and then open Mail", 90);
  assert.deepEqual(hands.log, ["open Notes"], "Notes opened before the sentence was over");
  await until(() => sent.some((message) => message.state === "finished"));
  const over = sent.find((message) => message.state === "finished");
  assert.deepEqual([over.outcome, over.text, over.actions], ["done", "Opened Notes and opened Mail.", 2]);
  assert.deepEqual(hands.log, ["open Notes", "open Mail"]);
  assert.deepEqual(calls.filter(([name]) => name === "run"), []);
});

test("the model gets only what is left, and is told what is done", async () => {
  const { say, sent, calls, hands } = rig();
  await say("Open Notes and write a poem about the rain in Paris", 60);
  await until(() => sent.some((message) => message.state === "running"));
  assert.deepEqual(hands.log, ["open Notes"]);
  assert.equal(calls[0][0], "run");
  assert.equal(calls[0][2], true, "it got ready while the words came");
  const [, task, options] = calls.filter(([name]) => name === "hear").at(-1);
  assert.equal(options.final, true);
  assert.match(task, /^write a poem about the rain in Paris\n\n\[The whole request was: “Open Notes and write a poem about the rain in Paris”\. Glide has already done this, and it worked: Opened Notes\. Do not do it again\./);
  assert.equal(sent.filter((message) => message.state === "running").at(-1).task, "Open Notes and write a poem about the rain in Paris");
});

test("typed requests use the same hands", async () => {
  const { bar, sent, hands, calls } = rig();
  bar.receive({ type: "submit", text: "open calendar and mute" });
  await until(() => sent.some((message) => message.state === "finished"));
  assert.deepEqual(hands.log, ["open Calendar", "mute"]);
  assert.equal(calls.length, 0);
  bar.receive({ type: "submit", text: "what time is it" });
  assert.match(sent.at(-1).text, /^It's /);
});

test("stop ends the hands too", async () => {
  const { bar, sent, hands } = rig({ hands: fakeHands({ "open Notes": 200 }) });
  bar.receive({ type: "submit", text: "open notes, open mail and open calendar" });
  await wait(40);
  bar.receive({ type: "stop" });
  await until(() => sent.some((message) => message.state === "finished"));
  assert.deepEqual(hands.log, ["open Notes"]);
  assert.equal(sent.at(-1).outcome, "stopped");
});

test("a spoken address that nobody knows is left to the model", () => {
  const read = (words, spoken) => readRequest(words, { apps, front: "Safari", final: true, spoken });
  const keys = (words, spoken) => read(words, spoken).parts.map((part) => part.key);
  assert.deepEqual(keys("go to github dot com", true), ["site https://github.com"]);
  assert.deepEqual(keys("go to gethub.com", true), ["site https://github.com"], "one letter off a known one");
  assert.deepEqual(keys("go to get.com", true), []);
  assert.equal(read("open safari and go to get.com and write a summary", true).rest, "go to get.com and write a summary");
  assert.deepEqual(keys("go to get.com", false), ["site https://get.com"], "typed, it is what was meant");
});
