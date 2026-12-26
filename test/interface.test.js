"use strict";
const assert = require("node:assert/strict");
const test = require("node:test");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { execFileSync } = require("node:child_process");

const root = path.join(__dirname, "..");
const app = path.join(root, "native", "app");
// The looks of the ready-made app are not in this repository; what is there to test about them needs them.
const looks = [process.env.GLIDE_LOOKS, path.join(root, "looks")].find(folder => folder && fs.existsSync(path.join(folder, "app")));

// These files only calculate. Nothing here opens a window or listens to the keyboard.
test("notch geometry, the way beside the mouse, flights, taps and holds, shortcut ranking, caption pace and what moves the figures and the puppets", { skip: process.platform !== "darwin" }, () => {
  const folder = fs.mkdtempSync(path.join(os.tmpdir(), "glide-interface-"));
  try {
    const executable = path.join(folder, "interface");
    execFileSync("xcrun", ["swiftc", "-swift-version", "5", ...["Notch", "Motion", "FigureMotion", "Keys", "CaptionPace", "TwoEars", "SpeechGate", "Echo", "Leftovers"].map(file => path.join(app, file + ".swift")), ...(looks ? [path.join(looks, "app", "Puppet.swift"), "-D", "LOOKS"] : []),
      path.join(__dirname, "fixtures", "interface", "main.swift"), "-o", executable]);
    execFileSync(executable, { timeout: 20000 });
  } finally {
    fs.rmSync(folder, { recursive: true, force: true });
  }
});

test("the drawings of the figures: every one is there, and the pixel cat is black and white", { skip: !looks }, () => {
  const folder = path.join(looks, "figures");
  const cat = JSON.parse(fs.readFileSync(path.join(folder, "cat.json"), "utf8")).frames;
  const names = ["idle", "idle2", "blink", "up", "listen", "think", "wave", "point", "press", "jump", "done", "oops", "sleep", "sleep2", "glasses", ...Array.from({ length: 6 }, (_, i) => `run${i}`)];
  assert.deepEqual(names.filter(name => !cat[name]), []);
  for (const [name, { x, y, rows }] of Object.entries(cat)) {
    assert.ok(rows.every(row => row.length === rows[0].length && /^[.#o]+$/.test(row)), name);
    assert.ok(x >= -24 && x + rows[0].length <= 26 && y >= -42 && y + rows.length <= 1, `${name} leaves its place`);
  }
  for (const file of fs.readdirSync(folder).filter(file => file.endsWith(".json") && file !== "cat.json")) {
    const plan = JSON.parse(fs.readFileSync(path.join(folder, file), "utf8")), name = path.basename(file, ".json"), poses = plan.views.front.layers.map(layer => layer.swap.replace("pose.", ""));
    for (const pose of ["stand", "blink", "up", "down", "listen", "think", "greet", "point", "press", "joy", "oops", "drowsy", "asleep", "own", ...Array.from({ length: 8 }, (_, i) => `run${i}`)]) assert.ok(poses.includes(pose), `${name} has no ${pose}`);
    for (const picture of [plan.picture, `${name}-still.webp`, `${name}-head.webp`]) assert.ok(fs.statSync(path.join(folder, picture)).size < 1.6e6, picture);
  }
});
