"use strict";

// Cuts a part out of what was copied, from its first words to its last, in the plain text and
// in the formatted one. Only letters and digits are compared: spaces, line breaks and marks
// are not the same in the two.

const NO_END = new Set(["area", "base", "br", "col", "embed", "hr", "img", "input", "link", "meta", "source", "wbr"]);
const SIGNS = { amp: "&", lt: "<", gt: ">", quot: "\"", apos: "'", nbsp: " " };
const signOf = (all, name) => (name[0] === "#" ? String.fromCodePoint(Math.min(0x10ffff, Number(/^#x/i.test(name) ? `0x${name.slice(2)}` : name.slice(1)) || 32)) : SIGNS[name.toLowerCase()] ?? all);

// { letters, at: where each of them begins and ends in the source, tags }
function lettersOf(source, html) {
  const at = [], tags = [];
  let letters = "";
  const add = (text, from, to) => { for (const letter of text.normalize("NFKC").toLowerCase()) if (/[\p{L}\p{N}]/u.test(letter)) for (let k = 0; k < letter.length; k += 1) { letters += letter[k]; at.push([from, to]); } };
  const pieces = html ? /<!--[\s\S]*?-->|<(style|script|title)\b[\s\S]*?<\/\1\s*>|<(\/?)([a-z][\w-]*)(?:"[^"]*"|'[^']*'|[^>"'])*>|&(#\d+|#x[\da-f]+|\w+);|[\s\S]/giu : /[\s\S]/gu;
  for (const { 0: all, 2: close, 3: tag, 4: sign, index } of source.matchAll(pieces)) {
    if (tag) tags.push({ index, all, tag: tag.toLowerCase(), close: Boolean(close) });
    else if (sign) add(signOf(all, sign), index, index + all.length);
    else if (all.length <= 2) add(all, index, index + all.length);
  }
  return { letters, at, tags };
}

function span(source, first, last, html) {
  const { letters, at, tags } = lettersOf(source, html), begin = lettersOf(first).letters, end = lettersOf(last).letters;
  const from = begin ? letters.indexOf(begin) : -1, to = from < 0 || !end ? -1 : letters.indexOf(end, from);
  if (to < 0) return { missing: from < 0 ? first : last };
  let stop = at[to + end.length - 1][1];
  while (/[.,;:!?)\]”’"'…]/.test(source[stop] || "")) stop += 1;
  return { start: at[from][0], stop, tags };
}

// { text, html, after } or { missing: the words that are not there }
function cutOut({ text, html = "" }, first, last) {
  const plain = span(text, first, last, false);
  if (plain.missing) return plain;
  const part = { text: text.slice(plain.start, plain.stop), html: "", after: text.slice(plain.stop).trim() }, rich = html ? span(html, first, last, true) : { missing: first };
  if (rich.missing) return part;
  // What was open around its first word gives it its look.
  const open = [];
  for (const tag of rich.tags) {
    if (tag.index >= rich.start) break;
    if (!tag.close) { if (!NO_END.has(tag.tag)) open.push(tag); } else { const k = open.findLastIndex((one) => one.tag === tag.tag); if (k >= 0) open.splice(k); }
  }
  part.html = `<meta charset="utf-8">${open.map(({ all }) => all).join("")}${html.slice(rich.start, rich.stop)}`;
  return part;
}

module.exports = { cutOut };
