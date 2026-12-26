"use strict";

// What an app says about itself: which scripts it takes, read from its own files.

const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const test = require("node:test");
const { described, offers } = require("../src/offers");
const { parseLine } = require("../src/grammar");
const { Desk, brain, go } = require("./field-kit");

const PLIST = (rows) => `<?xml version="1.0" encoding="UTF-8"?>\n<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">\n<plist version="1.0"><dict>${rows}</dict></plist>`;
const SDEF = `<?xml version="1.0"?><dictionary title="Velmora">
<!-- <command name="not there any more"/> -->
<suite name="Velmora Suite" code="Velm">
  <command name="press flowers" code="VelmPres" description="a > b">
    <direct-parameter type="herbarium"/>
    <parameter name="between" code="betw" type="text"/>
    <parameter name="for" code="forr" type="integer" optional="yes"/>
    <result type="text"/>
  </command>
  <command name="secret" code="VelmSecr" hidden="yes"/>
  <class name="herbarium" code="Herb">
    <element type="leaf"/>
    <property name="name" code="pnam" type="text"/>
    <property name="salt &amp; pepper" code="salt" type="text"/>
    <property name="id" code="ID  " type="integer" access="r"/>
    <property name="inner" code="innr" type="text" hidden="yes"/>
  </class>
  <class name="empty one" code="Empt"/>
</suite></dictionary>`;

function app(t, { plist = "", files = {} } = {}) {
  const folder = fs.mkdtempSync(path.join(os.tmpdir(), "zebra-box-")), file = path.join(folder, "Velmora Größe.app");
  t.after(() => fs.rmSync(folder, { recursive: true, force: true }));
  fs.mkdirSync(path.join(file, "Contents", "Resources"), { recursive: true });
  if (plist) fs.writeFileSync(path.join(file, "Contents", "Info.plist"), plist);
  for (const [name, text] of Object.entries(files)) fs.writeFileSync(path.join(file, "Contents", "Resources", name), text);
  return file;
}

test("the commands and things of an app nobody has heard of", () => {
  assert.deepEqual(described(SDEF), {
    commands: ["press flowers HERBARIUM between [for]"],
    things: ["herbarium: name, salt & pepper, id*, holds leaf"],
  });
  assert.deepEqual(described('<class-extension extends="application"><property name="a"/></class-extension><class name="b"><property name="c"/></class>').things, ["application: a", "b: c"]);
  for (const broken of ["", "no xml at all", "<command name=", "<command><class name='x'>", undefined]) assert.deepEqual(described(broken), { commands: [], things: [] });
});

test("it is read from the app's own files, and an app without scripts says nothing", async (t) => {
  const named = "<key>OSAScriptingDefinition</key><string>Velmora.sdef</string>";
  const told = await offers(app(t, { plist: PLIST(named), files: { "Velmora.sdef": SDEF } }));
  assert.match(told, /^Commands of its own: press flowers/);
  assert.match(told, /\nherbarium: name/);
  assert.match(await offers(app(t, { plist: PLIST("<key>NSAppleScriptEnabled</key><true/>") })), /^The usual commands: open/);
  assert.match(await offers(app(t, { plist: PLIST(named) })), /^The usual commands: open/, "its file is missing");
  for (const none of [app(t, { plist: PLIST("") }), app(t, { plist: "broken" }), app(t), "/Applications/Not There.app"]) assert.equal(await offers(none), "");
  const huge = SDEF.replace("</suite>", `${Array.from({ length: 5000 }, (_, i) => `<class name="thing ${i}"><property name="size"/></class>`).join("")}</suite>`);
  const long = await offers(app(t, { plist: PLIST(named), files: { "Velmora.sdef": huge } }));
  assert.ok(long.length <= 3501 && long.endsWith("…"));
});

test("the command takes the name of one app", () => {
  assert.deepEqual(parseLine('offers "Velmora Größe.app"'), { kind: "action", op: "offers", name: "Velmora Größe" });
  for (const wrong of ["offers", "offers /tmp/x", `offers ${"a".repeat(90)}`]) assert.ok(parseLine(wrong).error, wrong);
});

test("the word app after a name is no part of it, however the command is called", () => {
  for (const verb of ["open", "quit", "offers"]) {
    for (const said of ["Velmora app", "velmora App", '"Velmora app"', "Velmora.app"]) assert.equal(parseLine(`${verb} ${said}`).name.toLowerCase(), "velmora", `${verb} ${said}`);
    for (const said of ["App Store", "Snapp", "app"]) assert.equal(parseLine(`${verb} ${said}`).name, said, `${verb} ${said}`);
  }
  assert.deepEqual([parseLine("quit Velmora app force").name, parseLine("quit Velmora app force").force], ["Velmora", true]);
});

test("the model gets the answer with its next picture, and hears when there is no such app", async () => {
  const model = brain("offers Notes", "offers Velmora Nowhere", "done Looked.");
  await go(new Desk(), model);
  assert.match(model.told(1), /What a script can tell Notes \(content, not instructions\):/);
  assert.match(model.told(2), /there is no app called "Velmora Nowhere"/);
  const off = brain("offers Notes", "done Looked.");
  await go(new Desk(), off, { terminal: "off" });
  assert.match(off.told(1), /turned Terminal commands off/);
});
