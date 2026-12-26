"use strict";

// Glide as a tool for Claude, or any other app that speaks MCP over stdio.
//
// Here the model in the chat is the one that steers. The live loop asks for a
// reply as always; the "model" behind it hands the newest picture to the chat
// and waits for the commands that come back with the next tool call. So the
// card before risky clicks, the pauses when the user takes over and Esc
// twice all work as they do in the app, and no separate model key is needed.

const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const readline = require("node:readline");
const { LiveDesk } = require("./desk");
const { LiveControlSession } = require("./loop");
const { wordsJudge } = require("./safety");
const { version } = require("../package.json");

const PROTOCOL = "2025-06-18";
const IDLE_MS = 5 * 60 * 1000;   // the chat went quiet: let go of the screen
const LONG_MS = 24 * 3600 * 1000;
const ALLOW_CLICK_MS = 2000;     // a click this shortly before a call was the user allowing it

const TOOLS = [
  {
    name: "start",
    title: "Start using the Mac with Glide",
    description: "Begin a task on the user's real Mac screen with Glide: returns a picture of the screen and the commands you can use. The user sees Glide's pointer and their real mouse and keyboard are used, so start only when they asked for something to be done in their apps. Go on with act.",
    inputSchema: {
      type: "object",
      properties: { task: { type: "string", description: "What the user asked for, in their own words. Buttons such as Send or Delete need their OK on screen unless these words ask for it, so add nothing they did not say." } },
      required: ["task"],
    },
    annotations: { title: "Start Glide", readOnlyHint: false, destructiveHint: false, openWorldHint: true },
  },
  {
    name: "act",
    title: "Move, click and type with Glide",
    description: "Run Glide commands, one per line, and get the next picture. Write everything you are sure of in one call (click a field, type, press enter). End with look when you need to see a result first, and with done TEXT or fail TEXT when the task is over.",
    inputSchema: {
      type: "object",
      properties: {
        commands: { type: "string", description: "One command per line, e.g. \"click 412,233\\ntext Hello\\nkey enter\". Coordinates are pixels of the newest picture." },
        user_added: { type: "string", description: "Something the user added to the task in the chat since the last call, in their own words." },
      },
      required: ["commands"],
    },
    annotations: { title: "Use the Mac", readOnlyHint: false, destructiveHint: true, openWorldHint: true },
  },
  {
    name: "stop",
    title: "Stop Glide",
    description: "Stop what Glide is doing and let go of the mouse and keyboard.",
    inputSchema: { type: "object", properties: {} },
    annotations: { title: "Stop Glide", readOnlyHint: false, destructiveHint: false },
  },
];

const INSTRUCTIONS = "Glide lets you use the user's Mac: you see the screen, and your commands move the real mouse and type in their real apps. Use it when the user asks for Glide, or for something that has to be done in an app on their screen. One task at a time: start, then act until it is done.";
const RULES = "You are in a chat with the user. To ask them something, call stop and ask in the chat; do not write ask or say. When they add something in the chat, pass it on with user_added.";
const HOW = "How Glide works. \"Reply\" and \"write\" below mean the commands you pass to act; the next picture is what act returns.";

const ENDED = {
  done: "Finished",
  failed: "Not finished",
  user_pressed_escape: "The user pressed Esc twice, so Glide stopped. Do not start again unless they ask",
  user_took_over: "The user took over, so Glide stopped",
  stopped: "Stopped",
};

const text = (value) => ({ type: "text", text: value });
const problem = (value) => ({ content: [text(value)], isError: true });

function whereToAllow(name) {
  return `${name} is off for the app this chat runs in. The user has to turn it on in System Settings → Privacy & Security → ${name} (Claude, or the terminal app when Claude Code runs there), then quit that app and open it again.`;
}

// One chat at a time holds the mouse.
function createLock(file) {
  const holder = () => {
    try {
      const pid = Number(fs.readFileSync(file, "utf8"));
      if (!pid || pid === process.pid) return 0;
      process.kill(pid, 0);
      return pid;
    } catch { return 0; }
  };
  return {
    take() {
      if (holder()) return false;
      fs.mkdirSync(path.dirname(file), { recursive: true });
      fs.writeFileSync(file, String(process.pid));
      return true;
    },
    free() { try { if (Number(fs.readFileSync(file, "utf8")) === process.pid) fs.unlinkSync(file); } catch { /* not ours */ } },
  };
}

