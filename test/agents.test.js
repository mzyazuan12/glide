"use strict";

// The AI tools on somebody's Mac as Glide's model. A pretend tool speaks each
// of the three languages, so nothing real is started and nothing is paid.
const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const test = require("node:test");
const { AGENTS, findAgent, findAgents, createAgentModel } = require("../src/agents");
const { createModel, parseModelSpec } = require("../src/model");
const { Bar } = require("../src/bar");

const PRETEND = `#!${process.execPath}
const fs = require("node:fs"), readline = require("node:readline");
const kind = process.env.PRETEND, note = (x) => fs.appendFileSync(process.env.PRETEND_LOG, JSON.stringify(x) + "\\n");
const say = (m) => process.stdout.write(JSON.stringify(m) + "\\n");
note({ start: process.argv.slice(2), cwd: process.cwd(), nested: process.env.CLAUDECODE || "" });
let running = null, count = 0;
const words = (parts) => parts.map((p) => p.text || "").join("\\n");
function answer(text, piece, end) {
  if (/SIGNED OUT/.test(text)) return end("auth");
  if (/USED UP/.test(text)) return end("limit");
  if (/USE A TOOL/.test(text)) return end("tool");
  if (/DIE/.test(text)) process.exit(3);
  const lines = /LONG/.test(text) ? Array.from({ length: 200 }, (_, i) => "move " + i + ",5") : ["click 5,5", "answer " + (++count)];
  let i = 0;
  const step = () => { if (i >= lines.length) { running = null; return end(); } piece(lines[i++] + "\\n"); running = setTimeout(step, 5); };
  step();
}
const cut = (end) => { clearTimeout(running); running = null; note("cut"); setTimeout(end, 20); };
let finish = () => {};
readline.createInterface({ input: process.stdin }).on("line", (l) => {
  const m = JSON.parse(l);
  if (kind === "claude") {
    if (m.type === "control_request") { say({ type: "control_response", response: { subtype: "success", request_id: m.request_id } }); return cut(() => say({ type: "result", subtype: "error_during_execution", is_error: true })); }
    note({ got: words(m.message.content), images: m.message.content.filter((p) => p.type === "image").map((p) => p.source.data) });
    return answer(words(m.message.content), (t) => say({ type: "stream_event", event: { type: "content_block_delta", delta: { type: "text_delta", text: t } } }), (bad) => {
      if (bad) say({ type: "assistant", error: bad === "auth" ? "authentication_failed" : "rate_limit", message: { content: [{ type: "text", text: "resets 7pm" }] } });
      say({ type: "result", subtype: "success", is_error: Boolean(bad), result: bad || "" });
    });
  }
  const reply = (result) => say({ jsonrpc: "2.0", id: m.id, result });
  if (kind === "codex") {
    if (m.method === "initialize") return reply({});
    if (m.method === "config/read") return reply({ config: { mcp_servers: { mail: {} } } });
    if (m.method === "thread/start") { note({ thread: m.params }); return reply({ thread: { id: "t1" } }); }
    const done = (status, error) => say({ method: "turn/completed", params: { threadId: "t1", turn: { id: "u1", status, error } } });
    if (m.method === "turn/interrupt") { reply({}); return cut(() => done("interrupted")); }
    if (m.method === "turn/start") {
      reply({ turn: { id: "u1" } });
      note({ got: words(m.params.input), images: m.params.input.filter((p) => p.type === "image").map((p) => p.url), effort: m.params.effort });
      return answer(words(m.params.input), (delta) => say({ method: "item/agentMessage/delta", params: { threadId: "t1", turnId: "u1", itemId: "i", delta } }), (bad) => {
        if (bad === "tool") return say({ method: "item/started", params: { threadId: "t1", item: { type: "commandExecution" } } });
        done(bad ? "failed" : "completed", bad ? { message: "no", codexErrorInfo: bad === "auth" ? "unauthorized" : "usageLimitExceeded" } : null);
      });
    }
    return;
  }
  if (m.method === "initialize") return reply({ protocolVersion: 1, agentCapabilities: { promptCapabilities: { image: process.env.PRETEND_BLIND !== "1" } }, authMethods: [] });
  if (m.method === "session/new") return reply({ sessionId: "s1", configOptions: [{ id: "m", category: "model", options: [{ value: "quick" }, { value: "slow" }] }, { id: "th", category: "thought_level", options: [{ value: "low" }] }] });
  if (m.method === "session/set_config_option") { note({ option: m.params.configId + "=" + m.params.value }); return reply({ configOptions: [] }); }
  if (m.method === "session/cancel") return cut(() => finish());
  if (m.id === "ask" && m.result) return note({ permission: m.result.outcome });
  if (m.method === "session/prompt") {
    finish = () => reply({ stopReason: "end_turn" });
    note({ got: words(m.params.prompt), images: m.params.prompt.filter((p) => p.type === "image").map((p) => p.data) });
    say({ jsonrpc: "2.0", id: "ask", method: "session/request_permission", params: { sessionId: "s1", options: [{ optionId: "yes", kind: "allow_once" }, { optionId: "no", kind: "reject_once" }] } });
    return answer(words(m.params.prompt), (t) => say({ jsonrpc: "2.0", method: "session/update", params: { sessionId: "s1", update: { sessionUpdate: "agent_message_chunk", content: { type: "text", text: t } } } }), (bad) => {
      if (bad === "tool") return say({ jsonrpc: "2.0", method: "session/update", params: { sessionId: "s1", update: { sessionUpdate: "tool_call", toolCallId: "c", kind: "execute", title: "ls" } } });
      if (bad) return say({ jsonrpc: "2.0", id: m.id, error: { code: -32000, message: "Authentication required" } });
      finish();
    });
  }
});
process.stdin.on("end", () => process.exit(0));
`;

