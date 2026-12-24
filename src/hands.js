"use strict";

// Glide's quick hands: they carry out what reflex.js read, one exact step after
// the other, each with a check that it happened. They use a helper of their own
// that never looks at the screen, so it is ready all the time and answers in a
// few milliseconds.

const os = require("node:os");
const path = require("node:path");
const { spawn } = require("node:child_process");
const { EventEmitter } = require("node:events");
const { readRequest, installedApps, BROWSERS } = require("./reflex");
const { riskyWord, controlLabel } = require("./safety");
const { Pictures, setWallpaper, oldWallpaper, anyPicture } = require("./pictures");

const pause = (ms) => new Promise((resolve) => setTimeout(resolve, ms));
const plain = (text) => String(text || "").toLowerCase().replace(/[‘’]/g, "'").replace(/[….]+$/, "").replace(/\s+/g, " ").trim();
const PRESSABLE = new Set(["Button", "Tab", "Link", "MenuButton", "PopUpButton", "CheckBox", "RadioButton", "MenuItem", "MenuBarItem", "Row", "Cell", "DisclosureTriangle", "Switch"]);
const KINDS = { button: ["Button", "MenuButton", "PopUpButton"], tab: ["Tab", "RadioButton"], link: ["Link"], icon: ["Button", "Image"], menu: ["MenuButton", "PopUpButton", "MenuBarItem", "MenuItem"], checkbox: ["CheckBox", "Switch"], field: ["TextField", "SearchField", "TextArea"] };

// The one thing on the window with that name. Two of them: nobody can know.
function oneNamed(tree, label, kind = "") {
  if (!tree?.ok || !Array.isArray(tree.elements)) return null;
  const want = plain(label);
  const fits = tree.elements.filter((element) => {
    const role = String(element.role || "").replace(/^AX/, "");
    if (element.disabled || /secure/i.test(element.subrole || "") || !(kind ? KINDS[kind] || [] : [...PRESSABLE]).includes(role)) return false;
    const { w, h } = element.frame || {};
    return w >= 6 && h >= 6 && plain(element.label || controlLabel(element)) === want && ![element.label, element.title, element.description, element.help].some(riskyWord);
  });
  // The same control twice in the list (a row and its cell) is one place.
  const places = fits.filter((one, index) => !fits.slice(0, index).some((other) => Math.abs(other.frame.x + other.frame.w / 2 - one.frame.x - one.frame.w / 2) < 8 && Math.abs(other.frame.y + other.frame.h / 2 - one.frame.y - one.frame.h / 2) < 8));
  if (places.length !== 1) return null;
  const { x, y, w, h } = places[0].frame;
  return { x: Math.round(x + w / 2), y: Math.round(y + h / 2) };
}

class Hands extends EventEmitter {
  constructor({ helperPath, spawnImpl = spawn, apps = null, now = () => performance.now() }) {
    super();
    Object.assign(this, { helperPath, spawnImpl, now, apps: apps || installedApps(), appsAt: Date.now() });
    this.waiting = new Map();
    this.count = 0;
  }

  // Started early and kept: an answer is then a few milliseconds away.
  wake() {
    if (this.child || this.closed) return;
    const env = { ...process.env };
    const child = this.child = this.spawnImpl(this.helperPath, ["live"], { env, stdio: ["pipe", "pipe", "ignore"] });
    let have = "";
    child.stdout.setEncoding?.("utf8");
    child.stdout.on("data", (chunk) => {
      have += chunk;
      for (let at; (at = have.indexOf("\n")) >= 0;) {
        const line = have.slice(0, at);
        have = have.slice(at + 1);
        let message;
        try { message = JSON.parse(line); } catch { continue; }
        if (message.ev === "ready") this.allowed = Boolean(message.accessibility);
        const waits = this.waiting.get(message.id);
        if (waits) { this.waiting.delete(message.id); clearTimeout(waits.timer); waits.resolve(message); }
      }
    });
    const gone = () => {
      if (this.child !== child) return;
      this.child = null;
      for (const { resolve, timer } of this.waiting.values()) { clearTimeout(timer); resolve({ ok: false, code: "helper_exited", error: "The helper stopped." }); }
      this.waiting.clear();
    };
    child.on("error", gone);
    child.on("close", gone);
    child.stdin.on("error", () => {});
    // New apps get their name within some minutes.
    if (Date.now() - this.appsAt > 300000) { this.appsAt = Date.now(); this.apps = installedApps(); }
  }

