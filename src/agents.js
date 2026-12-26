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
// The tool stays open from task to task, so each answer starts quickly and only
// the newest picture has to be sent.

const { spawn, execFileSync } = require("node:child_process");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const readline = require("node:readline");
const { version } = require("../package.json");
const { FULL, tokensOf } = require("./talk");

const ROLE = "You operate a Mac for the person who uses it. The first message holds the rules and the task. For a plain text question answer directly. For computer control use only the commands the first message describes, one per line. Use no tools of your own.";
const START_MS = 20000; // from its start until it takes a question
const GREET_MS = 4000;  // a question waits so long at most for the greeting before it
const END_MS = 4000;    // a cut-off answer has this long to end
const LINGER_MS = 1000; // and one that nobody reads any more this long to end by itself
const HALF_FULL = 0.5;
const SAYS_NOTHING = /^(?:\s*(?:look|ignore|rest)\s*)*$/i; // an answer without anything to do

// models: the first one is used unless the user picks another. lanes: so many answers are written at once,
// each by a program of its own. Three took no longer than one (opus: 0.84 to 1.05 s to the first line); they hold
// about 165 MB each, Codex 115. The others have not been measured. cuts: an answer can be cut off while it is written and
// the next one is as quick as ever. Before its first word that cost 0.6 s of the next one, in Codex any cut 1.1 s.
const AGENTS = {
  "claude-code": { name: "Claude Code", bins: ["claude"], models: ["haiku", "sonnet", "opus"], lanes: 3, cuts: true, signIn: "Open Terminal, type claude and sign in there.", connect: claudeCode },
  codex: {
    lanes: 3,
    hello: true, // it starts for two seconds, and its first answer in a conversation is slower than the next ones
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
const stuck = (agent, status) => problem(`${agent.name} does not get through${status ? ` (${status}${status === 429 ? ", too many questions at once" : ""})` : ""}.`, status ? { status } : {});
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
  let next = 0, gone = null;
  const link = program(file, args, {
    ...options,
    onClose(error) { gone = error; for (const { reject } of open.values()) reject(error); open.clear(); onClose(error); },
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
    ask(method, params) { next += 1; const id = next; return new Promise((resolve, reject) => { if (gone) { reject(gone); return; } open.set(id, { resolve, reject }); link.post({ jsonrpc: "2.0", id, method, params }); }); },
    tell(method, params) { link.post({ jsonrpc: "2.0", method, ...(params ? { params } : {}) }); },
  };
}

// Each connector returns { ready, ask(parts, onText, onTrouble) -> Promise, cut(), close() }.
// ask resolves when the answer is over, cut or not. onTrouble: its service did not answer, and
// the tool now waits by itself before it tries once more, for half a minute at times.

function claudeCode(agent, file, { model, effort, onClose }) {
  let turn = null;
  let count = 0;
  let trouble = null, gone = null;
  const link = program(file, [
    "-p", "--input-format", "stream-json", "--output-format", "stream-json", "--verbose", "--include-partial-messages",
    "--model", model, "--effort", effort, "--system-prompt", ROLE,
    "--tools", "", "--strict-mcp-config", "--setting-sources", "", "--disable-slash-commands", "--no-session-persistence",
  ], {
    env: agent.env,
    onClose(error) { gone = error; turn?.reject(error); turn = null; onClose(error); },
    onMessage(message) {
      if (message.type === "stream_event" && message.event?.type === "content_block_delta" && message.event.delta?.type === "text_delta") turn?.onText(message.event.delta.text);
      else if (message.type === "system" && message.subtype === "api_retry") turn?.onTrouble(stuck(agent, message.error_status));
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
    ask(parts, onText, onTrouble = () => {}) {
      const content = parts.map((part) => (part.text != null ? { type: "text", text: part.text } : { type: "image", source: { type: "base64", media_type: part.mime, data: part.data } }));
      return new Promise((resolve, reject) => { if (gone) { reject(gone); return; } turn = { resolve, reject, onText, onTrouble, wasCut: false }; link.post({ type: "user", message: { role: "user", content } }); });
    },
    cut() { if (!turn) return; turn.wasCut = true; count += 1; link.post({ type: "control_request", request_id: `cut${count}`, request: { subtype: "interrupt" } }); },
    close: link.close,
  };
}

// The account's limit for one minute, which all programs on it share. Codex calls that "Reconnecting" too.
const tooMany = (error) => /"httpStatusCode":429\b|"rateLimitExceeded"|\b429 Too Many/i.test(JSON.stringify(error || ""));

// An older or newer Codex passes over the names it does not know.
const CODEX_OFF = ["shell_tool", "unified_exec", "apps", "plugins", "hooks", "memories", "multi_agent", "goals", "image_generation", "view_image", "browser_use", "in_app_browser", "computer_use", "sleep_tool", "tool_suggest", "model_catalog_in_context", "workspace_dependencies", "skill_mcp_dependency_install"];
function codex(agent, file, { model, effort, onClose }) {
  let turn = null;
  let threadId = "", begin = null, short = false, full = 0;
  const over = (error) => { const ended = turn; turn = null; if (error) ended?.reject(error); else ended?.resolve(); };
  const link = calls({
    env: agent.env,
    onClose(error) { over(error); onClose(error); },
    onRequest: () => ({ error: { code: -32000, message: "Glide does not allow this." } }),
    onNotice(method, params) {
      if (!turn || (params.threadId && params.threadId !== threadId)) return;
      if (method === "item/agentMessage/delta") turn.onText(params.delta);
      // Its connection broke. It would send the whole conversation again, with every picture:
      // ten to thirty seconds. A fresh one has the rules, a few words and the newest picture to send.
      else if (method === "error" && params.willRetry) { const mine = turn; full = 1; mine.wasCut = true; if (mine.id) stop(mine); over(tooMany(params.error) ? problem(`${agent.name}: too many requests in this minute`, { status: 429 }) : problem(`${agent.name}: the connection broke`)); }
      // A long conversation is shortened by the tool itself. The rules stood at its beginning.
      else if (method === "thread/tokenUsage/updated") full = (params.tokenUsage?.last?.totalTokens || 0) / (params.tokenUsage?.modelContextWindow || Infinity);
      else if (/^item\//.test(method) && params.item?.type === "contextCompaction") short = true;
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
    // The user's own connected services, hooks and what it remembers of their projects stay out of this,
    // and so do its tools and what it is told about them: that was more than half of every question.
    const servers = Object.keys((await link.ask("config/read", {}).catch(() => ({}))).config?.mcp_servers || {});
    begin = () => link.ask("thread/start", {
      model, ephemeral: true, sandbox: "read-only", approvalPolicy: "never", cwd: link.folder, baseInstructions: ROLE,
      config: { web_search: "disabled", "skills.include_instructions": false, include_permissions_instructions: false, include_apps_instructions: false, include_collaboration_mode_instructions: false, include_environment_context: false, ...Object.fromEntries(CODEX_OFF.map((name) => [`features.${name}`, false])), ...Object.fromEntries(servers.map((name) => [`mcp_servers.${name}.enabled`, false])) },
    }).then(({ thread }) => { threadId = thread.id; short = false; full = 0; });
    await begin();
  })();
  return {
    ready,
    full: () => full,
    shortened() { const was = short; short = false; return was; },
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

const saidIn = ({ content }) => toParts(content).map((part) => part.text || "").join("\n");
const pause = (ms) => new Promise((resolve) => { setTimeout(resolve, ms); });

// The same face as createModel in model.js: stream() yields { text } pieces. A tool that does not get
// through ends the answer at once: it would write it from its beginning later, and commands would run twice.
//
// An answer takes about a second, whatever was asked. So up to `lanes` of them are written at once, each
// in a conversation of its own. A question goes to a free one that has missed the least of the talk, and
// is told what it has missed. conversation: anything that stays the same while the talk goes on. Without it
// every question begins a talk of its own.
function createAgentModel({ id, model = "", effort = "low", file = findAgent(id), agent = AGENTS[id], startMs = START_MS, greetMs = GREET_MS, endMs = END_MS } = {}) {
  if (!file) throw new Error(`${agent.name} isn't on this Mac.`);
  const chosen = model || agent.models[0], lanes = agent.lanes || 1;
  // The open tools: { link, asked, conversation, heard, weight, system, last, ready, greeting, since, up, ending, gone }.
  // system: the rules it has; last: its last question, and what it has answered so far.
  let open = [];

  // greets: nobody waits yet, so a first answer is had now; the ones after it are quicker.
  // system: the rules, which it reads then too.
  function add(greets, system) {
    const mine = { link: null, gone: null, asked: false };
    open.push(mine);
    mine.link = agent.connect(agent, file, { model: chosen, effort: effort || "low", onClose: (error) => { mine.gone = error; open = open.filter((one) => one !== mine); } });
    start(mine, mine.link.ready, greets, system);
    return mine;
  }
  function shut(mine) { open = open.filter((one) => one !== mine); mine.link.close(); }

  // A new conversation. Greeted, its first word came after 1.35 s, not greeted after 1.7 (gpt-6.2-sol, medians of four).
  function start(mine, ready, greets, system = "") {
    mine.greeting = Boolean(greets && agent.hello);
    Object.assign(mine, { used: false, conversation: null, heard: new Set(), weight: 0, system: "", last: null, ending: null, since: Date.now(), up: false });
    const leave = () => mine.link.cut(); // it does not get through: the question tries for itself
    mine.ready = ready.then(() => (mine.greeting && !mine.gone ? mine.link.ask([{ text: `${system}\n\nThe first task comes next. Write only: look`.trim() }], () => { mine.system = system; }, leave).catch((error) => { if (!mine.link.full?.()) throw error; }) : null)).then(() => { mine.up = true; mine.greeting = false; });
    mine.ready.catch(() => {}); // told by the first question
  }
  // An empty conversation in its place: in the same program where it can do that, once its last answer has ended.
  function renew(mine, greets, system) {
    if (mine.link.renew) start(mine, Promise.resolve(mine.ending).then(() => (mine.gone ? null : mine.link.renew())), greets, system);
    else { shut(mine); add(greets, system); }
  }

  // The conversation is over: the next task finds fresh ones that are warm already.
  function rest(system) { for (const mine of open.filter(({ used, asked }) => used && !asked)) renew(mine, true, system); }

  function dispose() { for (const mine of open) shut(mine); }

  // The fuller a conversation, the slower each answer, and at the end the tool shortens
  // it in its own way. A fresh one is told the rules and what happened so far.
  const isOver = (mine, conversation) => mine.used && (conversation == null || mine.conversation !== conversation || mine.link.full?.() >= HALF_FULL || mine.weight > FULL);
  const missedBy = (mine, talk) => talk.slice(0, -1).filter((message) => message.role === "user" && !mine.heard.has(saidIn(message)));

  // A tool that takes this question now: it has started, and its last answer has ended. One that
  // was closed because its answer did not end is replaced. Null: nobody waits any more.
  async function free(talk, conversation, signal) {
    for (; !signal?.aborted; await pause(10)) {
      for (const one of open.filter(({ asked }) => !asked)) {
        if (!one.up && Date.now() > one.since + startMs) shut(one); // it hangs since before anybody asked
        else if (isOver(one, conversation)) renew(one, false);
      }
      const idle = open.filter(({ asked, ending }) => !asked && !ending), now = idle.filter(({ up }) => up);
      const mine = (now.length ? now : idle).sort((a, b) => missedBy(a, talk).length - missedBy(b, talk).length)[0] || (open.length < lanes ? add(false) : null);
      if (!mine) continue;
      mine.asked = true;
      let timer, stop;
      const hurry = mine.greeting && setTimeout(() => { mine.greeting = false; mine.link.cut(); }, greetMs); // the greeting itself hangs, or has not even begun
      try {
        await Promise.race([
          mine.ready,
          new Promise((_, reject) => { timer = setTimeout(() => reject(problem(`${agent.name} did not start.`)), Math.max(0, mine.since + startMs - Date.now())); }),
          new Promise((resolve) => { stop = resolve; signal?.addEventListener?.("abort", stop, { once: true }); if (signal?.aborted) resolve(); }),
        ]);
      } catch (error) {
        shut(mine);
        throw error;
      } finally { clearTimeout(timer); clearTimeout(hurry); signal?.removeEventListener?.("abort", stop); }
      if (!signal?.aborted && !mine.gone) return mine;
      mine.asked = false;
    }
    return null;
  }

  async function* stream({ messages, conversation = null, signal } = {}) {
    const system = messages.filter((message) => message.role === "system").map((message) => message.content).join("\n\n");
    const talk = messages.filter((message) => message.role !== "system"), last = talk.at(-1);
    const mine = await free(talk, conversation, signal);
    if (!mine) return;
    const parts = [];
    if (mine.link.shortened?.()) mine.system = "";
    if (system !== mine.system) parts.push({ text: `${mine.system ? "The rules have changed. These replace the earlier ones:\n\n" : ""}${system}` });
    if (mine.last && !SAYS_NOTHING.test(mine.last.answer()) && !talk.some((message) => saidIn(message) === mine.last.question)) parts.push({ text: "Your last answer here was not carried out: another one of yours came first, or things had changed. Go by what follows." });
    // What was said while another one was asked, or before this one was opened. With the newest picture of it: who has
    // not seen what was chosen from thinks for three seconds, and then goes back to look.
    const missed = missedBy(mine, talk);
    for (const message of missed) {
      parts.push(...toParts(message.content).filter((part) => part.text || message === missed.at(-1)), { text: `You wrote:\n${talk[talk.indexOf(message) + 1].content}` });
      mine.heard.add(saidIn(message));
    }
    parts.push(...toParts(last.content));
    mine.heard.add(saidIn(last));
    // The tool sets the pieces end to end: "rename it to passport" and "Picture 1" became "passportPicture 1".
    for (const part of parts) if (part.text) part.text = `${part.text.trimEnd()}\n\n`;
    Object.assign(mine, { used: true, conversation, system, weight: mine.weight + tokensOf(parts) });

    const pieces = [];
    let wrote = "";
    let wake = () => {};
    let over = false;
    let failure = null;
    const answer = mine.link.ask(parts, (text) => { wrote += text; pieces.push({ text }); wake(); }, (trouble) => { pieces.push({ trouble }); wake(); }).catch((error) => { failure = error; }).then(() => { over = true; wake(); });
    const onAbort = () => wake();
    signal?.addEventListener?.("abort", onAbort, { once: true });
    try {
      for (;;) {
        while (pieces.length) { if (signal?.aborted) return; const { text, trouble } = pieces.shift(); if (trouble) throw trouble; yield { text }; }
        if (signal?.aborted) return;
        if (over) { if (failure) throw failure; return; }
        await new Promise((resolve) => { wake = resolve; if (pieces.length || over || signal?.aborted) resolve(); });
      }
    } finally {
      signal?.removeEventListener?.("abort", onAbort);
      if (!over) {
        // Nobody reads the rest. Its next question waits until it has ended; meanwhile there are others.
        const wait = lanes > 1 && !(agent.cuts && wrote) ? LINGER_MS : 0, cut = setTimeout(mine.link.cut, wait);
        let late;
        mine.ending = Promise.race([answer, new Promise((resolve) => { late = setTimeout(() => { mine.link.close(); resolve(); }, wait + endMs); })]).finally(() => { clearTimeout(cut); clearTimeout(late); mine.ending = null; });
      }
      mine.last = { question: saidIn(last), answer: () => wrote }; // it may write on
      mine.asked = false;
    }
  }

  return {
    stream, dispose, rest, lanes, keeps: true, provider: id, model: chosen,
    replyTimeoutMs: 30000, // the first answer includes starting the tool
    apart: () => createAgentModel({ id, model, effort, file, agent: { ...agent, lanes: 1 } }), // a second conversation that this one knows nothing of
    async warm({ greets = true, system = "" } = {}) { while (open.length < lanes) add(greets, system); },
  };
}

module.exports = { AGENTS, findAgent, findAgents, createAgentModel };
