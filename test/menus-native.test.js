"use strict";
// The real helper reads and presses the menus of a small app of its own (fixtures/menus/main.m),
// which lies off the screen and is never brought to the front. "livedesk menus" cannot press a
// key or click: of the system shortcuts it only says what they are.
const assert = require("node:assert/strict"), test = require("node:test"), fs = require("node:fs"), os = require("node:os"), path = require("node:path"), readline = require("node:readline");
const { execFileSync, spawn } = require("node:child_process");
const { Menus, itemCalled } = require("../src/menus");
const root = path.join(__dirname, "..");
const wait = (ms) => new Promise((resolve) => setTimeout(resolve, ms));

test("the helper reads a big menu bar, leaves the user's own things out, and presses the right item", { skip: process.platform !== "darwin", timeout: 120000 }, async (t) => {
  const folder = fs.mkdtempSync(path.join(os.tmpdir(), "glide-menus-")), started = [];
  try {
    const build = fs.readFileSync(path.join(root, "build.sh"), "utf8"), libraries = /livedesk\.m" \\\n([\s\S]*?) \\\n\s+-o/.exec(build)[1].replaceAll("\\\n", " ").trim().split(/\s+/);
    execFileSync("xcrun", ["clang", "-fobjc-arc", "-fmodules", "-O2", path.join(root, "native/livedesk.m"), ...libraries, "-o", path.join(folder, "livedesk")]);
    if (!JSON.parse(execFileSync(path.join(folder, "livedesk"), ["access"], { encoding: "utf8" })).accessibility) { t.skip("Accessibility is not allowed here"); return; }
    execFileSync("xcrun", ["clang", "-fobjc-arc", "-framework", "AppKit", path.join(root, "test/fixtures/menus/main.m"), "-o", path.join(folder, "probe")]);
    const app = spawn(path.join(folder, "probe"), ["34"], { stdio: ["ignore", "pipe", "ignore"] }), helper = spawn(path.join(folder, "livedesk"), ["menus"], { stdio: ["pipe", "pipe", "ignore"] });
    started.push(app, helper);
    const did = [], waiting = new Map(); let count = 0;
    readline.createInterface({ input: app.stdout }).on("line", (line) => did.push(line));
    readline.createInterface({ input: helper.stdout }).on("line", (line) => { const message = JSON.parse(line); waiting.get(message.id)?.(message); });
    while (!did.length) await wait(10);
    const raw = (op) => new Promise((resolve) => { const id = String(count += 1); waiting.set(id, resolve); helper.stdin.write(`${JSON.stringify({ id, pid: app.pid, ...op })}\n`); }), took = {};
    const timed = async (name, op) => { const begun = performance.now(), reply = await raw(op); (took[name] ||= []).push(performance.now() - begun); return reply; };

    const first = await timed("first", { op: "menu", do: "list" });
    assert.ok(first.ok && first.items.length > 1050 && !first.cut, JSON.stringify({ ...first, items: first.items?.length }));
    for (let round = 0; round < 5; round += 1) { assert.equal((await timed("known", { op: "menu", do: "list" })).cached, true); assert.ok(!(await timed("read", { op: "menu", do: "list", fresh: true })).cached); }
    // Recent files, pages, open windows, and what macOS keeps under Recent Items stay in the app.
    assert.deepEqual(first.items.filter((item) => /secret/i.test(item.t) || /recentItem/i.test(item.i || "")), []);
    const short = await raw({ op: "menu", do: "list", fresh: true, ms: 20 });
    assert.ok(short.cut && short.items.length < first.items.length, "it stops when its time is over");

    // The open apps, without the ones the user keeps private.
    const finders = async () => (await raw({ op: "app", do: "list" })).apps.filter(({ name }) => name === "Finder").length, apps = await finders(); await raw({ op: "private", apps: ["com.apple.finder"] }); assert.equal(await finders(), 0); await raw({ op: "private", apps: [] }); assert.equal(await finders(), apps);

    const menus = new Menus((op) => raw(op)), menu = await menus.look({ fresh: true }), last = async (wanted) => { for (let tries = 0; tries < 200 && did.at(-1) !== wanted; tries += 1) await wait(10); assert.equal(did.at(-1), wanted); };
    const say = async (words) => { const { item } = itemCalled(await menus.look(), words); assert.ok(item, words); return menus.choose(menu, item); };
    assert.ok((await say("new folder")).ok); await last("chose New Folder");
    assert.ok((await say("command 33 of 29")).ok); await last("chose Command 33 of 29");
    assert.ok((await say("Seitenleiste einblenden")).ok); await last("chose Seitenleiste einblenden");
    assert.ok((await say("word wrap")).ok); await last("Word Wrap on");
    assert.ok((await say("View > Show Sidebar")).ok); await last("sidebar on");
    let there; // the app renames the item in its own time
    for (let tries = 0; tries < 40 && there?.code !== "changed"; tries += 1) { await wait(250); there = await raw({ op: "menu", do: "where", path: ["View", "Show Sidebar"], i: "toggleSidebar:" }); }
    assert.deepEqual([there.code, there.title], ["changed", "Hide Sidebar"]);
    assert.equal((await raw({ op: "menu", do: "press", path: ["View", "Show Sidebar"], i: "toggleSidebar:" })).code, "changed"); await wait(60); await last("sidebar on");
    assert.equal((await raw({ op: "menu", do: "press", path: ["Edit", "Paste Style"] })).code, "disabled");
    assert.equal((await raw({ op: "menu", do: "press", path: ["File", "Nothing"] })).code, "not_found");
    assert.equal((await raw({ op: "menu", do: "press", path: ["File", "Open Recent"] })).code, "submenu");
    for (let round = 0; round < 10; round += 1) assert.ok((await timed("press", { op: "menu", do: "press", path: ["Edit", "Find Next"] })).ok);
    const dialog = await timed("dialog", { op: "menu", do: "press", path: ["File", "Export as PDF…"] });
    assert.ok(dialog.ok && took.dialog[0] < 400, "it does not wait until a dialog is closed");
    // Every window can be tiled by the app's own commands since macOS 15.
    if (Number(os.release().split(".")[0]) >= 24) for (const id of ["_zoomLeft:", "_zoomTopRight:", "_zoomFill:", "_zoomUntile:"]) assert.ok(menu.items.some((item) => item.id === id), id);

    // A private app is neither read nor pressed. The test app has no bundle id, so another one stands in for it.
    const before = did.length;
    await raw({ op: "private", apps: ["com.apple.finder"] });
    const finder = Number(execFileSync("pgrep", ["-x", "Finder"], { encoding: "utf8" }).trim().split("\n")[0]);
    assert.equal((await raw({ op: "menu", do: "list", pid: finder })).code, "private_app"); assert.equal((await raw({ op: "menu", do: "press", pid: finder, path: ["Nothing", "Nothing"] })).code, "private_app");
    assert.equal(did.length, before);

    // The user's own keys, and what this macOS has. Nothing is pressed.
    for (const name of ["screenshot", "mission_control", "space_left", "next_window"]) { const reply = await timed("shortcut", { op: "symbolic", name }); assert.ok(reply.ok ? reply.code < 128 : ["shortcut_off", "no_key", "shortcut_missing"].includes(reply.code), `${name} ${reply.error}`); }
    assert.equal((await raw({ op: "symbolic", name: "nonsense" })).code, "unknown_shortcut");
    assert.equal((await raw({ op: "space", to: 99 })).ok, false);
    assert.equal((await raw({ op: "key", key: "a" })).code, "unknown_op");
    const middle = (list) => list.sort((a, b) => a - b)[Math.floor(list.length / 2)];
    t.diagnostic(`${first.items.length} items: first ${took.first[0].toFixed(0)} ms, read ${middle(took.read).toFixed(0)} ms, known ${middle(took.known).toFixed(1)} ms, press ${middle(took.press).toFixed(1)} ms`);
    assert.ok(middle(took.read) < 250 && middle(took.known) < 30 && middle(took.press) < 60, "far slower than it should be");
  } finally {
    for (const child of started) child.kill();
    fs.rmSync(folder, { recursive: true, force: true });
  }
});
