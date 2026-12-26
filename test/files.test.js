"use strict";
// Finding a file of the user's by what they call it, and giving it to an app or a site.
const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const test = require("node:test");
const { findFiles } = require("../src/files");
const { Desk, brain, go } = require("./field-kit");

const home = () => fs.realpathSync(fs.mkdtempSync(path.join(os.tmpdir(), "glide-files-")));
// Spotlight's answer, from the folder itself.
const shelf = (names) => {
  const folder = home(), files = names.map((name) => path.join(folder, name));
  files.forEach((file, at) => { fs.mkdirSync(path.dirname(file), { recursive: true }); fs.writeFileSync(file, "x"); fs.utimesSync(file, 1e9 + at, 1e9 + at); });
  const all = () => fs.readdirSync(folder, { recursive: true }).map((name) => path.join(folder, name));
  const search = async (query) => { const word = /"\*(.*)\*"cd/.exec(query)[1]; return all().filter((file) => path.basename(file).normalize("NFKD").replace(/\p{M}/gu, "").toLowerCase().includes(word)); };
  return { folder, find: async (said) => (await findFiles(said, { folder, search })).map((file) => path.relative(folder, file) + (file.endsWith("/") ? "/" : "")) };
};

test("a file is found however its name is spelled, and the best match comes first", async () => {
  const { folder, find } = shelf(["Music/visitor-madness_final.mp3", "Music/madness-visitor.mp3", "Music/madness.m4a", "audio/file one.txt", "audio/file two.txt", "old/Résumé 2025.pdf", "Résumé 2026.pdf", "Trip/plan.md", ".secret/madness-visitor.key", "app/node_modules/plan/plan.md", "Library/Caches/plan.md", "it's (1) \"new\".txt"]);
  assert.equal((await find("Madness Visitor"))[0], "Music/madness-visitor.mp3");
  assert.equal((await find("the audio file madness visitor"))[0], "Music/madness-visitor.mp3");
  assert.ok(!(await find("madness visitor")).some((file) => file.startsWith(".secret")));
  assert.equal((await find("resume"))[0], "Résumé 2026.pdf", "the newer one of two that fit as well");
  assert.deepEqual(await find("plan"), ["Trip/plan.md"]);
  assert.equal((await find("trip"))[0], "Trip/");
  assert.equal((await find("it's new"))[0], "it's (1) \"new\".txt");
  assert.deepEqual(await findFiles("~/Trip/plan.md", { folder }), [path.join(folder, "Trip/plan.md")]);
  assert.equal((await find("~/Downloads/madness-visitor.mp3"))[0], "Music/madness-visitor.mp3", "a path that is wrong");
  for (const nothing of ["zebra", "", "…", "\"\""]) assert.deepEqual(await find(nothing), []);
});

test("the whole name is looked for, without the quotes around it", () => {
  const { parseLine } = require("../src/grammar"), called = (line) => parseLine(line).words;
  assert.equal(called('file "madness visitor"'), "madness visitor");
  assert.equal(called("file “Résumé 2026.pdf”"), "Résumé 2026.pdf");
  assert.equal(called("file lunch menu"), "lunch menu");
  assert.equal(called("file it's (1) \"new\".txt"), "it's (1) \"new\".txt");
  assert.match(parseLine('file ""').error, /needs the words/);
});

// macOS's window for choosing a file, as Go to Folder leads through it.
class Chooser extends Desk {
  constructor({ slow = 0, takes = () => true, open = false, searching = false } = {}) { super(); Object.assign(this, { slow, takes, open, searching, going: false, path: "", chosen: null }); }
  // Go to Folder is a window of its own: while it is up, the one for choosing is not the front one.
  async focus() { return { ok: true, app: "Safari", focused: { role: this.open && !this.going && !this.searching ? "AXOutline" : "AXTextField", frame: { x: 0, y: this.going ? 40 : 0, w: 90, h: 20 } }, ...(this.open && !this.going ? { chooser: true } : {}) }; }
  async paste(text) { if (this.going) this.path = text; return super.paste(text); }
  async request(payload) {
    if (payload.op === "click") setTimeout(() => { this.open = true; }, this.slow);
    if (payload.op === "key" && this.open) {
      if (payload.key === "g" && payload.mods === "cmd+shift") this.going = true; // the helper reads a string
      else if (payload.key === "return" && this.going) this.going = false;
      else if (payload.key === "return" && this.takes(this.path)) { this.chosen = this.path; this.open = false; }
    }
    return super.request(payload);
  }
}

test("file: it is chosen in the window that the click has just opened, all in one reply", async () => {
  const { folder } = shelf(["Music/madness-visitor.mp3", "madness visitor/a.txt"]), song = path.join(folder, "Music/madness-visitor.mp3"), files = async () => [`${path.join(folder, "madness visitor")}/`, song];
  const desk = new Chooser({ slow: 300 }), model = brain("click 40,40\nfile madness visitor", "done It is in.");
  assert.equal((await go(desk, model, { findFiles: files, permission: "bypass" })).summary, "It is in.");
  assert.equal(desk.chosen, song, "a file, and not the folder of that name");
  assert.match(model.told(1), /Chosen: .*madness-visitor\.mp3/);
  const searching = new Chooser({ open: true, searching: true });
  await go(searching, brain("file madness visitor", "done In."), { findFiles: files, permission: "bypass" });
  assert.equal(searching.chosen, song, "also when the keyboard is in its search field");
  const picky = new Chooser({ open: true, takes: () => false }), told = brain("file madness visitor", "done No.");
  await go(picky, told, { findFiles: files, permission: "bypass" });
  assert.match(told.told(1), /it may want another kind of file/);
});

test("file: one whose name lacks a word of what was asked is not chosen, only told", async () => {
  const { folder } = shelf(["words/zebra.wav"]), near = path.join(folder, "words/zebra.wav"), findFiles = async () => [near];
  const desk = new Chooser({ open: true }), model = brain("file storm zebra", "fail There is no storm zebra.");
  await go(desk, model, { findFiles, permission: "bypass" });
  assert.equal(desk.chosen, null);
  assert.ok(!desk.requests.some(({ op }) => op === "key" || op === "paste"));
  assert.match(model.told(1), /No name has all of "storm zebra" in it[^]*words\/zebra\.wav/);
  const closed = brain("file storm zebra", "fail No.");
  await go(new Desk(), closed, { findFiles, permission: "bypass" });
  assert.match(closed.told(1), /No name has all of "storm zebra" in it[^]*words\/zebra\.wav/);
  for (const surely of [near, "ZEBRA.wav"]) { const sure = new Chooser({ open: true }); await go(sure, brain(`file ${surely}`, "done In."), { findFiles, permission: "bypass" }); assert.equal(sure.chosen, near, surely); }
});

test("file: with no such window it says where the file is, and when there is none", async () => {
  const model = brain("file madness visitor", "file zebra", "done There."), desk = new Desk();
  const { summary } = await go(desk, model, { findFiles: async (words) => (words === "zebra" ? [] : ["/Users/a/madness-visitor.mp3", "/Users/a/madness.m4a"]) });
  assert.equal(summary, "There.");
  assert.match(model.told(1), /best match for "madness visitor" is \/Users\/a\/madness-visitor\.mp3\. Others[^]*madness\.m4a/);
  assert.match(model.told(1), /No window for choosing a file was open\. Once one is, the same file command chooses it there/);
  assert.match(model.told(2), /no file or folder of the user's is called anything like "zebra"/);
  assert.ok(!desk.requests.some(({ op }) => op === "key" || op === "paste"));
});
