"use strict";

const assert = require("node:assert/strict");
const { spawnSync } = require("node:child_process");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const test = require("node:test");
const vm = require("node:vm");

const installer = fs.readFileSync(path.join(__dirname, "../install.sh"), "utf8");

// Never touch Applications, the network, or any running app. Pipe the script
// through stdin just as the published curl command does, including its heredoc.
function install(t, { version = "old", stopsAfter = 0, failures = 0, failureCode = -600, failMove = false } = {}) {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), "glide install "));
  t.after(() => fs.rmSync(root, { recursive: true, force: true }));
  const app = path.join(root, "Glide.app");
  const executable = path.join(app, "Contents/MacOS/Glide");
  if (version) {
    fs.mkdirSync(path.dirname(executable), { recursive: true });
    fs.writeFileSync(executable, version, { mode: 0o755 });
  }
  const mock = [
    'uname() { if [ "$#" -gt 0 ]; then echo arm64; else echo Darwin; fi; }',
    'sw_vers() { echo 15.5; }',
    'curl() { :; }',
    'ditto() { mkdir -p "$4/Glide.app/Contents/MacOS"; printf new > "$4/Glide.app/Contents/MacOS/Glide"; chmod +x "$4/Glide.app/Contents/MacOS/Glide"; }',
    'codesign() { :; }',
    'osascript() { cat > "$TEST_ROOT/request"; echo quit >> "$TEST_ROOT/log"; echo 123; }',
    'probes=0',
    'kill() { probes=$((probes+1)); echo probe >> "$TEST_ROOT/log"; [ "$probes" -le "$WAIT_COUNT" ]; }',
    'sleep() { :; }',
    'mv() { echo move >> "$TEST_ROOT/log"; if [ "$FAIL_MOVE" = yes ] && [ "$1" = "$work/new/Glide.app" ]; then return 1; fi; command mv "$@"; }',
    'open() { [ "$1" = "$TEST_ROOT/Glide.app" ] || return 2; echo open >> "$TEST_ROOT/log"; if [ "$(grep -c ^open "$TEST_ROOT/log")" -le "$FAILURES" ]; then echo "error $CODE" >&2; return 1; fi; return 0; }',
  ].join("\n");
  const script = installer.replace("  to=/Applications", '  to="$TEST_ROOT"');
  assert.notEqual(script, installer);
  const result = spawnSync("/bin/bash", [], {
    input: mock + "\n" + script, encoding: "utf8", timeout: 10000,
    env: { PATH: "/usr/bin:/bin", HOME: root, TEST_ROOT: root, FAIL_MOVE: failMove ? "yes" : "no",
      WAIT_COUNT: String(stopsAfter), FAILURES: String(failures), CODE: String(failureCode) },
  });
  assert.ifError(result.error);
  const log = fs.readFileSync(path.join(root, "log"), "utf8").trim().split("\n");
  assert.ok(!fs.readdirSync(root).some(f => f.startsWith(".glide-install.")));
  return { result, log, installed: fs.readFileSync(executable, "utf8") };
}

test("reinstall reuses an identical app and retries transient launch failures", t => {
  const { log, installed, result } = install(t, { version: "new", failures: 2 });
  assert.equal(result.status, 0, result.stderr);
  assert.deepEqual(log, ["open", "open", "open"]);
  assert.equal(installed, "new");
});

test("first install launches once without trying to quit anything", t => {
  const { result, log, installed } = install(t, { version: null });
  assert.equal(result.status, 0, result.stderr);
  assert.deepEqual(log, ["move", "open"]);
  assert.equal(installed, "new");
});

test("an update waits for the previous process to exit before moving either bundle", t => {
  const { result, log, installed } = install(t, { stopsAfter: 3 });
  assert.equal(result.status, 0, result.stderr);
  assert.equal(log[0], "quit");
  assert.deepEqual(log.slice(-3), ["move", "move", "open"]);
  assert.ok(log.indexOf("move") >= 5);
  assert.equal(installed, "new");
});

test("an unresponsive app is left in place without force quitting", t => {
  const { result, log, installed } = install(t, { stopsAfter: 1000 });
  assert.equal(result.status, 1);
  assert.match(result.stderr, /still running/);
  assert.equal(installed, "old");
  assert.ok(!log.includes("move") && !log.includes("open"));
});

test("a failed replacement restores the previous bundle", t => {
  const { result, log, installed } = install(t, { failMove: true });
  assert.equal(result.status, 1);
  assert.equal(installed, "old");
  assert.ok(!log.includes("open"));
});

test("persistent launch errors leave the installation intact and give recovery instructions", t => {
  for (const failureCode of [-600, -10827]) {
    const { result, log, installed } = install(t, { failures: 10, failureCode });
    assert.equal(result.status, 1);
    assert.match(result.stderr, /from Finder/);
    assert.equal(log.filter(e => e === "open").length, failureCode === -600 ? 4 : 1);
    assert.equal(installed, "new");
  }
});

test("the quit request targets only the installed copy of Glide", () => {
  const jxa = installer.split("<<'JXA'\n")[1].split("\nJXA")[0];
  const stopped = [];
  const paths = ["/Applications/Glide.app", "/Users/test/Glide.app"];
  const apps = { count: paths.length, objectAtIndex(i) {
    return { processIdentifier: i + 10, bundleURL: { path: paths[i] }, get terminate() { stopped.push(i); return true; } };
  } };
  const pids = vm.runInNewContext(jxa + "\nrun([target])", {
    ObjC: { import() {}, unwrap: v => v }, target: paths[0],
    $: { NSRunningApplication: { runningApplicationsWithBundleIdentifier(id) { assert.equal(id, "dev.glide.app"); return apps; } } },
  });
  assert.equal(pids, "10");
  assert.deepEqual(stopped, [0]);
});