function pretend(kind, id, extra = {}) {
  const folder = fs.mkdtempSync(path.join(os.tmpdir(), "glide-test-"));
  const file = path.join(folder, "tool");
  const log = path.join(folder, "log");
  fs.writeFileSync(file, PRETEND, { mode: 0o755 });
  fs.writeFileSync(log, "");
  const agent = { ...AGENTS[id], hello: extra.hello || false, env: { ...AGENTS[id].env, PRETEND: kind, PRETEND_LOG: log, ...extra.env } };
  const model = createAgentModel({ id, file, agent, model: extra.model, effort: extra.effort });
  return { model, notes: () => fs.readFileSync(log, "utf8").split("\n").filter(Boolean).map((line) => JSON.parse(line)) };
}

const picture = (data) => ({ type: "image_url", image_url: { url: `data:image/jpeg;base64,${data}` } });
const turn = (text, data = "QUJD") => ({ role: "user", content: [{ type: "text", text }, picture(data)] });
const first = (text, rules = "RULES A") => [{ role: "system", content: rules }, turn(text)];
async function all(stream) { let text = ""; for await (const piece of stream) text += piece.text; return text; }

for (const [kind, id] of [["claude", "claude-code"], ["codex", "codex"], ["acp", "grok"]]) {
  test(`${AGENTS[id].name}: one open tool per task, only the news is sent`, async () => {
    const { model, notes } = pretend(kind, id);
    await model.warm();
    assert.equal(await all(model.stream({ messages: first("one") })), "click 5,5\nanswer 1\n");
    const history = [...first("one"), { role: "assistant", content: "click 5,5" }, turn("two", "REVG")];
    assert.equal(await all(model.stream({ messages: history })), "click 5,5\nanswer 2\n", "the same tool goes on");
    let got = notes().filter((note) => note.got != null);
    assert.equal(notes().filter((note) => note.start).length, 1);
    assert.match(got[0].got, /RULES A[\s\S]*one/);
    assert.equal(got[1].got.trim(), "two");
    assert.equal(got[1].images.length, 1);
    assert.match(got[1].images[0], /REVG$/);
    history[0] = { role: "system", content: "RULES B" };
    await all(model.stream({ messages: history }));
    assert.match(notes().filter((note) => note.got != null)[2].got, /replace the earlier ones[\s\S]*RULES B/);
    assert.equal(await all(model.stream({ messages: first("new task") })), "click 5,5\nanswer 1\n", "a new task starts a new one");
    got = notes();
    assert.equal(got.filter((note) => note.start).length, 2);
    assert.notEqual(got[0].cwd, os.homedir());
    model.dispose();
  });

  test(`${AGENTS[id].name}: an answer nobody needs any more is cut off, and the next one is clean`, async () => {
    const { model, notes } = pretend(kind, id);
    const abort = new AbortController();
    let pieces = 0;
    for await (const piece of model.stream({ messages: first("LONG"), signal: abort.signal })) { pieces += 1; assert.match(piece.text, /^move/); if (pieces === 3) abort.abort(); }
    assert.ok(pieces < 6);
    const history = [...first("LONG"), { role: "assistant", content: "move 1,5" }, turn("two")];
    assert.equal(await all(model.stream({ messages: history })), "click 5,5\nanswer 1\n");
    for await (const piece of model.stream({ messages: [...history.slice(0, -1), turn("LONG again")] })) { assert.ok(piece.text); break; }
    await new Promise((resolve) => setTimeout(resolve, 60));
    assert.equal(notes().filter((note) => note === "cut").length, 2, "also when the loop just stops reading");
    model.dispose();
  });

  test(`${AGENTS[id].name}: signed out, and stopping in the middle, are said plainly`, async () => {
    const { model, notes } = pretend(kind, id);
    await assert.rejects(all(model.stream({ messages: first("SIGNED OUT") })), (error) => error.status === 401 && error.message.includes("isn't signed in"));
    await assert.rejects(all(model.stream({ messages: first("DIE") })), (error) => !error.status, "worth trying again");
    const history = [...first("one"), { role: "assistant", content: "click 5,5" }, turn("three")];
    assert.match(await all(model.stream({ messages: history })), /click/);
    assert.match(notes().filter((note) => note.got != null).at(-1).got, /RULES A[\s\S]*one[\s\S]*You wrote:\nclick 5,5[\s\S]*three/, "a new tool hears what happened");
    model.dispose();
  });
}

