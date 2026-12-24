"use strict";

const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const test = require("node:test");
const { Connections } = require("../src/connect");
const { parseLine } = require("../src/grammar");
const { LiveControlSession } = require("../src/loop");
const { EventEmitter } = require("node:events");

// Composio as its reference describes it.
function composio({ bad = false } = {}) {
  const asked = [], state = { accounts: [] };
  const answer = (status, body) => ({ ok: status < 300, status, json: async () => body });
  const fetchImpl = async (url, { method, headers, body }) => {
    const where = url.replace("https://c", ""), sent = body ? JSON.parse(body) : null;
    asked.push([method, where, sent]);
    if (bad || headers["x-api-key"] !== "ak_1") return answer(401, { error: { message: "no" } });
    if (where === "/tool_router/session") return answer(200, { session_id: "s1", mcp: { url: "x" } });
    if (where === "/tool_router/session/s1/link") { setTimeout(() => state.accounts.push({ id: "ca_1", status: "ACTIVE", toolkit: { slug: sent.toolkit } }), 5); return answer(200, { redirect_url: "https://connect.composio.dev/x" }); }
    if (where.startsWith("/connected_accounts?")) return answer(200, { items: state.accounts });
    if (method === "DELETE") { state.accounts = []; return answer(200, {}); }
    if (where === "/tool_router/session/s1/search") return answer(200, { results: [{ primary_tool_slugs: ["GMAIL_FETCH_EMAILS", "SLACK_FIND"], related_tool_slugs: ["GMAIL_SEND_EMAIL"] }], tool_schemas: { GMAIL_FETCH_EMAILS: { description: "Reads mail.", input_schema: { required: ["query"], properties: { max: { type: "integer" }, query: { type: "string", description: "What to look for. More." } } } } } });
    if (where.startsWith("/tools/execute/")) return answer(200, { data: { did: where.split("/").at(-1), got: sent.arguments }, successful: true, error: null });
    return answer(404, {});
  };
  return { asked, state, fetchImpl };
}
const make = (server) => new Connections({ file: path.join(fs.mkdtempSync(path.join(os.tmpdir(), "glide-test-")), "connections.json"), fetchImpl: server.fetchImpl, base: "https://c", wait: (ms) => new Promise((resolve) => setTimeout(resolve, Math.min(ms, 8))) });

test("connect, find a tool, use it, disconnect", async () => {
  const server = composio(), apps = make(server);
  assert.equal(apps.ready, false);
  apps.setKey(" ak_1 ");
  assert.equal(fs.statSync(apps.file).mode & 0o777, 0o600);
  let page;
  assert.equal(await apps.connect("gmail", async (url) => { page = url; }), true);
  assert.equal(page, "https://connect.composio.dev/x");
  assert.deepEqual(apps.names(), ["Gmail"]);
  const tools = await apps.find("read my unread mail");
  assert.equal(tools.length, 2, "only of connected apps");
  assert.match(tools[0], /^GMAIL_FETCH_EMAILS: Reads mail\.\n  query\* \(string, What to look for\); max \(integer\)$/);
  assert.deepEqual(await apps.call("GMAIL_FETCH_EMAILS", { query: "x" }), { did: "GMAIL_FETCH_EMAILS", got: { query: "x" } });
  assert.match(server.asked.at(-1)[2].user_id, /^glide-[0-9a-f-]{36}$/, "nothing personal in the id");
  await apps.disconnect("gmail");
  assert.deepEqual(apps.names(), []);
});

test("a wrong key says so in plain words", async () => {
  const apps = make(composio({ bad: true }));
  apps.setKey("nope");
  await assert.rejects(apps.refresh(), /did not accept the key/);
});

test("the page in front is recognised, and reading differs from sending", () => {
  assert.equal(Connections.seen("Inbox (3) - someone@example.com - Gmail Google Chrome").id, "gmail");
  assert.equal(Connections.seen("Untitled Notes"), null);
  for (const slug of ["GMAIL_SEND_EMAIL", "GITHUB_DELETE_REPO", "SLACK_POST_MESSAGE", "GOOGLEDRIVE_TRASH_FILE"]) assert.equal(Connections.asks(slug), true, slug);
  for (const slug of ["GMAIL_FETCH_EMAILS", "GOOGLECALENDAR_FIND_EVENT", "NOTION_SEARCH", "GMAIL_CREATE_EMAIL_DRAFT", "GMAIL_LIST_POSTMASTER"]) assert.equal(Connections.asks(slug), false, slug);
});

test("grammar: apps and use", () => {
  assert.deepEqual(parseLine("apps find unread mail"), { kind: "action", op: "apps", words: "find unread mail" });
  assert.deepEqual(parseLine('use gmail_fetch_emails {"query":"is:unread"}'), { kind: "action", op: "use", slug: "GMAIL_FETCH_EMAILS", inputs: { query: "is:unread" } });
  assert.match(parseLine("use GMAIL {oops}").error, /JSON/);
});

class Desk extends EventEmitter {
  constructor() { super(); this.n = 0; }
  start() { return Promise.resolve({ picture: { w: 100, h: 100 } }); }
  arm() {} cancel() {} stop() {} linger() {} erase() {} draw() {}
  latestFrame() { return this.f || null; }
  async waitForFrame() { this.n += 1; return (this.f = { seq: this.n, t: this.n, cursor: { x: 0, y: 0 }, change: 0.5 }); }
  async request() { return { ok: true, t: this.n }; }
  toPicture(p) { return p; }
}
test("a tool that sends asks first, and no means no", async () => {
  for (const said of ["Yes", "No thanks"]) {
    const calls = [], seen = [], connections = { names: () => ["Gmail"], find: async () => ["GMAIL_SEND_EMAIL: Sends."], call: async (slug, inputs) => { calls.push([slug, inputs]); return { id: 1 }; } };
    const replies = ["apps send a mail\n", 'use GMAIL_SEND_EMAIL {"to":"sam@example.com","body":"Hi"}\n', "done Finished.\n"];
    const model = { label: "x", async *stream({ messages }) { seen.push(messages); yield { text: replies[seen.length - 1] || "done Finished.\n" }; } };
    const session = new LiveControlSession({ desk: new Desk(), model, options: { connections, maxSeconds: 10 }, onEvent: (event) => { if (event.type === "question") { assert.match(event.text, /May I send email in gmail\?\nto: sam@example\.com\nbody: Hi/); setTimeout(() => session.steer(said), 5); } } });
    const result = await session.run({ task: "mail Sam hi" });
    assert.equal(result.status, "done");
    assert.equal(calls.length, said === "Yes" ? 1 : 0);
    assert.match(seen[0][0].content, /Gmail is connected directly/);
  }
});
