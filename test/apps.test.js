"use strict";

// The app somebody means, on a Mac with apps nobody has heard of.

const assert = require("node:assert/strict");
const { EventEmitter } = require("node:events");
const test = require("node:test");
const { Acts } = require("../src/acts");
const { findApp, fitting, severalApps } = require("../src/apps");
const { LiveDesk } = require("../src/desk");

const DAY = 86400000, now = Date.parse("2026-12-26T00:00:00Z");
const mac = (files, { spotlight = [], used = {} } = {}) => ({ list: () => files, search: async () => spotlight, used: async (some) => some.map((file) => now - (used[file] ?? 999) * DAY), now });

test("an app is found by its name, by a part of it, and however it is written together", async () => {
  const files = ["/Applications/Velmora Sheets.app", "/Applications/QuillaStudio.app", "/Applications/Brint 4.app", "/System/Applications/Notiz.app"];
  for (const [said, file] of [["velmora sheets", 0], ["Sheets", 0], ["quilla studio", 1], ["QuillaStudio", 1], ["studio", 1], ["quilla", 1], ["brint", 2], ["Brint 4", 2], ["notiz", 3], ["Notiz.app", 3]]) {
    assert.deepEqual(await findApp(said.replace(/\.app$/, ""), mac(files)), { path: files[file] }, said);
  }
  for (const said of ["velm", "sheet", "", "…", "notizen"]) assert.deepEqual(await findApp(said, mac(files)), {}, `"${said}" is none of them`);
});

test("when several apps fit, the one in use is meant, and otherwise nobody guesses", async () => {
  const a = "/Applications/Ondo Studio.app", b = "/Applications/VarraStudio.app", c = "/Applications/Studio by Kelp.app";
  assert.deepEqual(await findApp("studio", mac([a, b, c], { used: { [b]: 2, [a]: 80 } })), { path: b });
  assert.deepEqual(await findApp("studio", mac([a, b, c], { used: { [b]: 2, [a]: 3 } })), { several: ["Ondo Studio", "VarraStudio", "Studio by Kelp"] });
  assert.deepEqual(await findApp("studio", mac([a, b, c])), { several: ["Ondo Studio", "VarraStudio", "Studio by Kelp"] });
  assert.deepEqual(await findApp("studio", mac(["/Applications/Studio.app", a])), { path: "/Applications/Studio.app" }, "its very name");
  assert.deepEqual(await findApp("varra studio", mac([b, "/Users/x/Desktop/VarraStudio.app"])), { path: b }, "one app in two places is one app");
});

test("a name in the user's language is asked of macOS", async () => {
  assert.deepEqual(await findApp("Rechner", mac(["/Applications/Brint 4.app"], { spotlight: ["/System/Applications/Calculator.app"] })), { path: "/System/Applications/Calculator.app" });
  assert.deepEqual(await findApp("Rechner", mac([], { spotlight: ["/Applications/Calc One.app", "/Applications/Calc Two.app"] })), { several: ["Calc One", "Calc Two"] });
});

test("nothing is opened or quit while two apps fit, and the model is told which", async () => {
  const asked = [], desk = new LiveDesk({ helperPath: "/fake", frameDir: "/nowhere" });
  desk.request = async (payload) => { asked.push(payload); return payload.do === "open" ? { ok: false, code: "app_missing", error: "no" } : { ok: true }; };
  const opened = await desk.openApp("studio", { find: async () => ({ several: ["Ondo Studio", "VarraStudio"] }) });
  assert.equal(opened.code, "several_apps");
  assert.match(opened.error, /Ondo Studio, VarraStudio/);
  assert.deepEqual(asked.map(({ path }) => path), [undefined], "only the running ones were looked through");

  const quit = [], run = Object.assign(new EventEmitter(), { options: {}, desk: { apps: async () => ["Ondo Studio", "VarraStudio", "Notiz"], request: async (payload) => { quit.push(payload.name); return { ok: true }; } }, helperNow: () => 0, now: Date.now });
  const acts = new Acts(run);
  assert.equal((await acts.do({ op: "quit", name: "studio" })).code, "several_apps");
  await acts.do({ op: "quit", name: "varra studio" });
  await acts.do({ op: "quit", name: "Gone" });
  assert.deepEqual(quit, ["VarraStudio", "Gone"]);
});

test("names in any alphabet, and strange ones, fit only themselves", () => {
  assert.deepEqual(fitting(["微信", "Café Olé", "a.b-c"], "微信"), ["微信"]);
  assert.deepEqual(fitting(["微信", "Café Olé", "a.b-c"], "café"), ["Café Olé"]);
  assert.deepEqual(fitting(["微信", "Café Olé", "a.b-c"], "a b c"), ["a.b-c"]);
  assert.deepEqual(fitting([], "x"), []);
  assert.deepEqual(fitting(["Notes"], undefined), []);
  for (const said of ["brint", "brint2", "Brint 2"]) assert.deepEqual(fitting(["Brint2", "Notiz"], said), ["Brint2"], said);
});

test("a name without a letter is no app, and a long list of apps is told in part", async () => {
  const many = Array.from({ length: 300 }, (_one, index) => `/Applications/Lamp ${index}.app`);
  for (const said of ["…", " ", "🙂"]) assert.deepEqual(await findApp(said, mac([], { spotlight: many })), {}, said);
  const { several } = await findApp("lamp", mac(many)), { error } = severalApps("lamp", several);
  assert.equal(several.length, 300);
  assert.ok(error.length < 400 && /and 292 more/.test(error), error);
});
