"use strict";
// A desk that only writes down what it is asked, for the field-*.test.js files. Nothing is started or touched.
// GLIDE=folder tests another copy of Glide than the one these files lie in.
const path = require("node:path"), { EventEmitter } = require("node:events");
const REPO = path.resolve(process.env.GLIDE || path.join(__dirname, "..")), src = (name) => require(path.join(REPO, "src", name));
const wait = (ms) => new Promise((r) => setTimeout(r, ms));
const { LiveControlSession } = src("loop"), picture = { w: 1280, h: 800 };
class Desk extends EventEmitter {
  constructor(elements = [], more = {}) { super(); Object.assign(this, { elements, requests: [], clock: 0, picture, display: { x: 0, y: 0, w: 1280, h: 800 }, layout: [], still: false, seen: [], frame: { seq: 1, t: 0, path: null, change: 0.5, receivedAt: Date.now() } }, more); }
  async start() { return { picture }; }
  arm() {} cancel() {} stop() {} linger() {}
  latestFrame() { return this.frame; }
  async waitForFrame() { this.clock += 1; return (this.frame = this.still ? { ...this.frame, receivedAt: Date.now() } : { ...this.frame, seq: this.frame.seq + 1, t: this.clock, receivedAt: Date.now() }); }
  async request(payload) { this.requests.push(payload); if (payload.op === "sleep") await wait(payload.ms); if (this.answer) { const a = this.answer(payload); if (a) return a; } return { ok: true, t: ++this.clock }; }
  async openApp(name) { this.requests.push({ op: "openApp", name }); return { ok: true }; }
  async review(what) { this.seen.push(what); return what.approve ? (this.yes ? { ok: true, result: "continue" } : { ok: false, code: "not_approved" }) : { ok: true, result: "elapsed" }; }
  async decide() { return { ok: true }; }
  async paste(text) { this.requests.push({ op: "paste", text }); return { ok: true, t: ++this.clock }; }
  toPoint(x, y) { return { x, y }; } toPicture(p) { return p; } pointsPerPixel() { return 1; }
  async tree() { return { ok: true, app: "Safari", elements: typeof this.elements === "function" ? this.elements() : this.elements }; }
  async words() { return { ok: true, lines: typeof this.lines === "function" ? this.lines() : this.lines || [] }; }
  async axAt(x, y) { if (this.private) return { ok: false, code: "private_app", app: this.private }; const all = typeof this.elements === "function" ? this.elements() : this.elements; const e = all.find(({ frame: f }) => x >= f.x && x <= f.x + f.w && y >= f.y && y <= f.y + f.h); return { ok: true, element: e || { role: "AXGroup" } }; }
  async focus() { if (this.private) return { ok: false, code: "private_app", app: this.private }; return { ok: true, app: this.app || "Safari", focused: this.focused || { role: "AXTextField" }, ...(this.defaultButton ? { defaultButton: this.defaultButton } : {}) }; }
}
const thing = (role, title, x = 100, y = 100, more = {}) => ({ role: `AX${role}`, label: title, title, frame: { x, y, w: 80, h: 24 }, ...more });
const brain = (...replies) => { const calls = []; return { calls, checksWords: true, told: (i) => (calls[i]?.at(-1).content || []).filter((p) => p.type === "text").map((p) => p.text).join("\n"), async *stream({ messages }) { calls.push(messages); const reply = replies[Math.min(calls.length, replies.length) - 1]; for (const line of String(reply).split("\n")) yield { text: `${line}\n` }; } }; };
async function go(desk, model, { task = "do it", ...options } = {}) {
  const { wordsJudge } = src("safety"), events = [];
  const session = new LiveControlSession({ desk, model, judge: wordsJudge, onEvent: (e) => { events.push(e); if (options.says && e.type === "action" && !session.spoke) { session.spoke = true; setImmediate(() => session.steer(options.says, { spoken: true })); } if (e.type === "question") setTimeout(() => session.steer(options.answer || "No", { spoken: options.spoken === true }), 5); }, options: { maxSeconds: 15, maxReplies: 6, resumeAfterMs: 20, landMs: 5, settleMs: 1, ...options } });
  const result = await session.run({ task }); return { ...result, events, asked: events.filter((e) => e.type === "question").map((e) => e.text), session };
}
const clicks = (desk) => { let at = null; const out = []; for (const one of desk.requests) { if (one.op === "move") at = [Math.round(one.x), Math.round(one.y)]; if (one.op === "click") out.push(at); } return out; };
module.exports = { REPO, src, Desk, thing, brain, go, clicks, wait, picture };
