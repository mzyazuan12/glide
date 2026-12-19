"use strict";

// Client for `bin/livedesk` (native/livedesk.m): the newest screen
// frame is always on hand, and input requests run in order as they arrive.
// All helper timestamps (`t`) share one monotonic clock, so "a frame taken
// after this action finished" is a plain comparison.
//
// With several displays the picture is a composite: the main display large,
// the others as thumbnails on the right. Every frame carries its `layout`
// (regions with `rect` in picture pixels and `bounds` in desktop points);
// the mapping helpers below go through the region a point falls in. Pass the
// layout of the frame the model actually saw when the main display may have
// changed since.
//
// Ink (draw/erase/review) is drawn on click-through overlay windows that the
// screen capture leaves out, so the model never sees it. Its coordinates are
// desktop points: map picture pixels with toPoint first.

const { EventEmitter } = require("node:events");
const { spawn } = require("node:child_process");
const os = require("node:os");
const fs = require("node:fs");

const START_TIMEOUT_MS = 8000;
const EDGE_SLACK_PX = 2;

function sanitizedEnv() {
  const env = { ...process.env };
  delete env.ELECTRON_RUN_AS_NODE;
  delete env.ELECTRON_NO_ASAR;
  return env;
}

function validRegion(region) {
  return Boolean(region && region.rect && region.bounds && region.rect.w > 0 && region.rect.h > 0 && region.bounds.w > 0 && region.bounds.h > 0);
}

function within(rect, x, y, slack = 0) {
  return x >= rect.x - slack && x < rect.x + rect.w + slack && y >= rect.y - slack && y < rect.y + rect.h + slack;
}

// Picture pixel in `region` -> desktop point.
function regionToPoint(region, x, y) {
  const { rect, bounds } = region;
  return { x: bounds.x + ((x - rect.x) * bounds.w) / rect.w, y: bounds.y + ((y - rect.y) * bounds.h) / rect.h };
}

// Desktop point -> picture pixel in `region`.
function pointToRegion(region, point) {
  const { rect, bounds } = region;
  return { x: rect.x + ((point.x - bounds.x) * rect.w) / bounds.w, y: rect.y + ((point.y - bounds.y) * rect.h) / bounds.h };
}

function clamp(value, low, high) {
  return Math.min(high, Math.max(low, value));
}

class LiveDesk extends EventEmitter {
  constructor({ helperPath, frameDir, spawnImpl = spawn, excludePids = [] } = {}) {
    super();
    if (!helperPath) throw new Error("Live control needs the input helper.");
    this.helperPath = helperPath;
    this.frameDir = frameDir || fs.mkdtempSync(`${os.tmpdir()}/glide-`);
    this.spawnImpl = spawnImpl;
    this.excludePids = excludePids.filter((pid) => Number.isInteger(pid) && pid > 0);
    this.child = null;
    this.buffer = "";
    this.seq = 0;
    this.pending = new Map();
    this.frame = null;
    this.frameWaiters = new Set();
    this.spots = []; // what changed, per picture
    this.display = null;
    this.picture = null;
    this.layout = null;
    this.displays = null;
    this.inkSeq = 0;
    this.ready = null;
    this.closed = false;
  }

