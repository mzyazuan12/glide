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
let running = null, count = 0, threads = 0, asked = 0, deaf = process.env.PRETEND_DEAF === "1";
const words = (parts) => parts.map((p) => p.text || "").join("\\n");
function answer(text, piece, end) {
  if (/SIGNED OUT/.test(text)) return end("auth");
  if (/USED UP/.test(text)) return end("limit");
  if (/USE A TOOL/.test(text)) return end("tool");
  if (/DIE/.test(text)) process.exit(3);
  if (/HANG/.test(text)) { deaf = true; return; }
  if (/LATE/.test(text)) { running = setTimeout(() => answer(text.replace("LATE", ""), piece, end), 300); return; }
  if (/first task comes next/.test(text) && process.env.PRETEND_GREETING === "HANGS") { running = setTimeout(() => {}, 60000); return; }
  const lines = /LONG/.test(text) ? Array.from({ length: 200 }, (_, i) => "move " + i + ",5") : ["click 5,5", "answer " + (++count)];
  let i = 0;
  const step = () => { if (i >= lines.length) { running = null; return end(); } piece(lines[i++] + "\\n"); running = setTimeout(step, 5); };
  step();
}
const busy = (tell, text, piece, end) => { tell(); running = setTimeout(() => answer(text.replace("BUSY", ""), piece, end), 4000); };
const cut = (end) => { clearTimeout(running); running = null; note("cut"); setTimeout(end, 20); };
let finish = () => {};
readline.createInterface({ input: process.stdin }).on("line", (l) => {
  if (deaf) return;
  const m = JSON.parse(l);
  if (kind === "claude") {
    if (m.type === "control_request") { say({ type: "control_response", response: { subtype: "success", request_id: m.request_id } }); return cut(() => say({ type: "result", subtype: "error_during_execution", is_error: true })); }
    note({ got: words(m.message.content), images: m.message.content.filter((p) => p.type === "image").map((p) => p.source.data) });
    if (/BUSY/.test(words(m.message.content))) return busy(() => say({ type: "system", subtype: "api_retry", attempt: 1, max_retries: 10, retry_delay_ms: 4000, error_status: 529, error: "overloaded" }), words(m.message.content), () => {}, () => {});
    return answer(words(m.message.content), (t) => say({ type: "stream_event", event: { type: "content_block_delta", delta: { type: "text_delta", text: t } } }), (bad) => {
      if (bad) say({ type: "assistant", error: bad === "auth" ? "authentication_failed" : "rate_limit", message: { content: [{ type: "text", text: "resets 7pm" }] } });
      say({ type: "result", subtype: "success", is_error: Boolean(bad), result: bad || "" });
    });
  }
  const reply = (result) => say({ jsonrpc: "2.0", id: m.id, result });
  if (kind === "codex") {
    if (m.method === "initialize") return reply({});
    if (m.method === "config/read") return reply({ config: { mcp_servers: { mail: {} } } });
    if (m.method === "thread/start") { threads += 1; asked = 0; note({ thread: m.params }); return reply({ thread: { id: "t1" } }); }
    const done = (status, error) => say({ method: "turn/completed", params: { threadId: "t1", turn: { id: "u1", status, error } } });
    if (m.method === "turn/interrupt") { reply({}); return cut(() => done("interrupted")); }
    if (m.method === "turn/start") {
      reply({ turn: { id: "u1" } });
      note({ got: words(m.params.input), images: m.params.input.filter((p) => p.type === "image").map((p) => p.url), effort: m.params.effort });
      asked += 1;
      if (process.env.PRETEND_FILLS) say({ method: "thread/tokenUsage/updated", params: { threadId: "t1", turnId: "u1", tokenUsage: { last: { totalTokens: asked * Number(process.env.PRETEND_FILLS) }, total: { totalTokens: 9e9 }, modelContextWindow: 1000 } } });
      if (/SHORTEN/.test(words(m.params.input))) for (const method of ["item/started", "item/completed"]) say({ method, params: { threadId: "t1", item: { type: "contextCompaction" } } });
      if (/MINUTE/.test(m.params.input.filter((p) => p.type === "text").at(-1).text)) return say({ method: "error", params: { threadId: "t1", turnId: "u1", willRetry: true, error: { message: "Reconnecting... 1/5", codexErrorInfo: { responseStreamDisconnected: { httpStatusCode: 429 } }, additionalDetails: "exceeded retry limit, last status: 429 Too Many Requests" } } });
      if (/BREAKS/.test(m.params.input.filter((p) => p.type === "text").at(-1).text)) return say({ method: "error", params: { threadId: "t1", turnId: "u1", willRetry: true, error: { message: "Reconnecting... 1/5" } } });
      if (/BUSY/.test(words(m.params.input)) || process.env.PRETEND_GREETING === "BUSY" && /first task comes next/.test(words(m.params.input))) return busy(() => say({ method: "error", params: { threadId: "t1", willRetry: true, error: { message: "Reconnecting... 1/5", codexErrorInfo: { responseStreamDisconnected: { httpStatusCode: 429 } } } } }), words(m.params.input), () => {}, () => {});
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
  const agent = { ...AGENTS[id], hello: extra.hello || false, lanes: extra.lanes || 1, env: { ...AGENTS[id].env, PRETEND: kind, PRETEND_LOG: log, ...extra.env } };
  const model = createAgentModel({ id, file, agent, model: extra.model, effort: extra.effort, ...extra.times });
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
    assert.equal(await all(model.stream({ conversation: 1, messages: first("one") })), "click 5,5\nanswer 1\n");
    const history = [...first("one"), { role: "assistant", content: "click 5,5" }, turn("two", "REVG")];
    assert.equal(await all(model.stream({ conversation: 1, messages: history })), "click 5,5\nanswer 2\n", "the same tool goes on");
    let got = notes().filter((note) => note.got != null);
    assert.equal(notes().filter((note) => note.start).length, 1);
    assert.match(got[0].got, /RULES A[\s\S]*one/);
    assert.equal(got[1].got.trim(), "two");
    assert.equal(got[1].images.length, 1);
    assert.match(got[1].images[0], /REVG$/);
    history[0] = { role: "system", content: "RULES B" };
    await all(model.stream({ conversation: 1, messages: history }));
    assert.match(notes().filter((note) => note.got != null)[2].got, /replace the earlier ones[\s\S]*RULES B/);
    const again = kind === "codex"; // it begins a new conversation without starting anew
    assert.equal(await all(model.stream({ conversation: 2, messages: first("new task") })), `click 5,5\nanswer ${again ? 4 : 1}\n`, "a new talk starts a new one");
    got = notes();
    assert.deepEqual([got.filter((note) => note.start).length, got.filter((note) => note.thread).length], again ? [1, 2] : [2, 0]);
    assert.notEqual(got[0].cwd, os.homedir());
    model.dispose();
  });

  test(`${AGENTS[id].name}: an answer nobody needs any more is cut off, and the next one is clean`, async () => {
    const { model, notes } = pretend(kind, id);
    const abort = new AbortController();
    let pieces = 0;
    for await (const piece of model.stream({ conversation: 1, messages: first("LONG"), signal: abort.signal })) { pieces += 1; assert.match(piece.text, /^move/); if (pieces === 3) abort.abort(); }
    assert.ok(pieces < 6);
    const history = [...first("LONG"), { role: "assistant", content: "move 1,5" }, turn("two")];
    assert.equal(await all(model.stream({ conversation: 1, messages: history })), "click 5,5\nanswer 1\n");
    for await (const piece of model.stream({ conversation: 1, messages: [...history.slice(0, -1), turn("LONG again")] })) { assert.ok(piece.text); break; }
    await new Promise((resolve) => setTimeout(resolve, 60));
    assert.equal(notes().filter((note) => note === "cut").length, 2, "also when the loop just stops reading");
    model.dispose();
  });

  test(`${AGENTS[id].name}: signed out, and stopping in the middle, are said plainly`, async () => {
    const { model, notes } = pretend(kind, id);
    await assert.rejects(all(model.stream({ conversation: 1, messages: first("SIGNED OUT") })), (error) => error.status === 401 && error.message.includes("isn't signed in"));
    await assert.rejects(all(model.stream({ conversation: 1, messages: first("DIE") })), (error) => !error.status, "worth trying again");
    const history = [...first("one"), { role: "assistant", content: "click 5,5" }, turn("three")];
    assert.match(await all(model.stream({ conversation: 1, messages: history })), /click/);
    assert.match(notes().filter((note) => note.got != null).at(-1).got, /RULES A[\s\S]*one[\s\S]*You wrote:\nclick 5,5[\s\S]*three/, "a new tool hears what happened");
    model.dispose();
  });
}

for (const [kind, id] of [["claude", "claude-code"], ["codex", "codex"]]) {
  test(`${AGENTS[id].name}: several questions are answered beside each other, and each tool is told once what it has missed`, async () => {
    const { model, notes } = pretend(kind, id, { lanes: 3 }), ask = (talk) => all(model.stream({ conversation: 1, messages: talk }));
    const got = () => notes().filter((note) => note.got != null).map((note) => note.got.trim());
    let over = 0;
    const long = ["LONG a", "LONG b"].map((words) => ask(first(words)).then(() => { over += 1; }));
    assert.equal(await ask(first("one")), "click 5,5\nanswer 1\n");
    assert.equal(over, 0, "it waited for nobody");
    assert.equal(notes().filter((note) => note.start).length, 3);
    for (const told of got()) assert.match(told, /^RULES A/);
    await Promise.all(long);
    // The one that knows most of the talk is asked first, and while it answers another one.
    const talk = [...first("one"), { role: "assistant", content: "click 5,5" }, turn("two LONG", "VFdP")], begun = got().length, second = ask(talk);
    while (got().length === begun) await new Promise((resolve) => setTimeout(resolve, 5));
    assert.equal(got().at(-1), "two LONG");
    const more = [...talk, { role: "assistant", content: "move 1,5" }, turn("three", "M1JE")];
    await ask(more);
    assert.match(got().at(-1), /^Your last answer here was not carried out[^\n]*\s+one\s+You wrote:\s+click 5,5\s+two LONG\s+You wrote:\s+move 1,5\s+three$/, "LONG has become no part of the talk");
    assert.deepEqual(notes().filter((note) => note.got != null).at(-1).images.map((one) => one.slice(-4)), ["VFdP", "M1JE"], "with the newest picture it has not seen");
    await ask([...more, { role: "assistant", content: "look" }, turn("four")]);
    assert.equal(got().at(-1), "four", "nothing twice");
    await second;
    model.dispose();
  });
}

test("an answer that nobody needs before it has begun ends by itself while there are others, one that is being written is cut off", async () => {
  const { model, notes } = pretend("claude", "claude-code", { lanes: 2 }), cuts = () => notes().filter((note) => note === "cut").length, pause = (ms) => new Promise((resolve) => setTimeout(resolve, ms));
  await model.warm();
  const abort = new AbortController(), late = all(model.stream({ conversation: 1, messages: first("LATE"), signal: abort.signal }));
  while (!notes().some((note) => note.got)) await pause(5);
  abort.abort();
  assert.equal(await late, "");
  await pause(500);
  assert.equal(cuts(), 0, "its next answer would come later");
  for await (const piece of model.stream({ conversation: 1, messages: first("LONG") })) { assert.ok(piece.text); break; }
  await pause(60);
  assert.equal(cuts(), 1);
  model.dispose();
});

test("a tool that wrote on after nobody waited any more is told that it was not carried out", async () => {
  const { model, notes } = pretend("claude", "claude-code", { lanes: 2 }), got = () => notes().filter((note) => note.got != null), pause = (ms) => new Promise((resolve) => setTimeout(resolve, ms));
  await model.warm();
  const abort = new AbortController(), late = all(model.stream({ conversation: 1, messages: first("LATE"), signal: abort.signal }));
  while (!got().length) await pause(5);
  abort.abort();
  await late;
  await pause(500);
  await Promise.all(["two", "three"].map((text) => all(model.stream({ conversation: 1, messages: first(text) }))));
  assert.equal(got().filter(({ got: told }) => /was not carried out/.test(told)).length, 1);
  model.dispose();
});

test("a cut answer holds up nobody while another tool is free", async () => {
  const { model, notes } = pretend("claude", "claude-code", { lanes: 2, times: { endMs: 3000 } }), abort = new AbortController();
  await model.warm();
  const hangs = all(model.stream({ conversation: 1, messages: first("HANG"), signal: abort.signal })); // it does not even end when it is told to
  while (!notes().some((note) => note.got)) await new Promise((resolve) => setTimeout(resolve, 5));
  abort.abort();
  await hangs;
  const begun = Date.now();
  assert.equal(await all(model.stream({ conversation: 1, messages: first("one") })), "click 5,5\nanswer 1\n");
  assert.ok(Date.now() - begun < 1500, `${Date.now() - begun} ms`);
  model.dispose();
});

const after = (ms) => { const abort = new AbortController(); setTimeout(() => abort.abort(), ms); return abort.signal; };
for (const [kind, id] of [["claude", "claude-code"], ["codex", "codex"], ["acp", "grok"]]) {
  test(`${AGENTS[id].name}: one that falls silent and does not even end its answer is replaced, and the next question is answered`, async () => {
    const { model, notes } = pretend(kind, id, { times: { endMs: 100 } });
    assert.equal(await all(model.stream({ conversation: 1, messages: first("HANG"), signal: after(300) })), "");
    const history = [...first("one"), { role: "assistant", content: "click 5,5" }, turn("two")], begun = Date.now();
    assert.equal(await all(model.stream({ conversation: 1, messages: history, signal: after(8000) })), "click 5,5\nanswer 1\n");
    assert.ok(Date.now() - begun < 6000, `${Date.now() - begun} ms`);
    assert.equal(notes().filter((note) => note.start).length, 2, "a new one is opened");
    assert.match(notes().filter((note) => note.got != null).at(-1).got, /RULES A[\s\S]*one[\s\S]*two/, "and told what happened");
    model.dispose();
  });
}

for (const [kind, id, status] of [["claude", "claude-code", 529], ["codex", "codex", 429]]) test(`${AGENTS[id].name}: that it does not get through is told at once, and the same tool can be asked again`, async () => {
  const { model, notes } = pretend(kind, id), begun = Date.now();
  await assert.rejects(all(model.stream({ conversation: 1, messages: first("BUSY") })), (error) => error.status === status && error.message.startsWith(AGENTS[id].name));
  assert.equal(await all(model.stream({ conversation: 1, messages: [...first("one"), { role: "assistant", content: "look" }, turn("two")] })), "click 5,5\nanswer 1\n");
  assert.ok(Date.now() - begun < 3000, `${Date.now() - begun} ms`);
  assert.equal(notes().filter((note) => note.start).length, 1);
  model.dispose();
});

test("a tool that never starts holds nobody who has given up, and is given up itself after a while", async () => {
  const { model } = pretend("codex", "codex", { env: { PRETEND_DEAF: "1" }, times: { startMs: 600 } }), begun = Date.now();
  assert.equal(await all(model.stream({ conversation: 1, messages: first("one"), signal: after(50) })), "");
  assert.ok(Date.now() - begun < 500, `${Date.now() - begun} ms`);
  await assert.rejects(all(model.stream({ conversation: 1, messages: first("one") })), /did not start/);
  assert.ok(Date.now() - begun < 1500, "counted from its start, not from every question");
  model.dispose();
});

test("none of them may use tools of its own", async () => {
  const claude = pretend("claude", "claude-code");
  await all(claude.model.stream({ conversation: 1, messages: first("one") }));
  const { start, nested } = claude.notes()[0];
  assert.equal(start[start.indexOf("--tools") + 1], "");
  for (const flag of ["--strict-mcp-config", "--disable-slash-commands", "--no-session-persistence"]) assert.ok(start.includes(flag));
  assert.equal(nested, "");
  claude.model.dispose();

  const codex = pretend("codex", "codex");
  await assert.rejects(all(codex.model.stream({ conversation: 1, messages: first("USE A TOOL") })), /tool of its own/);
  const { thread } = codex.notes().find((note) => note.thread);
  assert.equal(thread.sandbox, "read-only");
  assert.equal(thread.approvalPolicy, "never");
  for (const name of ["shell_tool", "hooks", "memories", "browser_use", "computer_use", "image_generation"]) assert.equal(thread.config[`features.${name}`], false, name);
  assert.equal(thread.config["skills.include_instructions"], false);
  assert.equal(thread.config["mcp_servers.mail.enabled"], false);
  // Nor the skills of the user's Codex and its advice on plugins: Glide offers none of them.
  for (const key of ["features.plugins", "features.tool_suggest", "features.memories", "features.image_generation", "skills.include_instructions", "include_apps_instructions"]) assert.equal(thread.config[key], false, key);

  const grok = pretend("acp", "grok");
  await assert.rejects(all(grok.model.stream({ conversation: 1, messages: first("USE A TOOL") })), /tool of its own/);
  await new Promise((resolve) => setTimeout(resolve, 30));
  grok.model.dispose();
  const asked = pretend("acp", "grok");
  await all(asked.model.stream({ conversation: 1, messages: first("one") }));
  assert.deepEqual(asked.notes().find((note) => note.permission).permission, { outcome: "selected", optionId: "no" });
  asked.model.dispose();
});

test("limits, tools that cannot see, and the model and thinking somebody picked", async () => {
  for (const [kind, id] of [["claude", "claude-code"], ["codex", "codex"]]) {
    const { model } = pretend(kind, id);
    await assert.rejects(all(model.stream({ conversation: 1, messages: first("USED UP") })), (error) => error.status === 402 && /limit is reached/.test(error.message));
    model.dispose();
  }
  const blind = pretend("acp", "opencode", { env: { PRETEND_BLIND: "1" } });
  await assert.rejects(all(blind.model.stream({ conversation: 1, messages: first("one") })), /can't look at pictures/);

  const claude = pretend("claude", "claude-code", { model: "sonnet", effort: "high" });
  await all(claude.model.stream({ conversation: 1, messages: first("one") }));
  const { start } = claude.notes()[0];
  assert.equal(start[start.indexOf("--model") + 1], "sonnet");
  assert.equal(start[start.indexOf("--effort") + 1], "high");
  claude.model.dispose();
  const grok = pretend("acp", "grok", { model: "slow" });
  await all(grok.model.stream({ conversation: 1, messages: first("one") }));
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
  assert.equal(await all(model.stream({ conversation: 1, messages: first("one") })), "click 5,5\nanswer 2\n");
  assert.deepEqual(asked().length, 2);
  model.dispose();
});

test("the rules are told once, and again only when they have changed", async () => {
  const ask = (model, talk, rules = "RULES A") => all(model.stream({ conversation: 1, messages: [{ role: "system", content: rules }, ...talk] }));
  const talk = [turn("Picture 1"), { role: "assistant", content: "look" }, turn("Picture 2")];
  for (const [kind, id] of [["claude", "claude-code"], ["codex", "codex"], ["acp", "grok"]]) {
    const { model, notes } = pretend(kind, id);
    await ask(model, [turn("Picture 1")]); await ask(model, talk); await ask(model, talk); await ask(model, talk, "RULES B");
    const told = notes().filter((note) => note.got).map((note) => note.got.trim());
    assert.match(told[0], /^RULES A\s+Picture 1$/);
    assert.equal(told[1], "Picture 2");
    assert.equal(told[2], "Picture 2");
    assert.match(told[3], /replace the earlier ones[\s\S]*RULES B\s+Picture 2$/);
    model.dispose();
  }
});

test("a tool that is made ready has read the rules, and is asked in that same conversation", async () => {
  for (const [kind, id] of [["claude", "claude-code"], ["codex", "codex"]]) {
    const { model, notes } = pretend(kind, id, { hello: true });
    await model.warm({ system: "RULES A" });
    await model.warm({ system: "RULES A" });
    await all(model.stream({ conversation: 1, messages: first("Picture 1") }));
    const told = notes().filter((note) => note.got).map((note) => note.got.trim());
    assert.equal(notes().filter((note) => note.start).length, 1);
    assert.match(told[0], /^RULES A\s+The first task comes next/);
    assert.equal(told[1], "Picture 1", "the first task sends only its picture");
    model.dispose();
  }
});

test("a greeting that hangs or does not get through does not hold up the first question", async () => {
  for (const [how, greetMs] of [["HANGS", 1], ["HANGS", 150], ["BUSY", 60000]]) {
    const { model, notes } = pretend("codex", "codex", { hello: true, env: { PRETEND_GREETING: how }, times: { greetMs } });
    await model.warm();
    const begun = Date.now();
    assert.equal(await all(model.stream({ conversation: 1, messages: first("one") })), "click 5,5\nanswer 1\n", how);
    assert.ok(Date.now() - begun < 3500, `${how} ${Date.now() - begun} ms`);
    assert.equal(notes().filter((note) => note.start).length, 1);
    model.dispose();
  }
});

test("a question that is there already is not kept waiting by a greeting", async () => {
  const { model, notes } = pretend("codex", "codex", { hello: true });
  assert.equal(await all(model.stream({ conversation: 1, messages: first("one") })), "click 5,5\nanswer 1\n");
  assert.equal(await all(model.stream({ conversation: 2, messages: first("another") })), "click 5,5\nanswer 2\n", "a new conversation in the same program");
  assert.deepEqual([notes().filter((note) => note.start).length, notes().filter((note) => note.thread).length, notes().filter((note) => note.got).length], [1, 2, 2]);
  model.dispose();
});

test("a warm-up that fails is told by the first question", async () => {
  const { model } = pretend("codex", "codex", { hello: true, env: { PRETEND_DIE_FIRST: "1" } });
  await model.warm();
  model.dispose();
  assert.equal(await all(model.stream({ conversation: 1, messages: first("one") })), "click 5,5\nanswer 1\n", "a fresh one is opened");
  model.dispose();
});

test("a tool that shortens a long conversation by itself is let do it, and hears the rules again", async () => {
  const { model, notes } = pretend("codex", "codex"), talk = first("one");
  await all(model.stream({ conversation: 1, messages: talk }));
  talk.push({ role: "assistant", content: "click 5,5" }, turn("SHORTEN"));
  assert.equal(await all(model.stream({ conversation: 1, messages: talk })), "click 5,5\nanswer 2\n");
  talk.push({ role: "assistant", content: "click 5,5" }, turn("three"));
  await all(model.stream({ conversation: 1, messages: talk }));
  talk.push({ role: "assistant", content: "click 5,5" }, turn("four"));
  await all(model.stream({ conversation: 1, messages: talk }));
  const got = notes().filter((note) => note.got).map((note) => note.got);
  assert.match(got[2], /RULES A/); assert.match(got[2], /three/);
  assert.doesNotMatch(got[3], /RULES A/, "once is enough");
  model.dispose();
});

test("a conversation that is half full goes on in a fresh one that knows what happened so far", async () => {
  const { model, notes } = pretend("codex", "codex", { env: { PRETEND_FILLS: "260" } }), talk = first("one");
  await all(model.stream({ conversation: 1, messages: talk }));
  for (const word of ["two", "three"]) { talk.push({ role: "assistant", content: `after ${word}` }, turn(word)); await all(model.stream({ conversation: 1, messages: talk })); }
  const all_ = notes(), got = all_.filter((note) => note.got);
  assert.equal(all_.filter((note) => note.start).length, 1, "the same program");
  assert.equal(all_.filter((note) => note.thread).length, 2);
  assert.match(got[2].got, /RULES A[\s\S]*one[\s\S]*You wrote:\s+after two[\s\S]*two[\s\S]*You wrote:\s+after three[\s\S]*three/);
  assert.equal(got[2].images.length, 2, "only the newest picture and the one before it");
  model.dispose();
});

test("the limit for a minute is told as that, not as a broken connection", async (t) => {
  const { model } = pretend("codex", "codex"), talk = first("one"); t.after(() => model.dispose());
  await all(model.stream({ conversation: 1, messages: talk }));
  talk.push({ role: "assistant", content: "click 5,5" }, turn("MINUTE"));
  const error = await all(model.stream({ conversation: 1, messages: talk })).catch((one) => one);
  assert.equal(error.status, 429); assert.match(error.message, /too many requests in this minute/);
  talk.pop(); talk.push(turn("three"));
  assert.match(await all(model.stream({ conversation: 1, messages: talk })), /^click 5,5/);
});

test("a broken connection is not waited for: a fresh conversation has less to send than the old one", async () => {
  const { model, notes } = pretend("codex", "codex"), talk = first("one"), begun = Date.now();
  await all(model.stream({ conversation: 1, messages: talk }));
  talk.push({ role: "assistant", content: "click 5,5" }, turn("BREAKS"));
  const error = await all(model.stream({ conversation: 1, messages: talk })).catch((one) => one);
  assert.match(error.message, /connection broke/); assert.ok(!error.status || error.status >= 500, "worth another try");
  talk.pop(); talk.push(turn("three"));
  assert.match(await all(model.stream({ conversation: 1, messages: talk })), /^click 5,5/);
  assert.ok(Date.now() - begun < 3000);
  const seen = notes(), last = seen.filter((note) => note.got).at(-1);
  assert.deepEqual([seen.filter((note) => note.start).length, seen.filter((note) => note.thread).length, last.images.length], [1, 2, 2]);
  assert.match(last.got, /RULES A[\s\S]*You wrote:\s+click 5,5[\s\S]*three/);
  model.dispose();
});

test("after a task a warm, empty conversation waits in the same program", async () => {
  const { model, notes } = pretend("codex", "codex", { hello: true });
  await model.warm();
  await all(model.stream({ conversation: 1, messages: first("one") }));
  model.rest();
  await all(model.stream({ conversation: 1, messages: first("two") }));
  const got = notes().filter((note) => note.got).map((note) => note.got.slice(0, 14)), threads = notes().filter((note) => note.thread).length;
  assert.equal(threads, 2);
  assert.equal(got.length, 4, "a greeting before each task");
  assert.match(notes().filter((note) => note.got).at(-1).got, /^RULES A/, "the rules are told again");
  model.dispose();
});

test("the task's last word never runs into what follows it", async () => {
  const { createAgentModel } = require("../src/agents"), seen = [];
  const agent = { name: "Test", models: ["x"], connect: () => ({ ready: Promise.resolve(), ask: async (parts, tell) => { seen.push(parts); tell("done\n"); }, cut() {}, close() {} }) };
  const model = createAgentModel({ id: "claude-code", file: "/none", agent });
  for await (const piece of model.stream({ conversation: 1, messages: [{ role: "system", content: "Rules.\nTask: rename scan seven to passport" }, { role: "user", content: [{ type: "text", text: "Picture 1 (1280x827), taken now." }] }] })) void piece;
  const all = seen[0].map((part) => part.text || "").join("");
  assert.match(all, /to passport\n\nPicture 1/);
  model.dispose();
});
