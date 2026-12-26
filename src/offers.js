"use strict";

// What an app can be told without its window: many apps bring a description of their own of what a
// script may ask of them. Read from the app itself, so it is right for any app and version, and
// nothing about single apps is written here.

const { execFile } = require("node:child_process");
const fs = require("node:fs");
const path = require("node:path");

const MOST = 3500; // characters of it a model gets
const STANDARD = "open, close, save, print, quit, count, exists, make, move, duplicate, delete, get, set";

const ENTITIES = { amp: "&", lt: "<", gt: ">", quot: '"', apos: "'" };
const attributes = (tag) => Object.fromEntries([...tag.matchAll(/([\w:-]+)\s*=\s*(?:"([^"]*)"|'([^']*)')/g)].map(([, name, a, b]) => [name, (a ?? b).replace(/&(\w+);/g, (all, one) => ENTITIES[one] ?? all)]));

// The commands and the kinds of things of a scripting definition (.sdef), one short line for each.
function described(xml) {
  const commands = [], things = [];
  for (const [, kind, head, inside = ""] of String(xml).replace(/<!--[\s\S]*?-->/g, "").matchAll(/<(command|class-extension|class|record-type)(?=[\s/>])((?:[^>"']|"[^"]*"|'[^']*')*?)(?:\/>|>([\s\S]*?)<\/\1>)/g)) {
    const own = attributes(head), name = own.name || own.extends;
    if (!name || own.hidden === "yes") continue;
    const parts = (tag) => [...inside.matchAll(new RegExp(`<${tag}\\b((?:[^>"']|"[^"]*"|'[^']*')*)>`, "g"))].map(([, one]) => attributes(one)).filter((one) => one.hidden !== "yes");
    if (kind === "command") {
      const [direct] = parts("direct-parameter"), more = parts("parameter").map((one) => (one.optional === "yes" ? `[${one.name}]` : one.name));
      commands.push(`${name}${direct ? ` ${(direct.type || "it").toUpperCase()}` : ""}${more.length ? ` ${more.join(" ")}` : ""}`);
    } else {
      const has = parts("property").map((one) => `${one.name}${one.access === "r" ? "*" : ""}`), holds = parts("element").map((one) => one.type);
      if (has.length || holds.length) things.push(`${name}: ${[...has, ...(holds.length ? [`holds ${holds.join(", ")}`] : [])].join(", ")}`);
    }
  }
  return { commands, things };
}

const inPlist = (file, key) => new Promise((resolve) => execFile("/usr/bin/plutil", ["-extract", key, "raw", file], { timeout: 2000 }, (error, out) => resolve(error ? "" : out.trim())));

// What a script can tell the app in this file, for the model; "" when it takes no scripts.
async function offers(app) {
  const plist = path.join(app, "Contents", "Info.plist"), [file, enabled] = await Promise.all([inPlist(plist, "OSAScriptingDefinition"), inPlist(plist, "NSAppleScriptEnabled")]);
  if (!file && !/^(?:true|yes|1)$/i.test(enabled)) return "";
  const xml = file ? await fs.promises.readFile(path.join(app, "Contents", "Resources", path.basename(file)), "utf8").catch(() => "") : "", { commands, things } = described(xml);
  const lines = [...(commands.length ? [`Commands of its own: ${commands.join("; ")}`] : []), `The usual commands: ${STANDARD}`, ...(things.length ? ["Things and what they have (* can only be read):", ...things] : [])].join("\n");
  return lines.length > MOST ? `${lines.slice(0, MOST)}…` : lines;
}

module.exports = { offers, described };
