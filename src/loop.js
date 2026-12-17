"use strict";

// The live control loop. The model watches the newest screen picture and
// answers in command lines; each line is parsed and run the moment it is
// complete, while the model keeps writing. When a reply ends, the next
// picture (taken after the last command finished) goes back with feedback
// on what ran. No tool-call round trip per action and no screenshot request:
// the picture is already waiting.
//
// Dependencies are injected (desk, model, clock) so the loop runs in tests
// against a simulated screen.

const fs = require("node:fs");
const { parseLine, moveDurationMs, GRAMMAR_HELP } = require("./grammar");
const { LineStream } = require("./line-stream");

const DEFAULTS = Object.freeze({
  maxSeconds: 180,
  maxReplies: 80,
  maxIdleReplies: 3,      // replies in a row with no command end the run
  maxTokens: 700,
  settleMs: 120,          // a picture must be this much newer than the last action
  frameWaitMs: 700,       // no newer picture by then: the screen did not change
  resumeAfterMs: 1500,    // quiet time after the user's own input before resuming
  imagesKept: 2,          // pictures kept in the model's context
  exchangesKept: 8,       // command/feedback exchanges kept in context
  pointerPreset: "balanced",
  onUserInput: "pause",   // or "stop"
  modelRetries: 2,
  reviewRisky: true,      // pause on Send/Pay/Delete… buttons so the user can stop it
  reviewMs: 4000,         // review length when the task did not ask for that action
  reviewAskedMs: 1500,    // review length when it did
});

// Controls whose click is hard to undo. The click waits for a short review.
const RISKY_LABEL = /\b(send|pay|purchase|buy|order|checkout|check out|delete|remove|erase|publish|post|submit|transfer|install|uninstall|unsubscribe|withdraw|confirm|sign out|log out|discard|empty trash|reply all|tweet|share)\b/i;

function liveSystemPrompt({ task, picture, extraRules = "" }) {
  return [
    "You are operating this computer live for the user. You see the screen as a stream of pictures: every message from the harness holds the newest picture, taken a moment ago, and what happened to your last commands.",
    "Reply ONLY with commands, one per line, no prose. Each line runs the instant you finish writing it, while you are still writing the next one. Put the first action first. When you are sure what follows (click a field, type, press enter), write the whole sequence in one reply. When you need to see the result of an action (a page loads, a menu opens), stop writing or write look; the next picture arrives as soon as your commands finish.",
    "",
    "Commands:",
    GRAMMAR_HELP,
    "",
    "Rules:",
    `- Coordinates are pixels of the newest picture (${picture.w}x${picture.h}, origin top-left). Aim at the center of what you click.`,
    "- Earlier commands may already have worked. Check the new picture before repeating anything; never repeat an action blindly.",
    "- Prefer keyboard shortcuts and typing over searching with the pointer. Use text for words; use key only for single keys and chords.",
    "- Timed or moving things (games, videos, animations): keep replies short (one to four commands) so you react to fresh pictures; use hold KEY MS to move and the times given in each message to judge speed.",
    "- Before anything irreversible that the task did not explicitly ask for (sending a message, posting, paying, deleting, installing, changing security settings), stop with: fail confirm: <exactly what you would do>.",
    "- Never type passwords, payment card numbers or one-time codes. If one is needed, write fail and say what the user must enter.",
    "- If the user moves the mouse or types, you are paused; the next message says so. Continue from the new picture.",
    "- The moment the picture shows the goal reached, write done with one sentence about what you did; do not look again to make sure. If it cannot be done, write fail with the reason.",
    "- Write look only while something you started is still changing (loading, animating). Never send look twice in a row on a screen that did not change.",
    "- say is for something the user must know now; keep it to one short line.",
    "- To show the user something, use ink (label, arrow, circle, rect). Ink is drawn on their screen only; it never appears in your pictures.",
    "- Before a click that sends, pays, deletes or publishes, write confirm 3000 X,Y LABEL first so the user can stop it. Clicks on such buttons are also paused automatically.",
    "- Other displays, when there are any, appear as small thumbnails listed in the header; write peek N to see one large.",
    extraRules ? `- ${extraRules}` : "",
    "",
    `Task: ${task}`,
  ].filter((line) => line !== null).join("\n");
}

