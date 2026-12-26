"use strict";
const assert = require("node:assert/strict"), test = require("node:test"), fs = require("node:fs"), os = require("node:os"), path = require("node:path");
const { spawnSync } = require("node:child_process");

test("npm test loads what tidies up, and nothing of a test stays behind", () => {
  assert.match(require("../package.json").scripts.test, /--import \.\/test\/tidy\.js/);
  const place = fs.mkdtempSync(path.join(os.tmpdir(), "glide-test-")), leaves = 'const fs = require("fs"), os = require("os"); fs.writeFileSync(`${fs.mkdtempSync(`${os.tmpdir()}/glide-`)}/a.txt`, "a");';
  try {
    for (const end of ["", ' throw new Error("a test that fails");', " process.exit(1);"]) {
      spawnSync(process.execPath, ["--import", path.join(__dirname, "tidy.js"), "-e", leaves + end], { env: { ...process.env, TMPDIR: place }, stdio: "ignore" });
      assert.deepEqual(fs.readdirSync(place), []);
    }
  } finally { fs.rmSync(place, { recursive: true, force: true }); }
});
