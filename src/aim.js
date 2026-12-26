"use strict";

// Finds the real thing a point means. A model reads a picture that is smaller
// than the screen, so its point can be a few words off. Here the point is moved
// onto the control macOS knows there, or onto the words written there.
//
// Everything is in desktop points. A candidate is
//   { frame: { x, y, w, h }, label, value, control, source: "control" | "words" }

const CONTROLS = new Set(["Button", "Link", "MenuButton", "PopUpButton", "RadioButton", "CheckBox", "DisclosureTriangle", "Switch", "MenuBarItem", "MenuItem", "Tab", "TextField", "TextArea", "ComboBox", "SearchField", "Slider", "Incrementor", "ColorWell", "DateField", "SegmentedControl", "DockItem"]);
const NEAR = 36;        // how far a point without words may be moved
const NEAR_WORDS = 320; // and one whose words were found
const BIG = 0.12;       // of the display: a list or a page, not a thing to point at
const CONTROL_AREA = 6400;

const size = (frame) => frame.w * frame.h;
const middle = (frame) => ({ x: frame.x + frame.w / 2, y: frame.y + frame.h / 2 });
const holds = (frame, point, slack = 2) => point.x >= frame.x - slack && point.y >= frame.y - slack && point.x <= frame.x + frame.w + slack && point.y <= frame.y + frame.h + slack;

function away(point, frame) {
  const dx = Math.max(frame.x - point.x, 0, point.x - frame.x - frame.w);
  const dy = Math.max(frame.y - point.y, 0, point.y - frame.y - frame.h);
  return Math.hypot(dx, dy);
}

function shared(a, b) {
  const w = Math.min(a.x + a.w, b.x + b.w) - Math.max(a.x, b.x);
  const h = Math.min(a.y + a.h, b.y + b.h) - Math.max(a.y, b.y);
  return w > 0 && h > 0 ? w * h : 0;
}

const plain = (text) => String(text || "").normalize("NFKC").toLowerCase().replace(/[^\p{L}\p{N}]+/gu, " ").trim();

// How well a candidate's words match the wanted ones, 0 to 1000.
function match(candidate, words) {
  const wanted = plain(words);
  if (!wanted) return 0;
  const fields = [candidate.label, candidate.value].map(plain).filter(Boolean);
  if (fields.includes(wanted)) return 1000;
  if (candidate.above) return 0; // "Search" on a page never means the browser's "Address and Search"
  const whole = fields.filter((field) => ` ${field} `.includes(` ${wanted} `));
  if (whole.length) return 820 - Math.min(220, Math.min(...whole.map((field) => field.length)) - wanted.length);
  // Its words are most of what was asked for ("Save" for "Save draft").
  if (fields.some((field) => field.length >= 3 && field.length >= wanted.length * 0.6 && wanted.includes(field))) return 640;
  const parts = new Set(wanted.split(" ").filter((word) => word.length > 1));
  if (!parts.size) return 0;
  const best = Math.max(0, ...fields.map((field) => { const has = new Set(field.split(" ")); return [...parts].filter((word) => has.has(word)).length / parts.size; }));
  return best >= 0.5 ? Math.round(400 + best * 200) : 0;
}

const isControl = (candidate) => candidate.source === "control" && candidate.control;
const rank = (candidate) => (isControl(candidate) ? 0 : candidate.source === "control" ? 1 : 2);

// { frame, how, label, moved } or null when nothing fits. `words`: what is
// written on the thing, as the model read it.
function aim(point, candidates, { words = "", display = null } = {}) {
  const limit = display ? display.w * display.h * BIG : Infinity;
  const pool = candidates.filter(({ frame }) => frame && frame.w >= 3 && frame.h >= 3 && size(frame) <= limit);
  const answer = (candidate, how) => {
    const { frame } = candidate, to = middle(frame);
    return { frame, how, label: candidate.label || "", control: isControl(candidate), moved: Math.round(Math.hypot(to.x - point.x, to.y - point.y)) };
  };
  const order = (list) => list.slice().sort((a, b) => rank(a) - rank(b) || size(a.frame) - size(b.frame));
  const under = pool.filter(({ frame }) => holds(frame, point));
  const small = order(under.filter((candidate) => candidate.source === "control" && size(candidate.frame) <= CONTROL_AREA));
  const found = [];
  if (words) {
    for (const candidate of pool) {
      const score = match(candidate, words);
      if (score < 500) continue;
      const distance = away(point, candidate.frame);
      if (distance > (score >= 800 ? NEAR_WORDS : NEAR * 2)) continue; // only a clear match may pull far
      found.push({ candidate, score, distance, value: score - distance * 0.9 - (candidate.source === "words" ? 20 : 0) + (isControl(candidate) ? 30 : 0) });
    }
    found.sort((a, b) => b.value - a.value);
  }
  const best = found.reduce((top, { score }) => Math.max(top, score), 0);
  // The thing under the point carries the words.
  const here = found.find(({ candidate, score }) => under.includes(candidate) && score >= best - 60 && (candidate.source === "control" || !small.length));
  if (here) return answer(here.candidate, "words");
  // A control that carries them, a little further on.
  const named = found.find(({ candidate, score }) => candidate.source === "control" && score >= 800);
  if (named) return answer(named.candidate, "words");
  if (small.length) {
    const [box] = small, close = found.find(({ distance }) => distance <= NEAR);
    if (!close) return found.length && found[0].score >= 800 ? answer(found[0].candidate, "words") : answer(box, "under");
    const text = close.candidate.frame;
    if (shared(text, box.frame) >= 0.5 * size(text)) return answer(close.candidate, "words");
    // Words on the same line are its caption, like the ones beside a checkbox.
    const line = Math.min(text.y + text.h, box.frame.y + box.frame.h) - Math.max(text.y, box.frame.y);
    return answer(line >= 0.5 * Math.min(text.h, box.frame.h) ? box : close.candidate, line >= 0.5 * Math.min(text.h, box.frame.h) ? "under" : "words");
  }
  if (found.length) return answer(found[0].candidate, "words");
  if (under.length) return answer(order(under)[0], "under");
  let nearest = null;
  for (const candidate of pool) {
    const value = away(point, candidate.frame) + rank(candidate) * 3;
    if (away(point, candidate.frame) <= NEAR && (!nearest || value < nearest.value)) nearest = { candidate, value };
  }
  return nearest ? answer(nearest.candidate, "near") : null;
}

const fromTree = (element) => ({ frame: element.frame, label: element.label || element.title || element.description || "", value: element.value || "", role: element.role || "", state: element.value ?? "", control: CONTROLS.has(String(element.role || "").replace(/^AX/, "")), source: "control" });
// "8" is not in "89", nor "No" in "Notes".
const stands = (text, found) => { const at = String(text || "").toLowerCase().indexOf(String(found || "").toLowerCase()), joined = (a, b) => /[a-z0-9\u00c0-\u024f]/i.test(a || "") && /[a-z0-9\u00c0-\u024f]/i.test(b || ""); return at < 0 || !joined(text[at - 1], text[at]) && !joined(text[at + found.length - 1], text[at + found.length]); };
const fromWords = (line) => { const hit = line.hit && stands(line.text, line.found || "") ? line.hit : null; return { frame: hit || line.frame, label: hit ? line.found || line.text : line.text, value: "", control: false, source: "words" }; };

module.exports = { aim, match, plain, fromTree, fromWords };
