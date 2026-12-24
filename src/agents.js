"use strict";

// The AI tools somebody already has on their Mac (Claude Code, Codex, Grok
// Build, OpenCode) as the model that steers Glide. Glide starts the
// tool as it is installed and signed in, asks it questions and reads its
// answers. It never sees or stores a login.
//
// These are coding tools. Here they only answer: their own tools are switched
// off where that is possible, they work in an empty folder, every request to
// do something is refused, and one that starts anyway is shut down.
//
// The tool stays open during a task, so each answer starts quickly and only
// the newest picture has to be sent.

const { spawn, execFileSync } = require("node:child_process");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const readline = require("node:readline");
const { version } = require("../package.json");

const ROLE = "You operate a Mac for the person who uses it. The first message holds the rules and the task. For a plain text question answer directly. For computer control use only the commands the first message describes, one per line. Use no tools of your own.";
const START_MS = 20000;
const END_MS = 4000; // a cut-off answer has this long to end

// models: the first one is used unless the user picks another.
const AGENTS = {
  "claude-code": { name: "Claude Code", bins: ["claude"], models: ["haiku", "sonnet", "opus"], signIn: "Open Terminal, type claude and sign in there.", connect: claudeCode },
  codex: {
    hello: true, // its first answer in a conversation takes four seconds, the next ones one
    name: "Codex", bins: ["codex"], models: ["gpt-6.1-terra", "gpt-6.2-sol", "gpt-6.3-astra"], signIn: "Open Codex or ChatGPT and sign in there.", connect: codex,
    more: ["/Applications/ChatGPT.app/Contents/Resources/codex-cli/bin", "/Applications/Codex.app/Contents/Resources"],
    // The first Codex, written for Node, cannot be driven like this.
    fits: (file) => /^codex-cli /.test(execFileSync(file, ["--version"], { timeout: 4000, encoding: "utf8", stdio: ["ignore", "pipe", "ignore"] })),
  },
  grok: { name: "Grok Build", env: { XAI_API_KEY: undefined, GROK_API_KEY: undefined }, bins: ["grok"], models: ["default"], args: ["agent", "stdio"], more: [path.join(process.env.GROK_HOME || path.join(os.homedir(), ".grok"), "bin")], signIn: "Open Terminal, type grok login and sign in there.", connect: acp },
  // Cursor became Grok Build in November 2026. Its own command line tool still works.
  cursor: { name: "Cursor", bins: ["cursor-agent"], models: ["default"], args: ["acp"], signIn: "Open Terminal, type cursor-agent login and sign in there.", connect: acp },
  opencode: {
    name: "OpenCode", bins: ["opencode"], models: ["default"], args: ["acp"], more: [path.join(os.homedir(), ".opencode", "bin")], signIn: "Open Terminal, type opencode auth login and sign in there.", connect: acp,
    env: { OPENCODE_CONFIG_CONTENT: JSON.stringify({ permission: { "*": "deny" }, tools: { "*": false } }) },
  },
};

// An app opened from the Finder knows only the system's own folders.
function folders() {
  const home = os.homedir();
  const nvm = path.join(home, ".nvm", "versions", "node");
  let nodes = [];
  try { nodes = fs.readdirSync(nvm).reverse().map((name) => path.join(nvm, name, "bin")); } catch { /* no nvm */ }
  return [...new Set([
    ...String(process.env.PATH || "").split(":"), path.join(home, ".local", "bin"), path.join(home, ".claude", "local"), "/opt/homebrew/bin", "/usr/local/bin",
    path.dirname(process.execPath), path.join(home, ".bun", "bin"), path.join(home, ".npm-global", "bin"), path.join(home, ".volta", "bin"), ...nodes, "/usr/bin", "/bin",
  ].filter((folder) => path.isAbsolute(folder)))];
}

function findAgent(id, { where = folders() } = {}) {
  const agent = AGENTS[id];
  if (!agent) return "";
  for (const folder of [...where, ...(agent.more || [])]) {
    for (const bin of agent.bins) {
      const file = path.join(folder, bin);
      try {
        fs.accessSync(file, fs.constants.X_OK);
        if (fs.statSync(file).isFile() && (!agent.fits || agent.fits(file))) return file;
      } catch { /* not here, or not one that fits */ }
    }
  }
  return "";
}

