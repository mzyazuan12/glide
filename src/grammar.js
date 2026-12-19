"use strict";

// The live-control command language: one command per line, written by the
// model while it watches the screen. Every line is parsed on its own the
// moment it is complete, so the first action runs while the model is still
// writing the rest. Coordinates are pixels of the latest picture.
//
// Pure: no I/O. parseLine(text, { picture }) -> { kind, ... } | { error }.

const BUTTONS = new Set(["left", "right", "middle"]);
const SPEED_WORDS = new Map([["fast", Infinity], ["instant", Infinity], ["balanced", null], ["slow", 400], ["deliberate", 400]]);
const MAX_TEXT = 2000;
const MAX_SLEEP_MS = 10000;
const MAX_HOLD_MS = 10000;

const GRAMMAR_HELP = [
  "move X,Y [SPEED]      pointer to picture pixel X,Y (SPEED: fast, slow or pixels per second)",
  "move +DX,-DY          pointer by an offset in picture pixels",
  "nudge DX,DY           raw mouse delta in points (games that lock the pointer)",
  "click [X,Y] [right|middle] [x2|x3]",
  "double X,Y            double-click",
  "down [left|right|middle] / up [button]",
  "drag X1,Y1 X2,Y2 [MS]",
  "scroll DY [at X,Y]    scroll down by DY picture pixels (negative scrolls up)",
  "scroll DX,DY [at X,Y] scroll both ways, x first like every other pair",
  "key COMBO             tap a key or chord: key enter, key cmd+t, key shift+tab",
  "hold KEY [MS]         keep a key down (released after MS if given)",
  "let KEY               let a held key go",
  "release               let every held key and button go",
  "text LITERAL          type the rest of the line exactly (\\n for Enter, \\t for Tab)",
  "sleep MS              wait",
  "wait until T          wait until monotonic time T (seconds, from the message header)",
  "confirm MS X,Y LABEL  show the user what you are about to do at X,Y for MS ms before doing it",
  "peek N                show display N (from the header) large in the next picture",
  "point X,Y [COLOR] : TEXT          point the user at the thing at X,Y: outlines that control and puts TEXT beside it",
  "label X,Y [COLOR] : TEXT          free text with its top-left corner at X,Y (ink: the user sees it, you do not)",
  "arrow X1,Y1 X2,Y2 [COLOR] / line X1,Y1 X2,Y2 [COLOR]",
  "circle X,Y R [COLOR] / rect X1,Y1 X2,Y2 [COLOR]",
  "erase [ID]            remove ink (all when no ID); add id NAME to any ink line to name it",
  "look                  stop this reply and wait for the next picture",
  "note TEXT             keep a short note across pictures",
  "say TEXT              one short line to the user",
  "done TEXT             the task is finished: what you did",
  "fail TEXT             you cannot finish: why",
  "# TEXT                a private comment (ignored)",
].join("\n");

function finite(value) {
  return typeof value === "number" && Number.isFinite(value);
}

function parseNumber(token) {
  if (!/^[+-]?(?:\d+(?:\.\d+)?|\.\d+)$/.test(String(token || ""))) return NaN;
  return Number(token);
}

// "X,Y" or "X, Y" (already joined). Signed parts mark an offset.
function parsePair(token) {
  const match = /^([+-]?(?:\d+(?:\.\d+)?|\.\d+))\s*,\s*([+-]?(?:\d+(?:\.\d+)?|\.\d+))$/.exec(String(token || "").trim());
  if (!match) return null;
  return {
    x: Number(match[1]),
    y: Number(match[2]),
    relative: /^[+-]/.test(match[1]) || /^[+-]/.test(match[2]),
  };
}

// Joins "640, 300" written with a space into one token.
function tokenize(rest) {
  const raw = String(rest || "").trim().replace(/\s*,\s*/g, ",");
  return raw ? raw.split(/\s+/) : [];
}

function inPicture(point, picture) {
  if (!picture || !finite(picture.w) || !finite(picture.h)) return true;
  return point.x >= 0 && point.y >= 0 && point.x <= picture.w && point.y <= picture.h;
}

