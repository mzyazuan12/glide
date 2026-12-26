"use strict";

// What live control keeps between runs: its tasks (active, queued, paused,
// done), the notes and results of each, and the few lasting preferences the
// user asked it to remember. One JSON file, written whole and renamed into
// place, readable by the user only. No pictures are ever stored.
//
// A task that was active or waiting when the app closed or crashed comes back
// as paused, with the reason, and runs again only when the user asks.

const fs = require("node:fs");
const path = require("node:path");

const LIMITS = Object.freeze({
  tasks: 300,
  notesPerTask: 20,
  noteCharacters: 300,
  logPerTask: 40,
  didPerTask: 150,
  preferences: 30,
  preferenceCharacters: 4000,
});
const OPEN_STATES = new Set(["active", "queued", "paused"]);
const DAY_MS = 24 * 60 * 60 * 1000;

function line(value, max) {
  return String(value ?? "").replace(/\s+/g, " ").trim().slice(0, max);
}

// A short name for a request: its first sentence, cut at a word.
function titleFrom(request) {
  const first = line(request, 400).split(/(?<=[.!?])\s/)[0].replace(/[.!?]+$/, "");
  if (first.length <= 70) return first;
  const cut = first.slice(0, 70);
  return `${cut.slice(0, Math.max(30, cut.lastIndexOf(" ")))}…`;
}

class LiveTasks {
  constructor({ file = "", retentionDays = 30, now = () => Date.now() } = {}) {
    this.file = file;
    this.retentionDays = retentionDays;
    this.now = now;
    this.data = { version: 1, nextId: 1, tasks: [], preferences: [] };
    this.#load();
  }