const findAgents = (options) => Object.keys(AGENTS).filter((id) => findAgent(id, options)).map((id) => ({ id, name: AGENTS[id].name, models: AGENTS[id].models }));

const problem = (message, extra = {}) => Object.assign(new Error(message), extra);
const signedOut = (agent) => problem(`${agent.name} isn't signed in. ${agent.signIn}`, { status: 401 });
const usedUp = (agent, detail = "") => problem(`${agent.name} says its limit is reached for now.${detail ? ` ${detail}` : ""}`, { status: 402 });
const misbehaved = (agent, what) => problem(`${agent.name} tried to use a tool of its own (${what}), so Glide closed it.`, { status: 400 });

// A program that is spoken to one JSON object per line.
function program(file, args, { env = {}, onMessage, onClose }) {
  const folder = fs.mkdtempSync(path.join(os.tmpdir(), "glide-agent-"));
  const surroundings = { ...process.env, ...env, PATH: folders().join(":") };
  for (const [key, value] of Object.entries(env)) if (value === undefined) delete surroundings[key];
  for (const name of ["CLAUDECODE", "CLAUDE_CODE_ENTRYPOINT", "CLAUDE_CODE_SSE_PORT", "ELECTRON_RUN_AS_NODE"]) delete surroundings[name];
  const child = spawn(file, args, { cwd: folder, env: surroundings, stdio: ["pipe", "pipe", "ignore"] });
  let closed = false;
  const close = (error) => {
    if (closed) return;
    closed = true;
    fs.rm(folder, { recursive: true, force: true }, () => {});
    onClose(error);
  };
  child.stdin.on("error", () => {});
  child.once("error", (error) => close(error));
  child.once("close", (code) => close(problem(`it stopped by itself (${code})`)));
  readline.createInterface({ input: child.stdout }).on("line", (line) => {
    let message;
    try { message = JSON.parse(line); } catch { return; }
    if (!closed && message) onMessage(message);
  });
  return {
    folder,
    post(message) { if (!closed) child.stdin.write(`${JSON.stringify(message)}\n`); },
    close() {
      close(problem("closed"));
      try { child.stdin.end(); } catch { /* gone */ }
      child.kill("SIGTERM");
      setTimeout(() => { if (child.exitCode == null && child.signalCode == null) child.kill("SIGKILL"); }, 1500).unref();
    },
  };
}

// JSON-RPC on top of it. onRequest answers what the tool asks of Glide.
function calls({ onNotice, onRequest, onClose, ...options }, file, args) {
  const open = new Map();
  let next = 0;
  const link = program(file, args, {
    ...options,
    onClose(error) { for (const { reject } of open.values()) reject(error); open.clear(); onClose(error); },
    onMessage(message) {
      if (message.method && message.id != null) { link.post({ jsonrpc: "2.0", id: message.id, ...onRequest(message) }); return; }
      if (message.method) { onNotice(message.method, message.params || {}); return; }
      const entry = open.get(message.id);
      if (!entry) return;
      open.delete(message.id);
      if (message.error) entry.reject(problem(String(message.error.message || "error"), { rpc: message.error.code })); else entry.resolve(message.result || {});
    },
  });
  return {
    ...link,
    ask(method, params) { next += 1; const id = next; return new Promise((resolve, reject) => { open.set(id, { resolve, reject }); link.post({ jsonrpc: "2.0", id, method, params }); }); },
    tell(method, params) { link.post({ jsonrpc: "2.0", method, ...(params ? { params } : {}) }); },
  };
}

// Each connector returns { ready, ask(parts, onText) -> Promise, cut(), close() }.
// ask resolves when the answer is over, cut or not.

