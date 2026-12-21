"use strict";

const assert = require("node:assert/strict");
const test = require("node:test");
const { aim, match, fromTree, fromWords } = require("../src/aim");
const { parseLine } = require("../src/grammar");
const { flightMs } = require("../src/callouts");

const PICTURE = { w: 1280, h: 800 };
const display = { x: 0, y: 0, w: 1512, h: 982 };
const box = (x, y, w, h) => ({ x, y, w, h });
const button = (label, frame) => fromTree({ role: "AXButton", title: label, frame });
const written = (text, frame, found = "", hit = null) => fromWords({ text, frame, found, hit });
const centre = ({ x, y, w, h }) => ({ x: x + w / 2, y: y + h / 2 });

test("a point beside a word ends on the word", () => {
  // The mode picker under a chat, in an app that tells macOS nothing about its buttons.
  const pool = [written("Ask permissions", box(300, 900, 96, 14)), written("Bypass permissions", box(420, 900, 118, 14)), written("Opus 5.5", box(620, 900, 54, 14))];
  const found = aim({ x: 404, y: 910 }, pool, { words: "Bypass permissions", display });
  assert.deepEqual([found.frame, found.how], [box(420, 900, 118, 14), "words"]);
});

test("only the wanted words of a longer line are outlined", () => {
  const line = box(100, 100, 400, 16), hit = box(260, 100, 60, 16);
  assert.deepEqual(aim({ x: 250, y: 112 }, [written("Read the full guide here", line, "guide", hit)], { words: "guide", display }).frame, hit);
});

test("the control around the words wins over the bare words", () => {
  const save = button("Save", box(200, 200, 80, 28));
  const found = aim({ x: 196, y: 222 }, [written("Save", box(222, 207, 34, 14)), save], { words: "Save", display });
  assert.deepEqual([found.frame, found.control], [box(200, 200, 80, 28), true]);
});

test("of two with the same words, the one near the point is meant", () => {
  const rows = [0, 1, 2].map((n) => button("Edit", box(700, 100 + n * 40, 60, 24)));
  assert.deepEqual(aim({ x: 690, y: 150 }, rows, { words: "Edit", display }).frame, box(700, 140, 60, 24));
});

test("an icon without words: the control under the point, or right beside it", () => {
  const icons = [0, 1, 2].map((n) => button("", box(40 + n * 40, 20, 28, 28)));
  assert.deepEqual(centre(aim({ x: 82, y: 44 }, icons, { display }).frame), { x: 94, y: 34 });
  assert.equal(aim({ x: 75, y: 60 }, icons, { display }).how, "near");
  assert.equal(aim({ x: 600, y: 600 }, icons, { display }), null, "nothing is near: the point stays where it is");
});

test("a whole window or list is never the thing pointed at", () => {
  const window = { ...button("Mail", box(0, 0, 1512, 982)), control: false };
  assert.equal(aim({ x: 500, y: 500 }, [window], { display }), null);
});

test("words match whatever their case, accents or signs", () => {
  assert.equal(match({ label: "Save…" }, "save"), 1000);
  assert.equal(match({ label: "Don’t Save" }, "Save") > match({ label: "Saved searches" }, "Save"), true);
  assert.equal(match({ label: "Cancel" }, "Save"), 0);
});

test("the lines for words, free lines, several keys and windows", () => {
  const read = (line) => parseLine(line, { picture: PICTURE });
  assert.deepEqual(read('click 10,20 "Save"'), { kind: "action", op: "click", point: { x: 10, y: 20 }, button: "left", count: 1, words: "Save" });
  assert.deepEqual([read('point 10,20 "Bypass permissions" : Here').words, read('point 10,20 "Bypass permissions" : Here').text], ["Bypass permissions", "Here"]);
  assert.deepEqual([read("stroke 1,1 5,5 9,1 curve").points.length, read("stroke 1,1 5,5 9,1 curve").curve], [3, true]);
  assert.deepEqual(read("hold cmd+shift 300").keys, ["command", "shift"]);
  assert.equal(read("window left").place, "left");
  assert.ok(read("window sideways").error);
});

test("the pointer flies longer the further it goes, but never slowly", () => {
  assert.equal(flightMs(900, 20) > flightMs(90, 20), true);
  assert.equal(flightMs(3000, 8) <= 900, true);
});
