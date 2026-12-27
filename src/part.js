"use strict";

// Cuts a part out of what was copied, from its first words to its last, in the plain text and
// in the formatted one. Only letters and digits are looked for: spaces, line breaks and marks
// are not the same in the two. A mark that was named at either end comes along when it is there.

const NO_END = new Set(["area", "base", "br", "col", "embed", "hr", "img", "input", "link", "meta", "source", "wbr"]);
const SIGNS = { amp: "&", lt: "<", gt: ">", quot: "\"", apos: "'", nbsp: " " };
const signOf = (all, name) => (name[0] === "#" ? String.fromCodePoint(Math.min(0x10ffff, Number(/^#x/i.test(name) ? `0x${name.slice(2)}` : name.slice(1)) || 32)) : SIGNS[name.toLowerCase()] ?? all);

// { letters, at: where each of them begins and ends in the source, marks: the same with the number of letters before it, tags }
function lettersOf(source, html) {
  const at = [], marks = [], tags = [];
  let letters = "";
  const add = (text, from, to) => {
    for (const letter of text.normalize("NFKC").toLowerCase()) {
      if (/[\p{L}\p{N}]/u.test(letter)) for (let k = 0; k < letter.length; k += 1) { letters += letter[k]; at.push([from, to]); }
      else if (/\S/.test(letter)) marks.push({ mark: letter, before: letters.length, from, to });
    }
  };
  const pieces = html ? /<!--[\s\S]*?-->|<(style|script|title)\b[\s\S]*?<\/\1\s*>|<(\/?)([a-z][\w-]*)(?:"[^"]*"|'[^']*'|[^>"'])*>|&(#\d+|#x[\da-f]+|\w+);|[\s\S]/giu : /[\s\S]/gu;
  for (const { 0: all, 2: close, 3: tag, 4: sign, index } of source.matchAll(pieces)) {
    if (tag) tags.push({ index, all, tag: tag.toLowerCase(), close: Boolean(close) });
    else if (sign) add(signOf(all, sign), index, index + all.length);
    else if (all.length <= 2) add(all, index, index + all.length);
  }
  return { letters, at, marks, tags };
}

// The last of the marks, going outwards from the words, that is also among the named ones. Undefined: none.
function outermost(marks, named) {
  const other = marks.findIndex(({ mark }, i) => mark !== named[i]?.mark);
  return marks[(other < 0 ? marks.length : other) - 1];
}

function span(source, first, last, html) {
  const { letters, at, marks, tags } = lettersOf(source, html), head = lettersOf(first), tail = lettersOf(last), begin = head.letters, end = tail.letters;
  const from = begin ? letters.indexOf(begin) : -1, to = from < 0 || !end ? -1 : letters.indexOf(end, from);
  if (to < 0) return { missing: from < 0 ? first : last };
  const between = (all, count) => all.filter(({ before }) => before === count), past = to + end.length;
  const lead = outermost(between(marks, from).reverse(), between(head.marks, 0).reverse());
  let stop = outermost(between(marks, past), between(tail.marks, end.length))?.to ?? at[past - 1][1];
  while (/[.,;:!?)\]”’"'…]/.test(source[stop] || "")) stop += 1;
  return { start: lead?.from ?? at[from][0], stop, tags };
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
