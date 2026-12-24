"use strict";
const test = require("node:test");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { execFileSync } = require("node:child_process");

const root = path.join(__dirname, "..");
const app = path.join(root, "native", "app");

// These files only calculate. Nothing here opens a window or listens to the keyboard.
test("notch geometry, the way beside the mouse, flights, taps and holds, shortcut ranking and caption pace", { skip: process.platform !== "darwin" }, () => {
  const folder = fs.mkdtempSync(path.join(os.tmpdir(), "glide-interface-"));
  try {
    const executable = path.join(folder, "interface");
    execFileSync("xcrun", ["swiftc", "-swift-version", "5", ...["Notch", "Motion", "Keys", "CaptionPace"].map(file => path.join(app, file + ".swift")),
      path.join(__dirname, "fixtures", "interface", "main.swift"), "-o", executable]);
    execFileSync(executable, [], { timeout: 20000 });
  } finally {
    fs.rmSync(folder, { recursive: true, force: true });
  }
});
