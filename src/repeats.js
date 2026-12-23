"use strict";

// Screen changes are not permission to do something twice. Track successful
// actions in memory for a task, before the next line can touch the desktop.
const { riskyWord } = require("./safety");
const { appName } = require("./launch");

const numbers = "zero one two three four five six seven eight nine ten eleven twelve thirteen fourteen fifteen sixteen seventeen eighteen nineteen twenty".split(" ");
function count(word) {
  const n = numbers.indexOf(word);
  return Math.min(100, Math.max(1, n >= 0 ? n : /^\d+$/.test(word) ? Number(word) : 1));
}

// Only the user's request can raise a limit. A number in a URL, a screenshot
// or the model's own explanation cannot authorize extra closes.
function allowance(task, kind) {
  const text = task.toLowerCase().trim();
  if (/\b(?:not|never|don't|avoid|except)\b/.test(text)) return 1;
  if (kind === "close" || kind === "new tab") {
    const match = kind === "close"
      ? /\bclose (?:the )?(\w+) (?:tabs|windows)\b/.exec(text)
      : /\b(?:open|create|make) (\w+) (?:new )?tabs\b/.exec(text);
    return match ? count(match[1]) : 1;
  }
  if (kind === "click" && /\bdouble[ -]?click\b/.test(text)) return 2;
  if (kind === "return" && /\bpress (?:enter|return) twice\b/.test(text)) return 2;
  const verbs = { click: /\b(click|tap|press)\b/, key: /\b(press|hit|tap)\b/, text: /\b(type|paste|write)\b/, scroll: /\bscroll\b/ };
  if (!verbs[kind]?.test(text)) return 1;
  const times = /\b(?:(\w+) times|twice)\b/.exec(text);
  return times ? count(times[1] || "two") : 1;
}

const modifier = (key) => ({ command: "cmd", control: "ctrl", option: "alt" })[key] || key;
const modifiers = new Set(["cmd", "ctrl", "shift", "alt", "fn"]);
const navigation = new Set(["left", "right", "up", "down", "tab", "page_up", "page_down", "home", "end"]);

function describe(a, { held, point, label, input }) {
  switch (a.op) {
    case "key":
    case "hold": {
      const keys = a.keys || [a.key];
      const key = keys.at(-1);
      if (modifiers.has(modifier(key))) return null;
      const mods = new Set([...(a.mods || []), ...keys.slice(0, -1), ...held].map(modifier).filter(m => modifiers.has(m)));
      const command = mods.has("cmd") || mods.has("ctrl");
      if ((command && (key === "w" || key === "q")) || (key === "f4" && mods.has("alt"))) {
        return { kind: "close", whole: key !== "w" || mods.has("shift") || mods.has("alt") };
      }
      if (command && key === "t" && !mods.has("shift")) return { kind: "new tab" };
      if (key === "delete" || key === "forward_delete") return { kind: "delete" };
      if (key === "return") return { kind: "return", id: input };
      if (navigation.has(key) || (command && ["a", "l", "c", "f"].includes(key))) return { kind: "navigation", id: key };
      return { kind: "key", id: [...mods].sort().concat(key).join("+") };
    }
    case "window": return a.place === "close" ? { kind: "close", whole: true } : { kind: "window", id: a.place || JSON.stringify([a.from, a.to]) };
    case "text":
    case "paste": return { kind: "text", id: a.text.normalize().trim() };
    case "open": return { kind: "open", id: (appName(a.name) || a.name.trim()).toLowerCase() };
    case "system": return { kind: "system", id: a.name };
    case "drag": return { kind: "drag", id: JSON.stringify([a.from, a.to]) };
    case "scroll": return { kind: "scroll", id: [Math.sign(a.dx), Math.sign(a.dy)].join(",") };
    case "click": {
      const name = label || a.words || "";
      if (/^close (?:all|window)\b/i.test(name)) return { kind: "close", whole: true };
      if (/^(?:close\b|AXCloseButton)/i.test(name) || a.button === "middle") return { kind: "close" };
      if (/^new tab\b/i.test(name)) return { kind: "new tab" };
      const risk = riskyWord(name);
      if (risk) return { kind: "button", id: risk };
      return { kind: "click", id: a.button, point };
    }
    default: return null;
  }
}

class RepeatGuard {
  constructor() {
    this.seen = [];
    this.input = 0;
  }

  async run(action, context, execute) {
    const effect = describe(action, { ...context, input: this.input });
    if (!effect) return execute();
    const { kind, id, point } = effect;
    if (effect.whole && /\btabs?\b/i.test(context.task) && !/\b(?:quit|exit|windows?)\b/i.test(context.task)) {
      return { ok: false, code: "repeat_blocked", error: "Stopped a window or app shortcut because you asked about a tab." };
    }
    const previous = this.seen.find(item => item.kind === kind && item.id === id &&
      (!point || !item.point || Math.hypot(point.x - item.point.x, point.y - item.point.y) <= 8));
    const used = previous?.count || 0;
    let limit = allowance(context.task, kind === "navigation" ? "key" : kind);
    // Scrolling through results is normal, but bound an unrequested loop.
    if (["scroll", "navigation"].includes(kind) && limit === 1 && !/\b(?:once|one time)\b/i.test(context.task)) limit = 6;
    // Double-clicking a file is one gesture. On a close or submit button,
    // two clicks can affect two different items.
    const n = action.count || 1;
    if (kind === "click" && !used && limit === 1 && !/\b(?:once|one time|single[ -]?click|close|delete|submit|send|buy|pay)\b/i.test(context.task)) limit = n;
    if (used + n > limit) {
      const description = {
        close: "closing another tab or window", "new tab": "opening another tab",
        text: "entering the same text again", return: "pressing Return again",
        delete: "deleting again", click: "clicking the same spot again",
        key: "pressing the same key again", button: "pressing that button again",
      }[kind] || "repeating that action";
      return { ok: false, code: "repeat_blocked", error: used ? "Stopped before " + description + ". Ask again if you want another." : "Stopped a multiple click on a sensitive control." };
    }
    const result = await execute();
    // A timeout can arrive after the effect. Treat a lost acknowledgement
    // as uncertain instead of allowing an automatic second close or submit.
    if (result?.ok === false && ["timeout", "helper_exited"].includes(result.code) &&
        ["close", "new tab", "delete", "return", "button", "click", "text"].includes(kind)) {
      return { ok: false, code: "repeat_blocked", error: "The app did not confirm that action. Check the result before trying again." };
    }
    if (result?.ok !== false) {
      if (previous) previous.count += n;
      else this.seen.push({ ...effect, count: n });
      if (kind === "text") this.input += 1;
    }
    return result;
  }
}

module.exports = { RepeatGuard };
