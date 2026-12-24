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

// macOS's own shortcuts by name (native/LiveDesk.m knows the keys, and the
// ones the user changed).
const SYSTEM_SHORTCUTS = [
  "mission_control", "app_windows", "show_desktop", "space_left", "space_right", "spotlight", "finder_search",
  "screenshot", "screenshot_area", "screenshot_clipboard", "screenshot_area_clipboard", "screenshot_options",
  "next_window", "active_window", "menu_bar", "dock", "toolbar", "floating_window", "status_menus", "keyboard_navigation",
  "zoom", "zoom_in", "zoom_out", "invert_colors", "more_contrast", "less_contrast", "dock_hiding", "character_viewer",
  "voiceover", "previous_input_source", "next_input_source", "look_up", "help",
];

const APPS_HELP = [
  "apps WHAT YOU WANT    the direct tools of the user's connected apps that fit, with their inputs; the answer comes with the next picture",
  'use TOOL {"input":"value"}   run one of those tools, its inputs as JSON on this line; the result comes with the next picture',
];

const GRAMMAR_HELP = [
  "move X,Y [SPEED]      pointer to picture pixel X,Y (SPEED: fast, slow or pixels per second)",
  "move +DX,-DY          pointer by an offset in picture pixels",
  "nudge DX,DY           raw mouse delta in points (games that lock the pointer)",
  "click [X,Y] [\"WORDS\"] [right|middle] [x2|x3]   WORDS: what is written on it, copied from the picture, whenever there is anything: click 640,300 \"Save as\". They are looked up on the real screen, so the click lands even when X,Y is a little off",
  "double X,Y            double-click",
  "down [left|right|middle] / up [button]",
  "drag X1,Y1 X2,Y2 [MS]",
  "stroke X,Y X,Y X,Y … [curve]   one press of the button drawn through all the points (2 to 60), for drawing and handwriting in an app; curve rounds it. Repeat the first point at the end to close a shape",
  "scroll DY [at X,Y]    scroll down by DY picture pixels (negative scrolls up)",
  "scroll DX,DY [at X,Y] scroll both ways, x first like every other pair",
  "key COMBO             tap a key or chord: key enter, key cmd+t, key shift+tab",
  "hold KEY[+KEY] [MS]   keep a key down, or several together; released after MS if given",
  "let KEY               let a held key go",
  "release               let every held key and button go",
  "text LITERAL          type the rest of the line exactly (\\n for Enter, \\t for Tab)",
  "paste LITERAL         put long text in at once through the clipboard; fails when the app did not take it",
  `system NAME           a macOS shortcut by name: ${SYSTEM_SHORTCUTS.slice(0, 9).join(", ")}…`,
  "open NAME             open an app, a web address, a file or folder, or a settings page: open Notes, open https://apple.com, open ~/Downloads, open wallpaper settings. A web address can name the browser: open https://apple.com in Safari",
  "run COMMAND           a Terminal command (zsh with the Mac's own BSD tools, in the home folder), without opening Terminal. What it prints comes with the next picture. rm moves to the Trash; cp and mv never replace a file",
  "fetch ADDRESS         the words of a web page, read without opening it; they come with the next picture",
  "image WORDS           finds a good free photo of that on the web and saves it; the next picture says where",
  "wallpaper WORDS       sets the desktop picture to one it finds for one to four telling words (London rain); or: wallpaper FILE, wallpaper old (the one from before)",
  "window PLACE          the front window: left, right, top, bottom, topleft, topright, bottomleft, bottomright, leftthird, middlethird, rightthird, full, center, minimize, close, fullscreen, or X1,Y1 X2,Y2",
  "sleep MS              wait",
  "wait until T          wait until monotonic time T (seconds, from the message header)",
  "confirm MS X,Y LABEL  show the user what you are about to do at X,Y for MS ms before doing it",
  "peek N                show display N (from the header) large in the next picture",
  "inspect [X1,Y1 X2,Y2] a sharp close-up of that area (or everything) with the next picture, for print too small to read",
  "read [WORDS]          the front window's text and controls as a list with their picture positions (only lines with WORDS, if given)",
  "motion on / motion off   while on, every picture comes with one from a moment earlier, so you can judge speed and direction",
  "point X,Y \"WORDS\" : TEXT          point the user at the thing at X,Y: your pointer goes there, outlines it and puts TEXT beside it. WORDS are the words written on it, copied exactly from the picture (for a plain icon, its name): they are looked up on the real screen, so the outline fits even when X,Y is a little off",
  "label X,Y [COLOR] : TEXT          free text with its top-left corner at X,Y (ink: the user sees it, you do not)",
  "arrow X1,Y1 X2,Y2 [COLOR] / line X1,Y1 X2,Y2 [COLOR]",
  "circle X,Y R [COLOR] / rect X1,Y1 X2,Y2 [COLOR] / arc X,Y R START END (degrees, clockwise from the right)",
  "polyline X,Y X,Y … [COLOR] straight pieces / pen X,Y X,Y … a drawn curve through the points",
  "platter X1,Y1 X2,Y2 [COLOR]       a card to write on; put labels on it with: label X,Y plain size 16 : TEXT",
  "                      any shape: width N; circle and rect: fill COLOR; label: size N, plain, [[sf:NAME]] for a system symbol",
  "erase [ID]            remove ink (all when no ID); add id NAME to any ink line to name it",
  "play / play off       the built-in game player: it sees every picture and presses the keys itself, in games where a figure runs or rides away from you on three lanes (Subway Surfers and the like)",
  "look                  stop this reply and wait for the next picture",
  "note TEXT             keep a short note across pictures (note clear N drops one)",
  "say TEXT              one short line to the user",
  "ask QUESTION | CHOICE | CHOICE   ask the user and wait; the answer comes with the next picture (choices only when there are a few clear ones)",
  "done TEXT             the task is finished: what you did",
  "fail TEXT             you cannot finish: why",
  "# TEXT                a private comment (ignored)",
].join("\n");