  // displays: "all" (composite of every display) or "one" (display, or the
  // one under the pointer). agentCursor draws the agent's own pointer on screen.
  start({
    fps = 12, maxEdge = 1280, quality = 0.55, heartbeatMs = 1000, textDelayUs = 250, display = 0,
    displays = "all", agentCursor = false, cursorColor = "#7c5cff",
  } = {}) {
    if (this.ready) return this.ready;
    this.ready = new Promise((resolve, reject) => {
      let settled = false;
      const finish = (error, value) => {
        if (settled) return;
        settled = true;
        clearTimeout(timer);
        this.off("started", onStarted);
        this.off("fatal", onFatal);
        if (error) reject(error); else resolve(value);
      };
      const timer = setTimeout(() => finish(new Error("The screen stream did not start in time (Screen Recording permission?).")), START_TIMEOUT_MS);
      timer.unref?.();
      const onStarted = (info) => finish(null, info);
      const onFatal = (error) => finish(error);
      this.on("started", onStarted);
      this.on("fatal", onFatal);
      try {
        this.child = this.spawnImpl(this.helperPath, ["live"], { env: sanitizedEnv(), stdio: ["pipe", "pipe", "ignore"] });
      } catch (error) {
        finish(error);
        return;
      }
      this.child.stdout.setEncoding("utf8");
      this.child.stdout.on("data", (chunk) => this.#onData(chunk));
      this.child.once("error", (error) => { this.emit("fatal", error); this.#closed(error); });
      this.child.once("close", (code) => {
        this.emit("fatal", new Error(`The live helper exited (${code}).`));
        this.#closed(new Error("The live helper exited."));
      });
      this.child.stdin.on("error", () => {});
      this.#write({
        op: "start", fps, maxEdge, quality, heartbeatMs, textDelayUs, display,
        displays: displays === "one" ? "one" : "all", agentCursor: Boolean(agentCursor), cursorColor: String(cursorColor || "#7c5cff"),
        dir: this.frameDir, excludePids: this.excludePids,
      });
    });
    return this.ready;
  }

  #write(payload) {
    if (!this.child || this.closed) throw new Error("The live helper is not running.");
    this.child.stdin.write(`${JSON.stringify(payload)}\n`);
  }