function claudeCode(agent, file, { model, effort, onClose }) {
  let turn = null;
  let count = 0;
  let trouble = null;
  const link = program(file, [
    "-p", "--input-format", "stream-json", "--output-format", "stream-json", "--verbose", "--include-partial-messages",
    "--model", model, "--effort", effort, "--system-prompt", ROLE,
    "--tools", "", "--strict-mcp-config", "--setting-sources", "", "--disable-slash-commands", "--no-session-persistence",
  ], {
    env: agent.env,
    onClose(error) { turn?.reject(error); turn = null; onClose(error); },
    onMessage(message) {
      if (message.type === "stream_event" && message.event?.type === "content_block_delta" && message.event.delta?.type === "text_delta") turn?.onText(message.event.delta.text);
      else if (message.type === "assistant" && message.error) {
        const said = (message.message?.content || []).map((part) => part.text || "").join(" ").trim();
        trouble = message.error === "authentication_failed" ? signedOut(agent) : ["rate_limit", "billing_error"].includes(message.error) ? usedUp(agent, said.slice(0, 160)) : problem(`${agent.name}: ${said.slice(0, 200) || message.error}`);
      } else if (message.type === "result" && turn) {
        const { resolve, reject, wasCut } = turn;
        turn = null;
        const failed = trouble || (message.is_error && !wasCut ? problem(`${agent.name}: ${String(message.result || message.subtype).slice(0, 200)}`) : null);
        trouble = null;
        if (failed && !wasCut) reject(failed); else resolve();
      }
    },
  });
  return {
    ready: Promise.resolve(),
    ask(parts, onText) {
      const content = parts.map((part) => (part.text != null ? { type: "text", text: part.text } : { type: "image", source: { type: "base64", media_type: part.mime, data: part.data } }));
      return new Promise((resolve, reject) => { turn = { resolve, reject, onText, wasCut: false }; link.post({ type: "user", message: { role: "user", content } }); });
    },
    cut() { if (!turn) return; turn.wasCut = true; count += 1; link.post({ type: "control_request", request_id: `cut${count}`, request: { subtype: "interrupt" } }); },
    close: link.close,
  };
}

function codex(agent, file, { model, effort, onClose }) {
  let turn = null;
  let threadId = "", begin = null;
  const over = (error) => { const ended = turn; turn = null; if (error) ended?.reject(error); else ended?.resolve(); };
  const link = calls({
    env: agent.env,
    onClose(error) { over(error); onClose(error); },
    onRequest: () => ({ error: { code: -32000, message: "Glide does not allow this." } }),
    onNotice(method, params) {
      if (!turn || (params.threadId && params.threadId !== threadId)) return;
      if (method === "item/agentMessage/delta") turn.onText(params.delta);
      else if (method === "item/started" && !["userMessage", "agentMessage", "reasoning"].includes(params.item?.type)) { over(misbehaved(agent, params.item?.type)); link.close(); }
      else if (method === "turn/completed") {
        const { status, error } = params.turn || {};
        const info = JSON.stringify(error?.codexErrorInfo || "");
        if (status !== "failed") over();
        else over(/unauthorized/i.test(info) ? signedOut(agent) : /usageLimit/i.test(info) ? usedUp(agent) : problem(`${agent.name}: ${String(error?.message || "no answer").slice(0, 200)}`));
      }
    },
  }, file, ["app-server"]);
  const ready = (async () => {
    await link.ask("initialize", { clientInfo: { name: "glide", title: "Glide", version } });
    link.tell("initialized");
    // The user's own connected services stay out of this.
    const servers = Object.keys((await link.ask("config/read", {}).catch(() => ({}))).config?.mcp_servers || {});
    begin = () => link.ask("thread/start", {
      model, ephemeral: true, sandbox: "read-only", approvalPolicy: "never", cwd: link.folder, baseInstructions: ROLE,
      config: { web_search: "disabled", "features.shell_tool": false, "features.apps": false, "features.plugins": false, ...Object.fromEntries(servers.map((name) => [`mcp_servers.${name}.enabled`, false])) },
    }).then(({ thread }) => { threadId = thread.id; });
    await begin();
  })();
  return {
    ready,
    renew: () => ready.then(() => begin()), // a conversation that knows nothing of the last one, in the same program
    ask(parts, onText) {
      const input = parts.map((part) => (part.text != null ? { type: "text", text: part.text } : { type: "image", url: `data:${part.mime};base64,${part.data}` }));
      return new Promise((resolve, reject) => {
        const mine = { resolve, reject, onText, id: "", wasCut: false };
        turn = mine;
        link.ask("turn/start", { threadId, input, effort }).then((result) => { mine.id = result.turn?.id || ""; if (mine.wasCut) stop(mine); }, (error) => { if (turn === mine) over(error); });
      });
    },
    cut() { if (turn && !turn.wasCut) { turn.wasCut = true; if (turn.id) stop(turn); } },
    close: link.close,
  };
  function stop({ id }) { link.ask("turn/interrupt", { threadId, turnId: id }).catch(() => {}); }
}