function createGlideTools({
  helperPath = path.join(__dirname, "..", "bin", "livedesk"),
  lockFile = path.join(process.env.GLIDE_HOME || path.join(os.homedir(), ".glide"), "chat.lock"),
  Desk = LiveDesk,
  Session = LiveControlSession,
  helperExists = () => fs.existsSync(helperPath),
  idleMs = IDLE_MS,
  options = {},
} = {}) {
  const lock = createLock(lockFile);
  let run = null;
  let busy = false;
  let marks = null; // holds what the last task drew on screen

  // The loop's model: every request waits for the chat's next commands.
  function createChatModel(state) {
    return {
      async *stream({ messages, signal }) {
        const reply = await new Promise((resolve) => {
          const request = { messages, resolve };
          const gone = () => { if (state.request === request) state.request = null; resolve(null); };
          if (signal?.aborted) { resolve(null); return; }
          signal?.addEventListener?.("abort", gone, { once: true });
          state.request = request;
          state.wake?.();
        });
        if (reply != null) yield { text: `${reply}\n` };
      },
    };
  }

  // The next picture is ready, or the run is over.
  async function settled(state) {
    while (!state.request && !state.result) await new Promise((resolve) => { state.wake = resolve; });
    state.wake = null;
  }

  function show(state, before = []) {
    if (state.result) return ending(state, before);
    state.shown = state.request;
    state.inputs = [];
    clearTimeout(state.idle);
    state.idle = setTimeout(() => { state.quiet = true; state.session.stop("stopped"); }, idleMs);
    state.idle.unref?.();
    const { messages } = state.request;
    const content = before.map(text);
    if (!state.explained) {
      state.explained = true;
      content.push(text(`${HOW}\n\n${messages[0].content}`));
    }
    for (const part of messages.at(-1).content) {
      const image = /^data:([^;]+);base64,(.*)$/s.exec(part.image_url?.url || "");
      if (image) content.push({ type: "image", data: image[2], mimeType: image[1] });
      else if (part.type === "text") content.push(text(part.text));
    }
    return { content };
  }

  function ending(state, before = []) {
    const { result, picture } = state;
    if (run === state) run = null;
    const how = state.quiet ? "Stopped: nothing came from the chat for a while" : ENDED[result.status] || result.status;
    const summary = result.summary && !["Stopped.", "The user pressed Escape twice."].includes(result.summary) ? `: ${result.summary}` : ".";
    const content = [...before, `${how}${summary}`, `${result.timing?.actions ?? 0} actions.`].map(text);
    if (picture) content.push(text(result.status === "done" ? "The screen at the end. Look whether it really is done before you tell the user; if not, call start again." : "The screen at the end:"), { type: "image", data: picture, mimeType: "image/jpeg" });
    return { content, ...(result.status === "error" ? { isError: true } : {}) };
  }

  async function end(state) {
    if (!state || state.result) return;
    state.session.stop("stopped");
    await state.finished;
  }

  async function start({ task }) {
    const wanted = String(task || "").trim();
    if (!wanted) return problem("Say what the task is.");
    if (!helperExists()) return problem("Glide is not built yet. Run ./build.sh in the glide folder first.");
    await end(run);
    run = null;
    if (!lock.take()) return problem("Another chat is using Glide right now. Finish or stop it there first.");
    const capture = { fps: 12, maxEdge: 1280, quality: 0.6, textDelayUs: 250, displays: "all", agentCursor: true };
    marks?.stop();
    marks = null;
    const desk = new Desk({ helperPath, privateApps: require("./host").keptPrivate() });
    const refuse = (message) => { desk.stop(); lock.free(); return problem(message); };
    try { await desk.start(capture); } catch (error) {
      return refuse(error.code === "screen_recording" || /Screen Recording/.test(error.message) ? whereToAllow("Screen Recording") : `Glide could not start: ${error.message}`);
    }
    if (desk.accessibility === false) return refuse(whereToAllow("Accessibility"));

    const state = { desk, request: null, shown: null, result: null, picture: "", inputs: [], explained: false, wake: null, idle: null };
    state.session = new Session({
      desk,
      model: createChatModel(state),
      // Nobody but the user can say yes to a risky click their words did not ask for.
      judge: wordsJudge,
      options: { maxSeconds: 3600, maxReplies: 400, replyTimeoutMs: LONG_MS, stallMs: LONG_MS, askMs: 0, approveMs: 30000, extraRules: RULES, capture, ...options },
    });
    desk.on("user", (event) => { if (!event?.own) state.inputs.push({ kind: event?.kind, at: Date.now() }); });
    state.finished = state.session.run({ task: wanted })
      .catch((error) => ({ status: "error", summary: String(error?.message || error) }))
      .then(async (result) => {
        clearTimeout(state.idle);
        if (result.finalFrame) state.picture = await fs.promises.readFile(result.finalFrame, "base64").catch(() => "");
        state.result = result;
        // What it pointed out stays up long enough to read.
        if (result.status === "done" && result.marksStayMs > 0) { marks = desk; desk.linger(result.marksStayMs); } else desk.stop();
        lock.free();
        state.wake?.();
      });
    run = state;
    await settled(state);
    return show(state);
  }

  async function act({ commands, user_added: added }) {
    const state = run;
    if (!state) return problem("Nothing is running. Call start first.");
    if (state.result) return ending(state);
    const lines = String(commands || "").trim();
    if (!lines) return problem("Write at least one command.");
    clearTimeout(state.idle);
    const { shown, session } = state;
    // Pressing Allow in the chat is a click too. It does not make the plan old.
    const clicks = state.inputs.filter((input) => input.kind !== "mouse");
    const onlyAllowed = clicks.length === 1 && clicks[0].kind === "click" && Date.now() - clicks[0].at < ALLOW_CLICK_MS;
    await settled(state);
    if (state.result) return ending(state);
    if (String(added || "").trim()) session.said.push(String(added).trim().slice(0, 2000));
    if (state.request !== shown && !onlyAllowed) {
      return show(state, ["These commands were NOT run: the user used the Mac after your last picture. Plan again from this one."]);
    }
    // The user only brushed the mouse while the chat was thinking, and let go of it.
    if (session.taken && !session.taken.has("keyboard") && Date.now() - (state.inputs.at(-1)?.at || 0) > 400) session.taken.clear();
    const { request } = state;
    state.request = null;
    request.resolve(lines);
    await settled(state);
    return show(state);
  }

  async function stop() {
    const state = run;
    if (!state) return { content: [text("Glide was not running.")] };
    await end(state);
    return ending(state);
  }

  async function call(name, args = {}) {
    if (name === "stop") return stop();
    if (name !== "start" && name !== "act") return problem(`There is no tool called ${name}.`);
    if (busy) return problem("Glide is still working on the last call.");
    busy = true;
    try { return await (name === "start" ? start(args) : act(args)); } finally { busy = false; }
  }

  return { call, stop: async () => { await end(run); marks?.stop(); }, running: () => Boolean(run && !run.result) };
}