test("none of them may use tools of its own", async () => {
  const claude = pretend("claude", "claude-code");
  await all(claude.model.stream({ messages: first("one") }));
  const { start, nested } = claude.notes()[0];
  assert.equal(start[start.indexOf("--tools") + 1], "");
  for (const flag of ["--strict-mcp-config", "--disable-slash-commands", "--no-session-persistence"]) assert.ok(start.includes(flag));
  assert.equal(nested, "");
  claude.model.dispose();

  const codex = pretend("codex", "codex");
  await assert.rejects(all(codex.model.stream({ messages: first("USE A TOOL") })), /tool of its own/);
  const { thread } = codex.notes().find((note) => note.thread);
  assert.equal(thread.sandbox, "read-only");
  assert.equal(thread.approvalPolicy, "never");
  assert.equal(thread.config["features.shell_tool"], false);
  assert.equal(thread.config["mcp_servers.mail.enabled"], false);

  const grok = pretend("acp", "grok");
  await assert.rejects(all(grok.model.stream({ messages: first("USE A TOOL") })), /tool of its own/);
  await new Promise((resolve) => setTimeout(resolve, 30));
  grok.model.dispose();
  const asked = pretend("acp", "grok");
  await all(asked.model.stream({ messages: first("one") }));
  assert.deepEqual(asked.notes().find((note) => note.permission).permission, { outcome: "selected", optionId: "no" });
  asked.model.dispose();
});

