"use strict";

// The app somebody means: "chrome" is Google Chrome.app, "Rechner" is Calculator.app.

const { execFile } = require("node:child_process");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");

const FOLDERS = ["/Applications", path.join(os.homedir(), "Applications"), "/System/Applications", "/Applications/Utilities", "/System/Applications/Utilities", "/System/Library/CoreServices"];
const words = (text) => String(text || "").normalize("NFKC").toLowerCase().replace(/\.app$/, "").match(/[\p{L}\p{N}]+/gu) || [];

function inFolders() {
  return FOLDERS.flatMap((folder) => { try { return fs.readdirSync(folder).filter((name) => name.endsWith(".app")).map((name) => path.join(folder, name)); } catch { return []; } });
}

// Names in the user's own language, and apps in other places.
function bySpotlight(name) {
  const plain = words(name).join(" ");
  return new Promise((resolve) => execFile("/usr/bin/mdfind", [`kMDItemContentType == "com.apple.application-bundle" && kMDItemDisplayName == "*${plain}*"cd`], { timeout: 2000 }, (_error, out) => resolve(String(out || "").split("\n").filter(Boolean))));
}

// Every word has to be in its name; then the shortest name, in the order of the folders.
function best(files, name) {
  const wanted = words(name), own = (file) => words(path.basename(file));
  if (!wanted.length) return "";
  return files.filter((file) => wanted.every((word) => own(file).includes(word))).sort((a, b) => own(a).length - own(b).length)[0] || "";
}

async function appPath(name, { list = inFolders, search = bySpotlight } = {}) {
  if (path.isAbsolute(String(name))) return fs.existsSync(name) ? name : "";
  const found = best(list(), name);
  if (found) return found;
  const others = await search(name);
  return best(others, name) || (others.length === 1 ? others[0] : "");
}

module.exports = { appPath };