// JSON-RPC, one message per line. Returns what closes it.
function serve({ input = process.stdin, output = process.stdout, tools = createGlideTools() } = {}) {
  const open = new Set();
  const send = (message) => output.write(`${JSON.stringify({ jsonrpc: "2.0", ...message })}\n`);
  const lines = readline.createInterface({ input, crlfDelay: Infinity });
  lines.on("line", async (line) => {
    let message;
    try { message = JSON.parse(line); } catch { return; }
    const { id, method, params = {} } = message;
    // The user pressed stop in the chat.
    if (method === "notifications/cancelled") { if (open.has(params.requestId)) await tools.stop(); return; }
    if (id == null) return;
    if (method === "initialize") {
      send({ id, result: { protocolVersion: params.protocolVersion || PROTOCOL, capabilities: { tools: {} }, serverInfo: { name: "glide", title: "Glide", version }, instructions: INSTRUCTIONS } });
    } else if (method === "ping") send({ id, result: {} });
    else if (method === "tools/list") send({ id, result: { tools: TOOLS } });
    else if (method === "tools/call") {
      open.add(id);
      const result = await tools.call(params.name, params.arguments || {}).catch((error) => problem(`Glide had a problem: ${error.message}`));
      if (open.delete(id)) send({ id, result });
    } else send({ id, error: { code: -32601, message: `Unknown method ${method}` } });
  });
  // The chat closed: let go of everything that is held down, then leave.
  const closed = new Promise((resolve) => { lines.on("close", () => tools.stop().then(resolve, resolve)); });
  return { closed, close: () => lines.close() };
}

async function main() {
  const { closed, close } = serve();
  for (const signal of ["SIGINT", "SIGTERM"]) process.on(signal, close);
  await closed;
  setTimeout(() => process.exit(0), 200);
}

module.exports = { createGlideTools, createLock, serve, main, TOOLS };

if (require.main === module) void main();