// The Agent Client Protocol, which Grok Build, Cursor's older tool and OpenCode share.
function acp(agent, file, { model, effort, onClose }) {
  let turn = null;
  let sessionId = "";
  const over = (error) => { const ended = turn; turn = null; if (error) ended?.reject(error); else ended?.resolve(); };
  const link = calls({
    env: agent.env,
    onClose(error) { over(error); onClose(error); },
    onRequest({ method, params = {} }) {
      if (method !== "session/request_permission") return { error: { code: -32601, message: "Glide does not offer this." } };
      const refuse = (params.options || []).find((option) => /^reject/.test(option.kind));
      return { result: { outcome: refuse && !turn?.wasCut ? { outcome: "selected", optionId: refuse.optionId } : { outcome: "cancelled" } } };
    },
    onNotice(method, { update } = {}) {
      if (method !== "session/update" || !turn || !update) return;
      if (update.sessionUpdate === "agent_message_chunk" && update.content?.type === "text") turn.onText(update.content.text);
      else if (update.sessionUpdate === "tool_call" && update.kind !== "think") { over(misbehaved(agent, update.title || update.kind)); link.close(); }
    },
  }, file, agent.args);
  const ready = (async () => {
    const hello = await link.ask("initialize", { protocolVersion: 1, clientCapabilities: { fs: { readTextFile: false, writeTextFile: false }, terminal: false }, clientInfo: { name: "glide", title: "Glide", version } });
    if (!hello.agentCapabilities?.promptCapabilities?.image) throw problem(`This version of ${agent.name} can't look at pictures, so it can't steer Glide. Update it, or pick another tool in Settings.`, { status: 400 });
    if ((hello.authMethods || []).some((method) => method.id === "cached_token")) await link.ask("authenticate", { methodId: "cached_token", _meta: { headless: true } }).catch(() => {});
    const session = await link.ask("session/new", { cwd: link.folder, mcpServers: [], _meta: { systemPromptOverride: ROLE } });
    sessionId = session.sessionId;
    const choose = async (category, wanted) => {
      const option = (session.configOptions || []).find((item) => item.category === category || item.id === category);
      const value = (option?.options || []).flatMap((item) => item.options || [item]).find((item) => item.value === wanted)?.value;
      if (value) await link.ask("session/set_config_option", { sessionId, configId: option.id, value });
      return Boolean(value);
    };
    if (model !== "default" && !(await choose("model", model))) await link.ask("session/set_model", { sessionId, modelId: model });
    await choose("thought_level", effort).catch(() => {});
  })().catch((error) => { throw error.rpc === -32000 ? signedOut(agent) : error; });
  return {
    ready,
    ask(parts, onText) {
      const prompt = parts.map((part) => (part.text != null ? { type: "text", text: part.text } : { type: "image", mimeType: part.mime, data: part.data }));
      return new Promise((resolve, reject) => {
        const mine = { resolve, reject, onText, wasCut: false };
        turn = mine;
        link.ask("session/prompt", { sessionId, prompt }).then(() => { if (turn === mine) over(); }, (error) => { if (turn === mine) over(error.rpc === -32000 ? signedOut(agent) : error); });
      });
    },
    cut() { if (turn && !turn.wasCut) { turn.wasCut = true; link.tell("session/cancel", { sessionId }); } },
    close: link.close,
  };
}

function toParts(content) {
  if (typeof content === "string") return [{ text: content }];
  return content.map((part) => {
    if (part.type === "text") return { text: part.text };
    const match = /^data:([^;]+);base64,(.*)$/s.exec(part.image_url?.url || "");
    return match ? { mime: match[1], data: match[2] } : null;
  }).filter(Boolean);
}

