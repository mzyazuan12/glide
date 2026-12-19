"use strict";

// Turns streamed text deltas into complete lines as soon as each newline
// arrives. Hidden reasoning tags are dropped so they never reach the parser.

class LineStream {
  constructor() {
    this.buffer = "";
    this.inThink = false;
  }

  push(delta) {
    this.buffer += String(delta ?? "");
    const lines = [];
    let index;
    while ((index = this.buffer.indexOf("\n")) >= 0) {
      const line = this.buffer.slice(0, index);
      this.buffer = this.buffer.slice(index + 1);
      const kept = this.#filter(line);
      if (kept != null) lines.push(kept);
    }
    return lines;
  }

  // The line being written, before its newline.
  get open() {
    return this.inThink || /^\s*</.test(this.buffer) ? "" : this.buffer;
  }

  flush() {
    const rest = this.buffer;
    this.buffer = "";
    if (!rest.trim()) return [];
    const kept = this.#filter(rest);
    return kept == null ? [] : [kept];
  }

  #filter(line) {
    const trimmed = line.trim();
    if (/^<think>/i.test(trimmed)) {
      this.inThink = !/<\/think>/i.test(trimmed);
      return null;
    }
    if (this.inThink) {
      if (/<\/think>/i.test(trimmed)) this.inThink = false;
      return null;
    }
    return line;
  }
}

module.exports = { LineStream };
