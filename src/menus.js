"use strict";

// The menu bar of the app in front, read by the helper without opening a menu: every
// command of the app with its shortcut, in the app's own language and version. So the
// model knows the shortcuts of any app, and nothing about single apps is written here.

const CODES = { 36: "return", 48: "tab", 49: "space", 51: "delete", 53: "escape", 115: "home", 116: "page_up", 117: "forward_delete", 119: "end", 121: "page_down", 122: "f1", 120: "f2", 99: "f3", 118: "f4", 96: "f5", 97: "f6", 98: "f7", 100: "f8", 101: "f9", 109: "f10", 103: "f11", 111: "f12", 123: "left", 124: "right", 125: "down", 126: "up" };
const MOST = 70, LONGEST = 1900; // shortcuts told of one app, and their characters

const plain = (text) => String(text || "").toLowerCase().replace(/[‘’]/g, "'").replace(/[^\p{L}\p{N}\p{M}'%+]+/gu, " ").trim();

// Accessibility counts the other way round: 8 means "without cmd", 16 the globe key.
function keysOf({ c = "", m = 0, k } = {}) {
  const key = CODES[k] || (/^[\x21-\x7e]$/.test(c) ? c.toLowerCase() : "");
  return key ? [...(m & 16 ? ["fn"] : []), ...(m & 4 ? ["ctrl"] : []), ...(m & 2 ? ["alt"] : []), ...(m & 1 ? ["shift"] : []), ...(m & 8 ? [] : ["cmd"]), key].join("+") : "";
}

function menuFrom(reply) {
  if (!reply?.ok || !Array.isArray(reply.items)) return null;
  const all = [];
  for (const one of reply.items) {
    const above = one.u >= 0 ? all[one.u] : null, title = String(one.t || "");
    all.push({ title, path: above ? [...above.path, title] : [title], id: one.i || "", keys: keysOf(one), off: Boolean(one.off), sub: Boolean(one.s) });
  }
  return { app: reply.app || "", pid: reply.pid, cached: Boolean(reply.cached), items: all.filter((item) => item.path.length > 1 && !item.sub) };
}

// "Export as PDF…" or "File > Export as PDF", as the model copies or remembers it: { item }, or { near } when
// none or several fit.
function itemCalled(menu, name) {
  const parts = String(name || "").replace(/^["“']|["”']$/g, "").split(/\s*(?:>|›|▸|→|->)\s*/).map(plain).filter(Boolean), last = parts.at(-1) || "";
  const items = (menu?.items || []).filter((item) => parts.slice(0, -1).every((part) => item.path.slice(0, -1).some((title) => plain(title) === part)));
  const words = last.split(" "), shared = (item) => { const own = plain(item.title).split(" "); return words.filter((word) => own.includes(word)).length; };
  const exact = items.filter((item) => plain(item.title) === last), fits = exact.length ? exact : items.filter((item) => last && shared(item) === words.length);
  const open = fits.filter((item) => !item.off), one = open.length === 1 ? open[0] : fits.length === 1 ? fits[0] : null;
  if (one) return { item: one };
  const near = fits.length ? fits : items.filter(shared).sort((a, b) => shared(b) - shared(a));
  return { near: near.slice(0, 5).map((item) => item.path.join(" > ")) };
}

// One line for the model: New Tab cmd+t · Close Tab cmd+w · …
function shortcutsOf(menu) {
  const seen = new Set(), out = [];
  let length = 0;
  for (const { title, keys } of menu?.items || []) {
    if (!keys || seen.has(keys) || title.length > 40) continue;
    const entry = `${title.replace(/…$/, "")} ${keys}`;
    if (out.length >= MOST || (length += entry.length + 3) > LONGEST) break;
    seen.add(keys);
    out.push(entry);
  }
  return out.join(" · ");
}

// ask sends one request to the helper, which keeps what it has read of an app.
class Menus {
  constructor(ask) { this.ask = ask; }

  async look({ fresh = false } = {}) { return menuFrom(await Promise.resolve(this.ask({ op: "menu", do: "list", ...(fresh ? { fresh: true } : {}) }, 1500)).catch(() => null)); }

  choose(menu, item) { return this.ask({ op: "menu", do: "press", path: item.path, i: item.id, pid: menu.pid }, 1500); }
}

module.exports = { Menus, menuFrom, itemCalled, shortcutsOf, keysOf };