// The same face as createModel in model.js: stream() yields { text } pieces.
function createAgentModel({ id, model = "", effort = "low", file = findAgent(id), agent = AGENTS[id] } = {}) {
  if (!file) throw new Error(`${agent.name} isn't on this Mac.`);
  const chosen = model || agent.models[0];
  let line = null; // the open tool: { link, used, system, ending }

  function open() {
    const mine = { used: false, system: "", ending: null, link: null, gone: null };
    mine.link = agent.connect(agent, file, { model: chosen, effort: effort || "low", onClose: (error) => { mine.gone = error; if (line === mine) line = null; } });
    greet(mine, mine.link.ready);
    return mine;
  }

  // The slow first answer is had before there is a task.
  function greet(mine, ready) {
    mine.ready = agent.hello ? ready.then(() => mine.link.ask([{ text: "The first task comes next. Write only: look" }], () => {})) : ready;
    mine.ready.catch(() => {}); // told by the first question
  }

  // A task is over: the next one finds a fresh conversation that is warm already.
  function rest() {
    const mine = line;
    if (!agent.hello || !mine?.used || !mine.link.renew) return;
    mine.used = false;
    mine.system = "";
    greet(mine, Promise.resolve(mine.ending).then(() => mine.link.renew()));
    mine.ending = null;
  }

  function dispose() { const mine = line; line = null; mine?.link.close(); }

  async function* stream({ messages, signal } = {}) {
    const system = messages.filter((message) => message.role === "system").map((message) => message.content).join("\n\n");
    const talk = messages.filter((message) => message.role !== "system");
    // Every task begins with a tool that knows nothing of the last one.
    if (line?.used && talk.length === 1) dispose();
    if (!line) line = open();
    const mine = line;
    let timer;
    try {
      await Promise.race([
        Promise.all([mine.ready, mine.ending]),
        new Promise((_, reject) => { timer = setTimeout(() => reject(problem(`${agent.name} did not start.`)), START_MS); }),
      ]);
    } catch (error) {
      if (line === mine) dispose(); else mine.link.close();
      throw error;
    } finally { clearTimeout(timer); }
    if (signal?.aborted) return;
    const parts = [];
    if (system !== mine.system) parts.push({ text: `${mine.system ? "The rules and the task have changed. These replace the earlier ones:\n\n" : ""}${system}` });
    // Opened again in the middle of a task: tell it what happened so far.
    if (!mine.used) for (const message of talk.slice(0, -1)) parts.push(...toParts(message.content).filter((part) => part.text).map((part) => ({ text: message.role === "assistant" ? `You wrote:\n${part.text}` : part.text })));
    parts.push(...toParts(talk.at(-1).content));
    mine.used = true;
    mine.system = system;

    const pieces = [];
    let wake = () => {};
    let over = false;
    let failure = null;
    const answer = mine.link.ask(parts, (text) => { pieces.push(text); wake(); }).catch((error) => { failure = error; }).then(() => { over = true; wake(); });
    const onAbort = () => wake();
    signal?.addEventListener?.("abort", onAbort, { once: true });
    try {
      for (;;) {
        while (pieces.length) { if (signal?.aborted) return; yield { text: pieces.shift() }; }
        if (signal?.aborted) return;
        if (over) { if (failure) throw failure; return; }
        await new Promise((resolve) => { wake = resolve; if (pieces.length || over || signal?.aborted) resolve(); });
      }
    } finally {
      signal?.removeEventListener?.("abort", onAbort);
      if (!over) {
        // Nobody reads the rest. The next question waits until it has ended.
        mine.link.cut();
        let late;
        mine.ending = Promise.race([answer, new Promise((resolve) => { late = setTimeout(() => { mine.link.close(); resolve(); }, END_MS); })]).finally(() => clearTimeout(late));
      }
    }
  }

  return {
    stream, dispose, rest, provider: id, model: chosen, early: Boolean(agent.hello),
    checksWords: true,     // see safety.js: no second model call for risky clicks
    replyTimeoutMs: 30000, // the first answer includes starting the tool
    async warm() { if (line?.used) dispose(); if (!line) line = open(); },
  };
}

module.exports = { AGENTS, findAgent, findAgents, createAgentModel };
