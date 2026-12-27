"use strict";
const test = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { once } = require("node:events");
const { execFileSync, spawn } = require("node:child_process");

const root = path.join(__dirname, "..");
const app = path.join(root, "native", "app");

test("Mac lifecycle, onboarding, Keychain retries, answers, speech gate and voice provider contracts", { skip: process.platform !== "darwin" }, async () => {
  let service;
  const folder = fs.mkdtempSync(path.join(os.tmpdir(), "glide-session-"));
  try {
    const executable = path.join(folder, "session");
    fs.mkdirSync(path.join(folder, "src"));
    fs.copyFileSync(path.join(root, "src/providers.json"), path.join(folder, "src/providers.json"));
    fs.writeFileSync(path.join(folder, "node-path"), process.execPath);
    // This stub only echoes message types. It cannot connect to a model or control the Mac.
    fs.writeFileSync(path.join(folder, "src/bar.js"), `
      require("node:readline").createInterface({ input: process.stdin }).on("line", line => {
        const msg = JSON.parse(line);
        console.log(JSON.stringify({ type: msg.type, valid: msg.type !== "setup" || msg.key === "fixture-key" }));
      });
    `);
    execFileSync("xcrun", ["swiftc", "-swift-version", "5", ...["GlideSession", "SpeechGate", "Notch", "Services", "Settings", "Credentials", "Engine"].map(file => path.join(app, file + ".swift")),
      path.join(__dirname, "fixtures", "glide-session", "main.swift"), "-o", executable]);
    const env = { ...process.env, GLIDE_ENGINE: folder, GLIDE_QA: "fixture", GLIDE_SPEECH: undefined };
    execFileSync(executable, [], { timeout: 20000, env });
    // A speech service that takes a second to send two seconds of a tone, and only one request at a time.
    service = spawn(process.execPath, ["-e", `
      const tone = Buffer.alloc(176400);
      for (let i = 0; i < tone.length / 2; i += 1) tone.writeInt16LE(8000 * Math.sin(i / 20), 2 * i);
      let open = 0;
      const server = require("node:http").createServer((_ask, answer) => {
        if (open) console.log("two at once");
        open += 1;
        answer.writeHead(200, { "Content-Type": "audio/pcm;rate=44100" }).write(tone.subarray(0, 88200));
        setTimeout(() => { open -= 1; answer.end(tone.subarray(88200)); }, 1000);
      });
      server.listen(0, "127.0.0.1", () => console.log(server.address().port));
    `], { stdio: ["ignore", "pipe", "inherit"] });
    const port = String((await once(service.stdout, "data"))[0]).trim(), told = [];
    service.stdout.on("data", (line) => told.push(String(line)));
    execFileSync(executable, ["speak"], { timeout: 20000, env: { ...env, GLIDE_SPEECH: `http://127.0.0.1:${port}` } });
    await new Promise((resolve) => setTimeout(resolve, 100)); // execFileSync has held up what the service said
    assert.deepEqual(told, []);
  } finally {
    service?.kill();
    fs.rmSync(folder, { recursive: true, force: true });
  }
});

test("the app and installer never reset macOS privacy grants", () => {
  const files = fs.readdirSync(app).filter(name => name.endsWith(".swift")).map(name => path.join(app, name));
  files.push(path.join(root, "install.sh"));
  for (const name of files.filter(name => !name.endsWith("Update.swift"))) assert.doesNotMatch(fs.readFileSync(name, "utf8"), /\btccutil\b/i, name);
  // One exception, one time: the move from builds without a certificate.
  const update = fs.readFileSync(path.join(app, "Update.swift"), "utf8");
  assert.equal(update.match(/tccutil/g).length, 1);
  assert.match(update, /!Settings\.defaults\.bool\(forKey: "signed"\)[\s\S]{0,160}Settings\.defaults\.set\(true, forKey: "signed"\)[\s\S]{0,420}tccutil/);
});
