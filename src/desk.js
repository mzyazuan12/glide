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
const path = require("node:path");
const fs = require("node:fs");
const { findApp, severalApps } = require("./apps");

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
  constructor({ helperPath, frameDir, spawnImpl = spawn, excludePids = [], privateApps = [] } = {}) {
    super();
    if (!helperPath) throw new Error("Live control needs the input helper.");
    this.helperPath = helperPath;
    this.frameDir = frameDir || fs.mkdtempSync(`${os.tmpdir()}/glide-`);
    this.spawnImpl = spawnImpl;
    this.privateApps = privateApps.filter((id) => typeof id === "string" && id); // by bundle id: never in a picture
    this.excludePids = excludePids.filter((pid) => Number.isInteger(pid) && pid > 0);
    this.child = null;
    this.buffer = "";
    this.seq = 0;
    this.pending = new Map();
    this.frame = null;
    this.frameWaiters = new Set();
    this.recent = []; // the newest pictures still on disk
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
  // one under the pointer). agentCursor draws the agent's own pointer on screen;
  // tellCursor sends "cursor" events instead, for an app that draws it itself.
  start({
    fps = 12, maxEdge = 1280, quality = 0.55, heartbeatMs = 1000, textDelayUs = 250, display = 0,
    displays = "all", agentCursor = false, tellCursor = false, cursorColor = "#ffd60a",
  } = {}) {
    if (this.ready) return this.ready;
    this.startOptions = { fps, maxEdge, quality, heartbeatMs, textDelayUs, display, displays, agentCursor, tellCursor, cursorColor };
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
        fs.mkdirSync(this.frameDir, { recursive: true });
        this.child = this.spawnImpl(this.helperPath, ["live"], { env: sanitizedEnv(), stdio: ["pipe", "pipe", "ignore"] });
      } catch (error) {
        finish(error);
        return;
      }
      const child = this.child;
      child.stdout.setEncoding("utf8");
      child.stdout.on("data", (chunk) => { if (this.child === child) this.#onData(chunk); });
      child.once("error", (error) => { if (this.child !== child) return; this.emit("fatal", error); this.#closed(error); });
      child.once("close", (code) => {
        if (this.child !== child) return;
        this.emit("fatal", new Error(`The live helper exited (${code}).`));
        this.#closed(new Error("The live helper exited."));
      });
      this.child.stdin.on("error", () => {});
      this.#write({
        op: "start", fps, maxEdge, quality, heartbeatMs, textDelayUs, display,
        displays: displays === "one" ? "one" : "all", agentCursor: Boolean(agentCursor), tellCursor: Boolean(tellCursor), cursorColor: String(cursorColor || "#ffd60a"),
        dir: this.frameDir, excludePids: this.excludePids, ...(this.privateApps.length ? { private: this.privateApps } : {}),
      });
    });
    return this.ready;
  }

  // A fresh helper after the old one died, with the same options.
  restart() {
    const old = this.child;
    this.child = null;
    try { old?.kill?.("SIGKILL"); } catch { /* gone */ }
    this.#closed(new Error("The live helper was restarted."));
    this.closed = false;
    this.ready = null;
    this.buffer = "";
    this.frame = null;
    this.recent = [];
    this.spots = [];
    return this.start(this.startOptions);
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
      case "ready": this.accessibility = Number(message.accessibility) !== 0; break;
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
        this.recent.push(this.frame);
        if (this.recent.length > 10) this.recent.shift(); // the helper keeps 12 files
        if (Array.isArray(message.layout)) this.layout = message.layout;
        for (const waiter of [...this.frameWaiters]) waiter(this.frame);
        this.emit("frame", this.frame);
        break;
      }
      case "user": this.emit("user", message); break;
      case "escape2": this.emit("escape2", message); break;
      case "cursor": this.emit("cursor", message); break;
      case "typed": this.emit("typed", message); break;
      case "audio": this.emit("audio", message); break;
      case "displays": this.emit("displays", message); break;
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
  // "label"|"line"|"arrow"|"circle"|"arc"|"rect"|"polyline"|"platter",
  // ...fields, color?, width?, fill?, size? }. The same id replaces the earlier drawing.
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

  // Shows the card {label, note, text, aim} beside desktop point x,y and waits (queued
  // behind earlier input). Resolves {ok:true, result:"continue"} on Tab,
  // {ok:true, result:"elapsed"} when the time runs out, {ok:false,
  // code:"review_cancelled"} on Escape, {ok:false, code:"cancelled"} when
  // the user takes over.
  // With `approve` only Tab goes on: no answer is {ok:false, code:"not_approved"}.
  review({ ms, ...card }) { return this.request({ op: "review", ms, ...card }, ms + 8000); }

  // Answers the open question of review() with a spoken yes or no.
  decide(yes) { return this.request({ op: "decide", yes: yes === true }, 1500); }

  // The accessibility element at desktop point x,y: {ok, element:{role,
  // subrole, title, description, value, help, frame, appName, bundleId, pid}}.
  axAt(x, y, timeoutMs = 800) {
    return this.request({ op: "axAt", x, y }, timeoutMs);
  }

  // Text and controls of the front window: {ok, app, window, elements:
  // [{role, label, value?, disabled?, frame}], cut}. Desktop points.
  tree({ max = 260, ms = 700, quick = false } = {}) {
    return this.request({ op: "tree", max, ms, ...(quick ? { quick } : {}) }, ms + (quick ? 60 : 4000));
  }

  // The web page in the front window: {ok, url, loaded, pid}, or the code no_page.
  page() { return this.request({ op: "page" }, 600); }

  // The app in front: {ok, app, pid}.
  front() { return this.request({ op: "app", do: "front" }, 600); }

  // What the clipboard holds: {ok, count, text, html, length, types}. count goes up with every change.
  clipboard() { return this.request({ op: "clipboard" }, 1500); }

  putClipboard({ text, html = "" }) { return this.request({ op: "clipboard", text, ...(html ? { html } : {}) }, 1500); }

  // The front app, its focused element and the window's default button.
  focus(timeoutMs = 1200) { return this.request({ op: "focus" }, timeoutMs); }

  // All that stands in the field with the keyboard, and what is selected there: {ok, text, at, length, selected}.
  // With a piece {at, length} exactly that is selected first.
  field(piece = null, timeoutMs = 2000) { return this.request({ op: "field", ...(piece || {}) }, timeoutMs); }

  // The names of the open apps, the front one first; none from a helper that cannot say.
  async apps(timeoutMs = 400) {
    const got = await this.request({ op: "app", do: "list" }, timeoutMs).catch(() => null);
    return Array.isArray(got?.apps) ? got.apps.map(({ name }) => String(name || "")).filter((name) => name && name !== "Glide") : [];
  }

  // A sharp picture of one area (desktop points): {ok, path, w, h, area}.
  zoom({ x, y, w, h }, { maxEdge = 1400 } = {}) { return this.request({ op: "zoom", x, y, w, h, maxEdge }, 5000); }

  // The words written in an area and where they are: {ok, lines: [{text, frame, hit, found}]}.
  words({ x, y, w, h }, find = "", timeoutMs = 1800) { return this.request({ op: "words", x, y, w, h, find }, timeoutMs); }

  // The drawn pointer goes there; the real mouse stays where it is.
  fly(x, y, ms = 300) { return this.request({ op: "fly", x, y, ms }, 1500); }

  // The front window to a named place, or to a rectangle in desktop points.
  window(place, frame = null) { return this.request({ op: "window", place, ...(frame || {}) }, 4000); }

  paste(text, { html = "" } = {}) { return this.request({ op: "paste", text, ...(html ? { html } : {}) }, 12000); }

  // The menu bar of the app in front (menus.js).
  menu(request, timeoutMs = 1500) { return this.request(request, timeoutMs); }
  system(name) { return this.request({ op: "symbolic", name }, 3000); }

  record(file, { audio = false, mic = false } = {}) { return this.request({ op: "record", path: file, audio, mic }, 8000); }

  stopRecording() { return this.request({ op: "recordStop" }, 8000); }

  // The user's typing arrives as "typed" events instead of in the front app.
  captureKeys(on) { return this.request({ op: "captureKeys", on: Boolean(on) }, 1500); }

  activateLast() { return this.request({ op: "activateLast" }, 2500); }

  // Opens an app by name and brings it to the front: { ok, app, cold }. cold: it did not run before.
  async openApp(name, { find = findApp } = {}) {
    const open = (more) => this.request({ op: "app", do: "open", name, ...more }, 15000);
    const running = await open();
    if (running.code !== "app_missing") return running;
    const { path: file, several } = await find(name);
    if (several) return severalApps(name, several);
    if (!file) return running;
    const called = await open({ name: path.basename(file, ".app") }); // "chrome" runs as Google Chrome
    if (called.code !== "app_missing") return called;
    const opened = await open({ path: file });
    return opened.ok ? { ...opened, cold: true } : opened;
  }

  // A picture from about `ms` before the newest one, still on disk.
  earlierFrame(ms = 300) {
    const newest = this.recent[this.recent.length - 1];
    if (!newest) return null;
    const older = this.recent.filter((frame) => frame.path && newest.t - frame.t >= (ms / 1000) * 0.6);
    return older.length ? older[older.length - 1] : null;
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

  // Whether anything changed around a place (desktop points), or most of the screen did.
  // Null when that cannot be said.
  changedNear(from, to, at, reach = 170) {
    const rows = this.spots.filter((row) => row.seq > from && row.seq <= to);
    if (!rows.length || rows.some((row) => row.spot === undefined) || to - from > rows.length) return null;
    const point = this.toPicture(at), scale = 1 / (this.pointsPerPixel() || 1), near = reach * scale, whole = (this.picture?.w || 1280) * (this.picture?.h || 800);
    // Something new far away, a message at the bottom, is an effect. A video that ran before is none.
    const before = this.spots.filter((row) => row.seq > from - 15 && row.seq <= from && row.spot && row.spot.w * row.spot.h <= whole * 0.2).map((row) => row.spot), within = (a, b) => a.x < b.x + b.w + 12 && a.x + a.w > b.x - 12 && a.y < b.y + b.h + 12 && a.y + a.h > b.y - 12;
    return rows.some(({ spot }) => spot && (spot.w * spot.h > whole * 0.2 || !before.some((old) => within(spot, old)) || spot.x < point.x + near && spot.x + spot.w > point.x - near && spot.y < point.y + near && spot.y + spot.h > point.y - near));
  }

  // First frame captured after monotonic time `after` (helper clock), or the
  // newest frame when none arrives in time: the screen did not change.
  waitForFrame({ after = 0, timeoutMs = 800, stableAfter } = {}) {
    if (this.closed || this.frame?.t > after) return Promise.resolve(this.frame);
    return new Promise((resolve) => {
      let settling;
      const finish = () => {
        clearTimeout(timer);
        clearTimeout(settling);
        this.frameWaiters.delete(done);
        resolve(this.frame);
      };
      const done = (frame) => {
        if (this.closed || frame?.t > after) { finish(); return; }
        if (!frame || !Number.isFinite(stableAfter) || frame.t <= stableAfter || settling) return;
        // Only post-action frames qualify. Allow the normal settling
        // interval for updates and always return the most recent picture.
        const left = (after - frame.t) * 1000 - Math.max(0, Date.now() - frame.receivedAt);
        if (left <= 0) { finish(); return; }
        settling = setTimeout(finish, Math.ceil(left));
      };
      const timer = setTimeout(finish, timeoutMs);
      timer.unref?.();
      this.frameWaiters.add(done);
      done(this.frame);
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
  // under it changes. Then the helper exits, and onEnd is told.
  linger(ms, onEnd = () => {}) {
    if (!this.child || this.closed) { onEnd(); return; }
    let over = false;
    const end = () => { if (over) return; over = true; this.stop(); onEnd(); };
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
