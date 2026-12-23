"use strict";

// Only navigation and search may start from partial speech. Commands and
// coordinates from the model never grant permission for an early click.
const { appName, launchRequest } = require("./launch");
const { riskyWord, controlLabel } = require("./safety");

const navigation = new Set(["home", "search", "settings", "preferences", "inbox", "library", "bookmarks",
  "history", "favorites", "favourites", "downloads", "recent", "recents", "explore", "browse", "help",
  "profile", "sidebar", "show sidebar", "view", "menu", "more options", "all mail", "notifications"]);
const normal = text => String(text || "").toLowerCase().trim().replace(/\s+/g, " ");
const prefix = /^(?:(?:hey )?glide[, ]+)?(?:(?:can|could|would) you )?(?:please )?(?:click|tap)(?: on)? (?:the )?/;
const separator = /,? (?:and then|and|then)\b/;

function clickRequest(words) {
  const text = normal(words).replace(/[.!?]+$/, "");
  if (/\b(?:or|but|instead|if|unless|except|actually|wait|no|not|never|cancel|stop|don't|don’t|twice|double|before|after|until)\b/.test(text)) return null;
  const launch = launchRequest(text);
  const split = launch && separator.exec(text);
  const phrase = split ? text.slice(split.index + split[0].length).trimStart() : text;
  if (!prefix.test(phrase)) return null;
  const [first, rest] = phrase.replace(prefix, "").split(separator, 2);
  const [, label, kind] = /^(.+?)(?: (button|tab|link|bar|box|field))?$/.exec(first.replace(/,? please$/, "")) || [];
  if (!navigation.has(label)) return null;
  return { label, kind: kind || "", app: launch?.name, only: rest === undefined };
}

const role = element => String(element.role || "").replace(/^AX/, "");
function matches(element, request) {
  if (!element || element.disabled || /secure/i.test(element.subrole || "")) return false;
  const type = role(element);
  const label = normal(element.label || controlLabel(element));
  if ([element.label, element.title, element.description, element.help].some(riskyWord)) return false;
  if (type === "SearchField" || type === "TextField") {
    return request.label === "search" && ["", "bar", "box", "field"].includes(request.kind) &&
      /^search(?: bar| box| field)?$/.test(label);
  }
  if (!["Button", "Tab", "Link", "MenuButton"].includes(type)) return false;
  return label === request.label && (!request.kind || request.kind === type.toLowerCase());
}

function uniqueTarget(tree, request) {
  if (!tree?.ok || tree.cut || !tree.pid || !Array.isArray(tree.elements)) return null;
  if (request.app && appName(tree.app) !== request.app) return null;
  const hits = tree.elements.filter(element => matches(element, request));
  if (hits.length !== 1) return null;
  const { x, y, w, h } = hits[0].frame || {};
  if (![x,y,w,h].every(Number.isFinite) || w < 6 || h < 6 || w > 1200 || h > 130) return null;
  return { x: Math.round(x + w/2), y: Math.round(y + h/2), role: role(hits[0]), pid: tree.pid };
}

// Verify the target under the pointer after moving. If a menu changed,
// another app appeared, or the user corrected a word, wait for the full task.
function stillMatches(probe, point, request) {
  const el = probe?.element;
  if (!probe?.ok || probe.partial || !matches(el, request) || el.pid !== point.pid || role(el) !== point.role) return false;
  const { x, y, w, h } = el.frame || {};
  return Math.abs(x + w/2 - point.x) <= 1 && Math.abs(y + h/2 - point.y) <= 1;
}

module.exports = { clickRequest, uniqueTarget, stillMatches, startsWithClick: text => prefix.test(normal(text)) };