  #load() {
    if (!this.file) return;
    let raw;
    try { raw = fs.readFileSync(this.file, "utf8"); } catch { return; }
    let value;
    try { value = JSON.parse(raw); } catch {
      // Keep what cannot be read instead of writing over it.
      try { fs.renameSync(this.file, `${this.file}.unreadable-${this.now()}`); } catch { /* read-only folder */ }
      return;
    }
    const tasks = (Array.isArray(value?.tasks) ? value.tasks : []).filter((task) => Number.isInteger(task?.id) && task.id > 0);
    this.data = {
      version: 1,
      nextId: Math.max(Number(value?.nextId) || 1, 1 + Math.max(0, ...tasks.map((task) => task.id))),
      tasks: tasks.map((task) => ({ notes: [], log: [], reason: "", summary: "", title: "", request: "", ...task })),
      preferences: (Array.isArray(value?.preferences) ? value.preferences : []).filter((item) => item && typeof item.text === "string"),
    };
    for (const task of this.data.tasks) {
      if (task.state !== "active" && task.state !== "queued") continue;
      task.reason = task.state === "active" ? "The app closed while this was running." : "The app closed before this started.";
      task.state = "paused";
      task.ended = "app_closed";
    }
    this.#trim();
  }

  #trim() {
    const oldest = this.now() - this.retentionDays * DAY_MS;
    const kept = this.data.tasks.filter((task) => OPEN_STATES.has(task.state) || !(this.retentionDays > 0) || (task.changed || 0) >= oldest);
    const extra = kept.length - LIMITS.tasks;
    if (extra > 0) {
      const drop = new Set(kept.filter((task) => !OPEN_STATES.has(task.state)).slice(0, extra));
      this.data.tasks = kept.filter((task) => !drop.has(task));
    } else this.data.tasks = kept;
  }

  #save() {
    if (!this.file) return;
    const temp = `${this.file}.${process.pid}.tmp`;
    try {
      fs.mkdirSync(path.dirname(this.file), { recursive: true });
      fs.writeFileSync(temp, JSON.stringify(this.data), { mode: 0o600 });
      fs.renameSync(temp, this.file);
    } catch {
      try { fs.rmSync(temp, { force: true }); } catch { /* nothing to clean */ }
    }
  }

  // ---- tasks

  get(id) { return this.data.tasks.find((task) => task.id === Number(id)) || null; }

  // Newest last. states: one state, an array, or nothing for all.
  list(states = null) {
    const wanted = states == null ? null : new Set([].concat(states));
    return this.data.tasks.filter((task) => !wanted || wanted.has(task.state));
  }

  create({ request, title = "", state = "queued", by = "" }) {
    const at = this.now();
    const task = {
      id: this.data.nextId++, title: line(title, 120) || titleFrom(request), request: String(request || "").trim().slice(0, 4000),
      state, reason: "", summary: "", created: at, changed: at, notes: [], log: [], ...(by ? { by } : {}), // "model": not the words of the user
    };
    this.data.tasks.push(task);
    this.#trim();
    this.#save();
    return task;
  }

  // One task is active at a time: starting one queues the one before it.
  // ended: the run's own word for how it stopped, for a label in the app;
  // reason: the sentence the model reads when the task goes on.
  setState(id, state, { reason = "", summary = null, ended = "" } = {}) {
    const task = this.get(id);
    if (!task) return null;
    if (state === "active") for (const other of this.data.tasks) if (other !== task && other.state === "active") { other.state = "queued"; other.changed = this.now(); }
    if (state === "active") task.begun = this.now();
    task.state = state;
    task.reason = line(reason, 400);
    task.ended = line(ended, 40);
    if (summary != null) task.summary = line(summary, 800);
    task.changed = this.now();
    this.#save();
    return task;
  }

  update(id, { title, request } = {}) {
    const task = this.get(id);
    if (!task) return null;
    if (title != null) task.title = line(title, 120) || task.title;
    if (request != null) task.request = String(request).trim().slice(0, 4000);
    task.changed = this.now();
    this.#save();
    return task;
  }

  // A run ended early: what was still waiting runs only when asked for again.
  pauseQueued(reason) {
    for (const task of this.list("queued")) this.setState(task.id, "paused", { reason });
  }

  nextQueued() { return this.data.tasks.find((task) => task.state === "queued") || null; }

  remove(id) {
    const before = this.data.tasks.length;
    this.data.tasks = this.data.tasks.filter((task) => task.id !== Number(id) || task.state === "active");
    if (this.data.tasks.length === before) return false;
    this.#save();
    return true;
  }

  // Finished tasks go; open ones stay.
  clearFinished() {
    const before = this.data.tasks.length;
    this.data.tasks = this.data.tasks.filter((task) => OPEN_STATES.has(task.state));
    this.#save();
    return before - this.data.tasks.length;
  }

  // ---- notes and log

  note(id, text) {
    const task = this.get(id);
    const value = line(text, LIMITS.noteCharacters);
    if (!task || !value) return false;
    task.notes.push(value);
    if (task.notes.length > LIMITS.notesPerTask) task.notes.shift();
    task.changed = this.now();
    this.#save();
    return true;
  }

  clearNote(id, index = null) {
    const task = this.get(id);
    if (!task) return false;
    if (index == null) task.notes = [];
    else if (task.notes[index - 1] == null) return false;
    else task.notes.splice(index - 1, 1);
    this.#save();
    return true;
  }

  log(id, kind, text) {
    const task = this.get(id);
    const value = line(text, 400);
    if (!task || !value) return;
    task.log.push({ at: this.now(), kind, text: value });
    if (task.log.length > LIMITS.logPerTask) task.log.splice(0, task.log.length - LIMITS.logPerTask);
    this.#save();
  }

  // ---- what can be undone

  // One step that changed something.
  did(id, text) {
    const task = this.get(id);
    if (!task) return;
    task.did = [...(task.did || []), line(text, 200)].slice(-LIMITS.didPerTask);
    this.#save();
  }

  // The last task that ran, when its steps can still be taken back.
  undoable() {
    const last = this.data.tasks.filter((task) => task.begun && task.state !== "active" && task.state !== "queued").sort((a, b) => a.begun - b.begun).at(-1);
    return last && last.by !== "undo" && last.did?.some((step) => !step.startsWith("[")) && !last.undone ? last : null;
  }

  setUndone(id) { const task = this.get(id); if (task) { task.undone = true; this.#save(); } }

  // ---- what the user asked to remember

  preferences() { return this.data.preferences.map((item) => item.text); }

  remember(text) {
    const value = line(text, 400);
    if (!value) return { ok: false, error: "Nothing to remember." };
    if (this.data.preferences.some((item) => item.text.toLowerCase() === value.toLowerCase())) return { ok: true, known: true };
    const used = this.data.preferences.reduce((sum, item) => sum + item.text.length, 0);
    if (this.data.preferences.length >= LIMITS.preferences || used + value.length > LIMITS.preferenceCharacters) {
      return { ok: false, error: "The memory is full; forget a line first." };
    }
    this.data.preferences.push({ text: value, at: this.now() });
    this.#save();
    return { ok: true };
  }

  forget(index) {
    if (!this.data.preferences[index - 1]) return false;
    this.data.preferences.splice(index - 1, 1);
    this.#save();
    return true;
  }

  // ---- looking back

  // Tasks whose words match, best first: [{ task, line }].
  search(words, { limit = 6, except = null } = {}) {
    const wanted = line(words, 200).toLowerCase().split(/[^\p{L}\p{N}]+/u).filter((word) => word.length > 1);
    if (!wanted.length) return [];
    const found = [];
    for (const task of this.data.tasks) {
      if (task.id === except) continue;
      const lines = [task.title, task.request, task.summary, ...task.notes, ...task.log.map((entry) => entry.text)].filter(Boolean);
      let score = 0;
      let best = { hits: 0, text: task.summary || task.title };
      for (const text of lines) {
        const lower = text.toLowerCase();
        const hits = wanted.filter((word) => lower.includes(word)).length;
        score += hits;
        if (hits > best.hits) best = { hits, text };
      }
      if (best.hits) found.push({ task, line: best.text, score: best.hits * 100 + score, at: task.changed });
    }
    return found.sort((a, b) => b.score - a.score || b.at - a.at).slice(0, limit).map(({ task, line: text }) => ({ task, line: text }));
  }
}

module.exports = { LiveTasks, titleFrom };
