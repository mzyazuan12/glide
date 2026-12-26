"use strict";

// The conversation with the model. It goes on from one task to the next, so "the second
// one" or "do the same in Safari" have something to mean. Its rules never change: a tool
// that is opened before anybody asks has them already, and they are read from a cache.
//
// Beside it runs a log of what was asked, done and said. When the pictures have filled the
// conversation, a fresh one starts from that log: nothing of the task is lost, and no model
// is asked to sum it up.

const PICTURE_TOKENS = 1400;
const FULL = 80000;   // tokens: from here on every answer takes noticeably longer
const ROOMY = 25000;  // between two tasks nobody waits: more than this is shortened then
const LOG_CHARS = 14000;
const TASKS_KEPT = 12;

const isPicture = (part) => part.type === "image_url";
const tokensOf = (content) => [].concat(content).reduce((sum, part) => sum + (isPicture(part) || part.data ? PICTURE_TOKENS : (part.text ?? part).length / 3.5), 0);

class Talk {
  // keeps: the tool on the other side holds the conversation, pictures and all.
  constructor({ system = "", keeps = false, pictures = 8, full = FULL } = {}) {
    Object.assign(this, { system, keeps, pictures, full });
    this.turns = [];       // { user, reply, size }
    this.log = [];         // { task, kind, text }; kind: user, did, not, note, say, end
    this.told = new Set(); // the apps whose shortcuts it has been told
    this.before = "";
    this.conversation = Symbol("conversation"); // stays the same until it begins afresh
  }

  // What was done before this program started, from the task list on disk.
  recall(tasks) {
    for (const { id, request, state, summary, reason } of tasks.slice(-TASKS_KEPT)) {
      this.note(id, "user", request);
      this.note(id, "end", `${state}: ${summary || reason}`);
    }
    this.afresh();
  }

  note(task, kind, text) {
    const last = this.log.at(-1), words = String(text || "").replace(/\s+/g, " ").trim();
    if (!words) return;
    if (kind === "did" && last?.kind === "did" && last.task === task) last.text += `; ${words}`;
    else this.log.push({ task, kind, text: words });
  }

  forget(task) { this.log = this.log.filter((one) => one.task !== task); }

  get size() { return this.turns.reduce((sum, turn) => sum + turn.size, tokensOf(this.system)); }
  get isFull() { return this.size > this.full; }
  get isRoomy() { return this.size < ROOMY; }

  // A new conversation that knows what happened.
  afresh() {
    this.turns = [];
    this.conversation = Symbol("conversation");
    this.told.clear();
    const history = this.#history();
    this.before = history ? `Your work with this user so far, oldest first, from your own log. Words like "it", "that one", "the same" or "again" may mean something from here. Nothing of it is to be done again unless asked.\n${history}\n\n` : "";
  }

  #history() {
    const ids = [...new Set(this.log.map(({ task }) => task))].slice(-TASKS_KEPT), now = ids.at(-1);
    this.log = this.log.filter(({ task }) => ids.includes(task));
    const heads = { user: "The user", did: "You did", not: "Did not work", note: "You noted", say: "You said", end: "It ended" };
    const lines = this.log.filter(({ task, kind }) => task === now || kind === "user" || kind === "end" || kind === "say").map(({ task, kind, text }) => ({ task, kind, line: `${heads[kind]}: ${text.slice(0, kind === "user" ? 4000 : 1200)}` }));
    // The oldest goes first, but never what the user wants now.
    let length = lines.reduce((sum, { line }) => sum + line.length + 1, 0);
    return lines.filter(({ task, kind, line }) => { if (length <= LOG_CHARS || task === now && kind === "user") return true; length -= line.length + 1; return false; }).map(({ line }) => line).join("\n");
  }

  // What is sent for this message. now: { user, reply }, the one that is still being carried out. Older pictures
  // go in one step, not one with every message: whatever is changed has to be read again by the service.
  messages(content, now = null) {
    const turns = [...this.#before(now?.user), ...(now ? [now] : [])], user = { role: "user", content: this.turns.length || !this.before ? content : [{ type: "text", text: this.before }, ...content] };
    if (!this.keeps) this.#thin(user);
    return [{ role: "system", content: this.system }, ...turns.flatMap((turn) => [turn.user, { role: "assistant", content: turn.reply || "look" }]), user];
  }

  #thin(user) {
    const count = (one) => one.content.filter(isPicture).length;
    if (this.turns.reduce((sum, turn) => sum + count(turn.user), count(user)) <= this.pictures) return;
    let left = Math.ceil(this.pictures / 2) - count(user);
    for (const turn of [...this.turns].reverse()) {
      if (!count(turn.user) || (left -= count(turn.user)) >= 0) continue;
      turn.user = { role: "user", content: [...turn.user.content.filter((part) => !isPicture(part)), { type: "text", text: "[older picture omitted]" }] };
      turn.size = tokensOf(turn.user.content) + turn.reply.length / 3.5;
    }
  }

  // Of an answer to half a sentence the first part may stand there already.
  #before(user) { return user && this.turns.at(-1)?.of === user ? this.turns.slice(0, -1) : this.turns; }

  push(user, reply) {
    this.turns = [...this.#before(user), { user, reply, size: tokensOf(user.content) + reply.length / 3.5, of: user }];
    // The tool has the pictures, and here they would only take up memory. The newest may be news to one of its conversations.
    const old = this.turns.at(-2);
    if (old) Object.assign(old, { of: null, ...(this.keeps ? { user: { role: "user", content: old.user.content.filter((part) => !isPicture(part)) } } : {}) });
  }
}

module.exports = { Talk, FULL, tokensOf };