// Only when the run has a task list behind it (tasks.js).
const TASK_HELP = [
  "task add TITLE : DETAILS   queue something for after the current task (the user asked for a separate thing)",
  "task start N / task pause N WHY / task drop N / task done N WHAT   change a task from the header's list",
  "remember TEXT         keep a lasting preference of the user for later runs (only what they asked you to remember)",
  "forget N              drop remembered line N",
  "recall WORDS          look in earlier tasks, their notes and results",
].join("\n");

function finite(value) {
  return typeof value === "number" && Number.isFinite(value);
}

function parseNumber(token) {
  if (!/^[+-]?(?:\d+(?:\.\d+)?|\.\d+)$/.test(String(token || ""))) return NaN;
  return Number(token);
}

// "X,Y" or "X, Y" (already joined). Signed parts mark an offset.
const WINDOW_PLACES = new Set(["left", "right", "top", "bottom", "topleft", "topright", "bottomleft", "bottomright", "leftthird", "middlethird", "rightthird", "full", "center", "minimize", "close", "fullscreen"]);
const WINDOW_WORDS = { maximize: "full", max: "full", fill: "full", centre: "center", middle: "center", lefttop: "topleft", righttop: "topright", leftbottom: "bottomleft", rightbottom: "bottomright", lowerleft: "bottomleft", lowerright: "bottomright", upperleft: "topleft", upperright: "topright", min: "minimize" };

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
      let words = "";
      const rest = tokenize(restRaw.replace(/["“”]([^"“”]{1,120})["“”]/, (_all, quoted) => { words = quoted.trim(); return " "; }));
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
      return { kind: "action", op: "click", point, button, count, ...(words && point ? { words } : {}) };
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
    case "stroke": case "brush": {
      const points = [];
      let curve = false;
      for (const token of tokens) {
        if (/^(?:curve|curved|smooth|round)$/i.test(token)) { curve = true; continue; }
        const at = absolutePoint(token, picture, "stroke point");
        if (at.error) return at;
        points.push(at.point);
      }
      if (points.length < 2 || points.length > 60) return { error: "Use stroke with 2 to 60 points: stroke X1,Y1 X2,Y2 X3,Y3 [curve]." };
      return { kind: "action", op: "stroke", points, curve };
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
    case "system": case "shortcut": case "key": case "press": case "hotkey": {
      const combo = restRaw.trim().toLowerCase();
      const name = combo.replace(/[\s-]+/g, "_");
      if (verb === "system" || verb === "shortcut" || (SYSTEM_SHORTCUTS.includes(name) && name.includes("_"))) {
        if (!SYSTEM_SHORTCUTS.includes(name)) return { error: `Unknown system shortcut "${combo.slice(0, 40)}". Use one of: ${SYSTEM_SHORTCUTS.join(", ")}.` };
        return { kind: "action", op: "system", name };
      }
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
      const keys = (key.length > 1 ? key.toLowerCase().split("+").filter(Boolean) : [key.toLowerCase()]).map((part) => normalizeKey(normalizeModifier(part) || part));
      if (!keys.length || keys.length > 4) return { error: "Use hold KEY[+KEY] [MS]." };
      return { kind: "action", op: "hold", key: keys[0], ...(keys.length > 1 ? { keys } : {}), ms };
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
    case "paste": {
      let value = /^\S+\s([\s\S]*)$/.exec(body)?.[1] ?? "";
      if (/^"[\s\S]*"$/.test(value) && value.length >= 2) value = value.slice(1, -1);
      if (!value) return { error: "paste needs the text after it." };
      return { kind: "action", op: "paste", text: unescapeText(value) };
    }
    case "inspect": case "zoom": {
      if (!tokens.length) return { kind: "action", op: "inspect", area: null };
      const from = absolutePoint(tokens[0], picture, "area");
      if (from.error) return from;
      const to = absolutePoint(tokens[1], picture, "area");
      if (to.error) return { error: "Use inspect X1,Y1 X2,Y2 (two corners), or inspect alone." };
      const area = { x: Math.min(from.point.x, to.point.x), y: Math.min(from.point.y, to.point.y), w: Math.abs(from.point.x - to.point.x), h: Math.abs(from.point.y - to.point.y) };
      if (area.w < 4 || area.h < 4) return { error: "That area is too small; give two opposite corners." };
      return { kind: "action", op: "inspect", area };
    }
    case "play":
      if (/^(off|stop)$/i.test(restRaw.trim())) return { kind: "action", op: "playOff" };
      return { kind: "action", op: "play" };
    case "motion":
      if (!/^(on|off)$/i.test(restRaw.trim())) return { error: "Use motion on or motion off." };
      return { kind: "motion", on: /^on$/i.test(restRaw.trim()) };
    case "open": case "launch": {
      const name = restRaw.trim().replace(/^"(.*)"$/, "$1").replace(/\.app$/i, "");
      const web = /^((?:https?:\/\/|(?:[\w-]+\.)+[a-z]{2,}(?=[\/?#\s]|$))\S*)(?:\s+in\s+(.+))?$/i.exec(name);
      if (/^[\w -]+\.(?:txt|rtf|md|pdf|docx?|xlsx?|pptx?|csv|png|jpe?g|gif|heic|webp|mp[34]|m4a|wav|mov|zip|dmg|json|js|py|html?|pages|numbers|key)$/i.test(name)) return { error: "open needs the whole path of a file, such as ~/Downloads/file.pdf. Find it with run mdfind -name." };
      if (web && !/\.app$/i.test(web[1])) return { kind: "action", op: "open", name: web[1], url: /^https?:/i.test(web[1]) ? web[1] : `https://${web[1]}`, ...(web[2] ? { with: web[2].trim() } : {}) };
      if (/^x-apple\.systempreferences:[\w.:?&=%-]+$/i.test(name)) return { kind: "action", op: "open", name, url: name };
      if (/^(?:~|\/)/.test(name) && name.length < 500) return { kind: "action", op: "open", name, file: name };
      if (!name || name.length > 80 || /^[-.~]|[\/:]/.test(name)) return { error: "open takes an app, a web address, a file or a settings page." };
      return { kind: "action", op: "open", name };
    }
    case "run": {
      const command = restRaw.trim().replace(/^`+(.*?)`+$/, "$1");
      return command && command.length < 4000 ? { kind: "action", op: "run", command } : { error: "run takes one command on one line." };
    }
    case "fetch":
      return /^\S{4,2000}$/.test(restRaw.trim()) ? { kind: "action", op: "fetch", url: restRaw.trim() } : { error: "fetch takes one web address." };
    case "image": case "wallpaper": {
      const what = restRaw.trim().replace(/^"(.*)"$/, "$1");
      return what && what.length < 500 ? { kind: "action", op: verb, what } : { error: `${verb} needs words for what should be on the picture.` };
    }
    case "read":
      return { kind: "action", op: "read", words: restRaw.trim().slice(0, 80) };
    case "angle": {
      const degrees = parseNumber(tokens[0]);
      if (!(Math.abs(degrees) <= 360)) return { error: "Use angle DEGREES from -360 to 360." };
      return { kind: "action", op: "angle", degrees };
    }
    case "task": case "tasks":
      return parseTask(restRaw);
    case "remember":
      return restRaw.trim() ? { kind: "memory", op: "remember", text: restRaw.trim().slice(0, 400) } : { error: "remember needs text." };
    case "forget": {
      const index = parseNumber(tokens[0]);
      if (!(Number.isInteger(index) && index >= 1)) return { error: "Use forget N with the number of a remembered line." };
      return { kind: "memory", op: "forget", index };
    }
    case "apps":
      return restRaw.trim() ? { kind: "action", op: "apps", words: restRaw.trim().slice(0, 400) } : { error: "apps needs what you want to do." };
    case "use": {
      const [, slug, raw] = /^([A-Za-z][A-Za-z0-9_-]{2,120})\s*(\{[\s\S]*\})?\s*$/.exec(restRaw.trim()) || [];
      if (!slug) return { error: "Write use TOOL {\"input\":\"value\"} on one line." };
      try { return { kind: "action", op: "use", slug: slug.toUpperCase(), inputs: raw ? JSON.parse(raw) : {} }; } catch { return { error: "The inputs of use have to be JSON on one line." }; }
    }
    case "recall":
      return restRaw.trim() ? { kind: "action", op: "recall", words: restRaw.trim().slice(0, 120) } : { error: "recall needs words to look for." };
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
    case "window": case "arrange": case "snap": {
      const corners = tokens.length === 2 && parsePair(tokens[0]) && parsePair(tokens[1]);
      if (corners) {
        const from = absolutePoint(tokens[0], picture, "window");
        const to = absolutePoint(tokens[1], picture, "window");
        if (from.error || to.error) return { error: from.error || to.error };
        return { kind: "action", op: "window", place: "", from: from.point, to: to.point };
      }
      const word = restRaw.trim().toLowerCase().replace(/[\s_-]+|\bhalf\b/g, "");
      const place = WINDOW_WORDS[word] || word;
      if (!WINDOW_PLACES.has(place)) return { error: `Use window with one of: ${[...WINDOW_PLACES].join(", ")}, or two corners.` };
      return { kind: "action", op: "window", place };
    }
    case "minimize": return { kind: "action", op: "window", place: "minimize" };
    case "point": case "highlight": case "label": case "arrow": case "line": case "circle": case "rect": case "box": case "erase":
    case "arc": case "polyline": case "pen": case "draw": case "platter": case "card":
      return parseInk(verb, restRaw, picture);
    case "look": case "observe": case "refresh":
      return { kind: "look" };
    case "note":
      if (/^clear(\s+\d+)?$/i.test(restRaw.trim())) return { kind: "noteClear", index: tokens[1] ? Number(tokens[1]) : null };
      return restRaw.trim() ? { kind: "note", text: restRaw.trim().slice(0, 300) } : { error: "note needs text." };
    case "ask": {
      const [text = "", ...choices] = restRaw.split("|").map((part) => part.trim());
      return text ? { kind: "ask", text: text.slice(0, 240), choices: choices.filter(Boolean).slice(0, 4).map((choice) => choice.slice(0, 60)) } : { error: "ask needs a question." };
    }
    case "say": case "tell":
      return restRaw.trim() ? { kind: "say", text: restRaw.trim().slice(0, 400) } : { error: "say needs text." };
    case "done": case "finish": case "finished":
      return { kind: "done", text: restRaw.trim().slice(0, 800) };
    case "fail": case "stuck": case "giveup":
      return { kind: "fail", text: restRaw.trim().slice(0, 800) };
    default:
      return { error: `Unknown command "${verb}". Commands: move, nudge, click, double, down, up, drag, stroke, scroll, key, hold, let, release, text, sleep, paste, open, window, system, inspect, read, motion, point, label, arrow, circle, rect, arc, polyline, pen, platter, erase, look, note, say, done, fail.` };
  }
}

// The way of a stroke: the points themselves, or a round line through them
// (Catmull-Rom), in steps short enough to look round.
function strokePath(points, curve = false) {
  if (!curve || points.length < 3) return points;
  const closed = Math.hypot(points[0].x - points.at(-1).x, points[0].y - points.at(-1).y) < 2;
  const at = (index) => (closed ? points[(index + points.length - 1) % (points.length - 1)] : points[Math.max(0, Math.min(points.length - 1, index))]);
  const way = [points[0]];
  for (let index = 0; index < points.length - 1; index += 1) {
    const [a, b, c, d] = [at(index - 1), points[index], points[index + 1], at(index + 2)];
    const steps = Math.max(1, Math.min(24, Math.round(Math.hypot(c.x - b.x, c.y - b.y) / 14)));
    for (let step = 1; step <= steps; step += 1) {
      const t = step / steps;
      const blend = (p, q, r, s) => 0.5 * (2 * q + (r - p) * t + (2 * p - 5 * q + 4 * r - s) * t * t + (3 * q - p - 3 * r + s) * t ** 3);
      way.push({ x: blend(a.x, b.x, c.x, d.x), y: blend(a.y, b.y, c.y, d.y) });
    }
  }
  return way;
}

const TASK_VERBS = new Map([
  ["add", "add"], ["queue", "add"], ["later", "add"], ["new", "add"],
  ["start", "start"], ["activate", "start"], ["resume", "start"],
  ["pause", "pause"], ["stop", "pause"], ["drop", "drop"], ["dismiss", "drop"], ["remove", "drop"],
  ["done", "done"], ["finish", "done"], ["title", "title"], ["rename", "title"], ["list", "list"],
]);

function parseTask(restRaw) {
  const rest = String(restRaw || "").trim();
  if (!rest || /^list$/i.test(rest)) return { kind: "task", op: "list" };
  const [, word, tail = ""] = /^(\S+)(?:\s+([\s\S]*))?$/.exec(rest);
  const op = TASK_VERBS.get(word.toLowerCase());
  if (!op) return { error: "Use task add TITLE : DETAILS, or task start, pause, done or drop with a task number." };
  if (op === "list") return { kind: "task", op };
  if (op === "add") {
    if (!tail.trim()) return { error: "Use task add TITLE : DETAILS." };
    const colon = tail.indexOf(":");
    const title = (colon > 0 ? tail.slice(0, colon) : tail).trim().slice(0, 120);
    const request = (colon > 0 ? tail.slice(colon + 1) : tail).trim().slice(0, 2000) || title;
    return { kind: "task", op, title, request };
  }
  const match = /^#?(\d+)(?:\s+([\s\S]*))?$/.exec(tail.trim());
  if (!match) return { error: `Use task ${word} N with a task number from the header.` };
  return { kind: "task", op, id: Number(match[1]), text: (match[2] || "").trim().slice(0, 400) };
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
    const quoted = /^[^:"“”]*["“”][^"“”]*["“”]/.exec(body)?.[0].length || 0; // a colon in the quoted words is theirs
    const colon = body.indexOf(":", quoted);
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
  // The words written on the thing, in quotes: point 640,300 "Save as" : TEXT
  let words = "";
  if (pointing) body = body.replace(/["“”]([^"“”]{1,120})["“”]/, (_all, quoted) => { words = quoted.trim(); return " "; });
  const tokens = tokenize(body);
  const shape = { box: "rect", highlight: "point", draw: "pen", card: "platter" }[verb] || verb;
  let id = null;
  let color = null;
  let width = null;
  let fill = null;
  let size = null;
  let plain = false;
  const rest = [];
  for (let index = 0; index < tokens.length; index += 1) {
    const token = tokens[index];
    if (token.toLowerCase() === "id" && tokens[index + 1]) { id = tokens[++index].slice(0, 40); continue; }
    if (token.toLowerCase() === "width" && tokens[index + 1]) { width = parseNumber(tokens[++index]); continue; }
    if (token.toLowerCase() === "size" && tokens[index + 1]) { size = parseNumber(tokens[++index]); continue; }
    if (token.toLowerCase() === "plain") { plain = true; continue; }
    if (token.toLowerCase() === "fill") { fill = COLOR_TOKEN.test(tokens[index + 1] || "") ? tokens[++index].toLowerCase() : true; continue; }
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
  if (shape === "point") {
    if (points.length !== 1) return { error: "Use point X,Y [COLOR] : TEXT." };
    return { kind: "action", op: "ink", shape, points, text, color, id, ...(words ? { words } : {}) };
  }
  if (shape === "label") {
    if (points.length !== 1) return { error: "Use label X,Y [COLOR] : TEXT." };
    return { kind: "action", op: "ink", shape, points, text, color, id, ...(size > 0 ? { size } : {}), ...(plain ? { plain } : {}) };
  }
  if (shape === "circle") {
    const radius = numbers[0];
    if (points.length !== 1 || !(radius > 0)) return { error: "Use circle X,Y R [COLOR]." };
    return { kind: "action", op: "ink", shape, points, radius, color, width, id, ...(fill ? { fill } : {}) };
  }
  if (shape === "arc") {
    const [radius, start, end] = numbers;
    if (points.length !== 1 || !(radius > 0) || !finite(start) || !finite(end)) return { error: "Use arc X,Y R START END [COLOR], with the angles in degrees." };
    return { kind: "action", op: "ink", shape, points, radius, start, end, color, width, id };
  }
  if (shape === "polyline" || shape === "pen") {
    if (points.length < 2 || points.length > 200) return { error: `Use ${shape} with 2 to 200 points: ${shape} X1,Y1 X2,Y2 X3,Y3 [COLOR].` };
    return { kind: "action", op: "ink", shape, points, color, width, id };
  }
  if (points.length !== 2) return { error: `Use ${shape} X1,Y1 X2,Y2 [COLOR].` };
  return { kind: "action", op: "ink", shape, points, color, width, id, ...(fill ? { fill } : {}) };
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

module.exports = { APPS_HELP,
  GRAMMAR_HELP,
  TASK_HELP,
  SYSTEM_SHORTCUTS,
  parseLine,
  parsePair,
  moveDurationMs,
  strokePath,
  partialText,
  normalizeKey,
};