function median(values) {
  const sorted = values.filter((value) => Number.isFinite(value)).sort((a, b) => a - b);
  if (!sorted.length) return null;
  const middle = Math.floor(sorted.length / 2);
  return sorted.length % 2 ? sorted[middle] : (sorted[middle - 1] + sorted[middle]) / 2;
}

function seconds(ms) {
  return `${(ms / 1000).toFixed(2)} s`;
}

class LiveControlSession {
  constructor({ desk, model, options = {}, onEvent = () => {}, now = () => Date.now(), readImage = (file) => fs.promises.readFile(file) }) {
    this.desk = desk;
    this.model = model;
    this.options = { ...DEFAULTS, ...options };
    this.onEvent = onEvent;
    this.now = now;
    this.readImage = readImage;
    this.exchanges = [];
    this.notes = [];
    this.said = [];
    this.stats = { replies: 0, actions: 0, failures: 0, firstTokenMs: [], replyMs: [], actionMs: [], interruptions: 0, interruptionKinds: [] };
    this.lastActionT = 0;
    this.pointer = null;          // desktop points, last place we moved it
    this.turnAbort = null;
    this.stopped = null;          // reason once the session must end
    this.userInputAt = 0;
    this.pendingFeedback = [];
    this.repeat = { text: "", count: 0 };
    this.idleReplies = 0;         // replies in a row that ran no command
    this.steering = [];           // what the user said during the run
    this.task = "";
    this.lastFirstTokenMs = null;
  }

