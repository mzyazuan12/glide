"use strict";

// Turns streamed text deltas into complete lines as soon as each newline
// arrives. Hidden reasoning tags are dropped so they never reach the parser.

const { VERBS } = require("./grammar");

// Some models write a command as the tool call they were trained on: <invoke name="run"><parameter name="command">ls</parameter></invoke>,
// and some put marks of their own round the names of the tags (<｜｜DSML｜｜ invoke …>). It is the command it names all the same.
const MARK = String.raw`(?:｜[^<>\n]{0,20}｜\s*|\w+:)?`;
const tagOf = (names, close = "/?") => new RegExp(`<(${close})${MARK}(${names})\\b([^<>]*)>?`, "i");
const TAG = tagOf("function_calls|tool_calls?|calls|tool_use|invoke|parameter|command");
const STARTS = new RegExp(`^\\s*${TAG.source}`, "i"), ENDS = new RegExp(`${tagOf("parameter|command|invoke", "/").source}\\s*$`, "i");
const MARKED = /<\/?｜[^<>\n]{0,20}｜.*$/; // nobody wants these typed, nor what is left of one that was cut off
const TYPES = /^\s*(?:text|paste|replace|run|note|say|done|fail)\b/i;
// These take one text. What a call says beside it, a description or a time limit, is no part of it.
const ONE = /^(?:text|paste|run|note|say|done|fail)$/i, ITS = /^(?:command|cmd|code|script|text|content|message|summary|input|value)$/i;
const nameIn = (attributes) => /\bname\s*=\s*["']?([\w.-]+)/.exec(attributes)?.[1] || "";

function callOf(line) {
  if (!/^\s*\{.*"name".*\}\s*$/.test(line)) return null;
  try { const { name, arguments: given } = JSON.parse(line); return typeof name === "string" && given && typeof given === "object" ? { name, values: Object.entries(given).map(([key, text]) => ({ key, text: String(text) })) } : null; } catch { return null; }
}

class LineStream {
  constructor() {
    this.buffer = "";
    this.inThink = false;
    this.call = null; // the tool call being written: { name, values: [{ key, text }] }
    this.value = null; // the parameter being written: { tag, key, text }
  }

  push(delta) {
    this.buffer += String(delta ?? "");
    const lines = [];
    let index;
    while ((index = this.buffer.indexOf("\n")) >= 0) {
      const line = this.buffer.slice(0, index);
      this.buffer = this.buffer.slice(index + 1);
      lines.push(...this.#filter(line));
    }
    return lines;
  }

  // The line being written, before its newline.
  get open() {
    return this.inThink || this.call || this.value || /^\s*</.test(this.buffer) ? "" : this.buffer;
  }

  // Whether something is there that is not a whole line or a whole call yet.
  get unfinished() {
    return !this.inThink && Boolean(this.call || this.value || this.buffer.trim());
  }

  flush() {
    const rest = this.buffer;
    this.buffer = "";
    const lines = rest.trim() ? this.#filter(rest) : [];
    // Cut off in the middle of a parameter, a call is half a command: rm ~/old in place of rm ~/old.txt.
    if (this.value) this.value = this.call = null;
    return [...lines, ...this.#called()];
  }

  #filter(line) {
    const trimmed = line.trim();
    if (/^<think>/i.test(trimmed)) {
      this.inThink = !/<\/think>/i.test(trimmed);
      return [];
    }
    if (this.inThink) {
      if (/<\/think>/i.test(trimmed)) this.inThink = false;
      return [];
    }
    if (this.call || this.value || STARTS.test(line) || MARKED.test(line) || ENDS.test(line) && !TYPES.test(line)) return this.#unwrap(line);
    this.call = callOf(line);
    return this.call ? this.#called() : [line];
  }

  // The lines that are complete with this one. Within a parameter only its own closing tag counts.
  #unwrap(line) {
    const lines = [];
    for (let rest = line; rest;) {
      const tag = (this.value ? tagOf(this.value.tag, "/") : TAG).exec(rest), words = tag ? rest.slice(0, tag.index) : rest;
      if (this.value) this.value.text += words;
      else if (words.replace(MARKED, "").trim()) { const text = words.replace(MARKED, "").trim(); if (this.call) this.call.values.push({ key: "", text }); else lines.push(text); }
      if (!tag) break;
      const [whole, closes, name, attributes] = tag;
      rest = rest.slice(tag.index + whole.length);
      if (/^(?:parameter|command)$/i.test(name)) {
        if (!closes) this.value = { tag: name, key: nameIn(attributes) || name, text: "" };
        else if (this.value) {
          const text = this.value.text.replace(/^\n|\n$/g, "");
          if (this.call) this.call.values.push({ key: this.value.key, text }); else lines.push(...text.split("\n"));
          this.value = null;
        }
      } else {
        lines.push(...this.#called());
        if (!closes && /^(?:invoke|tool_use)$/i.test(name)) this.call = { name: nameIn(attributes), values: [] };
      }
    }
    if (this.value) this.value.text += "\n";
    return lines;
  }

  // A tool with the name of a command is that command, any other one only holds commands.
  #called() {
    const call = this.call;
    this.call = null;
    if (!call) return [];
    if (!VERBS.includes(call.name.toLowerCase())) return call.values.flatMap(({ text }) => text.split("\n"));
    const its = ONE.test(call.name) ? [call.values.find(({ key }) => ITS.test(key)) || call.values[0]].filter(Boolean) : call.values;
    return [[call.name, ...its.map(({ text }) => text)].join(" ")];
  }
}

module.exports = { LineStream };
