"use strict";

// A file of the user's by what they call it: "madness visitor" is madness-visitor.mp3.

const { execFile } = require("node:child_process");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");

const MOST = 60;
const parts = (text) => String(text ?? "").normalize("NFKD").replace(/\p{M}+/gu, "").toLowerCase().match(/[\p{L}\p{N}]+/gu) || [];
const spotlight = (query, folder) => new Promise((resolve) => execFile("/usr/bin/mdfind", ["-0", "-onlyin", folder, query], { timeout: 3000, maxBuffer: 1 << 26 }, (_error, out) => resolve(String(out || "").split("\0").filter(Boolean))));

// Does its name have every word of what they call it?
const isCalled = (file, said) => { const name = parts(path.basename(file)).join(" "); return parts(path.basename(String(said ?? ""))).every((word) => name.includes(word)); };

// The best first. A word that few names have says more than one that many have; then the
// name with the least besides the words, then the newest. A folder ends in a slash.
async function findFiles(said, { folder = os.homedir(), search = spotlight } = {}) {
  const whole = String(said ?? "").trim().replace(/^["“”']+|["“”']+$/g, ""), exact = whole.replace(/^~(?=\/|$)/, folder);
  if (path.isAbsolute(exact) && fs.existsSync(exact)) return [exact];
  const words = [...new Set(parts(path.basename(exact)))], scores = new Map();
  const seen = (file) => !path.relative(folder, file).split(path.sep).some((one) => one.startsWith(".") || one === "node_modules") && (!file.startsWith(path.join(folder, "Library") + path.sep) || file.includes("/Mobile Documents/"));
  for (const files of await Promise.all(words.map((word) => search(`kMDItemFSName == "*${word}*"cd`, folder)))) {
    const own = files.filter(seen);
    for (const file of own) scores.set(file, (scores.get(file) || 0) + Math.log(1e6 / own.length));
  }
  const besides = (file) => parts(path.parse(file).name).join("").length;
  const best = [...scores].map(([file, score]) => ({ file, score, more: besides(file) })).sort((a, b) => b.score - a.score || a.more - b.more).slice(0, MOST);
  return best.flatMap((one) => {
    try { const about = fs.statSync(one.file); return [{ ...one, at: about.mtimeMs, file: about.isDirectory() ? `${one.file}/` : one.file }]; } catch { return []; } // gone since
  }).sort((a, b) => b.score - a.score || a.more - b.more || b.at - a.at).map(({ file }) => file);
}

module.exports = { findFiles, isCalled };