  #emit(event) {
    try { this.onEvent(event); } catch { /* UI is best effort */ }
  }

  stop(reason = "stopped") {
    if (!this.stopped) this.stopped = reason;
    this.turnAbort?.abort();
    this.desk.cancel();
  }

  // New words from the user while running: they win over the current reply.
  steer(text) {
    const said = String(text || "").trim();
    if (!said) return;
    this.steering.push(said);
    if (this.steering.length > 10) this.steering.shift();
    this.pendingFeedback.push(`The user just said: "${said}". It changes or adds to the task; follow it from the new picture.`);
    if (this.turnAbort && !this.turnAbort.signal.aborted) {
      this.turnInterrupted = true;
      this.turnAbort.abort();
      this.desk.cancel();
    }
    this.#emit({ type: "status", status: "steered", message: `Steered: ${said.slice(0, 80)}` });
  }

  // Now on the helper's monotonic clock (the clock frame and reply times use).
  #helperNow() {
    const frame = this.desk.latestFrame?.();
    if (frame?.t != null && frame.receivedAt) return frame.t + (Date.now() - frame.receivedAt) / 1000;
    return Date.now() / 1000;
  }

  #onUser = (event) => {
    this.userInputAt = this.now();
    this.stats.interruptions += 1;
    this.stats.interruptionKinds.push(`${event?.kind || "input"}@${((this.now() - (this.startedAt || this.now())) / 1000).toFixed(1)}s`);
    if (this.options.onUserInput === "stop") {
      this.stop("user_took_over");
      return;
    }
    if (this.turnAbort && !this.turnAbort.signal.aborted) {
      this.turnInterrupted = true;
      this.pendingFeedback.push(`The user used the ${event?.kind === "key" ? "keyboard" : event?.kind || "mouse"} while your commands were running; the rest of that reply was skipped and held keys were released. Look at the new picture before continuing.`);
      this.turnAbort.abort();
    }
    this.#emit({ type: "status", status: "paused", message: "Paused: you took over. Glide continues when you stop." });
  };

  #onEscape = () => this.stop("user_pressed_escape");

  async run({ task, signal = null } = {}) {
    const startedAt = this.now();
    this.startedAt = startedAt;
    this.task = String(task || "");
    const options = this.options;
    const onAbort = () => this.stop("stopped");
    signal?.addEventListener?.("abort", onAbort, { once: true });
    this.desk.on("user", this.#onUser);
    this.desk.on("escape2", this.#onEscape);
    let outcome = null;
    try {
      const started = await this.desk.start(options.capture || {});
      this.picture = started.picture;
      this.desk.arm(true);
      this.system = liveSystemPrompt({ task, picture: this.picture, extraRules: options.extraRules });
      this.#emit({ type: "status", status: "running", message: "Live control started." });
      await this.desk.waitForFrame({ after: 0, timeoutMs: 3000 });
      let modelFailures = 0;
      while (!this.stopped) {
        if (this.now() - startedAt > options.maxSeconds * 1000) { this.stopped = "timeout"; break; }
        if (this.stats.replies >= options.maxReplies) { this.stopped = "reply_limit"; break; }
        await this.#waitForQuiet();
        if (this.stopped) break;
        let turn;
        try {
          turn = await this.#turn(startedAt);
          modelFailures = 0;
        } catch (error) {
          if (this.stopped) break;
          modelFailures += 1;
          this.#emit({ type: "status", status: "retry", message: `Model error: ${String(error?.message || error).slice(0, 160)}` });
          if (modelFailures > options.modelRetries) {
            outcome = { status: "error", summary: String(error?.message || error).slice(0, 400) };
            break;
          }
          await new Promise((resolve) => setTimeout(resolve, 400 * modelFailures));
          continue;
        }
        if (turn.terminal) { outcome = turn.terminal; break; }
      }
    } catch (error) {
      outcome = { status: "error", summary: String(error?.message || error).slice(0, 400), code: error?.code };
    } finally {
      signal?.removeEventListener?.("abort", onAbort);
      this.desk.off("user", this.#onUser);
      this.desk.off("escape2", this.#onEscape);
      this.desk.arm(false);
      await this.desk.request({ op: "release" }, 2000).catch(() => {});
    }
    if (!outcome) {
      const messages = {
        timeout: `Stopped after the ${options.maxSeconds} s limit.`,
        reply_limit: `Stopped after ${options.maxReplies} replies.`,
        user_pressed_escape: "The user pressed Escape twice.",
        user_took_over: "The user took over the mouse or keyboard.",
        stopped: "Stopped.",
      };
      outcome = { status: this.stopped || "stopped", summary: messages[this.stopped] || "Stopped." };
    }
    const elapsedMs = this.now() - startedAt;
    const frame = this.desk.latestFrame();
    return {
      ...outcome,
      said: this.said,
      notes: this.notes,
      lastReplies: this.exchanges.slice(-4).map((exchange) => exchange.reply.slice(0, 300)),
      finalFrame: frame?.path || null,
      timing: {
        elapsedMs,
        replies: this.stats.replies,
        actions: this.stats.actions,
        failedCommands: this.stats.failures,
        interruptions: this.stats.interruptions,
        interruptionKinds: this.stats.interruptionKinds,
        medianFirstTokenMs: median(this.stats.firstTokenMs),
        medianReplyMs: median(this.stats.replyMs),
        medianActionMs: median(this.stats.actionMs),
        actionsPerSecond: elapsedMs > 0 ? Number((this.stats.actions / (elapsedMs / 1000)).toFixed(2)) : 0,
      },
    };
  }

  async #waitForQuiet() {
    while (!this.stopped && this.userInputAt && this.now() - this.userInputAt < this.options.resumeAfterMs) {
      await new Promise((resolve) => setTimeout(resolve, 100));
    }
  }

  async #messages(frame, startedAt) {
    const header = [];
    const age = frame?.receivedAt ? this.now() - frame.receivedAt : null;
    header.push(`Picture ${frame?.seq ?? "?"} (${this.picture.w}x${this.picture.h})${age != null ? `, taken ${seconds(age)} ago` : ""}; ${seconds(this.now() - startedAt)} into the task.`);
    if (frame?.cursor) {
      const at = this.desk.toPicture(frame.cursor);
      header.push(`Pointer at ${Math.round(at.x)},${Math.round(at.y)}.`);
    }
    if (frame?.t != null) {
      header.push(`Monotonic time ${this.#helperNow().toFixed(2)} s; this picture was captured at ${Number(frame.t).toFixed(2)} s${this.lastFirstTokenMs != null ? `; your last reply started ${seconds(this.lastFirstTokenMs)} after its picture was sent` : ""}.`);
    }
    const layout = Array.isArray(frame?.layout) ? frame.layout : Array.isArray(this.desk.layout) ? this.desk.layout : [];
    const thumbs = layout.filter((region) => region.kind === "thumb");
    if (thumbs.length) {
      header.push(`Other displays (thumbnails, may be stale): ${thumbs.map((region, index) => `${index + 1} at ${Math.round(region.rect.x)},${Math.round(region.rect.y)} ${Math.round(region.rect.w)}x${Math.round(region.rect.h)}`).join("; ")}. The large view is the display with the pointer; peek N shows another.`);
    }
    if (this.steering.length) header.push(`What the user said during the run, in order: ${this.steering.map((item) => `"${item.slice(0, 200)}"`).join(", ")}.`);
    if (this.lastTurnSummary) header.push(this.lastTurnSummary);
    for (const line of this.pendingFeedback.splice(0)) header.push(line);
    if (this.notes.length) header.push(`Your notes: ${this.notes.slice(-6).join(" | ")}`);
    const image = frame?.path ? await this.readImage(frame.path).catch(() => null) : null;
    const content = [{ type: "text", text: header.join("\n") }];
    if (image) content.push({ type: "image_url", image_url: { url: `data:image/jpeg;base64,${image.toString("base64")}`, detail: "high" } });
    const current = { role: "user", content };
    const kept = this.exchanges.slice(-this.options.exchangesKept);
    const history = [];
    kept.forEach((exchange, index) => {
      const imagesLeft = this.options.imagesKept - 1 - (kept.length - 1 - index);
      history.push(imagesLeft > 0 ? exchange.user : { role: "user", content: [{ type: "text", text: `${exchange.userText}\n[older picture omitted]` }] });
      history.push({ role: "assistant", content: exchange.reply || "look" });
    });
    return { messages: [{ role: "system", content: this.system }, ...history, current], current, headerText: header.join("\n") };
  }

  async #turn(startedAt) {
    const options = this.options;
    const frame = await this.desk.waitForFrame({ after: this.lastActionT + options.settleMs / 1000, timeoutMs: options.frameWaitMs });
    if (this.stopped) return { terminal: null };
    const { messages, current, headerText } = await this.#messages(frame, startedAt);
    // Coordinates in this reply refer to this picture's layout, even if the
    // main display switches while the reply runs.
    this.turnLayout = Array.isArray(frame?.layout) ? frame.layout : undefined;
    const abort = new AbortController();
    this.turnAbort = abort;
    this.turnInterrupted = false;
    const lines = new LineStream();
    const kept = [];
    let chain = Promise.resolve();
    let failure = null;
    let terminal = null;
    let finished = false;
    let actions = 0;
    let lineNo = 0;
    const turnStart = this.now();
    let firstTokenAt = null;

    const handle = (line) => {
      if (finished || failure) return;
      lineNo += 1;
      const parsed = parseLine(line, { picture: this.picture });
      if (parsed.kind === "skip") return;
      kept.push(line.trim());
      if (parsed.error) {
        failure = { line: line.trim(), error: parsed.error };
        abort.abort();
        return;
      }
      switch (parsed.kind) {
        case "look":
          finished = true;
          abort.abort();
          return;
        case "note":
          this.notes.push(parsed.text);
          if (this.notes.length > 20) this.notes.shift();
          return;
        case "say":
          this.said.push(parsed.text);
          this.#emit({ type: "say", text: parsed.text });
          return;
        case "done":
        case "fail":
          finished = true;
          terminal = { status: parsed.kind === "done" ? "done" : "failed", summary: parsed.text };
          abort.abort();
          return;
        case "action": {
          actions += 1;
          const label = line.trim();
          chain = chain.then(async () => {
            if (failure || this.stopped || this.turnInterrupted) return;
            const begin = this.now();
            const result = await this.#execute(parsed);
            this.stats.actionMs.push(this.now() - begin);
            this.stats.actions += 1;
            if (result?.t) this.lastActionT = Math.max(this.lastActionT, result.t);
            this.#emit({ type: "action", line: label, ok: result?.ok !== false });
            if (result?.ok === false) {
              this.stats.failures += 1;
              if (!failure) failure = { line: label, error: result.error || result.code || "failed", code: result.code };
              abort.abort();
            }
          });
          return;
        }
        default:
          return;
      }
    };

    try {
      for await (const event of this.model.stream({ messages, maxTokens: options.maxTokens, signal: abort.signal })) {
        if (event.text) {
          if (firstTokenAt == null) firstTokenAt = this.now();
          for (const line of lines.push(event.text)) handle(line);
          if (finished || failure) break;
        }
      }
      if (!finished && !failure) for (const line of lines.flush()) handle(line);
    } catch (error) {
      if (!abort.signal.aborted) {
        this.turnAbort = null;
        throw error;
      }
    }
    await chain;
    this.turnAbort = null;
    this.stats.replies += 1;
    if (firstTokenAt != null) this.stats.firstTokenMs.push(firstTokenAt - turnStart);
    this.lastFirstTokenMs = firstTokenAt != null ? firstTokenAt - turnStart : null;
    this.stats.replyMs.push(this.now() - turnStart);

    const reply = kept.join("\n");
    this.exchanges.push({ user: current, userText: headerText, reply });
    if (this.exchanges.length > 40) this.exchanges.shift();

    const parts = [];
    parts.push(`Your last reply: ${actions} command${actions === 1 ? "" : "s"} in ${seconds(this.now() - turnStart)}${firstTokenAt != null ? ` (first token after ${seconds(firstTokenAt - turnStart)})` : ""}.`);
    if (failure) {
      parts.push(`Line "${failure.line.slice(0, 120)}" failed: ${failure.error}. Everything after it was skipped and held keys were released.`);
      if (failure.code !== "cancelled") await this.desk.request({ op: "release" }, 2000).catch(() => {});
    }
    // The same reply over and over on a screen that does not change.
    // ScreenCaptureKit sends no frame while nothing moves, so "no newer
    // frame than the one shown" means unchanged as well.
    const latest = this.desk.latestFrame();
    const unchanged = !latest || latest.seq === frame?.seq || (latest.change ?? 1) < 0.002;
    if (reply && reply === this.repeat.text && unchanged) this.repeat.count += 1;
    else this.repeat = { text: reply, count: 1 };
    if (this.repeat.count >= 3) parts.push(`You have sent this exact reply ${this.repeat.count} times and the screen did not change. Do something different, or write fail.`);
    if (this.repeat.count >= 6) return { terminal: { status: "failed", summary: "Stopped: the same commands kept repeating without any effect on the screen." } };
    if (!reply) parts.push("Your reply had no commands. Answer with commands only.");
    if (reply && actions === 0 && !failure && unchanged) parts.push("Nothing changed on screen since the last picture. If the goal is reached, write done now; otherwise act.");
    // A model that stops acting without saying done (seen live with small
    // models after the goal was reached) must not idle until the time limit.
    this.idleReplies = actions === 0 && !failure && !terminal && !this.turnInterrupted ? this.idleReplies + 1 : 0;
    if (this.idleReplies >= this.options.maxIdleReplies) {
      return { terminal: { status: "stalled", summary: `The model sent ${this.idleReplies} replies in a row without a command or done. Check the final picture: the goal may already be reached.` } };
    }
    if (this.idleReplies === this.options.maxIdleReplies - 1) parts.push("You sent no command in your last replies. Write done if the goal is reached, otherwise the next command.");
    this.lastTurnSummary = parts.join("\n");
    return { terminal };
  }

  // Runs one parsed action through the desk. Coordinates arrive in picture
  // pixels and leave as desktop points.
  async #execute(action) {
    const base = this.desk;
    const layout = this.turnLayout;
    // The desk, with picture mapping pinned to the layout the model saw.
    const pinned = {
      toPoint: (x, y) => base.toPoint(x, y, layout),
      toPicture: (point) => base.toPicture(point, layout),
      pointsPerPixel: () => base.pointsPerPixel(layout),
      regionAt: typeof base.regionAt === "function" ? (x, y) => base.regionAt(x, y, layout) : undefined,
    };
    // Everything else goes to the real desk with `this` bound to it, so its
    // request ids and state stay in one place.
    const desk = new Proxy(base, {
      get(target, prop) {
        if (Object.prototype.hasOwnProperty.call(pinned, prop)) return pinned[prop];
        const value = Reflect.get(target, prop, target);
        return typeof value === "function" ? value.bind(target) : value;
      },
    });
    const preset = this.options.pointerPreset;
    const pointerNow = () => this.pointer || desk.latestFrame()?.cursor || null;
    const moveTo = async (point, speed = null) => {
      const target = desk.toPoint(point.x, point.y);
      const from = pointerNow();
      const distance = from ? Math.hypot(target.x - from.x, target.y - from.y) : 300;
      const ms = moveDurationMs(distance, speed == null ? null : speed === Infinity ? Infinity : speed * desk.pointsPerPixel(), preset);
      const result = await desk.request({ op: "move", x: target.x, y: target.y, ms: Math.round(ms) }, ms + 5000);
      if (result.ok) this.pointer = target;
      return result;
    };
    switch (action.op) {
      case "move":
        return moveTo({ x: action.x, y: action.y }, action.speed);
      case "moveBy": {
        const from = pointerNow();
        if (!from) return { ok: false, error: "The pointer position is unknown; use an absolute move first." };
        const at = desk.toPicture(from);
        return moveTo({ x: at.x + action.dx, y: at.y + action.dy }, action.speed);
      }
      case "nudge": {
        const result = await desk.request({ op: "moveRel", dx: action.dx, dy: action.dy });
        this.pointer = null;
        return result;
      }
      case "click": {
        if (action.point) {
          const region = typeof desk.regionAt === "function" ? desk.regionAt(action.point.x, action.point.y) : null;
          if (region?.kind === "thumb") return this.#peek(region.displayId);
          const moved = await moveTo(action.point);
          if (!moved.ok) return moved;
        }
        const reviewed = await this.#reviewIfRisky(pointerNow());
        if (reviewed && !reviewed.ok) return reviewed;
        return desk.request({ op: "click", button: action.button, count: action.count });
      }
      case "review": {
        if (typeof desk.review !== "function") return { ok: true, t: this.#helperNow(), note: "review unavailable" };
        const target = desk.toPoint(action.point.x, action.point.y);
        this.#emit({ type: "status", status: "review", message: action.label });
        const reply = await desk.review({ x: target.x, y: target.y, ms: action.ms, label: action.label });
        if (reply?.ok === false && reply.code === "review_cancelled") return { ok: false, code: "review_cancelled", error: `The user stopped this: ${action.label}. Do not do it.` };
        return reply;
      }
      case "peek": {
        if (action.index === 0) return this.#peek(0);
        const thumbs = (Array.isArray(layout) ? layout : Array.isArray(base.layout) ? base.layout : []).filter((region) => region.kind === "thumb");
        const region = thumbs[action.index - 1];
        if (!region) return { ok: false, error: `There is no display ${action.index}; the header lists ${thumbs.length}.` };
        return this.#peek(region.displayId);
      }
      case "ink": {
        if (typeof desk.draw !== "function") return { ok: false, error: "Ink is not available here." };
        const scale = desk.pointsPerPixel();
        const points = action.points.map((point) => desk.toPoint(point.x, point.y));
        const spec = { id: action.id || `ink${++this.inkSeq || (this.inkSeq = 1)}`, shape: action.shape, ...(action.color && action.color !== "accent" ? { color: action.color } : {}), ...(action.width ? { width: action.width } : {}) };
        if (action.shape === "label") Object.assign(spec, { x: points[0].x, y: points[0].y, text: action.text });
        else if (action.shape === "circle") Object.assign(spec, { cx: points[0].x, cy: points[0].y, r: action.radius * scale });
        else Object.assign(spec, { x1: points[0].x, y1: points[0].y, x2: points[1].x, y2: points[1].y });
        await desk.draw(spec);
        return { ok: true, t: this.#helperNow() };
      }
      case "erase":
        if (typeof desk.erase === "function") await desk.erase(action.id || undefined);
        return { ok: true, t: this.#helperNow() };
      case "waitUntil": {
        const ms = (action.at - this.#helperNow()) * 1000;
        if (ms > 10000) return { ok: false, error: "wait until is more than 10 s away; use a nearer time." };
        if (ms <= 1) return { ok: true, t: this.#helperNow(), late: true };
        return desk.request({ op: "sleep", ms: Math.round(ms) }, ms + 5000);
      }
      case "down":
      case "up":
        return desk.request({ op: action.op, button: action.button });
      case "drag": {
        const start = await moveTo(action.from);
        if (!start.ok) return start;
        // Apps (Chromium especially) read moves once per frame: dwell a
        // little after the press and before the release, or the drop lands
        // before the last move (seen live: drags that never dropped).
        await desk.request({ op: "sleep", ms: 40 });
        const down = await desk.request({ op: "down", button: "left" });
        if (!down.ok) return down;
        await desk.request({ op: "sleep", ms: 40 });
        const target = desk.toPoint(action.to.x, action.to.y);
        const moved = await desk.request({ op: "move", x: target.x, y: target.y, ms: action.ms }, action.ms + 5000);
        await desk.request({ op: "sleep", ms: 60 });
        const up = await desk.request({ op: "up", button: "left" });
        if (moved.ok) this.pointer = target;
        return moved.ok ? up : moved;
      }
      case "scroll": {
        if (action.at) {
          const moved = await moveTo(action.at);
          if (!moved.ok) return moved;
        }
        const scale = desk.pointsPerPixel();
        // Positive DY scrolls down: the wheel turns toward the user.
        return desk.request({ op: "scroll", dy: -action.dy * scale, dx: -action.dx * scale });
      }
      case "key":
        return desk.request({ op: "key", key: action.key, mods: action.mods.join(",") });
      case "hold": {
        const down = await desk.request({ op: "keydown", key: action.key });
        if (!down.ok || action.ms == null) return down;
        await desk.request({ op: "sleep", ms: action.ms }, action.ms + 5000);
        return desk.request({ op: "keyup", key: action.key });
      }
      case "let":
        return desk.request({ op: "keyup", key: action.key });
      case "release":
        return desk.request({ op: "release" });
      case "text":
        return desk.request({ op: "text", text: action.text }, 5000 + action.text.length * 20);
      case "sleep":
        return desk.request({ op: "sleep", ms: action.ms }, action.ms + 5000);
      default:
        return { ok: false, error: `Unsupported action ${action.op}.` };
    }
  }

  async #peek(displayId) {
    if (typeof this.desk.focusDisplay !== "function") return { ok: false, error: "Only one display is available." };
    await this.desk.focusDisplay(displayId);
    this.pointer = null;
    return { ok: true, t: this.#helperNow(), peek: displayId };
  }

  // Sending, paying, deleting… waits a few seconds on screen so the user can
  // press Escape. Longer when the task never asked for that action.
  async #reviewIfRisky(point) {
    if (!this.options.reviewRisky || !point || typeof this.desk.axAt !== "function" || typeof this.desk.review !== "function") return null;
    const probe = await this.desk.axAt(point.x, point.y).catch(() => null);
    const element = probe?.ok ? probe.element || {} : null;
    if (!element) return null;
    const label = String(element.title || element.description || (/button/i.test(element.role || "") ? element.value : "") || "").trim();
    const match = RISKY_LABEL.exec(label);
    if (!match) return null;
    const asked = new RegExp(`\\b${match[1].split(" ")[0]}`, "i").test(this.task) || this.steering.some((item) => new RegExp(`\\b${match[1].split(" ")[0]}`, "i").test(item));
    const message = `Glide will click "${label.slice(0, 60)}"`;
    this.#emit({ type: "status", status: "review", message });
    const reply = await this.desk.review({ x: point.x, y: point.y, ms: asked ? this.options.reviewAskedMs : this.options.reviewMs, label: message });
    if (reply?.ok === false && reply.code === "review_cancelled") return { ok: false, code: "review_cancelled", error: `The user stopped the click on "${label.slice(0, 60)}". Do not try it again unless they ask.` };
    if (reply?.ok === false) return reply;
    return { ok: true };
  }
}

module.exports = { LiveControlSession, liveSystemPrompt, LIVE_DEFAULTS: DEFAULTS };
