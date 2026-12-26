"use strict";

// The app somebody means: "chrome" is Google Chrome.app, "roblox studio" is RobloxStudio.app and
// "Rechner" is Calculator.app. When several fit and nothing tells them apart, none is chosen.

const { execFile } = require("node:child_process");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");

const FOLDERS = ["/Applications", path.join(os.homedir(), "Applications"), "/System/Applications", "/Applications/Utilities", "/System/Applications/Utilities"];
const RECENT_MS = 30 * 86400000; // an app not used for so long is not the one that is meant
const called = (file) => path.basename(file).replace(/\.app$/i, "");
const words = (text) => String(text || "").normalize("NFKC").toLowerCase().match(/[\p{L}\p{N}\p{M}]+/gu) || [];
// Every run of its words, written together: "MuseScore 4" is also muse, score, musescore and score4.
function runs(name) {
  const parts = words(name.replace(/(?<=\p{Ll})(?=\p{Lu})|(?<=\p{L})(?=\p{N})|(?<=\p{N})(?=\p{L})/gu, " ")), all = new Set();
  for (let from = 0; from < parts.length; from += 1) for (let to = from + 1; to <= parts.length; to += 1) all.add(parts.slice(from, to).join(""));
  return all;
}

// The names that fit what was said: the very name, or every one with all of its words in it.
function fitting(names, said) {
  const wanted = words(said), whole = wanted.join("");
  if (!whole) return [];
  const same = names.filter((name) => words(name).join("") === whole);
  return same.length ? same : names.filter((name) => { const own = runs(name); return own.has(whole) || wanted.every((word) => own.has(word)); });
}

function inFolders() {
  return FOLDERS.flatMap((folder) => { try { return fs.readdirSync(folder).filter((name) => name.endsWith(".app")).map((name) => path.join(folder, name)); } catch { return []; } });
}

const ask = (program, args) => new Promise((resolve) => execFile(program, args, { timeout: 2000 }, (_error, out) => resolve(String(out || ""))));
// Names in the user's own language, and apps in other places.
const bySpotlight = async (name) => (await ask("/usr/bin/mdfind", [`kMDItemContentType == "com.apple.application-bundle" && kMDItemDisplayName == "*${words(name).join(" ")}*"cd`])).split("\n").filter(Boolean);
// When each was last opened, in ms; 0 when macOS does not know.
const lastUsed = async (files) => (await ask("/usr/bin/mdls", ["-raw", "-nullMarker", "", "-name", "kMDItemLastUsedDate", ...files])).split("\0").map((date) => Date.parse(date) || 0);

// { path }, { several: names } when more than one fits, or {}.
async function findApp(name, { list = inFolders, search = bySpotlight, used = lastUsed, now = Date.now() } = {}) {
  if (path.isAbsolute(String(name))) return fs.existsSync(name) ? { path: name } : {};
  if (!words(name).length) return {};
  const choose = async (files, all = false) => {
    // The same app in two places is one app: the first place counts.
    const names = [...new Set(files.map(called))], fit = all ? names : fitting(names, name), at = (one) => files.find((file) => called(file) === one);
    if (fit.length < 2) return fit.length ? { path: at(fit[0]) } : null;
    const dates = await used(fit.map(at)), recent = fit.filter((_one, index) => now - dates[index] < RECENT_MS);
    return recent.length === 1 ? { path: at(recent[0]) } : { several: fit };
  };
  const found = await choose(list());
  if (found) return found;
  const others = await search(name);
  return await choose(others) || await choose(others, true) || {};
}

const severalApps = (name, names) => ({ ok: false, code: "several_apps", error: `"${name}" fits several apps: ${names.slice(0, 8).join(", ")}${names.length > 8 ? ` and ${names.length - 8} more` : ""}. Write it again with the whole name of the one the user means, or ask them which` });

module.exports = { findApp, fitting, severalApps };
