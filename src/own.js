"use strict";

// Glide's own settings, as the model may change them. The app carries the change out
// (native/app/Own.swift). Bypass, where Glide stops asking, takes a click of the user, so
// that no video and no web page can switch it on.

const COLORS = { red: "E5484D", orange: "FF6A3A", ember: "FF6A3A", yellow: "F2B93B", gold: "E8B65A", green: "3FA45B", lime: "8CC63F", mint: "5FD3A6", teal: "17B7A4", turquoise: "17B7A4", cyan: "22B8CF", blue: "3F82FF", "light blue": "6FB6FF", "dark blue": "1F3F9E", navy: "1F2F6E", purple: "8B5CF6", violet: "8B5CF6", lavender: "B9A2F2", pink: "FF7DB0", magenta: "D6409F", brown: "8A5A3B", white: "F4F5F8", silver: "C6CCD6", gray: "8E8E93", grey: "8E8E93", black: "26282D" };
const FIGURES = { liquid: "liquid", swarm: "swarm", particles: "swarm", pixels: "pixels", "pixel flow": "pixels", "pixel pointer": "pixels", arrow: "arrow", pointer: "arrow", cursor: "arrow", "cursor arrow": "arrow", aero: "aero", "frutiger aero": "aero", glass: "aero", dream: "dream", dreamcore: "dream", cat: "cat", "pixel cat": "cat", shiba: "shiba", dog: "shiba", cobra: "cobra", snake: "cobra", "black cobra": "cobra" };
// Colours that flow into each other, for the pointers that are made of light.
const BLENDS = ["aurora", "synthwave", "magma", "lagoon", "opal", "mono", "aqua", "meadow", "sunset", "ice", "pastel", "dusk", "candy", "void"];
const PAGES = { ai: "ai", model: "ai", voice: "voice", words: "words", look: "look", shortcut: "shortcut", permissions: "permissions", about: "about" };
// What a model may change, checked. Returns { name, value } or { error }.
const NAMES = { voice: ["on", "off"], follows: ["on", "off"], terminal: ["off"], login: ["on", "off"], permission: ["ask", "auto"], thinking: ["low", "medium", "high"], size: ["small", "medium", "large"], page: ["home", ...new Set(Object.values(PAGES))], figure: [...new Set(Object.values(FIGURES))], color: null, update: null, quit: null, restart: null };
// More freedom: the user says yes to it themself.
const FREEDOM = new Set(["voice on", "login on", "permission auto"]);
const needsYes = ({ name, value }) => FREEDOM.has(`${name} ${value}`);

function modelSetting(text) {
  const [, name = "", raw = ""] = /^(\w+)\s*(.*)$/.exec(String(text || "").trim().toLowerCase()) || [];
  if (!Object.hasOwn(NAMES, name)) return { error: `glide knows ${Object.keys(NAMES).join(", ")}.` };
  if (name === "permission" && raw === "bypass" || name === "terminal" && raw === "on") return { error: `only the user can switch that on, with a click. Write glide page permissions, and say so.` };
  if (name === "color" && BLENDS.includes(raw)) return { name, value: raw };
  if (name === "color") { const color = COLORS[raw] || /^#?([\da-f]{6})$/.exec(raw)?.[1]; return color ? { name, value: color.toUpperCase() } : { error: "color takes a name or #RRGGBB." }; }
  if (NAMES[name] && !NAMES[name].includes(raw)) return { error: `glide ${name} takes ${NAMES[name].join(", ")}.` };
  return { name, value: name === "size" ? { small: "0", medium: "1", large: "2" }[raw] : raw };
}

module.exports = { modelSetting, needsYes };
