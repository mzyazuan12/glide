"use strict";
const test = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { execFileSync } = require("node:child_process");

const root = path.join(__dirname, "..");
const app = path.join(root, "native", "app");

test("Mac lifecycle, onboarding, notch geometry, answers, speech gate and voice provider contracts", { skip: process.platform !== "darwin" }, () => {
  const folder = fs.mkdtempSync(path.join(os.tmpdir(), "glide-session-"));
  try {
    const executable = path.join(folder, "session");
    execFileSync("xcrun", ["swiftc", "-swift-version", "5", ...["GlideSession", "SpeechGate", "Notch", "Services", "Settings"].map(file => path.join(app, file + ".swift")),
      path.join(__dirname, "fixtures", "glide-session", "main.swift"), "-o", executable]);
    execFileSync(executable, [root], { timeout: 10000, env: { ...process.env, GLIDE_QA: "fixture", GLIDE_SPEECH: undefined } });
  } finally {
    fs.rmSync(folder, { recursive: true, force: true });
  }
});

test("the app and installer never reset macOS privacy grants", () => {
  const files = fs.readdirSync(app).filter(name => name.endsWith(".swift")).map(name => path.join(app, name));
  files.push(path.join(root, "install.sh"));
  for (const name of files) assert.doesNotMatch(fs.readFileSync(name, "utf8"), /\btccutil\b/i, name);
});
