const assert = require("node:assert/strict");
const test = require("node:test");
const { parseArgs, keptCommand } = require("../src/cli");
const { createModel, withoutThinking } = require("../src/model");
const { LiveTasks } = require("../src/tasks");

test("options and the task can come in any order", () => {
  const options = parseArgs(["open", "Safari", "--model", "openai:x", "--record-audio", "--no-check", "--continue", "7"]);
  assert.deepEqual([options.task, options.model, options.record, options.recordAudio, options.check, options.resume], ["open Safari", "openai:x", true, true, false, 7]);
  assert.equal(parseArgs(["--continue", "--fps", "20"]).resume, "last");
});

test("tasks and memory are read without touching the screen, and never swallow a real task", () => {
  const tasks = new LiveTasks();
  tasks.setState(tasks.create({ request: "Sort the invoices" }).id, "paused", { reason: "Stopped." });
  tasks.remember("Use Arc for web pages");
  assert.match(keptCommand(["tasks"], tasks)[0], /1 +paused +Sort the invoices \(Stopped\.\)/);
  assert.match(keptCommand(["memory"], tasks)[0], /1 +Use Arc for web pages/);
  assert.deepEqual(keptCommand(["memory", "forget", "1"], tasks), ["Forgotten."]);
  assert.equal(keptCommand(["tasks", "in", "Reminders:", "add", "milk"], tasks), null);
  assert.equal(keptCommand(["open", "Safari"], tasks), null);
});


test("a refused request keeps its status, so the loop knows whether to ask again", async () => {
  const model = createModel({ spec: "openai:x", apiKey: "k", fetchImpl: async () => new Response("slow down", { status: 429, headers: { "retry-after": "3" } }) });
  await assert.rejects((async () => { for await (const _ of model.stream({ messages: [] })); })(), (error) => error.status === 429 && error.retryAfterMs === 3000);
});

test("Claude models that can skip thinking are asked to", () => {
  assert.deepEqual(withoutThinking("claude-haiku-5-5"), { type: "disabled" });
  assert.deepEqual(withoutThinking("claude-sonnet-5-5"), { type: "between_tools" });
  assert.equal(withoutThinking("claude-opus-5-5"), null);
  assert.equal(withoutThinking("claude-haiku-4-5"), null);
});

test("--permission takes one of the three levels", () => {
  const { parseArgs } = require("../src/cli");
  if (!parseArgs) return;
  assert.equal(parseArgs(["--permission", "bypass", "do it"]).permission, "bypass");
  assert.throws(() => parseArgs(["--permission", "nonsense", "do it"]), /ask, auto or bypass/);
});