function absolutePoint(token, picture, what = "point") {
  const pair = parsePair(token);
  if (!pair) return { error: `Expected X,Y for the ${what}, got "${token ?? ""}".` };
  if (pair.relative) return { error: `The ${what} must be absolute picture coordinates (no + or -).` };
  if (!inPicture(pair, picture)) return { error: `${pair.x},${pair.y} is outside the picture (${picture.w}x${picture.h}).` };
  return { point: { x: pair.x, y: pair.y } };
}

function parseButton(tokens) {
  const found = tokens.find((token) => BUTTONS.has(token.toLowerCase()));
  return found ? found.toLowerCase() : "left";
}

function unescapeText(text) {
  return String(text).replace(/\\(n|t|\\)/g, (match, code) => (code === "n" ? "\n" : code === "t" ? "\t" : "\\"));
}

function parseLine(line, { picture = null } = {}) {
  const text = String(line ?? "").replace(/\r$/, "");
  const trimmed = text.trim();
  if (!trimmed || trimmed.startsWith("#") || trimmed.startsWith("//") || /^```/.test(trimmed)) return { kind: "skip" };
  // Models sometimes bullet or number their lines.
  const body = trimmed.replace(/^(?:[-*•]\s+|\d+[.)]\s+)/, "");
  const match = /^([A-Za-z]+)(?:\s+([\s\S]*))?$/.exec(body);
  if (!match) return { error: `Not a command: "${trimmed.slice(0, 80)}". Start each line with a command.` };
  const verb = match[1].toLowerCase();
  const restRaw = match[2] ?? "";
  const tokens = tokenize(restRaw);

  switch (verb) {
    case "move": case "moveto": case "mouse": {
      if (!tokens.length) return { error: "Use move X,Y [SPEED] or move +DX,-DY." };
      const pair = parsePair(tokens[0]);
      if (!pair) return { error: `Use move X,Y with two numbers, got "${tokens[0]}".` };
      let speed = null;
      if (tokens[1]) {
        const word = tokens[1].toLowerCase();
        if (SPEED_WORDS.has(word)) speed = SPEED_WORDS.get(word);
        else {
          const value = parseNumber(tokens[1]);
          if (!(value >= 1)) return { error: "SPEED must be fast, slow, or at least 1 pixel per second." };
          speed = value;
        }
      }
      if (pair.relative) return { kind: "action", op: "moveBy", dx: pair.x, dy: pair.y, speed };
      if (!inPicture(pair, picture)) return { error: `${pair.x},${pair.y} is outside the picture (${picture.w}x${picture.h}). Use picture coordinates.` };
      return { kind: "action", op: "move", x: pair.x, y: pair.y, speed };
    }
    case "nudge": {
      const pair = parsePair(tokens[0]);
      if (!pair) return { error: "Use nudge DX,DY." };
      if (Math.abs(pair.x) > 4000 || Math.abs(pair.y) > 4000) return { error: "nudge is too large; use smaller steps." };
      return { kind: "action", op: "nudge", dx: pair.x, dy: pair.y };
    }
    case "click": case "rightclick": case "double": case "doubleclick": case "dblclick": {
      let point = null;
      const rest = [...tokens];
      if (rest[0] && parsePair(rest[0])) {
        const result = absolutePoint(rest.shift(), picture, "click");
        if (result.error) return result;
        point = result.point;
      }
      let count = verb.startsWith("d") ? 2 : 1;
      const times = rest.find((token) => /^x[123]$/i.test(token));
      if (times) count = Number(times.slice(1));
      const button = verb === "rightclick" ? "right" : parseButton(rest);
      const unknown = rest.filter((token) => !BUTTONS.has(token.toLowerCase()) && !/^x[123]$/i.test(token));
      if (unknown.length) return { error: `Unexpected "${unknown[0]}" in click. Use click [X,Y] [right|middle] [x2].` };
      return { kind: "action", op: "click", point, button, count };
    }
    case "down": case "up": {
      const unknown = tokens.filter((token) => !BUTTONS.has(token.toLowerCase()));
      if (unknown.length) return { error: `Use ${verb} [left|right|middle].` };
      return { kind: "action", op: verb, button: parseButton(tokens) };
    }
    case "drag": {
      const from = absolutePoint(tokens[0], picture, "drag start");
      if (from.error) return from;
      const to = absolutePoint(tokens[1], picture, "drag end");
      if (to.error) return to;
      const ms = tokens[2] != null ? parseNumber(tokens[2]) : 250;
      if (!(ms >= 0 && ms <= 5000)) return { error: "Drag time must be 0 to 5000 ms." };
      return { kind: "action", op: "drag", from: from.point, to: to.point, ms };
    }
    case "scroll": {
      const amounts = /^([+-]?\d+(?:\.\d+)?)(?:,([+-]?\d+(?:\.\d+)?))?$/.exec(tokens[0] || "");
      if (!amounts) return { error: "Use scroll DY, or scroll DX,DY with pixel amounts (positive DY scrolls down)." };
      let at = null;
      if (tokens[1]) {
        if (tokens[1].toLowerCase() !== "at") return { error: "Use scroll DY [at X,Y]." };
        const result = absolutePoint(tokens[2], picture, "scroll");
        if (result.error) return result;
        at = result.point;
      }
      // One number is vertical; a pair is X,Y like every other pair (models
      // wrote "scroll 0,3000" meaning down when pairs were DY,DX).
      const dy = amounts[2] != null ? Number(amounts[2]) : Number(amounts[1]);
      const dx = amounts[2] != null ? Number(amounts[1]) : 0;
      if (Math.abs(dy) > 20000 || Math.abs(dx) > 20000) return { error: "Scroll amount is too large." };
      return { kind: "action", op: "scroll", dy, dx, at };
    }
    case "key": case "press": case "hotkey": {
      const combo = restRaw.trim().toLowerCase();
      if (!combo || /\s/.test(combo.replace(/\s*\+\s*/g, "+"))) return { error: "Use key COMBO, such as key enter or key cmd+shift+t (one chord per line)." };
      const parts = combo.replace(/\s*\+\s*/g, "+").split("+").filter(Boolean);
      const key = parts.pop();
      const mods = parts.map((part) => normalizeModifier(part));
      if (mods.some((mod) => !mod)) return { error: `Unknown modifier in "${combo}". Use cmd, ctrl, alt, shift or fn.` };
      if (!key) return { error: "key needs a key after the modifiers." };
      return { kind: "action", op: "key", key: normalizeKey(key), mods };
    }
    case "hold": {
      const key = tokens[0];
      if (!key) return { error: "Use hold KEY [MS]." };
      let ms = null;
      if (tokens[1] != null) {
        ms = parseNumber(tokens[1]);
        if (!(ms >= 0 && ms <= MAX_HOLD_MS)) return { error: `Hold time must be 0 to ${MAX_HOLD_MS} ms.` };
      }
      return { kind: "action", op: "hold", key: normalizeKey(key.toLowerCase()), ms };
    }
    case "let": case "unhold": case "keyup": {
      if (!tokens[0]) return { error: "Use let KEY." };
      return { kind: "action", op: "let", key: normalizeKey(tokens[0].toLowerCase()) };
    }
    case "release": {
      if (tokens.length) return { error: "release takes no arguments; it lets every held key and button go." };
      return { kind: "action", op: "release" };
    }
    case "text": case "type": case "write": {
      // Everything after the first space, exactly; quotes around it are kept off.
      let value = /^\S+\s([\s\S]*)$/.exec(body)?.[1] ?? "";
      if (/^"[\s\S]*"$/.test(value) && value.length >= 2) value = value.slice(1, -1);
      if (!value) return { error: "text needs the characters to type after it." };
      if (value.length > MAX_TEXT) return { error: `text is limited to ${MAX_TEXT} characters per line.` };
      return { kind: "action", op: "text", text: unescapeText(value) };
    }
    case "wait":
    case "sleep": {
      if (verb === "wait" && /^until$/i.test(tokens[0] || "")) {
        const at = parseNumber(tokens[1]);
        if (!(at >= 0)) return { error: "Use wait until T with the monotonic time in seconds from the header." };
        return { kind: "action", op: "waitUntil", at };
      }
      const ms = tokens[0] != null ? parseNumber(tokens[0].replace(/ms$/i, "")) : 300;
      if (!(ms >= 0 && ms <= MAX_SLEEP_MS)) return { error: `Use sleep MS with 0 to ${MAX_SLEEP_MS} ms.` };
      return { kind: "action", op: "sleep", ms };
    }
    case "confirm": case "review": {
      const ms = parseNumber(tokens[0]);
      if (!(ms >= 500 && ms <= 15000)) return { error: "Use confirm MS X,Y LABEL with MS from 500 to 15000." };
      const at = absolutePoint(tokens[1], picture, "confirm");
      if (at.error) return at;
      const label = restRaw.trim().replace(/^\S+\s+\S+\s*/, "").slice(0, 120);
      return { kind: "action", op: "review", ms, point: at.point, label: label || "About to act here" };
    }
    case "peek": {
      const index = parseNumber(tokens[0]);
      if (!(Number.isInteger(index) && index >= 0 && index <= 16)) return { error: "Use peek N with a display number from the header (0 follows the pointer again)." };
      return { kind: "action", op: "peek", index };
    }
    case "point": case "highlight": case "label": case "arrow": case "line": case "circle": case "rect": case "box": case "erase":
      return parseInk(verb, restRaw, picture);
    case "look": case "observe": case "refresh":
      return { kind: "look" };
    case "note":
      return restRaw.trim() ? { kind: "note", text: restRaw.trim().slice(0, 300) } : { error: "note needs text." };
    case "say": case "tell":
      return restRaw.trim() ? { kind: "say", text: restRaw.trim().slice(0, 400) } : { error: "say needs text." };
    case "done": case "finish": case "finished":
      return { kind: "done", text: restRaw.trim().slice(0, 800) };
    case "fail": case "stuck": case "giveup":
      return { kind: "fail", text: restRaw.trim().slice(0, 800) };
    default:
      return { error: `Unknown command "${verb}". Commands: move, nudge, click, double, down, up, drag, scroll, key, hold, let, release, text, sleep, point, label, arrow, circle, rect, erase, look, note, say, done, fail.` };
  }
}

// Ink the user sees on screen and the model never does.
const COLOR_TOKEN = /^(?:#[0-9a-f]{6}(?:[0-9a-f]{2})?|red|orange|yellow|green|blue|purple|pink|white|black|gray|grey|cyan|accent)$/i;

function parseInk(verb, restRaw, picture) {
  let text = null;
  let body = String(restRaw || "");
  const pointing = verb === "point" || verb === "highlight";
  if (pointing) {
    // "point at 640,300 red : Save" and a bare "point 640,300" both work.
    body = body.replace(/^\s*(?:at|to)\s+/i, "");
    const colon = body.indexOf(":");
    if (colon >= 0) {
      text = body.slice(colon + 1).trim().slice(0, 200) || null;
      body = body.slice(0, colon);
    }
  }
  if (verb === "label") {
    const colon = body.indexOf(":");
    if (colon < 0) return { error: "Use label X,Y [COLOR] : TEXT." };
    text = body.slice(colon + 1).trim().slice(0, 200);
    body = body.slice(0, colon);
    if (!text) return { error: "label needs text after the colon." };
  }
  const tokens = tokenize(body);
  let id = null;
  let color = null;
  let width = null;
  const rest = [];
  for (let index = 0; index < tokens.length; index += 1) {
    const token = tokens[index];
    if (token.toLowerCase() === "id" && tokens[index + 1]) { id = tokens[++index].slice(0, 40); continue; }
    if (token.toLowerCase() === "width" && tokens[index + 1]) { width = parseNumber(tokens[++index]); continue; }
    if (COLOR_TOKEN.test(token)) { color = token.toLowerCase(); continue; }
    rest.push(token);
  }
  if (verb === "erase") return { kind: "action", op: "erase", id: id || rest[0] || null };
  const points = [];
  for (const token of rest) {
    if (!parsePair(token)) continue;
    const point = absolutePoint(token, picture, verb);
    if (point.error) return point;
    points.push(point.point);
  }
  const numbers = rest.filter((token) => !parsePair(token)).map(parseNumber);
  const shape = verb === "box" ? "rect" : pointing ? "point" : verb;
  if (shape === "point") {
    if (points.length !== 1) return { error: "Use point X,Y [COLOR] : TEXT." };
    return { kind: "action", op: "ink", shape, points, text, color, id };
  }
  if (shape === "label") {
    if (points.length !== 1) return { error: "Use label X,Y [COLOR] : TEXT." };
    return { kind: "action", op: "ink", shape, points, text, color, id };
  }
  if (shape === "circle") {
    const radius = numbers[0];
    if (points.length !== 1 || !(radius > 0)) return { error: "Use circle X,Y R [COLOR]." };
    return { kind: "action", op: "ink", shape, points, radius, color, width, id };
  }
  if (points.length !== 2) return { error: `Use ${shape} X1,Y1 X2,Y2 [COLOR].` };
  return { kind: "action", op: "ink", shape, points, color, width, id };
}

const MODIFIERS = new Map([
  ["cmd", "cmd"], ["command", "cmd"], ["meta", "cmd"], ["super", "cmd"],
  ["ctrl", "ctrl"], ["control", "ctrl"],
  ["alt", "alt"], ["opt", "alt"], ["option", "alt"],
  ["shift", "shift"], ["fn", "fn"],
]);

function normalizeModifier(name) {
  return MODIFIERS.get(String(name || "").toLowerCase()) || null;
}

const KEY_ALIASES = new Map([
  ["enter", "return"], ["ret", "return"], ["esc", "escape"], ["backspace", "delete"], ["bksp", "delete"],
  ["del", "forward_delete"], ["forwarddelete", "forward_delete"], ["pgup", "page_up"], ["pageup", "page_up"],
  ["pgdn", "page_down"], ["pagedown", "page_down"], ["arrowleft", "left"], ["arrowright", "right"],
  ["arrowup", "up"], ["arrowdown", "down"], ["spacebar", "space"],
  ["cmd", "command"], ["ctrl", "control"], ["alt", "option"], ["opt", "option"],
]);

function normalizeKey(name) {
  const key = String(name || "");
  return KEY_ALIASES.get(key) || key;
}

// Pointer move duration for a distance in desktop points. `speed` is
// Infinity (instant), a rate in points per second, or null for the preset.
function moveDurationMs(distance, speed, preset = "balanced") {
  if (!(distance > 0.5)) return 0;
  if (speed === Infinity) return 0;
  if (finite(speed) && speed > 0) return Math.min(5000, (distance / speed) * 1000);
  if (preset === "fast") return 0;
  // Far moves are quicker per point than near ones; a 600-point move runs at
  // the preset's rate (points per second).
  const rate = preset === "deliberate" ? 2600 : 5200;
  return (1000 * 600 * Math.log(1 + distance / 100)) / Math.log(7) / rate;
}

// The words of a `text` line that is still being written, as far as they are
// certain: a trailing space (it may be the line's end) or half an escape
// stays back, and a quoted text waits for its closing quote.
function partialText(line) {
  const match = /^\s*(?:text|type|write)\s([\s\S]*)$/i.exec(String(line || ""));
  if (!match || /^"/.test(match[1])) return "";
  return unescapeText(match[1].replace(/[\s\\]+$/, "")).slice(0, MAX_TEXT);
}

module.exports = {
  GRAMMAR_HELP,
  parseLine,
  parsePair,
  moveDurationMs,
  partialText,
  normalizeKey,
};