test("limits, tools that cannot see, and the model and thinking somebody picked", async () => {
  for (const [kind, id] of [["claude", "claude-code"], ["codex", "codex"]]) {
    const { model } = pretend(kind, id);
    await assert.rejects(all(model.stream({ messages: first("USED UP") })), (error) => error.status === 402 && /limit is reached/.test(error.message));
    model.dispose();
  }
  const blind = pretend("acp", "opencode", { env: { PRETEND_BLIND: "1" } });
  await assert.rejects(all(blind.model.stream({ messages: first("one") })), /can't look at pictures/);

  const claude = pretend("claude", "claude-code", { model: "sonnet", effort: "high" });
  await all(claude.model.stream({ messages: first("one") }));
  const { start } = claude.notes()[0];
  assert.equal(start[start.indexOf("--model") + 1], "sonnet");
  assert.equal(start[start.indexOf("--effort") + 1], "high");
  claude.model.dispose();
  const grok = pretend("acp", "grok", { model: "slow" });
  await all(grok.model.stream({ messages: first("one") }));
  assert.deepEqual(grok.notes().filter((note) => note.option).map((note) => note.option), ["m=slow", "th=low"]);
  grok.model.dispose();
});

test("finding them: the folders apps don't know, the right Codex, and what the bar is told", () => {
  const folder = fs.mkdtempSync(path.join(os.tmpdir(), "glide-test-"));
  const put = (name, text) => fs.writeFileSync(path.join(folder, name), text, { mode: 0o755 });
  put("claude", "#!/bin/sh\n");
  put("codex", "#!/bin/sh\necho 0.1.2505172129\n");
  assert.equal(findAgent("claude-code", { where: [folder] }), path.join(folder, "claude"));
  assert.notEqual(findAgent("codex", { where: [folder] }), path.join(folder, "codex"), "the old one is passed over");
  put("codex", "#!/bin/sh\necho codex-cli 0.179.0\n");
  assert.equal(findAgent("codex", { where: [folder] }), path.join(folder, "codex"));
  assert.ok(findAgents({ where: [folder] }).some((tool) => tool.id === "claude-code" && tool.name === "Claude Code" && tool.models[0] === "haiku"));
  assert.equal(findAgent("nothing"), "");

  assert.deepEqual(parseModelSpec("claude-code:haiku"), { provider: "claude-code", model: "haiku" });
  assert.throws(() => createModel({ spec: "nobody:x" }), /Unknown provider/);
  const sent = [];
  new Bar({ createHost: () => ({}), send: (message) => sent.push(message), find: () => [{ id: "codex", name: "Codex", models: ["a"] }] }).receive({ type: "find" });
  assert.deepEqual(sent, [{ type: "found", tools: [{ id: "codex", name: "Codex", models: ["a"] }] }]);
});

test("Codex answers its slow first question while the person still talks", async () => {
  assert.equal(AGENTS.codex.hello, true);
  const { model, notes } = pretend("codex", "codex", { hello: true });
  await model.warm();
  const asked = () => notes().filter((note) => note.got).map((note) => note.got);
  const end = Date.now() + 3000;
  while (!asked().length && Date.now() < end) await new Promise((resolve) => setTimeout(resolve, 10));
  assert.match(asked()[0], /^The first task comes next/, "before there is a task");
  assert.equal(await all(model.stream({ messages: first("one") })), "click 5,5\nanswer 2\n");
  assert.deepEqual(asked().length, 2);
  model.dispose();
});

test("a warm-up that fails is told by the first question", async () => {
  const { model } = pretend("codex", "codex", { hello: true, env: { PRETEND_DIE_FIRST: "1" } });
  await model.warm();
  model.dispose();
  assert.equal(await all(model.stream({ messages: first("one") })), "click 5,5\nanswer 2\n", "a fresh one is opened");
  model.dispose();
});

test("after a task a warm, empty conversation waits in the same program", async () => {
  const { model, notes } = pretend("codex", "codex", { hello: true });
  await model.warm();
  await all(model.stream({ messages: first("one") }));
  model.rest();
  await all(model.stream({ messages: first("two") }));
  const got = notes().filter((note) => note.got).map((note) => note.got.slice(0, 14)), threads = notes().filter((note) => note.thread).length;
  assert.equal(threads, 2);
  assert.equal(got.length, 4, "a greeting before each task");
  assert.match(notes().filter((note) => note.got).at(-1).got, /^RULES A/, "the rules are told again");
  model.dispose();
});