  request(op, timeoutMs = 4000) {
    this.wake();
    return new Promise((resolve) => {
      if (!this.child?.stdin.writable) { resolve({ ok: false, code: "helper_exited", error: "The helper is not there." }); return; }
      const id = `h${(this.count += 1)}`;
      const timer = setTimeout(() => { this.waiting.delete(id); resolve({ ok: false, code: "timeout", error: "The Mac did not answer in time." }); }, timeoutMs);
      this.waiting.set(id, { resolve, timer });
      this.child.stdin.write(`${JSON.stringify({ id, ...op })}\n`);
    });
  }

  front() { return this.request({ op: "app", do: "front" }, 1500); }

  // Keys go to the window in front: wait until the app that was opened has one.
  async #settled(name = "") {
    const end = this.now() + 3500;
    while (this.now() < end) {
      const focus = await this.request({ op: "focus" }, 900);
      if (focus.ok && (!name || this.pid == null || focus.pid === this.pid) && (focus.window || focus.focused)) return true;
      await pause(25);
    }
    return false;
  }

  // Not on the screen, so it can take a second or two; "stop" ends it.
  async #wallpaper({ wallpaper, more, shown }) {
    const begun = this.worker = new AbortController();
    const change = { wallpaper: (file) => setWallpaper((op) => this.request(op, 8000), file), old: oldWallpaper, ...this.wall };
    try {
      if (wallpaper === "old") return await change.old();
      this.pictures ||= new Pictures();
      const what = wallpaper || (more && this.pictures.last) || anyPicture();
      this.emit("work", wallpaper ? `Finding a picture of ${shown || wallpaper}` : "Finding a picture");
      const { file } = await this.pictures.find(what, { wide: true, signal: begun.signal });
      if (begun.signal.aborted) return { ok: false, code: "stopped", error: "Stopped." };
      const result = await change.wallpaper(file);
      if (result.ok) this.wallAt = this.now();
      return result;
    } catch (error) { return { ok: false, code: begun.signal.aborted ? "stopped" : "no_picture", error: String(error?.message || error) }; } finally { if (this.worker === begun) this.worker = null; }
  }

  // "Another one" means the wallpaper for some minutes after it changed.
  get again() { return this.wallAt != null && this.now() - this.wallAt < 180000; }

  cancel() { this.worker?.abort(); }

  async step(step) {
    const paths = this.apps.paths || new Map();
    if (step.wallpaper != null) return this.#wallpaper(step);
    if (step.open) {
      const result = await this.request({ op: "app", do: "open", name: step.open, path: paths.get(step.open) || "" }, 15000);
      if (result.ok) { this.pid = result.pid; this.opened = step.open; }
      return result;
    }
    if (step.url || step.folder != null) {
      let browser = step.in || "";
      if (step.url && !step.in && !step.front) { const front = await this.front(); if (front.ok && BROWSERS.test(front.app)) browser = front.app; }
      const url = step.url || (step.folder.startsWith("/") ? step.folder : path.join(os.homedir(), step.folder));
      const result = await this.request({ op: "address", url, path: paths.get(browser) || "" }, 15000);
      if (result.ok) { this.pid = result.pid; this.opened = result.app; }
      return result;
    }
    if (step.quit) return this.request({ op: "app", do: "quit", name: step.quit }, 6000);
    if (step.hide) return this.request({ op: "app", do: "hide", name: step.hide }, 3000);
    if (step.media) return this.request({ op: "media", key: step.media });
    if (step.volume != null) {
      const { volume } = step;
      return this.request({ op: "volume", ...(volume === "mute" || volume === "unmute" ? { mute: volume === "mute" } : typeof volume === "string" ? { by: Number(volume) } : { set: volume }) });
    }
    if (this.allowed === false) return { ok: false, code: "accessibility", error: "Turn on Accessibility for Glide to control this Mac." };
    if (this.opened) { await this.#settled(this.opened); this.opened = ""; }
    if (step.key) {
      const keys = step.key.split("+"), key = keys.pop();
      const result = await this.request({ op: "key", key, mods: keys.join(",") });
      if (result.ok) await pause(step.gap ?? 45); // the app takes it before the next one comes
      return result;
    }
    if (step.text) {
      await this.#settled();
      return this.request({ op: "text", text: step.text }, 5000 + step.text.length * 20);
    }
    if (step.scroll) return this.request({ op: "scroll", dy: -step.scroll, dx: 0 });
    if (step.click) {
      const at = oneNamed(await this.request({ op: "tree", max: 400, ms: 700 }, 4000), step.click, step.kind);
      if (!at) return { ok: false, code: "not_found", error: `There is no single “${step.click}” to click.` };
      const { mouse } = await this.front();
      this.emit("cursor", { ...at, press: true });
      const result = await this.request({ op: "click", x: at.x, y: at.y, button: "left", count: 1 });
      if (mouse) await this.request({ op: "move", x: mouse.x, y: mouse.y });
      return result;
    }
    return { ok: false, code: "usage", error: "Unknown step." };
  }

  async part(part) {
    for (const step of part.steps) {
      const result = await this.step(step);
      if (!result.ok) return result;
    }
    return { ok: true };
  }

  stop() { this.closed = true; this.child?.kill(); this.child = null; }
}