  #onData(chunk) {
    this.buffer += chunk;
    let index;
    while ((index = this.buffer.indexOf("\n")) >= 0) {
      const line = this.buffer.slice(0, index).trim();
      this.buffer = this.buffer.slice(index + 1);
      if (!line) continue;
      let message;
      try { message = JSON.parse(line); } catch { continue; }
      this.#onMessage(message);
    }
  }

  #onMessage(message) {
    if (message.id != null && this.pending.has(String(message.id))) {
      const entry = this.pending.get(String(message.id));
      this.pending.delete(String(message.id));
      clearTimeout(entry.timer);
      entry.resolve(message);
      return;
    }
    switch (message.ev) {
      case "started":
        this.display = message.display;
        this.picture = message.picture;
        if (Array.isArray(message.layout)) this.layout = message.layout;
        if (Array.isArray(message.displays)) this.displays = message.displays;
        this.emit("started", {
          display: message.display, picture: message.picture, fps: message.fps,
          layout: this.layout, displays: this.displays, mode: message.mode || "one",
        });
        break;
      case "frame": {
        this.frame = { ...message, receivedAt: Date.now() };
        this.spots.push({ seq: message.seq, spot: message.spot === undefined ? undefined : message.spot || null });
        if (this.spots.length > 400) this.spots.splice(0, 200);
        if (Array.isArray(message.layout)) this.layout = message.layout;
        for (const waiter of [...this.frameWaiters]) waiter(this.frame);
        this.emit("frame", this.frame);
        break;
      }
      case "user": this.emit("user", message); break;
      case "escape2": this.emit("escape2", message); break;
      case "error":
        if (["screen_recording", "no_display", "stream_start", "stream_output", "unsupported"].includes(message.code)) {
          this.emit("fatal", Object.assign(new Error(message.error || "Live capture failed."), { code: message.code }));
        }
        this.emit("warning", message);
        break;
      default: break;
    }
  }

  #closed(error) {
    if (this.closed) return;
    this.closed = true;
    for (const [, entry] of this.pending) {
      clearTimeout(entry.timer);
      entry.resolve({ ok: false, code: "helper_exited", error: error.message });
    }
    this.pending.clear();
    for (const waiter of [...this.frameWaiters]) waiter(this.frame);
    this.emit("closed");
  }

  // Sends one input request; resolves with the helper's reply (never rejects).
  request(payload, timeoutMs = 15000) {
    return this.#call(payload, timeoutMs, "id");
  }

  // `idField` carries the reply id: "id" for most ops; draw/erase use `id`
  // for the drawing's name, so their reply id travels as "rid".
  #call(payload, timeoutMs, idField) {
    if (this.closed || !this.child) return Promise.resolve({ ok: false, code: "helper_exited", error: "The live helper is not running." });
    const id = `l${++this.seq}`;
    return new Promise((resolve) => {
      const timer = setTimeout(() => {
        this.pending.delete(id);
        resolve({ ok: false, code: "timeout", error: `${payload.op} did not finish in time.` });
      }, timeoutMs);
      timer.unref?.();
      this.pending.set(id, { resolve, timer });
      try { this.#write({ ...payload, [idField]: id }); } catch (error) {
        clearTimeout(timer);
        this.pending.delete(id);
        resolve({ ok: false, code: "helper_exited", error: error.message });
      }
    });
  }

  #send(payload) {
    try {
      this.#write(payload);
      return { ok: true };
    } catch (error) {
      return { ok: false, code: "helper_exited", error: error.message };
    }
  }

  // Draws on the ink overlay (desktop points). spec: { id?, shape:
  // "label"|"line"|"arrow"|"circle"|"rect"|"polyline", ...fields, color?,
  // width?, fill?, size? }. The same id replaces the earlier drawing.
  // Fire-and-forget by default (resolves at once with the drawing id); with
  // { reply: true } it resolves with the helper's answer.
  draw(spec = {}, { reply = false, timeoutMs = 1000 } = {}) {
    const drawId = spec.id != null && spec.id !== "" ? String(spec.id) : `ink${++this.inkSeq}`;
    const payload = { ...spec, op: "draw", id: drawId };
    delete payload.rid;
    if (reply) return this.#call(payload, timeoutMs, "rid").then((answer) => ({ drawId, ...answer }));
    return Promise.resolve({ ...this.#send(payload), drawId });
  }

  // Erases one drawing, or every drawing when id is omitted.
  erase(id = null, { reply = false, timeoutMs = 1000 } = {}) {
    const payload = { op: "erase" };
    if (id != null && id !== "") payload.id = String(id);
    if (reply) return this.#call(payload, timeoutMs, "rid");
    return Promise.resolve(this.#send(payload));
  }

  // Shows "label" with a countdown at desktop point x,y and waits (queued
  // behind earlier input). Resolves {ok:true, result:"continue"} on Tab,
  // {ok:true, result:"elapsed"} when the time runs out, {ok:false,
  // code:"review_cancelled"} on Escape, {ok:false, code:"cancelled"} when
  // the user takes over.
  review({ x, y, ms = 3000, label = "" } = {}) {
    const wait = clamp(Number(ms) || 3000, 500, 15000);
    return this.request({ op: "review", x, y, ms: wait, label: String(label || "") }, wait + 8000);
  }

  // The accessibility element at desktop point x,y: {ok, element:{role,
  // subrole, title, description, value, help, frame, appName, bundleId, pid}}.
  axAt(x, y, timeoutMs = 800) {
    return this.request({ op: "axAt", x, y }, timeoutMs);
  }

  // Pins the main display of the composite; 0 follows the pointer again.
  focusDisplay(displayId = 0) {
    return this.request({ op: "focusDisplay", displayId: Number(displayId) || 0 }, 3000);
  }

  arm(on) { try { this.#write({ op: "arm", on: Boolean(on) }); } catch { /* closed */ } }

  cancel() { try { this.#write({ op: "cancel" }); } catch { /* closed */ } }

  latestFrame() { return this.frame; }

  // What changed in the pictures after `from` up to `to` (sequence numbers), in
  // picture pixels: {x,y,w,h}, null when nothing did, undefined when unknown.
  // The pointer itself and a blinking caret are left out.
  changedBetween(from, to) {
    const rows = this.spots.filter((row) => row.seq > from && row.seq <= to);
    if (rows.some((row) => row.spot === undefined) || to - from > rows.length) return undefined;
    let box = null;
    for (const { spot } of rows) {
      if (!spot) continue;
      const right = Math.max(box ? box.x + box.w : 0, spot.x + spot.w);
      const bottom = Math.max(box ? box.y + box.h : 0, spot.y + spot.h);
      const x = Math.min(box ? box.x : spot.x, spot.x);
      const y = Math.min(box ? box.y : spot.y, spot.y);
      box = { x, y, w: right - x, h: bottom - y };
    }
    return box;
  }

  // First frame captured after monotonic time `after` (helper clock), or the
  // newest frame when none arrives in time: the screen did not change.
  waitForFrame({ after = 0, timeoutMs = 800 } = {}) {
    if (this.frame && this.frame.t > after) return Promise.resolve(this.frame);
    if (this.closed) return Promise.resolve(this.frame);
    return new Promise((resolve) => {
      const done = (frame) => {
        if (frame && frame.t <= after && !this.closed) return;
        clearTimeout(timer);
        this.frameWaiters.delete(done);
        resolve(frame || this.frame);
      };
      const timer = setTimeout(() => { this.frameWaiters.delete(done); resolve(this.frame); }, timeoutMs);
      timer.unref?.();
      this.frameWaiters.add(done);
    });
  }

  #regions(layout) {
    const list = Array.isArray(layout) ? layout : this.layout;
    return Array.isArray(list) ? list.filter(validRegion) : [];
  }

  // The main region of a layout (default: the newest one), or null.
  mainRegion(layout = null) {
    const regions = this.#regions(layout);
    return regions.find((region) => region.kind === "main") || regions[0] || null;
  }

  // The layout region (main or thumbnail) under picture pixel x,y, or null
  // for letterbox and gaps.
  regionAt(x, y, layout = null) {
    return this.#regions(layout).find((region) => within(region.rect, x, y)) || null;
  }

  // Picture pixel -> global desktop point, through the region it falls in.
  // A point a pixel or two outside a region (its right edge) is clamped into
  // it; anything else maps through the main region.
  toPoint(x, y, layout = null) {
    const regions = this.#regions(layout);
    if (!regions.length) {
      const display = this.display || { x: 0, y: 0, w: 1, h: 1 };
      const picture = this.picture || { w: display.w, h: display.h };
      return {
        x: display.x + (x * display.w) / picture.w,
        y: display.y + (y * display.h) / picture.h,
      };
    }
    const hit = regions.find((region) => within(region.rect, x, y));
    if (hit) return regionToPoint(hit, x, y);
    const near = regions.find((region) => within(region.rect, x, y, EDGE_SLACK_PX));
    if (near) {
      const { rect } = near;
      return regionToPoint(near, clamp(x, rect.x, rect.x + rect.w - 0.5), clamp(y, rect.y, rect.y + rect.h - 0.5));
    }
    return regionToPoint(this.mainRegion(regions), x, y);
  }

  // Global desktop point -> picture pixel: in the main region when the point
  // is on the main display, else in the thumbnail showing its display, else
  // extrapolated from the main region.
  toPicture(point, layout = null) {
    const regions = this.#regions(layout);
    if (!regions.length) {
      const display = this.display || { x: 0, y: 0, w: 1, h: 1 };
      const picture = this.picture || { w: display.w, h: display.h };
      return {
        x: ((point.x - display.x) * picture.w) / display.w,
        y: ((point.y - display.y) * picture.h) / display.h,
      };
    }
    const main = this.mainRegion(regions);
    if (within(main.bounds, point.x, point.y)) return pointToRegion(main, point);
    const thumb = regions.find((region) => within(region.bounds, point.x, point.y));
    return pointToRegion(thumb || main, point);
  }

  // Desktop points per picture pixel in the main region (for offsets).
  pointsPerPixel(layout = null) {
    const main = this.mainRegion(layout);
    if (main) return main.bounds.w / main.rect.w;
    const display = this.display || { w: 1 };
    const picture = this.picture || { w: display.w };
    return display.w / picture.w;
  }

  // Keeps the ink up after a run, with no input of ours: until the time is
  // over, the user clicks, scrolls or presses Escape twice, or the screen
  // under it changes. Then the helper exits.
  linger(ms) {
    if (!this.child || this.closed) return;
    const end = () => this.stop();
    clearTimeout(this.lingerTimer);
    this.lingerTimer = setTimeout(end, ms);
    this.lingerTimer.unref?.();
    this.on("user", (event) => { if (event?.kind === "click" || event?.kind === "scroll") end(); });
    this.on("escape2", end);
    // A jump of the picture to another display is not a change of this one.
    let main = this.frame?.main;
    this.on("frame", (frame) => {
      if (frame.main === main && (frame.change ?? 0) > 0.4) end();
      main = frame.main;
    });
    this.arm(true);
  }

  stop() {
    clearTimeout(this.lingerTimer);
    if (!this.child) return;
    try { this.child.stdin.end(); } catch { /* closed */ }
    const child = this.child;
    setTimeout(() => { try { if (child.exitCode == null) child.kill("SIGTERM"); } catch { /* gone */ } }, 1500).unref?.();
    this.child = null;
    fs.promises.rm(this.frameDir, { recursive: true, force: true }).catch(() => {});
  }
}

module.exports = { LiveDesk };
