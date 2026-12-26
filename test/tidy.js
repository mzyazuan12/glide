"use strict";
// Loaded before every test file (package.json): what the tests write goes into one temp
// folder for each file, and that is gone when the file has ended, also after a failure.
const fs = require("node:fs"), os = require("node:os"), path = require("node:path");

const folder = fs.mkdtempSync(path.join(os.tmpdir(), "glide-tests-"));
process.env.TMPDIR = folder;
process.env.GLIDE_HOME = path.join(folder, "home"); // not what the user's own Glide knows
process.on("exit", () => fs.rmSync(folder, { recursive: true, force: true }));