const EARLY_MS = 120;   // an app name has to stay the same this long while somebody talks
const SITE_MS = 420;    // a web page: "in Chrome" may follow
const CLOSED_MS = 200;  // and so do words that something was said after

// One request, from its first word to its end. `heard` may come as often as the
// words change; every part runs once, in order, as soon as it is sure.
class Reflex {
  constructor({ hands, front = "", onStep = () => {}, setTimer = setTimeout, clearTimer = clearTimeout, now = () => performance.now() }) {
    Object.assign(this, { hands, front, onStep, setTimer, clearTimer, now });
    this.done = [];         // parts that ran or run, in order
    this.since = new Map(); // place and key of a part -> first time it was read
    this.chain = Promise.resolve();
    this.failed = null;
    this.over = false;
  }

  #read(words, final) { return readRequest(words, { apps: this.hands.apps, front: this.front, final, spoken: this.spoken, again: this.hands.again }); }

  // The same thing said again. A page without a browser's name is the same as
  // with it when it opened there.
  #same(ran, part) { return ran.key === part.key && (!part.in || ran.in === part.in || Boolean(ran.app) && ran.app.toLowerCase() === part.in.toLowerCase()); }

  heard(words) {
    if (this.over) return { rest: "" };
    this.clearTimer(this.timer);
    this.words = words;
    this.spoken = true;
    const { parts, rest } = this.#read(words, false);
    let next = null;
    for (const [index, part] of parts.entries()) {
      const mark = `${index} ${part.key}`, now = this.now();
      if (!this.since.has(mark)) this.since.set(mark, now);
      if (index < this.done.length) { if (!this.#same(this.done[index], part)) break; continue; } // said differently now: finish() sorts it out
      if (this.failed || !(part.closed || (part.early && !part.grows))) break;
      const wait = (part.closed && !part.early ? CLOSED_MS : part.site && !part.in && !BROWSERS.test(this.front) ? SITE_MS : EARLY_MS) - (now - this.since.get(mark));
      if (wait > 0) { next = wait; break; }
      this.#run(part);
    }
    if (next != null) this.timer = this.setTimer(() => this.heard(this.words), Math.max(5, next));
    return { rest, parts };
  }

  #run(part) {
    this.done.push(part);
    this.chain = this.chain.then(async () => {
      if (this.failed) { part.skipped = true; return; }
      const begun = this.now();
      const result = await this.hands.part(part);
      part.ms = this.now() - begun;
      if (part.site) part.app = this.hands.opened || "";
      if (result.ok) { part.ok = true; this.onStep(part); } else { part.error = result; this.failed = part; }
    });
  }

  // All words are in. Runs what is left and says what remains for the model.
  async finish(words, { spoken = this.spoken } = {}) {
    this.spoken = spoken;
    this.clearTimer(this.timer);
    this.over = true;
    const { parts, rest, text } = this.#read(words, true);
    const extra = [];
    let from = 0;
    while (from < this.done.length && from < parts.length && this.#same(this.done[from], parts[from])) from += 1;
    // Something ran that the finished sentence does not say (a misheard name).
    for (const part of this.done.slice(from)) extra.push(part);
    for (const part of parts.slice(from)) this.#run(part);
    await this.chain;
    const ran = this.done.filter((part) => part.ok && !extra.includes(part));
    let left = rest;
    if (this.failed && !extra.includes(this.failed)) {
      // The rest of the sentence, from the part that did not work on.
      const at = parts.findIndex((part) => part.key === this.failed.key);
      const start = at < 0 ? -1 : text.indexOf(parts[at].text);
      left = start >= 0 ? text.slice(start) : text;
    }
    return { rest: left, ran, extra: extra.filter((part) => part.ok), error: this.failed?.error || null };
  }

  stop() { this.over = true; this.failed = this.failed || { key: "stopped" }; this.clearTimer(this.timer); this.hands.cancel?.(); }
}

module.exports = { Hands, Reflex, oneNamed };
