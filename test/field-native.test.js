"use strict";
// The real helper reads and selects in the text field of a small app of its own (fixtures/field/main.m),
// which lies off the screen and is never brought to the front. No key and no click is sent.
const assert = require("node:assert/strict"), test = require("node:test"), fs = require("node:fs"), http = require("node:http"), os = require("node:os"), path = require("node:path"), readline = require("node:readline");
const { execFileSync, spawn } = require("node:child_process");
const root = path.join(__dirname, "..");

test("the helper tells all that stands in a field, and selects exactly the piece it is asked for", { skip: process.platform !== "darwin", timeout: 120000 }, async (t) => {
  const folder = fs.mkdtempSync(path.join(os.tmpdir(), "glide-field-")), started = []; let slow = null;
  try {
    const build = fs.readFileSync(path.join(root, "build.sh"), "utf8"), libraries = /livedesk\.m" \\\n([\s\S]*?) \\\n\s+-o/.exec(build)[1].replaceAll("\\\n", " ").trim().split(/\s+/);
    execFileSync("xcrun", ["clang", "-fobjc-arc", "-fmodules", "-O2", path.join(root, "native/livedesk.m"), ...libraries, "-o", path.join(folder, "livedesk")]);
    if (!JSON.parse(execFileSync(path.join(folder, "livedesk"), ["access"], { encoding: "utf8" })).accessibility) { t.skip("Accessibility is not allowed here"); return; }
    execFileSync("xcrun", ["clang", "-fobjc-arc", "-framework", "AppKit", "-framework", "WebKit", path.join(root, "test/fixtures/field/main.m"), "-o", path.join(folder, "probe")]);
    const helper = spawn(path.join(folder, "livedesk"), ["menus"], { stdio: ["pipe", "pipe", "ignore"] }), waiting = new Map(); started.push(helper); let count = 0;
    readline.createInterface({ input: helper.stdout }).on("line", (line) => { const message = JSON.parse(line); waiting.get(message.id)?.(message); });
    const raw = (op) => new Promise((resolve) => { const id = String(count += 1); waiting.set(id, resolve); helper.stdin.write(`${JSON.stringify({ id, op: "field", ...op })}\n`); });
    const open = async (...words) => { const app = spawn(path.join(folder, "probe"), words, { stdio: ["ignore", "pipe", "ignore"] }), did = []; started.push(app); await new Promise((resolve) => readline.createInterface({ input: app.stdout }).on("line", (line) => { did.push(line); if (line === "ready") resolve(); })); return { pid: app.pid, did }; };

    const long = `${"A long text with 🔥 and 👩‍🚀 in it.\n".repeat(60)}The end.`, app = await open(long), all = await raw({ pid: app.pid });
    assert.equal(all.ok, true, all.error); assert.equal(all.text, long); assert.ok(!all.cut);
    const at = long.lastIndexOf("👩‍🚀"), got = await raw({ pid: app.pid, at, length: "👩‍🚀".length });
    assert.deepEqual([got.ok, got.selected, got.at, got.length], [true, "👩‍🚀", at, "👩‍🚀".length]); assert.equal(app.did.at(-1), "selected 👩‍🚀");
    const caret = await raw({ pid: app.pid, at: long.length, length: 0 }); assert.deepEqual([caret.ok, caret.at, caret.length], [true, long.length, 0]);
    assert.equal((await raw({ pid: app.pid, at: long.length + 5, length: 3 })).code, "not_selected");

    // The list of the window's controls has more of a long text than its first line, too.
    const listed = (await raw({ op: "tree", pid: app.pid })).elements?.find(({ role }) => role === "TextArea");
    assert.equal(listed?.value.length, 1200); assert.ok(long.replaceAll("\n", " ").startsWith(listed.value.slice(0, -1)));

    const secret = await open("hunter2", "secret"), no = await raw({ pid: secret.pid });
    assert.equal(no.ok, false); assert.doesNotMatch(JSON.stringify(no), /hunter2/);

    // Of a web page: its address, where it lies in the window, and which field searches it.
    const shop = await open('<input placeholder="Your e-mail"><br><input type="search"><br><input placeholder="Find lamps">', "page"); let web = {};
    for (let tries = 0; tries < 100 && !(web.elements?.length >= 3); tries += 1) { await new Promise((resolve) => setTimeout(resolve, 100)); web = await raw({ op: "tree", pid: shop.pid }); }
    assert.equal(web.page?.url, "https://shop.example/a?b=1"); assert.deepEqual([web.page.frame.w, web.page.frame.h], [500, 400]);
    assert.deepEqual(web.elements.map(({ label, search }) => [label, Boolean(search)]), [["Your e-mail", false], ["", true], ["Find lamps", false]]);
    assert.deepEqual(await raw({ op: "page", pid: shop.pid }).then(({ ok, url, loaded }) => ({ ok, url, loaded })), { ok: true, url: "https://shop.example/a?b=1", loaded: true });
    assert.equal((await raw({ op: "page", pid: app.pid })).code, "no_page", "a window without a page");

    // One that takes its time has not loaded before its first word has come, nor before its last.
    let over = 0;
    const begin = (answer) => { answer.writeHead(200, { "content-type": "text/html" }); answer.write(`<h1>Begun</h1>${" ".repeat(4000)}`); };
    const end = (answer) => { over = Date.now(); answer.end("<p>Over</p>"); };
    slow = http.createServer((_request, answer) => { setTimeout(begin, 1000, answer); setTimeout(end, 2500, answer); });
    await new Promise((resolve) => slow.listen(0, "127.0.0.1", resolve));
    const late = await open(`http://127.0.0.1:${slow.address().port}/late`, "page"); let page = {}, meanwhile = 0;
    for (const end = Date.now() + 8000; Date.now() < end && !page.loaded; await new Promise((resolve) => setTimeout(resolve, 40))) { page = await raw({ op: "page", pid: late.pid }); if (!page.loaded) meanwhile += 1; }
    assert.ok(page.loaded && over, JSON.stringify(page)); assert.match(page.url, /\/late$/); assert.ok(meanwhile > 5, `${meanwhile} times it was not there yet`);
  } finally {
    slow?.close();
    for (const child of started) child.kill();
    fs.rmSync(folder, { recursive: true, force: true });
  }
});
