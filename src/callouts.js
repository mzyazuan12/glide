"use strict";

// Where a "point" mark goes: an outline around the control itself and its
// words beside it, clear of the control, of the other marks and of the
// screen edge. Pure geometry in desktop points: { x, y, w, h }.

const RING_PAD = 4;
const GAP = 8;
const LOOSE = 44;        // outline size when no control is known there
const LABEL_SIZE = 14;
const LABEL_WRAP = 320;
const DART = { w: 23, h: 24 }; // the pointer, from its tip

function overlap(a, b) {
  const w = Math.min(a.x + a.w, b.x + b.w) - Math.max(a.x, b.x);
  const h = Math.min(a.y + a.h, b.y + b.h) - Math.max(a.y, b.y);
  return w > 0 && h > 0 ? w * h : 0;
}

// The label's size as native/livedesk.m draws it (medium 14, its padding).
function labelSize(text, number = 0) {
  let width = 0;
  let widest = 0;
  let lines = 1;
  const space = 3.9;
  for (const word of String(text).split(/\s+/)) {
    let wide = 0;
    for (const char of word) wide += /[\u1100-\uffff]/.test(char) ? 14.5 : /[MWmw@%]/.test(char) ? 12 : /[A-Z0-9]/.test(char) ? 9.1 : /[il.,:;'|!jtfr]/.test(char) ? 4.4 : 7.9;
    if (width && width + space + wide > LABEL_WRAP) { lines += 1; width = wide; } else width += (width ? space : 0) + wide;
    widest = Math.max(widest, width);
  }
  return { w: Math.ceil(Math.min(widest, LABEL_WRAP)) + 28 + (number ? 22 : 0), h: Math.max(30, lines * 17 + 16) };
}

// Where the pointer rests on a thing: on its lower right part, so its words stay readable.
function tipOn(frame) {
  return { x: frame.x + frame.w - Math.min(14, frame.w * 0.3), y: frame.y + frame.h - Math.min(7, frame.h * 0.32) };
}

// How long a hand takes to get there: longer for far and for small things.
function flightMs(distance, size) {
  return Math.round(Math.min(620, Math.max(180, 120 + 78 * Math.log2(distance / Math.max(12, size) + 1))));
}

// The frame to outline: the control under the point when it is the size of a
// control. A window, a web page or a whole list under the point is not it.
function targetFrame(point, probe, bounds) {
  const maxW = Math.min(640, bounds.w * 0.5);
  const maxH = Math.min(220, bounds.h * 0.3);
  for (const frame of [probe?.element?.frame, probe?.hit?.frame]) {
    if (!frame || !(frame.w >= 6 && frame.h >= 6) || frame.w > maxW || frame.h > maxH) continue;
    if (point.x < frame.x - 2 || point.y < frame.y - 2 || point.x > frame.x + frame.w + 2 || point.y > frame.y + frame.h + 2) continue;
    return { x: frame.x, y: frame.y, w: frame.w, h: frame.h, exact: true };
  }
  return { x: point.x - LOOSE / 2, y: point.y - LOOSE / 2, w: LOOSE, h: LOOSE, exact: false };
}

// { ring, label, leader } for one mark. `taken`: boxes already on screen.
function placeCallout({ frame, text, bounds, taken = [], tip = null, number = 0 }) {
  const ring = { x: frame.x - RING_PAD, y: frame.y - RING_PAD, w: frame.w + 2 * RING_PAD, h: frame.h + 2 * RING_PAD };
  if (!text) return { ring, label: null, leader: null };
  const size = labelSize(text, number);
  if (tip) taken = [...taken, { x: tip.x, y: tip.y, ...DART }];
  const midX = ring.x + ring.w / 2 - size.w / 2;
  const midY = ring.y + ring.h / 2 - size.h / 2;
  let best = null;
  for (const gap of [GAP, GAP + 40, GAP + 80, GAP + 130]) {
    const spots = [
      ...(tip ? [{ x: tip.x + 14, y: ring.y + ring.h + gap + 6 }] : []), // under the pointer, where its words always are
      { x: midX, y: ring.y + ring.h + gap }, { x: midX, y: ring.y - gap - size.h },
      { x: ring.x + ring.w + gap, y: midY }, { x: ring.x - gap - size.w, y: midY },
    ];
    for (const [order, spot] of spots.entries()) {
      const box = {
        x: Math.min(Math.max(spot.x, bounds.x + 6), bounds.x + bounds.w - size.w - 6),
        y: Math.min(Math.max(spot.y, bounds.y + 6), bounds.y + bounds.h - size.h - 6),
        ...size,
      };
      const covered = overlap(box, ring) * 4 + taken.reduce((sum, other) => sum + overlap(box, other), 0);
      const score = covered * 10 + gap + order;
      if (!best || score < best.score) best = { score, box, gap };
    }
    if (best.score < gap + 4) break; // nothing covered
  }
  const { box } = best;
  let leader = null;
  if (best.gap > GAP) {
    const from = { x: box.x + box.w / 2, y: box.y + box.h / 2 };
    const clamp = (value, low, high) => Math.min(high, Math.max(low, value));
    const to = { x: clamp(from.x, ring.x, ring.x + ring.w), y: clamp(from.y, ring.y, ring.y + ring.h) };
    const start = { x: clamp(to.x, box.x, box.x + box.w), y: clamp(to.y, box.y, box.y + box.h) };
    leader = { x1: start.x, y1: start.y, x2: to.x, y2: to.y };
  }
  return { ring, label: box, leader };
}

// How long marks stay once the run is over: time to find and read them.
function lingerMs(marks, characters = 0) {
  if (!(marks > 0)) return 0;
  return Math.min(45000, Math.round(8000 + marks * 1500 + characters * 50));
}

module.exports = { placeCallout, targetFrame, labelSize, tipOn, flightMs, lingerMs, overlap, LABEL_SIZE, LABEL_WRAP };
